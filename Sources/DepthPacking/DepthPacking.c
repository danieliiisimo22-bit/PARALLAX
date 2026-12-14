#include "DepthPacking.h"
#include <string.h>

// Rotate the 13 low bits (often zero after Float16 expansion) out of
// the way, then zigzag modular differences. No floating point operations.
void plx_predict(const uint8_t *input,uint8_t *planes,size_t samples) {
    uint32_t last = 0;
    for (size_t i = 0; i < samples; ++i) {
        uint32_t bits;
        memcpy(&bits,input+i*4,4);
        uint32_t value = (bits >> 13) | (bits << 19);
        uint32_t delta = value - last;
        last = value;
        uint32_t z = (delta << 1) ^ (0u - (delta >> 31));
        for (unsigned j=0;j<4;++j) planes[j*samples+i]=(uint8_t)(z >> (8*j));
    }
}

void plx_restore(const uint8_t *planes,uint8_t *output,size_t samples) {
    uint32_t last = 0;
    for (size_t i = 0; i < samples; ++i) {
        uint32_t z = 0;
        for (unsigned j=0;j<4;++j) z |= ((uint32_t)planes[j*samples+i]) << (8*j);
        last += (z >> 1) ^ (0u - (z & 1));
        uint32_t bits = (last << 13) | (last >> 19);
        memcpy(output+i*4,&bits,4);
    }
}
