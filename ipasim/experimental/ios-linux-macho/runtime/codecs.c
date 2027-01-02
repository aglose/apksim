// Keep Linux's codec types on the host side of the Mach-O boundary.
#include "apx.h"
#include <brotli/decode.h>
#include <brotli/encode.h>
#include <lzma.h>
#include <stdlib.h>

typedef struct {
  BrotliEncoderState *encoder;
  BrotliDecoderState *decoder;
  lzma_stream xz;
} Codec;

void apx_codec_free(void *state) {
  Codec *c = state;
  if (c->encoder) BrotliEncoderDestroyInstance(c->encoder);
  else if (c->decoder) BrotliDecoderDestroyInstance(c->decoder);
  else lzma_end(&c->xz);
  free(c);
}

void *apx_codec_new(int encode, int brotli) {
  Codec *c = calloc(1, sizeof *c);
  if (!c) return NULL;
  c->xz = (lzma_stream)LZMA_STREAM_INIT;
  if (brotli) {
    if (encode) c->encoder = BrotliEncoderCreateInstance(NULL, NULL, NULL);
    else c->decoder = BrotliDecoderCreateInstance(NULL, NULL, NULL);
    if (c->encoder || c->decoder) return c;
  } else {
    // COMPRESSION_LZMA uses the XZ container. Bound the dictionary requested by input.
    lzma_ret rc = encode ? lzma_easy_encoder(&c->xz, 6, LZMA_CHECK_NONE)
                         : lzma_stream_decoder(&c->xz, 128u << 20, 0);
    if (rc == LZMA_OK) return c;
  }
  apx_codec_free(c);
  return NULL;
}

int apx_codec_process(void *state, const uint8_t **src, size_t *src_size, uint8_t **dst, size_t *dst_size, int final) {
  Codec *c = state;
  if (c->encoder) {
    BrotliEncoderOperation op = final ? BROTLI_OPERATION_FINISH : BROTLI_OPERATION_PROCESS;
    if (!BrotliEncoderCompressStream(c->encoder, op, src_size, src, dst_size, dst, NULL)) return -1;
    return BrotliEncoderIsFinished(c->encoder) ? 1 : 0;
  }
  if (c->decoder) {
    BrotliDecoderResult rc = BrotliDecoderDecompressStream(c->decoder, src_size, src, dst_size, dst, NULL);
    if (rc == BROTLI_DECODER_RESULT_SUCCESS) return 1;
    return rc == BROTLI_DECODER_RESULT_ERROR || (final && rc == BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT) ? -1 : 0;
  }
  lzma_stream *s = &c->xz;
  s->next_in = *src;
  s->avail_in = *src_size;
  s->next_out = *dst;
  s->avail_out = *dst_size;
  lzma_ret rc = lzma_code(s, final ? LZMA_FINISH : LZMA_RUN);
  *src = s->next_in;
  *src_size = s->avail_in;
  *dst = s->next_out;
  *dst_size = s->avail_out;
  s->next_in = NULL;
  s->next_out = NULL;
  // liblzma flags a second consecutive call without progress. The caller
  // may still supply another chunk unless it has finalized the stream.
  if (!final && !*src_size && rc == LZMA_BUF_ERROR) return 0;
  return rc == LZMA_STREAM_END ? 1 : rc == LZMA_OK ? 0 : -1;
}
