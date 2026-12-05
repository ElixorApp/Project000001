#include "ElixorPGSSUPWriter.h"
#include <errno.h>
static int known_segment(uint8_t t) {
    return t == 0x14 || t == 0x15 || t == 0x16 ||
           t == 0x17 || t == 0x18 || t == 0x80;
}
static int write_be32(FILE *f, uint32_t v) {
    uint8_t b[4] = {(uint8_t)(v >> 24),(uint8_t)(v >> 16),(uint8_t)(v >> 8),(uint8_t)v};
    return fwrite(b,1,4,f)==4;
}
int elixor_write_sup_packet(FILE *out,const uint8_t *data,int size,uint32_t pts,uint32_t dts) {
    if (!out || !data || size <= 0) return AVERROR_INVALIDDATA;
    int offset=0;
    while(offset<size) {
        if(size-offset<3) return AVERROR_INVALIDDATA;
        const uint8_t *p=data+offset;
        int length=((int)p[1]<<8)|p[2];
        if(!known_segment(p[0]) || length>size-offset-3) return AVERROR_INVALIDDATA;
        if(fwrite("PG",1,2,out)!=2 || !write_be32(out,pts) || !write_be32(out,dts) ||
           fwrite(p,1,(size_t)(3+length),out)!=(size_t)(3+length)) return -EIO;
        offset+=3+length;
    }
    return 0;
}
