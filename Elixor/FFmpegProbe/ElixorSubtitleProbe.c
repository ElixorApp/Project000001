#include "ElixorSubtitleProbe.h"
#include <libavformat/avformat.h>
#include <libavcodec/codec_desc.h>
#include <libavutil/dict.h>
#include <libavutil/mem.h>
#include <libavutil/time.h>
#include <inttypes.h>
#include <stdio.h>
#include <errno.h>
#include <string.h>

typedef struct {
    AVFormatContext *format;
    int64_t max_bytes;
    int64_t deadline_us;
    int64_t phase_start_bytes;
    int64_t phase_max_bytes;
} ElixorProbeBudget;

static int probe_interrupt(void *opaque) {
    ElixorProbeBudget *b = (ElixorProbeBudget *)opaque;
    if (!b || av_gettime_relative() >= b->deadline_us) return 1;
    if (b->format && b->format->pb) {
        int64_t bytes = b->format->pb->bytes_read;
        if (bytes >= b->max_bytes) return 1;
        if (b->phase_max_bytes > 0 && bytes - b->phase_start_bytes >= b->phase_max_bytes) return 1;
    }
    return 0;
}

static const char *stop_reason(ElixorProbeBudget *budget) {
    if (av_gettime_relative() >= budget->deadline_us) return "time_budget";
    if (budget->format && budget->format->pb &&
        (budget->format->pb->bytes_read >= budget->max_bytes ||
         (budget->phase_max_bytes > 0 &&
          budget->format->pb->bytes_read - budget->phase_start_bytes >= budget->phase_max_bytes)))
        return "byte_budget";
    return "probe_error";
}

static int known_pgs_segment_type(uint8_t type) {
    return type == 0x14 || type == 0x15 || type == 0x16 || type == 0x17 || type == 0x18 || type == 0x80;
}

/* Recognize either Matroska's raw PGS segment framing or a Blu-ray PG envelope.
   This validates packet framing only; it does not claim the segment is decodable. */
/* Matroska stores PGS subtitle packets as a concatenation of Blu-ray
   Presentation Graphics segments. A packet is therefore usually NOT one
   segment whose declared length equals the whole AVPacket size. Walk every
   segment and require the complete packet to be consumed. */
static const char *pgs_framing(const uint8_t *data, int size) {
    if (!data || size < 3) return "too_short";

    int offset = 0;
    int segments = 0;
    while (offset < size) {
        if (size - offset < 3)
            return segments ? "trailing_bytes" : "truncated_header";

        uint8_t type = data[offset];
        if (!known_pgs_segment_type(type))
            return segments ? "unknown_segment_after_valid" : "unknown_prefix";

        int declared = ((int)data[offset + 1] << 8) | data[offset + 2];
        int remaining = size - offset - 3;
        if (declared > remaining)
            return "truncated_segment";

        offset += 3 + declared;
        segments++;
    }

    return segments > 0 ? "matroska_pgs_segments_valid" : "empty";
}

static void packet_prefix_hex(const uint8_t *data, int size, char *out, size_t out_size) {
    size_t used = 0;
    int count = size < 12 ? size : 12;
    for (int i = 0; i < count && used + 3 < out_size; i++) {
        int n = snprintf(out + used, out_size - used, "%s%02X", i ? "" : "", data[i]);
        if (n < 0) break;
        used += (size_t)n;
    }
    if (size > count && used + 4 < out_size) strlcat(out, "...", out_size);
}

char *elixor_subtitle_probe_run(const char *url, int64_t max_bytes, int timeout_ms) {
    if (!url || !url[0] || max_bytes < 65536 || timeout_ms < 1000)
        return av_strdup("SUBTITLE PACKET CAPTURE: invalid arguments.");

    int64_t started = av_gettime_relative();
    ElixorProbeBudget budget = { NULL, max_bytes, started + (int64_t)timeout_ms * 1000, 0, 0 };
    AVFormatContext *format = avformat_alloc_context();
    if (!format) return av_strdup("SUBTITLE PACKET CAPTURE: allocation failed.");
    budget.format = format;
    format->interrupt_callback.callback = probe_interrupt;
    format->interrupt_callback.opaque = &budget;

    AVDictionary *opts = NULL;
    av_dict_set(&opts, "probesize", "262144", 0);
    av_dict_set(&opts, "analyzeduration", "0", 0);
    av_dict_set(&opts, "max_probe_packets", "64", 0);
    av_dict_set(&opts, "rw_timeout", "4000000", 0);
    avformat_network_init();

    int result = avformat_open_input(&format, url, NULL, &opts);
    av_dict_free(&opts);
    int streams = 0, subs = 0, video_index = -1;
    char codecs[256] = {0};
    char attempts[640] = {0};
    char captures[6500] = {0};
    char reason[48] = "probe_complete";
    int total_packets = 0, total_sub_packets = 0, successful_seeks = 0;
    int valid_framing = 0, malformed_framing = 0, unknown_framing = 0;
    int64_t captured_payload_bytes = 0;
    int capture_limit_reached = 0;

    if (result >= 0) {
        budget.format = format;
        streams = (int)format->nb_streams;
        for (unsigned int i = 0; i < format->nb_streams; i++) {
            AVStream *st = format->streams[i];
            if (st->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && video_index < 0)
                video_index = (int)i;
            if (st->codecpar->codec_type != AVMEDIA_TYPE_SUBTITLE) continue;
            subs++;
            const AVCodecDescriptor *desc = avcodec_descriptor_get(st->codecpar->codec_id);
            const char *name = desc ? desc->name : "unknown";
            if (codecs[0]) strlcat(codecs, ",", sizeof(codecs));
            strlcat(codecs, name, sizeof(codecs));
        }

        if (subs == 0) snprintf(reason, sizeof(reason), "no_subtitle_streams");
        else if (format->duration <= 0 || format->duration == AV_NOPTS_VALUE)
            snprintf(reason, sizeof(reason), "duration_unavailable");
        else if (video_index < 0)
            snprintf(reason, sizeof(reason), "video_index_unavailable");
        else {
            static const int percentages[] = { 10, 50, 90 };
            AVPacket *packet = av_packet_alloc();
            if (!packet) snprintf(reason, sizeof(reason), "packet_allocation_error");
            else {
                AVStream *video = format->streams[video_index];
                for (int a = 0; a < 3 && !probe_interrupt(&budget); a++) {
                    int64_t target_us = (format->duration / 100) * percentages[a];
                    int64_t target_ts = av_rescale_q(target_us, AV_TIME_BASE_Q, video->time_base);
                    int64_t before = format->pb ? format->pb->bytes_read : 0;
                    budget.phase_start_bytes = before;
                    budget.phase_max_bytes = 10 * 1024 * 1024;
                    int seek_result = avformat_seek_file(format, video_index, INT64_MIN,
                                                         target_ts, target_ts, AVSEEK_FLAG_BACKWARD);
                    int packets = 0, subtitle_packets = 0;
                    int capture_this_seek = 0;
                    double first_subtitle_seconds = -1.0;
                    const char *attempt_reason = seek_result < 0 ? "seek_failed" : "no_subtitle_packet";
                    if (seek_result >= 0) {
                        successful_seeks++;
                        while (!probe_interrupt(&budget)) {
                            int read_result = av_read_frame(format, packet);
                            if (read_result < 0) {
                                attempt_reason = read_result == AVERROR_EOF ? "eof" : stop_reason(&budget);
                                break;
                            }
                            packets++;
                            total_packets++;
                            if (packet->stream_index >= 0 &&
                                packet->stream_index < (int)format->nb_streams &&
                                format->streams[packet->stream_index]->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE) {
                                AVStream *subtitle = format->streams[packet->stream_index];
                                const AVCodecDescriptor *desc = avcodec_descriptor_get(subtitle->codecpar->codec_id);
                                const char *codec = desc ? desc->name : "unknown";
                                double pts = packet->pts == AV_NOPTS_VALUE ? -1.0 : packet->pts * av_q2d(subtitle->time_base);
                                double dts = packet->dts == AV_NOPTS_VALUE ? -1.0 : packet->dts * av_q2d(subtitle->time_base);
                                double dur = packet->duration > 0 ? packet->duration * av_q2d(subtitle->time_base) : 0.0;
                                char prefix[40] = {0};
                                packet_prefix_hex(packet->data, packet->size, prefix, sizeof(prefix));
                                const char *framing = pgs_framing(packet->data, packet->size);
                                subtitle_packets++;
                                total_sub_packets++;
                                capture_this_seek++;
                                captured_payload_bytes += packet->size;
                                if (strcmp(framing, "matroska_segment_valid") == 0 ||
                                    strcmp(framing, "blu_ray_pg_valid") == 0) valid_framing++;
                                else if (strstr(framing, "mismatch")) malformed_framing++;
                                else unknown_framing++;
                                if (first_subtitle_seconds < 0.0) first_subtitle_seconds = pts;
                                char entry[360];
                                snprintf(entry, sizeof(entry),
                                    "%spkt#%d{seek=%dpct,stream=%d,codec=%s,size=%d,pts=%.3f,dts=%.3f,dur=%.3f,framing=%s,head=%s}",
                                    captures[0] ? " | " : "", total_sub_packets,
                                    percentages[a], packet->stream_index, codec, packet->size,
                                    pts, dts, dur, framing, prefix);
                                strlcat(captures, entry, sizeof(captures));
                                av_packet_unref(packet);
                                attempt_reason = "subtitle_packets_captured";
                                /* Keep capture bounded: 24 subtitle packets or 2 MiB of packet payload. */
                                if (total_sub_packets >= 24 || captured_payload_bytes >= 2 * 1024 * 1024) {
                                    capture_limit_reached = 1;
                                    break;
                                }
                                continue;
                            }
                            av_packet_unref(packet);
                        }
                    }
                    int64_t after = format->pb ? format->pb->bytes_read : before;
                    int64_t consumed = after - before;
                    char entry[192];
                    snprintf(entry, sizeof(entry),
                        "%s%dpct:seek=%s,bytes=%" PRId64 ",packets=%d,sub_packets=%d,first_sub_s=%.3f,status=%s",
                        attempts[0] ? " | " : "", percentages[a],
                        seek_result >= 0 ? "ok" : "failed", consumed, packets,
                        subtitle_packets, first_subtitle_seconds, attempt_reason);
                    strlcat(attempts, entry, sizeof(attempts));
                    budget.phase_max_bytes = 0;
                    if (capture_limit_reached) {
                        snprintf(reason, sizeof(reason), "capture_limit_reached");
                        break;
                    }
                    if (probe_interrupt(&budget)) {
                        snprintf(reason, sizeof(reason), "%s", stop_reason(&budget));
                        break;
                    }
                }
                av_packet_free(&packet);
            }
        }
    } else snprintf(reason, sizeof(reason), "%s", stop_reason(&budget));

    int64_t bytes = format && format->pb ? format->pb->bytes_read : 0;
    int64_t elapsed = (av_gettime_relative() - started) / 1000;
    char report[9000];
    snprintf(report, sizeof(report),
        "SUBTITLE PACKET CAPTURE: result=%d; reason=%s; streams=%d; subtitle_streams=%d; "
        "video_stream_index=%d; subtitle_codecs=%s; successful_seeks=%d; packets_read=%d; "
        "subtitle_packets_captured=%d; valid_pgs_framing=%d; malformed_framing=%d; unknown_framing=%d; "
        "captured_payload_bytes=%" PRId64 "; avio_bytes_read=%" PRId64 "; byte_budget=%" PRId64
        "; elapsed_ms=%" PRId64 "; attempts=[%s]; packet_metadata=[%s].",
        result, reason, streams, subs, video_index, codecs[0] ? codecs : "none",
        successful_seeks, total_packets, total_sub_packets, valid_framing, malformed_framing,
        unknown_framing, captured_payload_bytes, bytes, max_bytes, elapsed,
        attempts[0] ? attempts : "none", captures[0] ? captures : "none");
    if (format) avformat_close_input(&format);
    return av_strdup(report);
}


/* Write a bounded time window of one Matroska PGS stream as Blu-ray SUP.
   Each raw Matroska PGS segment becomes its own 13-byte SUP record header:
   "PG", PTS(90kHz), DTS(90kHz), segment type, payload length. */
static int write_be32(FILE *f, uint32_t value) {
    uint8_t b[4] = { (uint8_t)(value >> 24), (uint8_t)(value >> 16),
                     (uint8_t)(value >> 8), (uint8_t)value };
    return fwrite(b, 1, 4, f) == 4;
}

static int write_sup_packet(FILE *out, const AVPacket *packet, AVRational time_base) {
    int offset = 0;
    int64_t pts = packet->pts == AV_NOPTS_VALUE ? 0 :
        av_rescale_q(packet->pts, time_base, (AVRational){1, 90000});
    int64_t dts = packet->dts == AV_NOPTS_VALUE ? pts :
        av_rescale_q(packet->dts, time_base, (AVRational){1, 90000});
    while (offset < packet->size) {
        if (packet->size - offset < 3) return AVERROR_INVALIDDATA;
        const uint8_t *p = packet->data + offset;
        int length = ((int)p[1] << 8) | p[2];
        if (!known_pgs_segment_type(p[0]) || length > packet->size - offset - 3)
            return AVERROR_INVALIDDATA;
        if (fwrite("PG", 1, 2, out) != 2 ||
            !write_be32(out, (uint32_t)pts) ||
            !write_be32(out, (uint32_t)dts) ||
            fwrite(p, 1, 3 + length, out) != (size_t)(3 + length))
            return AVERROR(EIO);
        offset += 3 + length;
    }
    return 0;
}

/* Validate the emitted Blu-ray SUP container independently of FFmpeg.
   Require complete 13-byte record headers, known PGS segment types, exact
   payload lengths, and at least one complete PCS-to-END display set. */
static int validate_sup_file(const char *path, int *record_count, int *display_sets) {
    *record_count = 0;
    *display_sets = 0;
    FILE *in = fopen(path, "rb");
    if (!in) return 0;

    int has_pcs = 0;
    int valid = 1;
    for (;;) {
        uint8_t header[13];
        size_t got = fread(header, 1, sizeof(header), in);
        if (got == 0 && feof(in)) break;
        if (got != sizeof(header) || header[0] != 'P' || header[1] != 'G') {
            valid = 0;
            break;
        }

        uint8_t type = header[10];
        int length = ((int)header[11] << 8) | header[12];
        if (!known_pgs_segment_type(type)) {
            valid = 0;
            break;
        }

        for (int remaining = length; remaining > 0;) {
            uint8_t scratch[4096];
            size_t chunk = (size_t)(remaining < (int)sizeof(scratch) ? remaining : (int)sizeof(scratch));
            if (fread(scratch, 1, chunk, in) != chunk) {
                valid = 0;
                break;
            }
            remaining -= (int)chunk;
        }
        if (!valid) break;

        (*record_count)++;
        if (type == 0x16) has_pcs = 1;
        if (type == 0x80 && has_pcs) {
            (*display_sets)++;
            has_pcs = 0;
        }
    }

    if (ferror(in)) valid = 0;
    fclose(in);
    return valid && *record_count > 0 && *display_sets > 0;
}

/* Extract only a requested subtitle stream and short playback window.
   Returns a text report; caller owns and removes the output file. */
char *elixor_extract_pgs_window(const char *url, int stream_index,
                                double start_seconds, double window_seconds,
                                const char *output_path, int64_t max_bytes,
                                int timeout_ms) {
    if (!url || !url[0] || !output_path || !output_path[0] ||
        stream_index < 0 || start_seconds < 0 || window_seconds <= 0 ||
        window_seconds > 120 || max_bytes < 65536 || timeout_ms < 1000)
        return av_strdup("PGS EXTRACTION: invalid arguments.");

    int64_t started = av_gettime_relative();
    ElixorProbeBudget budget = { NULL, max_bytes,
        started + (int64_t)timeout_ms * 1000, 0, 0 };
    AVFormatContext *format = avformat_alloc_context();
    if (!format) return av_strdup("PGS EXTRACTION: allocation failed.");
    budget.format = format;
    format->interrupt_callback.callback = probe_interrupt;
    format->interrupt_callback.opaque = &budget;

    AVDictionary *opts = NULL;
    av_dict_set(&opts, "probesize", "1048576", 0);
    av_dict_set(&opts, "analyzeduration", "0", 0);
    av_dict_set(&opts, "rw_timeout", "5000000", 0);
    int result = avformat_open_input(&format, url, NULL, &opts);
    av_dict_free(&opts);

    FILE *out = NULL;
    int packets_written = 0;
    int packets_before_window = 0;
    int64_t payload_written = 0;
    double first_written_seconds = -1.0;
    double last_written_seconds = -1.0;
    int video_index = -1;
    char reason[64] = "open_failed";

    if (result >= 0 && stream_index < (int)format->nb_streams &&
        format->streams[stream_index]->codecpar->codec_id == AV_CODEC_ID_HDMV_PGS_SUBTITLE) {
        AVStream *subtitle = format->streams[stream_index];
        for (unsigned int i = 0; i < format->nb_streams; i++) {
            if (format->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_VIDEO) {
                video_index = (int)i;
                break;
            }
        }

        if (video_index < 0) {
            snprintf(reason, sizeof(reason), "video_stream_unavailable");
        } else {
            AVStream *video = format->streams[video_index];

            /* Matroska seeks are indexed by video keyframes. Seek in the VIDEO
               stream time base, then filter subtitle packets in their own
               stream time base. Seeking directly on a sparse PGS stream can
               fail to find a resync point and silently fall back to the file's
               earliest indexed point. */
            int64_t video_target = av_rescale_q(
                (int64_t)(start_seconds * AV_TIME_BASE),
                AV_TIME_BASE_Q, video->time_base
            );
            int64_t subtitle_start = av_rescale_q(
                (int64_t)(start_seconds * AV_TIME_BASE),
                AV_TIME_BASE_Q, subtitle->time_base
            );
            int64_t subtitle_end = av_rescale_q(
                (int64_t)((start_seconds + window_seconds) * AV_TIME_BASE),
                AV_TIME_BASE_Q, subtitle->time_base
            );

            result = avformat_seek_file(format, video_index, INT64_MIN,
                                         video_target, video_target,
                                         AVSEEK_FLAG_BACKWARD);
            if (result < 0) {
                snprintf(reason, sizeof(reason), "video_keyframe_seek_failed");
            } else {
                out = fopen(output_path, "wb");
                if (!out) {
                    snprintf(reason, sizeof(reason), "file_open_error");
                } else {
                    AVPacket *packet = av_packet_alloc();
                    if (!packet) {
                        snprintf(reason, sizeof(reason), "packet_allocation_error");
                    } else {
                        reason[0] = 0;
                        while (!probe_interrupt(&budget)) {
                            result = av_read_frame(format, packet);
                            if (result < 0) {
                                snprintf(reason, sizeof(reason), "%s",
                                    result == AVERROR_EOF ? "eof" : stop_reason(&budget));
                                break;
                            }

                            if (packet->stream_index == stream_index) {
                                int64_t packet_time = packet->pts != AV_NOPTS_VALUE
                                    ? packet->pts : packet->dts;
                                if (packet_time != AV_NOPTS_VALUE) {
                                    if (packet_time > subtitle_end) {
                                        av_packet_unref(packet);
                                        snprintf(reason, sizeof(reason), "window_complete");
                                        break;
                                    }
                                    if (packet_time < subtitle_start) {
                                        packets_before_window++;
                                        av_packet_unref(packet);
                                        continue;
                                    }
                                    if (packet->size > 0) {
                                        int wr = write_sup_packet(out, packet, subtitle->time_base);
                                        if (wr < 0) {
                                            snprintf(reason, sizeof(reason), "invalid_pgs_or_write_error");
                                            av_packet_unref(packet);
                                            break;
                                        }
                                        double seconds = packet_time * av_q2d(subtitle->time_base);
                                        if (first_written_seconds < 0.0)
                                            first_written_seconds = seconds;
                                        last_written_seconds = seconds;
                                        packets_written++;
                                        payload_written += packet->size;
                                    }
                                }
                            }
                            av_packet_unref(packet);
                        }

                        if (!reason[0])
                            snprintf(reason, sizeof(reason), "%s", stop_reason(&budget));
                        av_packet_free(&packet);
                    }

                    if (fclose(out) != 0)
                        snprintf(reason, sizeof(reason), "file_close_error");
                }
            }
        }
    } else if (result >= 0) {
        snprintf(reason, sizeof(reason), "stream_not_pgs_or_out_of_range");
    }

    int sup_records = 0, complete_display_sets = 0;
    int sup_valid = validate_sup_file(output_path, &sup_records, &complete_display_sets);
    if ((strcmp(reason, "window_complete") == 0 || strcmp(reason, "eof") == 0) && !sup_valid)
        snprintf(reason, sizeof(reason), "sup_validation_failed");

    int64_t bytes = format && format->pb ? format->pb->bytes_read : 0;
    int64_t elapsed = (av_gettime_relative() - started) / 1000;
    double duration_seconds = (format && format->duration > 0 &&
                               format->duration != AV_NOPTS_VALUE)
        ? (double)format->duration / AV_TIME_BASE : -1.0;
    double requested_end_seconds = start_seconds + window_seconds;
    char report[1024];
    snprintf(report, sizeof(report),
        "PGS EXTRACTION: reason=%s; subtitle_stream=%d; video_seek_stream=%d; "
        "packets_written=%d; packets_before_window=%d; raw_payload_bytes=%" PRId64
        "; sup_valid=%d; sup_records=%d; complete_display_sets=%d"
        "; first_pts_seconds=%.3f; last_pts_seconds=%.3f; requested_end_seconds=%.3f"
        "; duration_seconds=%.3f; avio_bytes=%" PRId64
        "; budget=%" PRId64 "; elapsed_ms=%" PRId64 "; output=%s",
        reason, stream_index, video_index, packets_written, packets_before_window,
        payload_written, sup_valid, sup_records, complete_display_sets,
        first_written_seconds, last_written_seconds, requested_end_seconds,
        duration_seconds, bytes, max_bytes, elapsed, output_path);

    if (format) avformat_close_input(&format);
    return av_strdup(report);
}

void elixor_subtitle_probe_free(char *value) { av_free(value); }
