// Decompressors for what a compiled asset catalog holds. Every one is given untrusted bytes: it never reads outside
// src or writes outside dst, and returns the number of bytes written, or -1 for damaged data or a dst that is too
// small.
#ifndef APX_COMPRESS_H
#define APX_COMPRESS_H
#include <stddef.h>
#include <stdint.h>

// LZFSE stream: raw, LZVN and FSE coded blocks up to the end marker.
ptrdiff_t apx_lzfse_decode(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size);
// The opcodes of one LZVN stream, without a block header.
ptrdiff_t apx_lzvn_decode(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size);
// Deflate, with a gzip or zlib wrapper or none. Checksums are not verified.
ptrdiff_t apx_inflate(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size);
#endif
