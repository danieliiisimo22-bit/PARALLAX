#include <stdint.h>
#include <stddef.h>
void plx_predict(const uint8_t *input,uint8_t *planes,size_t samples);
void plx_restore(const uint8_t *planes,uint8_t *output,size_t samples);
