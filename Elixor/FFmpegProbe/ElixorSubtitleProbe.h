#ifndef ELIXOR_SUBTITLE_PROBE_H
#define ELIXOR_SUBTITLE_PROBE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Bounded, read-only FFmpeg subtitle packet capture/metadata probe. No media files are written.
char *elixor_subtitle_probe_run(const char *url, int64_t max_bytes, int timeout_ms);
void elixor_subtitle_probe_free(char *value);
#ifdef __cplusplus
}
#endif
#endif
