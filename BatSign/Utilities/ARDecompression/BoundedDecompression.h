#ifndef BOUNDED_DECOMPRESSION_H
#define BOUNDED_DECOMPRESSION_H
#include <stddef.h>
#include <stdint.h>

int bs_decompress_bounded(const uint8_t *input, size_t input_length,
                          uint8_t format, size_t output_limit,
                          uint8_t **output, size_t *output_length);
void bs_decompress_free(void *buffer);

#endif
