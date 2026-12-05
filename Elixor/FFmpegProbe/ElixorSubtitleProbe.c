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
} ElixorProbeBudget;

static int probe_interrupt(void *opaque) {
    ElixorProbeBudget *b = (ElixorProbeBudget *)opaque;
    if (!b || av_gettime_relative() >= b->deadline_us) return 1;
    return b->format && b->format->pb && b->format->pb->bytes_read >= b->max_bytes;
}

char *elixor_subtitle_probe_run(const char *url, int64_t max_bytes, int timeout_ms) {
    if (!url || !url[0] || max_bytes < 65536 || timeout_ms < 1000)
        return av_strdup("SUBTITLE FFMPEG PROBE: invalid arguments.");

    int64_t started = av_gettime_relative();
    ElixorProbeBudget budget = { NULL, max_bytes, started + (int64_t)timeout_ms * 1000 };
    AVFormatContext *format = avformat_alloc_context();
    if (!format) return av_strdup("SUBTITLE FFMPEG PROBE: allocation failed.");
    budget.format = format;
    format->interrupt_callback.callback = probe_interrupt;
    format->interrupt_callback.opaque = &budget;

    AVDictionary *opts = NULL;
    av_dict_set(&opts, "probesize", "1048576", 0);
    av_dict_set(&opts, "analyzeduration", "2000000", 0);
    av_dict_set(&opts, "max_probe_packets", "256", 0);
    av_dict_set(&opts, "rw_timeout", "4000000", 0);
    avformat_network_init();

    int result = avformat_open_input(&format, url, NULL, &opts);
    av_dict_free(&opts);
    int streams = 0, subs = 0, packets = 0, sub_packets = 0;
    char codecs[256] = {0};
    char reason[48] = "probe_complete";

    if (result >= 0) {
        budget.format = format;
        result = avformat_find_stream_info(format, NULL);
        if (result < 0) {
            snprintf(reason, sizeof(reason), "%s",
                av_gettime_relative() >= budget.deadline_us ? "time_budget" :
                probe_interrupt(&budget) ? "byte_budget" : "stream_info_error");
        }
        streams = (int)format->nb_streams;
        for (unsigned int i = 0; i < format->nb_streams; i++) {
            AVStream *st = format->streams[i];
            if (st->codecpar->codec_type != AVMEDIA_TYPE_SUBTITLE) continue;
            subs++;
            const AVCodecDescriptor *desc = avcodec_descriptor_get(st->codecpar->codec_id);
            const char *name = desc ? desc->name : "unknown";
            if (codecs[0]) strlcat(codecs, ",", sizeof(codecs));
            strlcat(codecs, name, sizeof(codecs));
        }
        if (result >= 0 && !probe_interrupt(&budget)) {
            AVPacket *packet = av_packet_alloc();
            if (packet) {
                while (!probe_interrupt(&budget)) {
                    int rr = av_read_frame(format, packet);
                    if (rr < 0) {
                        if (rr == AVERROR_EOF) snprintf(reason, sizeof(reason), "eof");
                        else snprintf(reason, sizeof(reason), "%s",
                            av_gettime_relative() >= budget.deadline_us ? "time_budget" :
                            probe_interrupt(&budget) ? "byte_budget" : "read_error");
                        break;
                    }
                    packets++;
                    if (packet->stream_index >= 0 &&
                        packet->stream_index < (int)format->nb_streams &&
                        format->streams[packet->stream_index]->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE)
                        sub_packets++;
                    av_packet_unref(packet);
                }
                av_packet_free(&packet);
            } else snprintf(reason, sizeof(reason), "packet_allocation_error");
        } else if (probe_interrupt(&budget)) {
            snprintf(reason, sizeof(reason), "%s",
                av_gettime_relative() >= budget.deadline_us ? "time_budget" : "byte_budget");
        }
    } else snprintf(reason, sizeof(reason), "open_error");

    int64_t bytes = format && format->pb ? format->pb->bytes_read : 0;
    int64_t elapsed = (av_gettime_relative() - started) / 1000;
    char report[1024];
    snprintf(report, sizeof(report),
        "SUBTITLE FFMPEG PROBE: result=%d; reason=%s; streams=%d; subtitle_streams=%d; "
        "subtitle_codecs=%s; packets_read=%d; subtitle_packets=%d; avio_bytes_read=%" PRId64
        "; byte_budget=%" PRId64 "; elapsed_ms=%" PRId64 ".",
        result, reason, streams, subs, codecs[0] ? codecs : "none",
        packets, sub_packets, bytes, max_bytes, elapsed);
    if (format) avformat_close_input(&format);
    return av_strdup(report);
}

void elixor_subtitle_probe_free(char *value) { av_free(value); }
