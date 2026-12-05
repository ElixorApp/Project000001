#ifndef ELIXOR_SUBTITLE_PROBE_H
#define ELIXOR_SUBTITLE_PROBE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/// Read-only bounded FFmpeg targeted-seek benchmark. No media files are written.
/// max_bytes limits bytes consumed through FFmpeg AVIO; timeout_ms is a hard deadline.
char *elixor_subtitle_probe_run(const char *url, int64_t max_bytes, int timeout_ms);
void elixor_subtitle_probe_free(char *value);
#ifdef __cplusplus
}
#endif
#endif
