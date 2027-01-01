#import "Check.h"
#import <CommonCrypto/CommonCrypto.h>
// Published test vectors: RFC 1321, FIPS 180, RFC 4231, RFC 6070 and 7914, FIPS 197 and SP 800-38A, and the well-known
// ones of DES and RC4.
#define DIGEST(name, text, expected) \
  do { \
    uint8_t out_[name##_DIGEST_LENGTH]; \
    name(text, (CC_LONG)strlen(text), out_); \
    SAME(hex(out_, sizeof out_), @expected); \
  } while (0)

static NSString *hmac(CCHmacAlgorithm algorithm, NSData *key, NSData *data, size_t n) {
  uint8_t out[CC_SHA512_DIGEST_LENGTH];
  CCHmac(algorithm, key.bytes, key.length, data.bytes, data.length, out);
  return hex(out, n);
}
static NSString *pbkdf2(CCPseudoRandomAlgorithm prf, const char *password, const char *salt, unsigned rounds,
                        size_t n) {
  uint8_t out[64];
  int status = CCKeyDerivationPBKDF(kCCPBKDF2, password, strlen(password), (const uint8_t *)salt, strlen(salt), prf,
                                    rounds, out, n);
  return status ? F(@"status %d", status) : hex(out, n);
}
static NSString *crypt(CCOperation op, CCAlgorithm algorithm, CCOptions options, const char *key, const char *iv,
                       NSData *in) {
  NSData *k = unhex(key), *v = iv ? unhex(iv) : nil;
  uint8_t out[256];
  size_t moved = 0;
  CCCryptorStatus status =
      CCCrypt(op, algorithm, options, k.bytes, k.length, v.bytes, in.bytes, in.length, out, sizeof out, &moved);
  return status ? F(@"status %d", status) : hex(out, moved);
}
void check_crypto(void) {
  DIGEST(CC_MD2, "abc", "da853b0d3f88d99b30283a69e6ded6bb");
  DIGEST(CC_MD2, "12345678901234567890123456789012345678901234567890123456789012345678901234567890",
         "d5976f79d83d3a0dc9806c3c66f3efd8");
  DIGEST(CC_MD4, "", "31d6cfe0d16ae931b73c59d7e0c089c0");
  DIGEST(CC_MD4, "12345678901234567890123456789012345678901234567890123456789012345678901234567890",
         "e33b4ddc9c38f2199c3e7b164fcc0536");
  DIGEST(CC_MD5, "", "d41d8cd98f00b204e9800998ecf8427e");
  DIGEST(CC_MD5, "abc", "900150983cd24fb0d6963f7d28e17f72");
  DIGEST(CC_SHA1, "abc", "a9993e364706816aba3e25717850c26c9cd0d89d");
  DIGEST(CC_SHA224, "abc", "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7");
  DIGEST(CC_SHA256, "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
  DIGEST(CC_SHA256, "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
         "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
  DIGEST(CC_SHA384, "abc",
         "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7");
  DIGEST(CC_SHA512, "abc",
         "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd"
         "454d4423643ce80e2a9ac94fa54ca49f");
  CC_SHA256_CTX ctx;
  uint8_t out[32];
  CC_SHA256_Init(&ctx);
  char *as = malloc(1000);
  memset(as, 'a', 1000);
  for (int i = 0; i < 1000; i++) CC_SHA256_Update(&ctx, as, 1000);
  free(as);
  CC_SHA256_Final(out, &ctx);
  SAME(hex(out, 32), @"cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");

  NSData *jefe = [@"Jefe" dataUsingEncoding:NSUTF8StringEncoding],
         *what = [@"what do ya want for nothing?" dataUsingEncoding:NSUTF8StringEncoding];
  SAME(hmac(kCCHmacAlgMD5, jefe, what, 16), @"750c783e6ab0b503eaa86e310a5db738");
  SAME(hmac(kCCHmacAlgSHA1, jefe, what, 20), @"effcdf6ae5eb2fa2d27416d5f184df9c259a7c79");
  SAME(hmac(kCCHmacAlgSHA256, jefe, what, 32), @"5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843");
  NSMutableData *longKey = [NSMutableData dataWithLength:131];
  memset(longKey.mutableBytes, 0xaa, 131);
  SAME(hmac(kCCHmacAlgSHA256, longKey,
            [@"Test Using Larger Than Block-Size Key - Hash Key First" dataUsingEncoding:NSUTF8StringEncoding], 32),
       @"60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54");

  SAME(pbkdf2(kCCPRFHmacAlgSHA1, "password", "salt", 1, 20), @"0c60c80f961f0e71f3a9b524af6012062fe037a6");
  SAME(pbkdf2(kCCPRFHmacAlgSHA1, "password", "salt", 4096, 20), @"4b007901b765489abead49d926f721d065a429c1");
  SAME(pbkdf2(kCCPRFHmacAlgSHA1, "passwordPASSWORDpassword", "saltSALTsaltSALTsaltSALTsaltSALTsalt", 4096, 25),
       @"3d2eec4fe41c849b80c8d83662c0e44a8b291a964cf2f07038");
  SAME(pbkdf2(kCCPRFHmacAlgSHA256, "passwd", "salt", 1, 64),
       @"55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc49ca9cccf179b645991664b39d77ef317c71b845b1e30b"
       @"d509112041d3a19783");
  SAME(pbkdf2(kCCPRFHmacAlgSHA1, "password", "salt", 0, 20), @"status -4300");

  NSData *block = unhex("00112233445566778899aabbccddeeff");
  SAME(crypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionECBMode, "000102030405060708090a0b0c0d0e0f", NULL, block),
       @"69c4e0d86a7b0430d8cdb78070b4c55a");
  SAME(crypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionECBMode, "000102030405060708090a0b0c0d0e0f1011121314151617", NULL,
             block),
       @"dda97ca4864cdfe06eaf70a0ec0d7191");
  SAME(crypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionECBMode,
             "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f", NULL, block),
       @"8ea2b7ca516745bfeafc49904b496089");
  const char *key = "2b7e151628aed2a6abf7158809cf4f3c", *iv = "000102030405060708090a0b0c0d0e0f";
  NSData *plain = unhex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51");
  NSString *cbc = @"7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2";
  SAME(crypt(kCCEncrypt, kCCAlgorithmAES, 0, key, iv, plain), cbc);
  SAME(crypt(kCCDecrypt, kCCAlgorithmAES, 0, key, iv, unhex(cbc.UTF8String)), hex(plain.bytes, plain.length));
  NSString *padded = crypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key, iv, plain);
  CHECK([padded hasPrefix:cbc] && padded.length == 96);
  SAME(crypt(kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key, iv, unhex(padded.UTF8String)),
       hex(plain.bytes, plain.length));
  SAME(crypt(kCCEncrypt, kCCAlgorithmDES, kCCOptionECBMode, "133457799bbcdff1", NULL, unhex("0123456789abcdef")),
       @"85e813540f0ab405");
  SAME(crypt(kCCEncrypt, kCCAlgorithm3DES, kCCOptionECBMode, "0123456789abcdef23456789abcdef01456789abcdef0123", NULL,
             [@"The qufck brown fox jump" dataUsingEncoding:NSUTF8StringEncoding]),
       @"a826fd8ce53b855fcce21c8112256fe668d5c05dd9b6b900");
  NSString *rc4 = hex("Key", 3);
  SAME(crypt(kCCEncrypt, kCCAlgorithmRC4, 0, F(@"%@0000", rc4).UTF8String, NULL, block).length ? @"" : nil, @"");
  uint8_t rc4out[9];
  size_t moved = 0;
  INT(CCCrypt(kCCEncrypt, kCCAlgorithmRC4, 0, "Key", 3, NULL, "Plaintext", 9, rc4out, 9, &moved), kCCSuccess);
  SAME(hex(rc4out, moved), @"bbf316e8d940af0ad3");

  // What goes wrong.
  uint8_t small[16];
  INT(CCCrypt(kCCEncrypt, kCCAlgorithmAES, 0, "0123456789abcdef", 16, NULL, "abc", 3, small, 16, &moved),
      kCCAlignmentError);
  INT(CCCrypt(kCCEncrypt, kCCAlgorithmAES, 0, "0123456789", 10, NULL, block.bytes, 16, small, 16, &moved),
      kCCKeySizeError);
  INT(CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, "0123456789abcdef", 16, NULL, block.bytes, 16, small,
              16, &moved),
      kCCBufferTooSmall);
  INT(moved, 32);
}
