#include <compression.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

// Each call gets one more source byte and just three bytes of output space.
static size_t stream(uint8_t *out, size_t cap, const uint8_t *in, size_t n, compression_stream_operation op,
                     compression_algorithm algorithm) {
  compression_stream s = {0};
  assert(compression_stream_init(&s, op, algorithm) == COMPRESSION_STATUS_OK);
  assert(!s.src_size && !s.dst_size);
  s.src_ptr = in;
  s.dst_ptr = out;
  size_t provided = 0;
  for (size_t steps = 0; steps <= n + cap; steps++) {
    if (!s.src_size && provided < n) { s.src_size = 1; provided++; }
    size_t remaining = cap - (s.dst_ptr - out);
    assert(remaining > 0);
    s.dst_size = remaining > 3 ? 3 : remaining;
    uint8_t *end = s.dst_ptr + s.dst_size;
    compression_status status = compression_stream_process(&s, provided == n ? COMPRESSION_STREAM_FINALIZE : 0);
    assert(s.src_ptr + s.src_size == in + provided && s.dst_ptr + s.dst_size == end);
    assert(status != COMPRESSION_STATUS_ERROR);
    if (status == COMPRESSION_STATUS_END) {
      assert(!s.src_size && provided == n);
      size_t count = s.dst_ptr - out;
      assert(compression_stream_destroy(&s) == COMPRESSION_STATUS_OK);
      return count;
    }
  }
  assert(0);
}

// A macOS client encoded the same thirteen bytes with each algorithm.
// Decode those bytes independently of the round trips below.
static void formats(void) {
  static const uint8_t brotli[] = {
    0x0b, 0x06, 0x80, 0x48, 0x65, 0x6c, 0x6c, 0x6f, 0x2c, 0x20, 0x77, 0x6f,
    0x72, 0x6c, 0x64, 0x2e, 0x03,
  };
  static const uint8_t xz[] = {
    0xfd, 0x37, 0x7a, 0x58, 0x5a, 0x00, 0x00, 0x00, 0xff, 0x12, 0xd9, 0x41,
    0x02, 0xc0, 0x11, 0x0d, 0x21, 0x01, 0x16, 0x00, 0xab, 0x45, 0xd4, 0xde,
    0x01, 0x00, 0x0c, 0x48, 0x65, 0x6c, 0x6c, 0x6f, 0x2c, 0x20, 0x77, 0x6f,
    0x72, 0x6c, 0x64, 0x2e, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x1d, 0x0d,
    0x8a, 0xa5, 0x5b, 0xa1, 0x06, 0x72, 0x9e, 0x7a, 0x01, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x59, 0x5a,
  };
  static const uint8_t lz4[] = {
    0x62, 0x76, 0x34, 0x2d, 0x0d, 0x00, 0x00, 0x00, 0x48, 0x65, 0x6c, 0x6c,
    0x6f, 0x2c, 0x20, 0x77, 0x6f, 0x72, 0x6c, 0x64, 0x2e, 0x62, 0x76, 0x34,
    0x24,
  };
  static const uint8_t rawBlock[] = {
    0xd0, 0x48, 0x65, 0x6c, 0x6c, 0x6f, 0x2c, 0x20, 0x77, 0x6f, 0x72, 0x6c,
    0x64, 0x2e,
  };
  const struct { compression_algorithm algorithm; const uint8_t *bytes; size_t n; } vectors[] = {
    {COMPRESSION_BROTLI, brotli, sizeof brotli}, {COMPRESSION_LZMA, xz, sizeof xz},
    {COMPRESSION_LZ4, lz4, sizeof lz4}, {COMPRESSION_LZ4_RAW, rawBlock, sizeof rawBlock}
  };
  uint8_t plain[] = "Hello, world.", packed[256], decoded[256];
  for (size_t i = 0; i < sizeof vectors / sizeof *vectors; i++) {
    compression_algorithm a = vectors[i].algorithm;
    memset(decoded, 0, sizeof decoded);
    assert(compression_decode_buffer(decoded, sizeof decoded, vectors[i].bytes, vectors[i].n, NULL, a) == 13);
    assert(!memcmp(decoded, plain, 13));
    size_t len = compression_encode_buffer(packed, sizeof packed, plain, 13, NULL, a);
    assert(len && compression_decode_buffer(decoded, 13, packed, len, NULL, a) == 13);
    assert(!memcmp(decoded, plain, 13));
    memset(decoded, 0, sizeof decoded);
    int prefix = a == COMPRESSION_LZ4 || a == COMPRESSION_LZ4_RAW;
    assert(compression_decode_buffer(decoded, 5, packed, len, NULL, a) == (prefix ? 5 : 0));
    if (prefix) assert(!memcmp(decoded, plain, 5));
    if (a == COMPRESSION_LZ4_RAW) continue; // raw blocks have no streaming API
    assert(!compression_decode_buffer(decoded, sizeof decoded, packed, len - 1, NULL, a));
    len = stream(packed, sizeof packed, plain, 13, COMPRESSION_STREAM_ENCODE, a);
    memset(decoded, 0, sizeof decoded);
    assert(stream(decoded, sizeof decoded, packed, len, COMPRESSION_STREAM_DECODE, a) == 13);
    assert(!memcmp(decoded, plain, 13));
  }
}

int main(void) {
  formats();
  // Waiting for input is valid, including repeated calls on a decoder.
  for (int op = COMPRESSION_STREAM_ENCODE; op <= COMPRESSION_STREAM_DECODE; op++) {
    compression_stream s = {0};
    assert(compression_stream_init(&s, op, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK);
    uint8_t src = 0, dst[64];
    s.src_ptr = &src;
    for (int i = 0; i < 4; i++) {
      s.dst_ptr = dst;
      s.dst_size = sizeof dst;
      assert(compression_stream_process(&s, 0) == COMPRESSION_STATUS_OK);
    }
    assert(compression_stream_destroy(&s) == COMPRESSION_STATUS_OK);
  }
  assert(COMPRESSION_LZ4 == 0x100 && COMPRESSION_LZ4_RAW == 0x101 && COMPRESSION_ZLIB == 0x205);
  assert(COMPRESSION_LZMA == 0x306 && COMPRESSION_LZFSE == 0x801);
  assert(COMPRESSION_STREAM_ENCODE == 0 && COMPRESSION_STREAM_DECODE == 1 && COMPRESSION_STREAM_FINALIZE == 1);
  assert(COMPRESSION_STATUS_ERROR == -1 && COMPRESSION_STATUS_OK == 0 && COMPRESSION_STATUS_END == 1);
  uint8_t raw[] = {0x01, 5, 0, 0xfa, 0xff, 'h', 'e', 'l', 'l', 'o'};
  uint8_t text[] = "one two three one two three one two three";
  uint8_t packed[128], unpacked[128];
  assert(compression_decode_buffer(unpacked, sizeof unpacked, raw, sizeof raw, NULL, COMPRESSION_ZLIB) == 5);
  assert(!memcmp(unpacked, "hello", 5));
  assert(compression_decode_buffer(unpacked, 2, raw, sizeof raw, NULL, COMPRESSION_ZLIB) == 2);
  assert(!memcmp(unpacked, "he", 2));
  size_t len = compression_encode_buffer(packed, sizeof packed, text, sizeof text, NULL, COMPRESSION_ZLIB);
  assert(len && len < sizeof text);
  assert(!compression_encode_buffer(packed, 2, text, sizeof text, NULL, COMPRESSION_ZLIB));
  assert(!compression_encode_buffer(packed, len, text, sizeof text, NULL, COMPRESSION_ZLIB));
  assert(compression_encode_buffer(packed, len + 1, text, sizeof text, NULL, COMPRESSION_ZLIB) == len);
  assert(stream(unpacked, sizeof unpacked, packed, len, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == sizeof text);
  assert(!memcmp(unpacked, text, sizeof text));
  len = stream(packed, sizeof packed, text, sizeof text, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB);
  memset(unpacked, 0, sizeof unpacked);
  assert(compression_decode_buffer(unpacked, sizeof unpacked, packed, len, NULL, COMPRESSION_ZLIB) == sizeof text);
  assert(!memcmp(unpacked, text, sizeof text));
  raw[0] = 7; // reserved block type
  assert(!compression_decode_buffer(unpacked, sizeof unpacked, raw, sizeof raw, NULL, COMPRESSION_ZLIB));
  puts("Compression OK");
  return 0;
}
