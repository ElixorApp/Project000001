#ifndef ELIXOR_SUBTITLE_PROBE_H
#define ELIXOR_SUBTITLE_PROBE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Bounded, read-only FFmpeg subtitle packet capture/metadata probe. No media files are written.
char *elixor_subtitle_probe_run(const char *url, int64_t max_bytes, int timeout_ms);
/// Extract a bounded PGS time window into Blu-ray SUP format at output_path.
char *elixor_extract_pgs_window(const char *url, int stream_index,
                                double start_seconds, double window_seconds,
                                const char *output_path, int64_t max_bytes,
                                int timeout_ms);
void elixor_subtitle_probe_free(char *value);
#ifdef __cplusplus
}
#endif
#endif
