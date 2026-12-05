#include "ElixorSUPValidator.h"
#include "ElixorPGSSUPWriter.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static int convert_and_validate(const uint8_t *packet, int size, int expected) {
    const char *path = "elixor-packet-conversion-test.sup";
    FILE *f = fopen(path, "wb");
    assert(f);
    int result = elixor_write_sup_packet(f, packet, size, 90000, 180000);
    assert(fclose(f) == 0);
    if (expected < 0) {
        remove(path);
        return result < 0;
    }
    int records = 0, sets = 0;
    int valid = elixor_validate_sup_file(path, &records, &sets);
    remove(path);
    assert(result == 0);
    assert(valid == expected);
    return records;
}

static uint32_t read_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static void assert_sup_timestamps_and_order(void) {
    const uint8_t packet[] = {
        0x16, 0, 2, 0, 1,
        0x15, 0, 3, 0xAA, 0xBB, 0xCC,
        0x80, 0, 0
    };
    const uint8_t expected_types[] = {0x16, 0x15, 0x80};
    const uint16_t expected_lengths[] = {2, 3, 0};
    const char *path = "elixor-sup-header-test.sup";
    FILE *out = fopen(path, "wb");
    assert(out);
    assert(elixor_write_sup_packet(out, packet, (int)sizeof(packet), 90000, 180000) == 0);
    assert(fclose(out) == 0);

    FILE *in = fopen(path, "rb");
    assert(in);
    for (int i = 0; i < 3; i++) {
        uint8_t header[13];
        assert(fread(header, 1, sizeof(header), in) == sizeof(header));
        assert(header[0] == 'P' && header[1] == 'G');
        assert(read_be32(header + 2) == 90000);
        assert(read_be32(header + 6) == 180000);
        assert(header[10] == expected_types[i]);
        assert((((uint16_t)header[11] << 8) | header[12]) == expected_lengths[i]);
        if (expected_lengths[i]) {
            uint8_t payload[3];
            assert(fread(payload, 1, expected_lengths[i], in) == expected_lengths[i]);
        }
    }
    assert(fgetc(in) == EOF);
    assert(fclose(in) == 0);
    remove(path);
}

int main(void) {
    const uint8_t valid[] = {0x16,0,2,0,1,0x80,0,0};
    const uint8_t multi[] = {0x16,0,2,0,1,0x15,0,3,0xAA,0xBB,0xCC,0x80,0,0};
    const uint8_t truncated[] = {0x16,0,2,0,1,0x80,0,8,0xAA};
    const uint8_t unknown[] = {0x16,0,2,0,1,0x99,0,0};
    assert(convert_and_validate(valid, sizeof(valid), 1) == 2);
    assert(convert_and_validate(multi, sizeof(multi), 1) == 3);
    assert(convert_and_validate(truncated, sizeof(truncated), -1) == 1);
    assert(convert_and_validate(unknown, sizeof(unknown), -1) == 1);
    assert_sup_timestamps_and_order();
    puts("PASS: packet-to-SUP conversion, segment order/count, 90kHz PTS/DTS headers, truncation and unknown-segment rejection");
    return 0;
}
