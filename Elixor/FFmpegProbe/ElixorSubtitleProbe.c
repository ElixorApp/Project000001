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

char *elixor_subtitle_probe_run(const char *url, int64_t max_bytes, int timeout_ms) {
    if (!url || !url[0] || max_bytes < 65536 || timeout_ms < 1000)
        return av_strdup("SUBTITLE SEEK PROBE: invalid arguments.");

    int64_t started = av_gettime_relative();
    ElixorProbeBudget budget = { NULL, max_bytes, started + (int64_t)timeout_ms * 1000, 0, 0 };
    AVFormatContext *format = avformat_alloc_context();
    if (!format) return av_strdup("SUBTITLE SEEK PROBE: allocation failed.");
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
    char reason[48] = "probe_complete";
    int total_packets = 0, total_sub_packets = 0, successful_seeks = 0;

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
                    budget.phase_max_bytes = 2 * 1024 * 1024;
                    int seek_result = avformat_seek_file(format, video_index, INT64_MIN,
                                                         target_ts, target_ts, AVSEEK_FLAG_BACKWARD);
                    int packets = 0, subtitle_packets = 0;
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
                                subtitle_packets++;
                                total_sub_packets++;
                                AVStream *subtitle = format->streams[packet->stream_index];
                                if (packet->pts != AV_NOPTS_VALUE)
                                    first_subtitle_seconds = packet->pts * av_q2d(subtitle->time_base);
                                attempt_reason = "subtitle_packet_found";
                                av_packet_unref(packet);
                                break;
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
    char report[1800];
    snprintf(report, sizeof(report),
        "SUBTITLE SEEK PROBE: result=%d; reason=%s; streams=%d; subtitle_streams=%d; "
        "video_stream_index=%d; subtitle_codecs=%s; successful_seeks=%d; packets_read=%d; "
        "subtitle_packets=%d; avio_bytes_read=%" PRId64 "; byte_budget=%" PRId64
        "; elapsed_ms=%" PRId64 "; attempts=[%s].",
        result, reason, streams, subs, video_index, codecs[0] ? codecs : "none",
        successful_seeks, total_packets, total_sub_packets, bytes, max_bytes, elapsed,
        attempts[0] ? attempts : "none");
    if (format) avformat_close_input(&format);
    return av_strdup(report);
}

void elixor_subtitle_probe_free(char *value) { av_free(value); }
