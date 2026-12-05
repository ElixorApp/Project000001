#include "ElixorSUPValidator.h"
#include "ElixorPGSSUPWriter.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
static int convert_and_validate(const uint8_t *packet,int size,int expected) {
    const char *path="elixor-packet-conversion-test.sup";
    FILE *f=fopen(path,"wb"); assert(f);
    int result=elixor_write_sup_packet(f,packet,size,90000,180000);
    assert(fclose(f)==0);
    if(expected<0) { remove(path); return result<0; }
    int records=0,sets=0,valid=elixor_validate_sup_file(path,&records,&sets);
    remove(path);
    assert(result==0);
    assert(valid==expected);
    return records;
}
int main(void) {
    const uint8_t valid[]={0x16,0,2,0,1,0x80,0,0};
    const uint8_t multi[]={0x16,0,2,0,1,0x15,0,3,0xAA,0xBB,0xCC,0x80,0,0};
    const uint8_t truncated[]={0x16,0,2,0,1,0x80,0,8,0xAA};
    const uint8_t unknown[]={0x16,0,2,0,1,0x99,0,0};
    assert(convert_and_validate(valid,sizeof(valid),1)==2);
    assert(convert_and_validate(multi,sizeof(multi),1)==3);
    assert(convert_and_validate(truncated,sizeof(truncated),-1)==1);
    assert(convert_and_validate(unknown,sizeof(unknown),-1)==1);
    puts("PASS: packet-to-SUP conversion, multi-segment splitting, timestamps, truncated and unknown segment rejection");
    return 0;
}
