// Apple's COMPRESSION_ZLIB documentation specifies raw DEFLATE with level 5 and a 32 KiB window.
// Keep zlib's state between calls, including when only the output buffer changes.
#include <compression.h>
#include <limits.h>
#include <stdlib.h>
#include <zlib.h>
#include "apx.h"

typedef struct {
  z_stream z;
  int encode;
  compression_algorithm algorithm;
  void *codec;
} Stream;

static int supported(compression_algorithm algorithm) {
  if (algorithm == COMPRESSION_ZLIB || algorithm == COMPRESSION_LZ4 || algorithm == COMPRESSION_LZ4_RAW ||
      algorithm == COMPRESSION_LZMA || algorithm == COMPRESSION_BROTLI) return 1;
  apx_gap("Compression: unsupported algorithm");
  return 0;
}

// Each codec allocates its own working storage.
size_t compression_encode_scratch_buffer_size(compression_algorithm algorithm) { supported(algorithm); return 0; }
size_t compression_decode_scratch_buffer_size(compression_algorithm algorithm) { supported(algorithm); return 0; }

compression_status compression_stream_init(compression_stream *s, compression_stream_operation op, compression_algorithm algorithm) {
  if (!s || !supported(algorithm) || algorithm == COMPRESSION_LZ4_RAW ||
      (op != COMPRESSION_STREAM_ENCODE && op != COMPRESSION_STREAM_DECODE))
    return COMPRESSION_STATUS_ERROR;
  Stream *st = calloc(1, sizeof *st);
  if (!st) return COMPRESSION_STATUS_ERROR;
  st->encode = op == COMPRESSION_STREAM_ENCODE;
  st->algorithm = algorithm;
  int ok;
  if (algorithm == COMPRESSION_ZLIB) {
    int status = st->encode ? deflateInit2(&st->z, 5, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) : inflateInit2(&st->z, -15);
    ok = status == Z_OK;
  } else {
    st->codec = algorithm == COMPRESSION_LZ4 ? apx_lz4_new(st->encode)
                                            : apx_codec_new(st->encode, algorithm == COMPRESSION_BROTLI);
    ok = st->codec != NULL;
  }
  if (!ok) {
    free(st);
    return COMPRESSION_STATUS_ERROR;
  }
  *s = (compression_stream){.state = st};
  return COMPRESSION_STATUS_OK;
}

compression_status compression_stream_destroy(compression_stream *s) {
  if (!s || !s->state) return COMPRESSION_STATUS_ERROR;
  Stream *st = s->state;
  if (st->algorithm == COMPRESSION_LZ4) apx_lz4_free(st->codec);
  else if (st->codec) apx_codec_free(st->codec);
  else if (st->encode) deflateEnd(&st->z);
  else inflateEnd(&st->z);
  free(st);
  s->state = NULL;
  return COMPRESSION_STATUS_OK;
}

compression_status compression_stream_process(compression_stream *s, int flags) {
  if (!s || !s->state || (!s->src_ptr && s->src_size) || !s->dst_ptr || (flags & ~COMPRESSION_STREAM_FINALIZE))
    return COMPRESSION_STATUS_ERROR;
  Stream *st = s->state;
  if (st->codec) {
    int (*step)(void *, const uint8_t **, size_t *, uint8_t **, size_t *, int) =
        st->algorithm == COMPRESSION_LZ4 ? apx_lz4_process : apx_codec_process;
    while (s->dst_size) {
      size_t input = s->src_size, output = s->dst_size;
      int status = step(st->codec, &s->src_ptr, &s->src_size, &s->dst_ptr, &s->dst_size, flags);
      if (status) return (compression_status)status;
      if (!s->src_size && !flags) break;
      if (input == s->src_size && output == s->dst_size) return COMPRESSION_STATUS_ERROR;
    }
    return COMPRESSION_STATUS_OK;
  }
  z_stream *z = &st->z;
  while (s->dst_size) {
    // zlib's counters are narrower than the application's.
    uInt input = s->src_size > UINT_MAX ? UINT_MAX : (uInt)s->src_size;
    uInt output = s->dst_size > UINT_MAX ? UINT_MAX : (uInt)s->dst_size;
    z->next_in = (Bytef *)s->src_ptr;
    z->avail_in = input;
    z->next_out = s->dst_ptr;
    z->avail_out = output;
    int flush = flags && input == s->src_size ? Z_FINISH : Z_NO_FLUSH;
    int status = st->encode ? deflate(z, flush) : inflate(z, flush);
    if (input != z->avail_in) s->src_ptr += input - z->avail_in;
    s->src_size -= input - z->avail_in;
    s->dst_ptr += output - z->avail_out;
    s->dst_size -= output - z->avail_out;
    if (status == Z_STREAM_END) return COMPRESSION_STATUS_END;
    if (status != Z_OK && status != Z_BUF_ERROR) return COMPRESSION_STATUS_ERROR;
    if (!s->src_size && !flags) break;
    if (input == z->avail_in && output == z->avail_out) return COMPRESSION_STATUS_ERROR;
  }
  return COMPRESSION_STATUS_OK;
}

static size_t buffer(uint8_t *dst, size_t cap, const uint8_t *src, size_t n, compression_algorithm a, compression_stream_operation op) {
  if (!dst || !cap || (!src && n)) return 0;
  if (a == COMPRESSION_LZ4_RAW) return apx_lz4_raw(op == COMPRESSION_STREAM_ENCODE, dst, cap, src, n);
  compression_stream s;
  if (compression_stream_init(&s, op, a) != COMPRESSION_STATUS_OK) return 0;
  s.src_ptr = src;
  s.src_size = n;
  s.dst_ptr = dst;
  s.dst_size = cap;
  compression_status status = compression_stream_process(&s, COMPRESSION_STREAM_FINALIZE);
  size_t written = cap - s.dst_size;
  // These two codecs require a complete result. Let the decoder consume
  // trailing metadata when the caller supplied exactly enough space.
  if (op == COMPRESSION_STREAM_DECODE && (a == COMPRESSION_LZMA || a == COMPRESSION_BROTLI) &&
      status == COMPRESSION_STATUS_OK) {
    uint8_t extra;
    s.dst_ptr = &extra;
    s.dst_size = 1;
    status = compression_stream_process(&s, COMPRESSION_STREAM_FINALIZE);
    if (!s.dst_size || status != COMPRESSION_STATUS_END) status = COMPRESSION_STATUS_ERROR;
  }
  // CheckCompression on macOS needs one byte of headroom to finish encoding.
  if (a == COMPRESSION_ZLIB && op == COMPRESSION_STREAM_ENCODE && !s.dst_size) status = COMPRESSION_STATUS_ERROR;
  compression_stream_destroy(&s);
  if (status == COMPRESSION_STATUS_ERROR || (op == COMPRESSION_STREAM_ENCODE && status != COMPRESSION_STATUS_END)) return 0;
  return written;
}

size_t compression_encode_buffer(uint8_t *dst, size_t cap, const uint8_t *src, size_t n, void *scratch, compression_algorithm a) {
  return buffer(dst, cap, src, n, a, COMPRESSION_STREAM_ENCODE);
}
size_t compression_decode_buffer(uint8_t *dst, size_t cap, const uint8_t *src, size_t n, void *scratch, compression_algorithm a) {
  return buffer(dst, cap, src, n, a, COMPRESSION_STREAM_DECODE);
}
