#ifndef APX_COMPRESSION_H
#define APX_COMPRESSION_H
#include <sys/cdefs.h>
#include <stddef.h>
#include <stdint.h>

// Values checked by apps/CheckCompression built with Xcode.
typedef enum {
  COMPRESSION_LZ4 = 0x100, COMPRESSION_LZ4_RAW = 0x101, COMPRESSION_ZLIB = 0x205,
  COMPRESSION_LZMA = 0x306, COMPRESSION_LZBITMAP = 0x702, COMPRESSION_LZFSE = 0x801, COMPRESSION_BROTLI = 0xb02
} compression_algorithm;
typedef enum { COMPRESSION_STREAM_ENCODE = 0, COMPRESSION_STREAM_DECODE = 1 } compression_stream_operation;
typedef enum { COMPRESSION_STREAM_FINALIZE = 1 } compression_stream_flags;
typedef enum { COMPRESSION_STATUS_ERROR = -1, COMPRESSION_STATUS_OK = 0, COMPRESSION_STATUS_END = 1 } compression_status;
typedef struct {
  uint8_t *dst_ptr;
  size_t dst_size;
  const uint8_t *src_ptr;
  size_t src_size;
  void *state;
} compression_stream;

__BEGIN_DECLS
size_t compression_encode_scratch_buffer_size(compression_algorithm);
size_t compression_decode_scratch_buffer_size(compression_algorithm);
size_t compression_encode_buffer(uint8_t *, size_t, const uint8_t *, size_t, void *, compression_algorithm);
size_t compression_decode_buffer(uint8_t *, size_t, const uint8_t *, size_t, void *, compression_algorithm);
compression_status compression_stream_init(compression_stream *, compression_stream_operation, compression_algorithm);
compression_status compression_stream_process(compression_stream *, int);
compression_status compression_stream_destroy(compression_stream *);
__END_DECLS
#endif
