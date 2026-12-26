#include "BoundedDecompression.h"
#include <bzlib.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

#define OUTPUT_CHUNK 65536u
#define FORMAT_GZIP 1u
#define FORMAT_BZIP2 2u

static int append_chunk(uint8_t **output, size_t *length, size_t *capacity,
                        const uint8_t *chunk, size_t count, size_t limit) {
    if (count == 0) return 0;
    if (count > limit - *length) return -2;
    size_t needed = *length + count;
    if (needed > *capacity) {
        size_t next = *capacity ? *capacity : (limit < OUTPUT_CHUNK ? limit : OUTPUT_CHUNK);
        while (next < needed) {
            if (next > limit / 2) { next = limit; break; }
            next *= 2;
        }
        if (next < needed) return -2;
        uint8_t *grown = realloc(*output, next);
        if (!grown) return -3;
        *output = grown;
        *capacity = next;
    }
    memcpy(*output + *length, chunk, count);
    *length = needed;
    return 0;
}

int bs_decompress_bounded(const uint8_t *input, size_t input_length,
                          uint8_t format, size_t output_limit,
                          uint8_t **output, size_t *output_length) {
    if (!input || !input_length || !output || !output_length || !output_limit ||
        input_length > UINT_MAX || (format != FORMAT_GZIP && format != FORMAT_BZIP2)) return -1;
    *output = NULL;
    *output_length = 0;
    size_t capacity = 0, length = 0;
    uint8_t chunk[OUTPUT_CHUNK];
    int status = -1;

    if (format == FORMAT_GZIP) {
        z_stream stream;
        memset(&stream, 0, sizeof(stream));
        if (inflateInit2(&stream, 16 + MAX_WBITS) != Z_OK) return -1;
        stream.next_in = (Bytef *)input;
        stream.avail_in = (uInt)input_length;
        int result;
        do {
            stream.next_out = chunk;
            stream.avail_out = sizeof(chunk);
            result = inflate(&stream, Z_NO_FLUSH);
            size_t produced = sizeof(chunk) - stream.avail_out;
            status = append_chunk(output, &length, &capacity, chunk, produced, output_limit);
            if (status != 0) break;
            if (result != Z_OK && result != Z_STREAM_END) { status = -1; break; }
            if (result == Z_OK && produced == 0 && stream.avail_in == 0) { status = -1; break; }
        } while (result != Z_STREAM_END);
        if (result == Z_STREAM_END && stream.avail_in == 0 && status == 0) status = 0;
        else if (result == Z_STREAM_END && stream.avail_in != 0) status = -1;
        inflateEnd(&stream);
    } else {
        bz_stream stream;
        memset(&stream, 0, sizeof(stream));
        if (BZ2_bzDecompressInit(&stream, 0, 0) != BZ_OK) return -1;
        stream.next_in = (char *)input;
        stream.avail_in = (unsigned int)input_length;
        int result;
        do {
            stream.next_out = (char *)chunk;
            stream.avail_out = sizeof(chunk);
            result = BZ2_bzDecompress(&stream);
            size_t produced = sizeof(chunk) - stream.avail_out;
            status = append_chunk(output, &length, &capacity, chunk, produced, output_limit);
            if (status != 0) break;
            if (result != BZ_OK && result != BZ_STREAM_END) { status = -1; break; }
            if (result == BZ_OK && produced == 0 && stream.avail_in == 0) { status = -1; break; }
        } while (result != BZ_STREAM_END);
        if (result == BZ_STREAM_END && stream.avail_in == 0 && status == 0) status = 0;
        else if (result == BZ_STREAM_END && stream.avail_in != 0) status = -1;
        BZ2_bzDecompressEnd(&stream);
    }
    if (status != 0) {
        free(*output);
        *output = NULL;
        *output_length = 0;
        return status;
    }
    *output_length = length;
    return 0;
}

void bs_decompress_free(void *buffer) { free(buffer); }
