#include "ElixorSubtitleProbe.h"
#include <libavformat/avformat.h>
#include <libavcodec/codec_desc.h>
#include <libavutil/dict.h>
#include <libavutil/mem.h>
#include <libavutil/time.h>
#include <inttypes.h>
#include <stdio.h>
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

void elixor_subtitle_probe_free(char *value) { av_free(value); }
