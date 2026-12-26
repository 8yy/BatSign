#include "../BatSign/Utilities/ARDecompression/BoundedDecompression.h"
#include <assert.h>
#include <bzlib.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

int main(void) {
    uint8_t empty_gzip[] = {0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00,
                            0x02, 0xff, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00,
                            0x00, 0x00, 0x00, 0x00};
    uint8_t empty_bzip2[] = {0x42, 0x5a, 0x68, 0x39, 0x17, 0x72, 0x45,
                             0x38, 0x50, 0x90, 0x00, 0x00, 0x00, 0x00};
    uint8_t *empty_output = NULL;
    size_t empty_length = 99;
    int empty_status = bs_decompress_bounded(empty_gzip, sizeof(empty_gzip), 1, 64,
                                             &empty_output, &empty_length);
    assert(empty_status == 0 && empty_output == NULL && empty_length == 0);
    empty_status = bs_decompress_bounded(empty_bzip2, sizeof(empty_bzip2), 2, 64,
                                         &empty_output, &empty_length);
    assert(empty_status == 0 && empty_output == NULL && empty_length == 0);

    const size_t expanded_size = 1024 * 1024;
    uint8_t *plain = calloc(1, expanded_size);
    assert(plain);
    uLongf compressed_capacity = compressBound(expanded_size) + 64;
    uint8_t *compressed = malloc(compressed_capacity);
    assert(compressed);
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    assert(deflateInit2(&stream, Z_BEST_COMPRESSION, Z_DEFLATED, 16 + MAX_WBITS, 8, Z_DEFAULT_STRATEGY) == Z_OK);
    stream.next_in = plain;
    stream.avail_in = (uInt)expanded_size;
    stream.next_out = compressed;
    stream.avail_out = (uInt)compressed_capacity;
    assert(deflate(&stream, Z_FINISH) == Z_STREAM_END);
    size_t compressed_size = stream.total_out;
    assert(deflateEnd(&stream) == Z_OK);

    uint8_t *output = NULL;
    size_t output_length = 0;
    int status = bs_decompress_bounded(compressed, compressed_size, 1, 65536, &output, &output_length);
    assert(status == -2 && output == NULL && output_length == 0);

    status = bs_decompress_bounded(compressed, compressed_size, 1, expanded_size, &output, &output_length);
    assert(status == 0 && output && output_length == expanded_size);
    assert(memcmp(output, plain, expanded_size) == 0);
    bs_decompress_free(output);

    compressed[compressed_size - 1] ^= 0x01;
    status = bs_decompress_bounded(compressed, compressed_size, 1, expanded_size, &output, &output_length);
    assert(status != 0 && output == NULL && output_length == 0);

    unsigned int bz_capacity = (unsigned int)(expanded_size + expanded_size / 100 + 601);
    char *bz_compressed = malloc(bz_capacity);
    assert(bz_compressed);
    assert(BZ2_bzBuffToBuffCompress(bz_compressed, &bz_capacity, (char *)plain,
                                    (unsigned int)expanded_size, 9, 0, 30) == BZ_OK);
    status = bs_decompress_bounded((const uint8_t *)bz_compressed, bz_capacity, 2,
                                   65536, &output, &output_length);
    assert(status == -2 && output == NULL && output_length == 0);
    status = bs_decompress_bounded((const uint8_t *)bz_compressed, bz_capacity, 2,
                                   expanded_size, &output, &output_length);
    assert(status == 0 && output && output_length == expanded_size);
    assert(memcmp(output, plain, expanded_size) == 0);
    bs_decompress_free(output);

    free(bz_compressed);
    free(compressed);
    free(plain);
    puts("PASS: bounded gzip/bzip2 expansion, valid streams, gzip trailer rejection, and empty gzip/bzip2 streams");
    return 0;
}
