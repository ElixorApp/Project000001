#include "ElixorSubtitleProbe.h"
#include "ElixorSUPValidator.h"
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


/* Packet conversion is shared with the offline regression suite. */
#include "ElixorPGSSUPWriter.h"


/* Wrap validated Blu-ray SUP records in a Matroska file. MPV's external
   subtitle loader opens a demuxable container; raw SUP support is not
   consistently present in every embedded FFmpeg build. Matroska defines
   PGS as S_HDMV/PGS, with each PGS segment in its own block. */
static uint32_t read_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static int elixor_mux_sup_to_matroska(const char *sup_path, const char *mkv_path) {
    FILE *input = fopen(sup_path, "rb");
    if (!input) return AVERROR(errno ? errno : EIO);

    AVFormatContext *output = NULL;
    AVStream *stream = NULL;
    AVPacket *packet = NULL;
    int result = avformat_alloc_output_context2(&output, NULL, "matroska", mkv_path);
    if (result < 0 || !output) {
        result = result < 0 ? result : AVERROR_UNKNOWN;
        goto cleanup;
    }

    stream = avformat_new_stream(output, NULL);
    if (!stream) { result = AVERROR(ENOMEM); goto cleanup; }
    stream->time_base = (AVRational){1, 90000};
    stream->codecpar->codec_type = AVMEDIA_TYPE_SUBTITLE;
    stream->codecpar->codec_id = AV_CODEC_ID_HDMV_PGS_SUBTITLE;

    if (!(output->oformat->flags & AVFMT_NOFILE)) {
        result = avio_open(&output->pb, mkv_path, AVIO_FLAG_WRITE);
        if (result < 0) goto cleanup;
    }
    result = avformat_write_header(output, NULL);
    if (result < 0) goto cleanup;

    packet = av_packet_alloc();
    if (!packet) { result = AVERROR(ENOMEM); goto cleanup; }

    for (;;) {
        uint8_t header[13];
        size_t got = fread(header, 1, sizeof(header), input);
        if (got == 0 && feof(input)) break;
        if (got != sizeof(header) || header[0] != 'P' || header[1] != 'G') {
            result = AVERROR_INVALIDDATA;
            goto cleanup;
        }
        int segment_size = ((int)header[11] << 8) | header[12];
        int payload_size = segment_size + 3;
        if (payload_size < 3) { result = AVERROR_INVALIDDATA; goto cleanup; }

        result = av_new_packet(packet, payload_size);
        if (result < 0) goto cleanup;
        packet->data[0] = header[10];
        packet->data[1] = header[11];
        packet->data[2] = header[12];
        if (fread(packet->data + 3, 1, (size_t)segment_size, input) != (size_t)segment_size) {
            result = AVERROR_INVALIDDATA;
            av_packet_unref(packet);
            goto cleanup;
        }

        /* SUP timestamps are always 90 kHz. Matroska may rewrite the stream
           time base during avformat_write_header(), so convert using the FINAL
           muxer-selected time base rather than assigning raw 90 kHz ticks. */
        packet->pts = av_rescale_q((int64_t)read_be32(header + 2),
                                   (AVRational){1, 90000}, stream->time_base);
        packet->dts = av_rescale_q((int64_t)read_be32(header + 6),
                                   (AVRational){1, 90000}, stream->time_base);
        packet->duration = 0;
        packet->stream_index = stream->index;
        packet->pos = -1;
        result = av_interleaved_write_frame(output, packet);
        av_packet_unref(packet);
        if (result < 0) goto cleanup;
    }

    if (ferror(input)) { result = AVERROR(EIO); goto cleanup; }
    result = av_write_trailer(output);

cleanup:
    av_packet_free(&packet);
    if (output) {
        if (output->pb && !(output->oformat->flags & AVFMT_NOFILE))
            avio_closep(&output->pb);
        avformat_free_context(output);
    }
    fclose(input);
    return result;
}



/* Reopen the completed Matroska sidecar through FFmpeg and inspect the
   packets the demuxer will actually hand to MPV. This is deliberately
   read-only: it does not alter the muxed file or claim decoder rendering. */
static void elixor_verify_muxed_pgs(const char *path, int video_width, int video_height, char *report, size_t report_size) {
    if (!report || report_size == 0) return;
    snprintf(report, report_size, "post_mux=not_run");
    AVFormatContext *input = NULL;
    int open_result = avformat_open_input(&input, path, NULL, NULL);
    if (open_result < 0) {
        snprintf(report, report_size, "post_mux=open_failed_%d", open_result);
        return;
    }
    int info_result = avformat_find_stream_info(input, NULL);
    int subtitle_index = -1;
    for (unsigned int i = 0; i < input->nb_streams; i++) {
        AVStream *st = input->streams[i];
        if (st->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE) {
            subtitle_index = (int)i;
            break;
        }
    }
    if (info_result < 0 || subtitle_index < 0) {
        snprintf(report, report_size, "post_mux=stream_info_failed_%d; subtitle_stream=%d",
                 info_result, subtitle_index);
        avformat_close_input(&input);
        return;
    }

    AVStream *subtitle = input->streams[subtitle_index];
    const AVCodecDescriptor *desc = avcodec_descriptor_get(subtitle->codecpar->codec_id);
    const char *codec = desc ? desc->name : "unknown";
    AVPacket *packet = av_packet_alloc();
    if (!packet) {
        snprintf(report, report_size, "post_mux=packet_alloc_failed");
        avformat_close_input(&input);
        return;
    }

    int count = 0, valid = 0, malformed = 0, unknown = 0;
    int64_t first_pts = AV_NOPTS_VALUE, last_pts = AV_NOPTS_VALUE;
    int64_t first_dts = AV_NOPTS_VALUE, last_dts = AV_NOPTS_VALUE;
    int64_t min_pts = INT64_MAX, max_pts = INT64_MIN;
    int64_t total_bytes = 0;
    char samples[720] = {0};
    int read_result = 0;
    while ((read_result = av_read_frame(input, packet)) >= 0) {
        if (packet->stream_index == subtitle_index) {
            count++;
            total_bytes += packet->size;
            if (packet->pts != AV_NOPTS_VALUE) {
                if (first_pts == AV_NOPTS_VALUE) first_pts = packet->pts;
                last_pts = packet->pts;
                if (packet->pts < min_pts) min_pts = packet->pts;
                if (packet->pts > max_pts) max_pts = packet->pts;
            }
            if (packet->dts != AV_NOPTS_VALUE) {
                if (first_dts == AV_NOPTS_VALUE) first_dts = packet->dts;
                last_dts = packet->dts;
            }
            const char *framing = pgs_framing(packet->data, packet->size);
            if (!strcmp(framing, "matroska_pgs_segments_valid")) valid++;
            else if (strstr(framing, "truncated") || strstr(framing, "trailing")) malformed++;
            else unknown++;
            if (count <= 8) {
                char prefix[40] = {0};
                packet_prefix_hex(packet->data, packet->size, prefix, sizeof(prefix));
                char item[150];
                double pts_s = packet->pts == AV_NOPTS_VALUE ? -1.0 :
                    packet->pts * av_q2d(subtitle->time_base);
                double dts_s = packet->dts == AV_NOPTS_VALUE ? -1.0 :
                    packet->dts * av_q2d(subtitle->time_base);
                snprintf(item, sizeof(item), "%sp%d{pts=%.3f,dts=%.3f,size=%d,frame=%s,head=%s}",
                    samples[0] ? "|" : "", count, pts_s, dts_s, packet->size, framing, prefix);
                strlcat(samples, item, sizeof(samples));
            }
        }
        av_packet_unref(packet);
    }

    double first_s = first_pts == AV_NOPTS_VALUE ? -1.0 : first_pts * av_q2d(subtitle->time_base);
    double last_s = last_pts == AV_NOPTS_VALUE ? -1.0 : last_pts * av_q2d(subtitle->time_base);
    double min_s = min_pts == INT64_MAX ? -1.0 : min_pts * av_q2d(subtitle->time_base);
    double max_s = max_pts == INT64_MIN ? -1.0 : max_pts * av_q2d(subtitle->time_base);
    snprintf(report, report_size,
        "post_mux=readback; codec=%s; stream=%d; time_base=%d/%d; packets=%d; "
        "framing_valid=%d; framing_malformed=%d; framing_unknown=%d; bytes=%" PRId64 "; "
        "first_pts=%.3f; last_pts=%.3f; min_pts=%.3f; max_pts=%.3f; "
        "first_dts=%.3f; last_dts=%.3f; read_status=%d; samples=[%s]",
        codec, subtitle_index, subtitle->time_base.num, subtitle->time_base.den,
        count, valid, malformed, unknown, total_bytes, first_s, last_s, min_s, max_s,
        first_dts == AV_NOPTS_VALUE ? -1.0 : first_dts * av_q2d(subtitle->time_base),
        last_dts == AV_NOPTS_VALUE ? -1.0 : last_dts * av_q2d(subtitle->time_base),
        read_result, samples[0] ? samples : "none");

    /* Decode the demuxed Matroska packets with the exact FFmpeg PGS
       decoder linked into this MPVKit build. Reopen the sidecar so decoder
       validation has an independent read from packet inspection. */
    AVFormatContext *decode_input = NULL;
    int decode_input_result = avformat_open_input(&decode_input, path, NULL, NULL);
    if (decode_input_result >= 0) {
        int decode_info_result = avformat_find_stream_info(decode_input, NULL);
        int decode_subtitle_index = -1;
        for (unsigned int i = 0; i < decode_input->nb_streams; i++) {
            if (decode_input->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE) {
                decode_subtitle_index = (int)i;
                break;
            }
        }
        const AVCodec *decoder = avcodec_find_decoder(AV_CODEC_ID_HDMV_PGS_SUBTITLE);
        AVCodecContext *decode_context = decoder ? avcodec_alloc_context3(decoder) : NULL;
        int decode_open_result = AVERROR_DECODER_NOT_FOUND;
        int decode_packets = 0, decode_errors = 0, decoded_subtitles = 0;
        int bitmap_rects = 0, invalid_rects = 0;
        char decode_samples[640] = {0};
        if (decode_context && decode_info_result >= 0 && decode_subtitle_index >= 0) {
            decode_context->width = video_width;
            decode_context->height = video_height;
            decode_open_result = avcodec_open2(decode_context, decoder, NULL);
        } else if (decode_info_result < 0) {
            decode_open_result = decode_info_result;
        } else if (decode_subtitle_index < 0) {
            decode_open_result = AVERROR_STREAM_NOT_FOUND;
        }
        if (decode_context && decode_open_result >= 0) {
            AVPacket *decode_packet = av_packet_alloc();
            if (decode_packet) {
                while (av_read_frame(decode_input, decode_packet) >= 0) {
                    if (decode_packet->stream_index == decode_subtitle_index) {
                        AVSubtitle decoded = {0};
                        int got_subtitle = 0;
                        int decode_result = avcodec_decode_subtitle2(
                            decode_context, &decoded, &got_subtitle, decode_packet);
                        decode_packets++;
                        if (decode_result < 0) decode_errors++;
                        if (got_subtitle > 0) {
                            decoded_subtitles++;
                            for (unsigned int r = 0; r < decoded.num_rects; r++) {
                                AVSubtitleRect *rect = decoded.rects[r];
                                if (rect && rect->type == SUBTITLE_BITMAP &&
                                    rect->w > 0 && rect->h > 0 && rect->data[0] && rect->data[1]) {
                                    bitmap_rects++;
                                } else {
                                    invalid_rects++;
                                }
                            }
                        }
                        if (decode_packets <= 8) {
                            char item[120];
                            snprintf(item, sizeof(item), "%sp%d{ret=%d,got=%d,rects=%u}",
                                decode_samples[0] ? "|" : "", decode_packets,
                                decode_result, got_subtitle, decoded.num_rects);
                            strlcat(decode_samples, item, sizeof(decode_samples));
                        }
                        if (got_subtitle > 0) avsubtitle_free(&decoded);
                    }
                    av_packet_unref(decode_packet);
                }
                av_packet_free(&decode_packet);
            } else {
                decode_open_result = AVERROR(ENOMEM);
            }
        }
        if (decode_context) avcodec_free_context(&decode_context);

        char decode_report[1100];
        snprintf(decode_report, sizeof(decode_report),
            "; decoder=pgssub; decoder_open=%d; video_size=%dx%d; decode_packets=%d; "
            "decode_errors=%d; decoded_subtitles=%d; bitmap_rects=%d; invalid_rects=%d; "
            "decode_samples=[%s]",
            decode_open_result, video_width, video_height, decode_packets,
            decode_errors, decoded_subtitles, bitmap_rects, invalid_rects,
            decode_samples[0] ? decode_samples : "none");
        strlcat(report, decode_report, report_size - strlen(report));
        avformat_close_input(&decode_input);
    } else {
        char decode_report[128];
        snprintf(decode_report, sizeof(decode_report), "; decoder_input_open=%d", decode_input_result);
        strlcat(report, decode_report, report_size - strlen(report));
    }

    char decode_report[1100];
    snprintf(decode_report, sizeof(decode_report),
        "; decoder=pgssub; decoder_open=%d; video_size=%dx%d; decode_packets=%d; "
        "decode_errors=%d; decoded_subtitles=%d; bitmap_rects=%d; invalid_rects=%d; "
        "decode_samples=[%s]",
        decode_open_result, video_width, video_height, decode_packets,
        decode_errors, decoded_subtitles, bitmap_rects, invalid_rects,
        decode_samples[0] ? decode_samples : "none");

    /* Keep packet-demux and decoder evidence in one bounded post-mux event. */
    strlcat(report, decode_report, report_size - strlen(report));

    av_packet_free(&packet);
    avformat_close_input(&input);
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

    char raw_output_path[4096];
    snprintf(raw_output_path, sizeof(raw_output_path), "%s.raw.sup", output_path);
    FILE *out = NULL;
    int packets_written = 0;
    int packets_before_window = 0;
    int packets_after_window = 0;
    int packets_context_included = 0;
    int packets_boundary_included = 0;
    int total_packets_read = 0;
    int selected_packets_seen = 0;
    int selected_packets_missing_timestamp = 0;
    int64_t payload_written = 0;
    int64_t first_selected_pts = AV_NOPTS_VALUE;
    int64_t first_selected_dts = AV_NOPTS_VALUE;
    int64_t last_selected_pts = AV_NOPTS_VALUE;
    int64_t last_selected_dts = AV_NOPTS_VALUE;
    double first_selected_seconds = -1.0;
    double last_selected_seconds = -1.0;
    double first_written_seconds = -1.0;
    double last_written_seconds = -1.0;
    int64_t video_target = AV_NOPTS_VALUE;
    int64_t subtitle_start = AV_NOPTS_VALUE;
    int64_t subtitle_end = AV_NOPTS_VALUE;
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
            video_target = av_rescale_q(
                (int64_t)(start_seconds * AV_TIME_BASE),
                AV_TIME_BASE_Q, video->time_base
            );
            subtitle_start = av_rescale_q(
                (int64_t)(start_seconds * AV_TIME_BASE),
                AV_TIME_BASE_Q, subtitle->time_base
            );
            subtitle_end = av_rescale_q(
                (int64_t)((start_seconds + window_seconds) * AV_TIME_BASE),
                AV_TIME_BASE_Q, subtitle->time_base
            );

            result = avformat_seek_file(format, video_index, INT64_MIN,
                                         video_target, video_target,
                                         AVSEEK_FLAG_BACKWARD);
            if (result < 0) {
                snprintf(reason, sizeof(reason), "video_keyframe_seek_failed");
            } else {
                out = fopen(raw_output_path, "wb");
                if (!out) {
                    snprintf(reason, sizeof(reason), "file_open_error");
                } else {
                    AVPacket *packet = av_packet_alloc();
                    AVPacket *pendingSubtitlePacket = av_packet_alloc();
                    if (!packet || !pendingSubtitlePacket) {
                        snprintf(reason, sizeof(reason), "packet_allocation_error");
                    } else {
                        int hasPendingSubtitlePacket = 0;
                        reason[0] = 0;
                        while (!probe_interrupt(&budget)) {
                            result = av_read_frame(format, packet);
                            if (result < 0) {
                                snprintf(reason, sizeof(reason), "%s",
                                    result == AVERROR_EOF ? "eof" : stop_reason(&budget));
                                break;
                            }
                            total_packets_read++;

                            if (packet->stream_index == stream_index) {
                                selected_packets_seen++;
                                if (first_selected_pts == AV_NOPTS_VALUE) first_selected_pts = packet->pts;
                                if (first_selected_dts == AV_NOPTS_VALUE) first_selected_dts = packet->dts;
                                last_selected_pts = packet->pts;
                                last_selected_dts = packet->dts;
                                int64_t packet_time = packet->pts != AV_NOPTS_VALUE
                                    ? packet->pts : packet->dts;

                                if (packet_time == AV_NOPTS_VALUE) {
                                    selected_packets_missing_timestamp++;
                                } else {
                                    double packet_seconds = packet_time * av_q2d(subtitle->time_base);
                                    if (first_selected_seconds < 0.0) first_selected_seconds = packet_seconds;
                                    last_selected_seconds = packet_seconds;

                                    /* PGS packets are sparse display events. A packet whose
                                       PTS precedes the requested window may remain on screen
                                       throughout it. Resolve the previous packet's interval
                                       using its explicit duration, or the next PGS packet PTS
                                       when Matroska does not provide a duration. */
                                    if (hasPendingSubtitlePacket) {
                                        int64_t pendingTime =
                                            pendingSubtitlePacket->pts != AV_NOPTS_VALUE
                                            ? pendingSubtitlePacket->pts : pendingSubtitlePacket->dts;
                                        int64_t pendingEnd = pendingTime;
                                        if (pendingSubtitlePacket->duration > 0) {
                                            pendingEnd += pendingSubtitlePacket->duration;
                                        } else if (packet_time > pendingTime) {
                                            pendingEnd = packet_time;
                                        }
                                        int overlapsWindow = pendingTime <= subtitle_end &&
                                            pendingEnd >= subtitle_start;
                                        if (overlapsWindow && pendingSubtitlePacket->size > 0) {
                                            int64_t pts90k = pendingSubtitlePacket->pts == AV_NOPTS_VALUE
                                                ? 0 : av_rescale_q(pendingSubtitlePacket->pts, subtitle->time_base, (AVRational){1, 90000});
                                            int64_t dts90k = pendingSubtitlePacket->dts == AV_NOPTS_VALUE
                                                ? pts90k : av_rescale_q(pendingSubtitlePacket->dts, subtitle->time_base, (AVRational){1, 90000});
                                            int wr = elixor_write_sup_packet(out, pendingSubtitlePacket->data,
                                                pendingSubtitlePacket->size, (uint32_t)pts90k, (uint32_t)dts90k);
                                            if (wr < 0) {
                                                snprintf(reason, sizeof(reason), "invalid_pgs_or_write_error");
                                                av_packet_unref(pendingSubtitlePacket);
                                                hasPendingSubtitlePacket = 0;
                                                av_packet_unref(packet);
                                                break;
                                            }
                                            double writtenSeconds = pendingTime * av_q2d(subtitle->time_base);
                                            if (first_written_seconds < 0.0) first_written_seconds = writtenSeconds;
                                            last_written_seconds = writtenSeconds;
                                            packets_written++;
                                            payload_written += pendingSubtitlePacket->size;
                                            if (pendingTime < subtitle_start) packets_context_included++;
                                        } else if (pendingTime < subtitle_start) {
                                            packets_before_window++;
                                        }
                                        av_packet_unref(pendingSubtitlePacket);
                                        hasPendingSubtitlePacket = 0;
                                    }

                                    if (packet_time > subtitle_end) {
                                        packets_after_window++;
                                        /* Keep the first packet after the window as a closing
                                           or replacement display event so the sidecar does not
                                           leave the preceding PGS image stuck on screen. */
                                        if (packets_written > 0 && packet->size > 0) {
                                            int64_t pts90k = packet->pts == AV_NOPTS_VALUE
                                                ? 0 : av_rescale_q(packet->pts, subtitle->time_base, (AVRational){1, 90000});
                                            int64_t dts90k = packet->dts == AV_NOPTS_VALUE
                                                ? pts90k : av_rescale_q(packet->dts, subtitle->time_base, (AVRational){1, 90000});
                                            int wr = elixor_write_sup_packet(out, packet->data, packet->size,
                                                (uint32_t)pts90k, (uint32_t)dts90k);
                                            if (wr < 0) {
                                                snprintf(reason, sizeof(reason), "invalid_pgs_or_write_error");
                                                av_packet_unref(packet);
                                                break;
                                            }
                                            double writtenSeconds = packet_time * av_q2d(subtitle->time_base);
                                            if (first_written_seconds < 0.0) first_written_seconds = writtenSeconds;
                                            last_written_seconds = writtenSeconds;
                                            packets_written++;
                                            packets_boundary_included++;
                                            payload_written += packet->size;
                                        }
                                        av_packet_unref(packet);
                                        snprintf(reason, sizeof(reason), "window_complete");
                                        break;
                                    }

                                    if (av_packet_ref(pendingSubtitlePacket, packet) < 0) {
                                        snprintf(reason, sizeof(reason), "packet_reference_error");
                                        av_packet_unref(packet);
                                        break;
                                    }
                                    hasPendingSubtitlePacket = 1;
                                }
                            }
                            av_packet_unref(packet);
                        }

                        /* If EOF follows the last packet, include it when its explicit
                           duration overlaps the requested window, or when its PTS is inside. */
                        if (hasPendingSubtitlePacket && !strcmp(reason, "eof")) {
                            int64_t pendingTime = pendingSubtitlePacket->pts != AV_NOPTS_VALUE
                                ? pendingSubtitlePacket->pts : pendingSubtitlePacket->dts;
                            int64_t pendingEnd = pendingTime;
                            if (pendingSubtitlePacket->duration > 0)
                                pendingEnd += pendingSubtitlePacket->duration;
                            if (pendingTime <= subtitle_end && pendingEnd >= subtitle_start &&
                                pendingSubtitlePacket->size > 0) {
                                int64_t pts90k = pendingSubtitlePacket->pts == AV_NOPTS_VALUE
                                    ? 0 : av_rescale_q(pendingSubtitlePacket->pts, subtitle->time_base, (AVRational){1, 90000});
                                int64_t dts90k = pendingSubtitlePacket->dts == AV_NOPTS_VALUE
                                    ? pts90k : av_rescale_q(pendingSubtitlePacket->dts, subtitle->time_base, (AVRational){1, 90000});
                                int wr = elixor_write_sup_packet(out, pendingSubtitlePacket->data,
                                    pendingSubtitlePacket->size, (uint32_t)pts90k, (uint32_t)dts90k);
                                if (wr < 0) snprintf(reason, sizeof(reason), "invalid_pgs_or_write_error");
                                else {
                                    double writtenSeconds = pendingTime * av_q2d(subtitle->time_base);
                                    if (first_written_seconds < 0.0) first_written_seconds = writtenSeconds;
                                    last_written_seconds = writtenSeconds;
                                    packets_written++;
                                    payload_written += pendingSubtitlePacket->size;
                                    if (pendingTime < subtitle_start) packets_context_included++;
                                }
                            } else if (pendingTime < subtitle_start) {
                                packets_before_window++;
                            }
                        }
                        av_packet_free(&pendingSubtitlePacket);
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
    int sup_valid = elixor_validate_sup_file(raw_output_path, &sup_records, &complete_display_sets);
    char post_mux_report[1800] = "post_mux=not_run";
    int window_finished = strcmp(reason, "window_complete") == 0 || strcmp(reason, "eof") == 0;
    if (window_finished && !sup_valid) {
        snprintf(reason, sizeof(reason), "sup_validation_failed");
    } else if (window_finished && sup_valid) {
        int mux_result = elixor_mux_sup_to_matroska(raw_output_path, output_path);
        if (mux_result < 0) {
            snprintf(reason, sizeof(reason), "matroska_mux_error_%d", mux_result);
        } else {
            elixor_verify_muxed_pgs(output_path, format->streams[video_index]->codecpar->width, format->streams[video_index]->codecpar->height, post_mux_report, sizeof(post_mux_report));
        }
    }
    remove(raw_output_path);

    int64_t bytes = format && format->pb ? format->pb->bytes_read : 0;
    int64_t elapsed = (av_gettime_relative() - started) / 1000;
    double duration_seconds = (format && format->duration > 0 &&
                               format->duration != AV_NOPTS_VALUE)
        ? (double)format->duration / AV_TIME_BASE : -1.0;
    double requested_end_seconds = start_seconds + window_seconds;
    double video_start_seconds = -1.0;
    double subtitle_stream_start_seconds = -1.0;
    double format_start_seconds = -1.0;
    double video_time_base = 0.0;
    double subtitle_time_base = 0.0;
    if (format && video_index >= 0 && video_index < (int)format->nb_streams) {
        AVStream *video = format->streams[video_index];
        video_time_base = av_q2d(video->time_base);
        if (video->start_time != AV_NOPTS_VALUE)
            video_start_seconds = video->start_time * video_time_base;
    }
    if (format && stream_index >= 0 && stream_index < (int)format->nb_streams) {
        AVStream *subtitle = format->streams[stream_index];
        subtitle_time_base = av_q2d(subtitle->time_base);
        if (subtitle->start_time != AV_NOPTS_VALUE)
            subtitle_stream_start_seconds = subtitle->start_time * subtitle_time_base;
    }
    if (format && format->start_time != AV_NOPTS_VALUE)
        format_start_seconds = (double)format->start_time / AV_TIME_BASE;
    double first_selected_pts_seconds = first_selected_pts == AV_NOPTS_VALUE || subtitle_time_base <= 0.0
        ? -1.0 : first_selected_pts * subtitle_time_base;
    double first_selected_dts_seconds = first_selected_dts == AV_NOPTS_VALUE || subtitle_time_base <= 0.0
        ? -1.0 : first_selected_dts * subtitle_time_base;
    double last_selected_pts_seconds = last_selected_pts == AV_NOPTS_VALUE || subtitle_time_base <= 0.0
        ? -1.0 : last_selected_pts * subtitle_time_base;
    double last_selected_dts_seconds = last_selected_dts == AV_NOPTS_VALUE || subtitle_time_base <= 0.0
        ? -1.0 : last_selected_dts * subtitle_time_base;
    char report[4200];
    snprintf(report, sizeof(report),
        "PGS EXTRACTION: reason=%s; subtitle_stream=%d; video_seek_stream=%d; "
        "packets_read_total=%d; selected_packets_seen=%d; packets_written=%d; "
        "packets_before_window=%d; packets_context_included=%d; packets_boundary_included=%d; packets_after_window=%d; "
        "selected_packets_missing_timestamp=%d; raw_payload_bytes=%" PRId64 "; "
        "sup_valid=%d; sup_records=%d; complete_display_sets=%d; "
        "first_selected_seconds=%.3f; last_selected_seconds=%.3f; "
        "first_selected_pts_seconds=%.3f; first_selected_dts_seconds=%.3f; "
        "last_selected_pts_seconds=%.3f; last_selected_dts_seconds=%.3f; "
        "first_written_seconds=%.3f; last_written_seconds=%.3f; "
        "requested_start_seconds=%.3f; requested_end_seconds=%.3f; "
        "video_time_base=%.9f; subtitle_time_base=%.9f; "
        "video_start_seconds=%.3f; subtitle_start_seconds=%.3f; format_start_seconds=%.3f; "
        "video_target=%" PRId64 "; subtitle_start=%" PRId64 "; subtitle_end=%" PRId64 "; "
        "duration_seconds=%.3f; avio_bytes=%" PRId64 "; budget=%" PRId64
        "; elapsed_ms=%" PRId64 "; container=matroska; output=%s; %s",
        reason, stream_index, video_index, total_packets_read, selected_packets_seen,
        packets_written, packets_before_window, packets_context_included, packets_boundary_included,
        packets_after_window, selected_packets_missing_timestamp, payload_written, sup_valid,
        sup_records, complete_display_sets, first_selected_seconds, last_selected_seconds,
        first_selected_pts_seconds, first_selected_dts_seconds,
        last_selected_pts_seconds, last_selected_dts_seconds,
        first_written_seconds, last_written_seconds, start_seconds, requested_end_seconds,
        video_time_base, subtitle_time_base, video_start_seconds,
        subtitle_stream_start_seconds, format_start_seconds,
        video_target, subtitle_start, subtitle_end, duration_seconds,
        bytes, max_bytes, elapsed, output_path, post_mux_report);

    if (format) avformat_close_input(&format);
    return av_strdup(report);
}

void elixor_subtitle_probe_free(char *value) { av_free(value); }
