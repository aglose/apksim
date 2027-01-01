// The older ciphers and modes, against the examples of their specifications.
#import "Check.h"
#include <CommonCrypto/CommonCryptor.h>

static NSString *crypt(CCOperation op, CCMode mode, CCAlgorithm alg, const char *key, const char *iv, const char *tweak, const char *in, size_t step, CCModeOptions options) {
  NSData *k = unhex(key), *i = iv ? unhex(iv) : nil, *t = tweak ? unhex(tweak) : nil, *d = unhex(in);
  CCCryptorRef c;
  CCCryptorStatus s = CCCryptorCreateWithMode(op, mode, alg, ccNoPadding, i.bytes, k.bytes, k.length, t.bytes, t.length, 0, options, &c);
  if (s) return F(@"status %d", s);
  // In place, in pieces: what comes out never gets ahead of what went in.
  NSMutableData *room = [d mutableCopy];
  size_t from = 0, to = 0, moved = 0;
  while (from < d.length && !s) {
    size_t n = MIN(step, d.length - from);
    s = CCCryptorUpdate(c, (char *)room.mutableBytes + from, n, (char *)room.mutableBytes + to, room.length - to, &moved);
    from += n;
    to += moved;
  }
  if (!s) s = CCCryptorFinal(c, (char *)room.mutableBytes + to, room.length - to, &moved), to += moved;
  CCCryptorRelease(c);
  return s ? F(@"status %d", s) : hex(room.bytes, to);
}
static void both(CCMode mode, CCAlgorithm alg, const char *key, const char *iv, const char *tweak, const char *plain, NSString *cipher) {
  for (size_t step = 1; step < 64; step = step * 3 + 2) {
    SAME(crypt(kCCEncrypt, mode, alg, key, iv, tweak, plain, step, 0), cipher);
    SAME(crypt(kCCDecrypt, mode, alg, key, iv, tweak, cipher.UTF8String, step, 0), @(plain));
  }
}
void check_ciphers(void) {
  both(kCCModeECB, kCCAlgorithmCAST, "0123456712345678234567893456789a", NULL, NULL, "0123456789abcdef", @"238b4fe5847e44b2");  // RFC 2144, B.1
  both(kCCModeECB, kCCAlgorithmCAST, "0123456712", NULL, NULL, "0123456789abcdef", @"7ac816d16e9b302e");
  both(kCCModeECB, kCCAlgorithmRC2, "88bca90e90875a7f0f79c384627bafb2", NULL, NULL, "0000000000000000", @"2269552ab0f85ca6");  // RFC 2268, 5
  both(kCCModeECB, kCCAlgorithmBlowfish, "0123456789abcdef", NULL, NULL, "1111111111111111", @"61f9c3802281b096");
  // XTS-AES, IEEE 1619: vector 1, and 15 and 16, which end inside a block.
  const char *none = "00000000000000000000000000000000";
  both(kCCModeXTS, kCCAlgorithmAES, none, none, none, "0000000000000000000000000000000000000000000000000000000000000000",
       @"917cf69ebd68b2ec9b9fe9a3eadda692cd43d2f59598ed858c02c2652fbf922e");
  const char *key = "fffefdfcfbfaf9f8f7f6f5f4f3f2f1f0", *second = "bfbebdbcbbbab9b8b7b6b5b4b3b2b1b0", *unit = "9a785634120000000000000000000000";
  both(kCCModeXTS, kCCAlgorithmAES, key, unit, second, "000102030405060708090a0b0c0d0e0f10", @"6c1625db4671522d3d7599601de7ca09ed");
  both(kCCModeXTS, kCCAlgorithmAES, key, unit, second, "000102030405060708090a0b0c0d0e0f1011", @"d069444b7a7e0cab09e24447d24deb1fedbf");
  SAME(crypt(kCCEncrypt, kCCModeXTS, kCCAlgorithmAES, key, unit, second, "0001", 9, 0), F(@"status %d", kCCAlignmentError));
  SAME(crypt(kCCEncrypt, kCCModeXTS, kCCAlgorithmAES, key, unit, NULL, "0001", 9, 0), F(@"status %d", kCCParamError));
  // A counter whose lowest byte is first: its blocks are those of ECB.
  const char *k = "2b7e151628aed2a6abf7158809cf4f3c";
  SAME(crypt(kCCEncrypt, kCCModeCTR, kCCAlgorithmAES, k, "ff000000000000000000000000000000", NULL, "0000000000000000000000000000000000000000000000000000000000000000", 7,
             kCCModeOptionCTR_LE),
       crypt(kCCEncrypt, kCCModeECB, kCCAlgorithmAES, k, NULL, NULL, "ff00000000000000000000000000000000010000000000000000000000000000", 32, 0));
  SAME(crypt(kCCEncrypt, kCCModeECB, kCCAlgorithmBlowfish, "0123", NULL, NULL, "1111111111111111", 8, 0), F(@"status %d", kCCKeySizeError));
}
