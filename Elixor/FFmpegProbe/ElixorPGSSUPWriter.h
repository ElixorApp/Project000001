#ifndef ELIXOR_PGS_SUP_WRITER_H
#define ELIXOR_PGS_SUP_WRITER_H
#include <stdint.h>
#include <stdio.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Convert concatenated Matroska PGS segments into Blu-ray SUP records. */
int elixor_write_sup_packet(FILE *output, const uint8_t *data, int size,
                            uint32_t pts90k, uint32_t dts90k);
#ifdef __cplusplus
}
#endif
#endif
