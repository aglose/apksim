// ZIP archives that apps bring: passes and web extensions.
#include "ApxCompress.h"
#include "ApxSystem_Private.h"

static uint32_t le(const uint8_t *p, int n) { return n == 2 ? p[0] | p[1] << 8 : p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
enum { kMaxFiles = 1000, kMaxBytes = 64 << 20 };

// The directory at the end counts, not what precedes the files.
NSDictionary<NSString *, NSData *> *ApxUnzip(NSData *data) {
  const uint8_t *p = data.bytes;
  size_t n = data.length, end = n < 22 ? 0 : n - 22, stop = end > 65535 ? end - 65535 : 0;
  if (n < 22 || n > UINT32_MAX) return nil;
  while (le(p + end, 4) != 0x06054b50) if (end-- == stop) return nil;
  size_t count = le(p + end + 10, 2), at = le(p + end + 16, 4), total = 0;
  if (count > kMaxFiles) return nil;
  NSMutableDictionary *files = [NSMutableDictionary new];
  while (count--) {
    if (at + 46 > end || le(p + at, 4) != 0x02014b50) return nil;
    size_t method = le(p + at + 10, 2), packed = le(p + at + 20, 4), size = le(p + at + 24, 4), length = le(p + at + 28, 2), local = le(p + at + 42, 4);
    if (at + 46 + length > end || local + 30 > n || le(p + local, 4) != 0x04034b50) return nil;
    NSString *name = [[NSString alloc] initWithBytes:p + at + 46 length:length encoding:NSUTF8StringEncoding];
    size_t start = local + 30 + le(p + local + 26, 2) + le(p + local + 28, 2);
    if (!name || start > n || packed > n - start || (total += size) > kMaxBytes || (method && method != 8)) return nil;
    if (![name hasSuffix:@"/"]) {
      NSMutableData *file = [NSMutableData dataWithLength:size];
      if (!method && packed != size) return nil;
      if (!method) memcpy(file.mutableBytes, p + start, size);
      else if (size && apx_inflate(file.mutableBytes, size, p + start, packed) != (ptrdiff_t)size) return nil;
      files[name] = file;
    }
    at += 46 + length + le(p + at + 30, 2) + le(p + at + 32, 2);
  }
  return files;
}
