#include "ElixorSUPValidator.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static void record(FILE *f, uint8_t type, const uint8_t *payload, uint16_t length) {
    uint8_t h[13] = {'P','G',0,0,0,0,0,0,0,0,type,(uint8_t)(length >> 8),(uint8_t)length};
    assert(fwrite(h, 1, sizeof(h), f) == sizeof(h));
    if (length) assert(fwrite(payload, 1, length, f) == length);
}
static int validate_bytes(const char *path, int mode, int *records, int *sets) {
    FILE *f = fopen(path, "wb"); assert(f);
    const uint8_t pcs[] = {0x00,0x01};
    const uint8_t obj[] = {0xAA,0xBB,0xCC};
    if (mode == 0) { record(f,0x16,pcs,sizeof(pcs)); record(f,0x80,NULL,0); }
    if (mode == 1) { record(f,0x16,pcs,sizeof(pcs)); }
    if (mode == 2) { record(f,0x16,pcs,sizeof(pcs)); record(f,0x80,NULL,0); fputc(0x50,f); }
    if (mode == 3) { record(f,0x16,pcs,sizeof(pcs)); record(f,0x15,obj,sizeof(obj)); record(f,0x80,NULL,0); }
    if (mode == 4) {
        record(f,0x16,pcs,sizeof(pcs));
        uint8_t truncated[13] = {'P','G',0,0,0,0,0,0,0,0,0x80,0,8};
        assert(fwrite(truncated,1,sizeof(truncated),f)==sizeof(truncated));
        assert(fwrite(obj,1,sizeof(obj),f)==sizeof(obj));
    }
    fclose(f);
    return elixor_validate_sup_file(path,records,sets);
}
int main(void) {
    const char *path = "elixor-sup-validator-test.tmp";
    int records=0, sets=0;
    assert(validate_bytes(path,0,&records,&sets)==1 && records==2 && sets==1);
    assert(validate_bytes(path,1,&records,&sets)==0 && records==1 && sets==0);
    assert(validate_bytes(path,2,&records,&sets)==0);
    assert(validate_bytes(path,3,&records,&sets)==1 && records==3 && sets==1);
    assert(validate_bytes(path,4,&records,&sets)==0);
    remove(path);
    puts("PASS: SUP validator valid set, missing END, trailing byte, multi-segment set, truncated payload");
    return 0;
}
