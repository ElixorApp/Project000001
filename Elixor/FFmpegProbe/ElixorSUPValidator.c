#include "ElixorSUPValidator.h"
#include <stdint.h>
#include <stdio.h>

static int known_pgs_segment_type(uint8_t type) {
    return type == 0x14 || type == 0x15 || type == 0x16 ||
           type == 0x17 || type == 0x18 || type == 0x80;
}

int elixor_validate_sup_file(const char *path, int *record_count, int *display_sets) {
    if (!path || !record_count || !display_sets) return 0;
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
