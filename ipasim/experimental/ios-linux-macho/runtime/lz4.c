// Apple's COMPRESSION_LZ4 format wraps raw LZ4 blocks in bv4 headers, not
// the LZ4 frame format. The macOS stream accepts blocks up to 64 KiB.
// https://developer.apple.com/documentation/compression/compression_lz4
#include "apx.h"
#include <limits.h>
#include <lz4.h>
#include <stdlib.h>
#include <string.h>

enum { BLOCK = 65536 };
typedef struct {
  int encode, ended;
  size_t have, need, sent, ready, history;
  uint8_t input[12 + LZ4_COMPRESSBOUND(BLOCK)];
  uint8_t output[12 + BLOCK];
  uint8_t previous[BLOCK];
} Frame;

// Both hosts of this interface are little-endian. The headers may be unaligned.
static uint32_t read32(const uint8_t *p) {
  uint32_t v;
  memcpy(&v, p, sizeof v);
  return v;
}
static void write32(uint8_t *p, uint32_t v) { memcpy(p, &v, sizeof v); }

void *apx_lz4_new(int encode) {
  Frame *f = calloc(1, sizeof *f);
  if (f) {
    f->encode = encode;
    f->need = encode ? BLOCK : 4;
  }
  return f;
}
void apx_lz4_free(void *state) { free(state); }

static void encode_block(Frame *f) {
  if (!f->have) {
    memcpy(f->output, "bv4$", 4);
    f->ready = 4;
    f->ended = 1;
    return;
  }
  int n = LZ4_compress_default((const char *)f->input, (char *)f->output + 12, (int)f->have, BLOCK);
  write32(f->output + 4, f->have);
  if (n > 0 && (size_t)n + 4 < f->have) {
    memcpy(f->output, "bv41", 4);
    write32(f->output + 8, n);
    f->ready = 12 + n;
  } else {
    memcpy(f->output, "bv4-", 4);
    memcpy(f->output + 8, f->input, f->have);
    f->ready = 8 + f->have;
  }
  f->have = 0;
}

// First collect the marker, then the lengths, then exactly one block body.
static int decode_step(Frame *f) {
  if (f->have == 4) {
    if (!memcmp(f->input, "bv4$", 4)) f->ended = 1;
    else if (!memcmp(f->input, "bv4-", 4)) f->need = 8;
    else if (!memcmp(f->input, "bv41", 4)) f->need = 12;
    else return -1;
    return 0;
  }
  int compressed = f->input[3] == '1';
  size_t header = compressed ? 12 : 8;
  uint32_t plain = read32(f->input + 4);
  uint32_t size = compressed ? read32(f->input + 8) : plain;
  if (!plain || plain > BLOCK || !size || size > LZ4_COMPRESSBOUND(BLOCK)) return -1;
  if (f->have == header) {
    f->need = header + size;
    return 0;
  }
  if (compressed) {
    int n = LZ4_decompress_safe_usingDict((const char *)f->input + header, (char *)f->output,
                                          size, plain, (const char *)f->previous, f->history);
    if (n != (int)plain) return -1;
  } else memcpy(f->output, f->input + header, plain);

  // A match can reach back across the block boundary, even when the
  // preceding block was stored verbatim. Keep the last window of plaintext.
  size_t keep = f->history < BLOCK - plain ? f->history : BLOCK - plain;
  if (keep) memmove(f->previous, f->previous + f->history - keep, keep);
  memcpy(f->previous + keep, f->output, plain);
  f->history = keep + plain;
  f->ready = plain;
  f->have = 0;
  f->need = 4;
  return 0;
}

int apx_lz4_process(void *state, const uint8_t **src, size_t *src_size, uint8_t **dst, size_t *dst_size, int final) {
  Frame *f = state;
  for (;;) {
    if (f->ready) {
      size_t n = f->ready - f->sent;
      if (n > *dst_size) n = *dst_size;
      if (!n) return 0;
      memcpy(*dst, f->output + f->sent, n);
      *dst += n;
      *dst_size -= n;
      f->sent += n;
      if (f->sent < f->ready) return 0;
      f->sent = f->ready = 0;
    }
    if (f->ended) return 1;
    if (!*dst_size) return 0;
    size_t take = f->need - f->have;
    if (take > *src_size) take = *src_size;
    if (take) {
      memcpy(f->input + f->have, *src, take);
      *src += take;
      *src_size -= take;
      f->have += take;
    }
    if (f->have < f->need) {
      if (!final) return 0;
      if (!f->encode) return -1;
    }
    if (f->encode) encode_block(f);
    else if (decode_step(f) < 0) return -1;
  }
}

size_t apx_lz4_raw(int encode, uint8_t *dst, size_t cap, const uint8_t *src, size_t n) {
  if (!src || !dst || !cap || !n || n > INT_MAX) return 0;
  int limit = cap > INT_MAX ? INT_MAX : (int)cap;
  if (encode) return LZ4_compress_default((const char *)src, (char *)dst, (int)n, limit);
  int count = LZ4_decompress_safe((const char *)src, (char *)dst, (int)n, limit);
  if (count >= 0) return count;
  // The buffer API returns a prefix when the output does not fit.
  count = LZ4_decompress_safe_partial((const char *)src, (char *)dst, (int)n, limit, limit);
  return count == limit ? (size_t)limit : 0;
}
