// What can be read out of a certificate (X.509, RFC 5280) and its public key: summary, serial number, and the key in
// the form that pinning hashes. Then keys of RSA (PKCS #1, RFC 8017) and of elliptic curves (X9.62, X9.63, SEC 1): making them,
// signatures, encryption and agreement. libcrypto computes (runtime/keys.c, crypto_keys.c).
#import "Keys_Private.h"
#include <CommonCrypto/CommonDigest.h>
#import "../../Foundation/net/URLLoading_Private.h"
#include "apx.h"

// ---- DER ----
typedef struct { const uint8_t *p, *end; } Der;
typedef struct { uint8_t tag; Der body; const uint8_t *start; } Element;
static BOOL next(Der *d, Element *e) {
  const uint8_t *p = d->p;
  if (!p || d->end - p < 2) return NO;
  e->start = p;
  e->tag = *p++;
  size_t n = *p++;
  if (n & 0x80) {
    int count = n & 0x7f;
    if (count < 1 || count > 4 || d->end - p < count) return NO;
    for (n = 0; count--;) n = n << 8 | *p++;
  }
  if ((size_t)(d->end - p) < n) return NO;
  e->body = (Der){p, p + n};
  d->p = p + n;
  return YES;
}
static Der whole(NSData *d) { return (Der){d.bytes, (const uint8_t *)d.bytes + d.length}; }
static NSData *bytes(Der d) { return [NSData dataWithBytes:d.p length:d.end - d.p]; }

typedef struct { Der serial, issuer, subject, key, extensions; const uint8_t *issuerStart, *subjectStart; Element from, to; } Fields;
static BOOL fields(NSData *certificate, Fields *f) {
  Der d = whole(certificate);
  Element e;
  if (!next(&d, &e) || e.tag != 0x30) return NO;
  d = e.body;
  if (!next(&d, &e) || e.tag != 0x30) return NO;
  d = e.body;
  if (!next(&d, &e)) return NO;
  if (e.tag == 0xa0 && !next(&d, &e)) return NO;  // the version
  if (e.tag != 0x02) return NO;
  f->serial = e.body;
  if (!next(&d, &e) || !next(&d, &e) || e.tag != 0x30) return NO;  // the signature's algorithm, the issuer
  f->issuer = e.body, f->issuerStart = e.start;
  if (!next(&d, &e) || !next(&e.body, &f->from) || !next(&e.body, &f->to)) return NO;
  if (!next(&d, &e) || e.tag != 0x30) return NO;
  f->subject = e.body, f->subjectStart = e.start;
  if (!next(&d, &e) || e.tag != 0x30) return NO;
  f->key = e.body;
  f->extensions = (Der){0};
  Element list;
  while (next(&d, &e)) if (e.tag == 0xa3 && next(&e.body, &list)) f->extensions = list.body;
  return YES;
}
static BOOL isOID(Der d, const uint8_t *oid, size_t n) { return (size_t)(d.end - d.p) == n && !memcmp(d.p, oid, n); }
static NSArray<NSString *> *namesOf(Der subject, const uint8_t *kind, size_t n) {  // attributes of that kind, NULL: all
  Element set, pair, oid, value;
  NSMutableArray *found = [NSMutableArray array];
  while (next(&subject, &set)) {
    while (next(&set.body, &pair)) {
      if (!next(&pair.body, &oid) || !next(&pair.body, &value) || (kind && !isOID(oid.body, kind, n))) continue;
      NSStringEncoding encoding = value.tag == 0x1e ? NSUTF16BigEndianStringEncoding
          : value.tag == 0x14 ? NSISOLatin1StringEncoding : NSUTF8StringEncoding;
      NSString *s = [[NSString alloc] initWithData:bytes(value.body) encoding:encoding];
      if (s) [found addObject:s];
    }
  }
  return found;
}
static NSString *nameOf(Der subject, uint8_t kind) { return namesOf(subject, (uint8_t[]){0x55, 0x04, kind}, 3).lastObject; }  // 2.5.4.kind
static Der extension(Fields *f, uint8_t kind) {  // what 2.5.29.kind holds
  Der all = f->extensions;
  Element one, e;
  while (next(&all, &one)) {
    if (!next(&one.body, &e) || !isOID(e.body, (uint8_t[]){0x55, 0x1d, kind}, 3)) continue;
    while (next(&one.body, &e)) if (e.tag == 0x04) return e.body;
  }
  return (Der){0};
}
static NSDate *dateOf(Element e) {  // UTCTime YYMMDDhhmmssZ or GeneralizedTime YYYYMMDDhhmmssZ
  int digits = e.tag == 0x17 ? 2 : e.tag == 0x18 ? 4 : 0, n[6] = {0};
  const uint8_t *p = e.body.p;
  if (!digits || e.body.end - p != digits + 11 || p[digits + 10] != 'Z') return nil;
  for (int i = 0; i < 6; i++)
    for (int k = 0; k < (i ? 2 : digits); k++, p++) {
      if (*p < '0' || *p > '9') return nil;
      n[i] = n[i] * 10 + *p - '0';
    }
  if (digits == 2) n[0] += n[0] < 50 ? 2000 : 1900;
  struct tm t = {.tm_year = n[0] - 1900, .tm_mon = n[1] - 1, .tm_mday = n[2], .tm_hour = n[3], .tm_min = n[4], .tm_sec = n[5]};
  return [NSDate dateWithTimeIntervalSince1970:timegm(&t)];
}

// ---- Keys ----
@implementation __APXKey
- (CFTypeID)_cfTypeID { return SecKeyGetTypeID(); }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[__APXKey class]]) return NO;
  __APXKey *k = o;
  return [k->_type isEqual:_type] && [k->_kind isEqual:_kind] && [k->_data isEqual:_data];
}
- (NSUInteger)hash { return _data.hash; }
@end
#define KEY(ref) ((__bridge __APXKey *)(ref))
CFTypeID SecKeyGetTypeID(void) { return (CFTypeID)(__bridge void *)[__APXKey class]; }
__APXKey *ApxKeyMake(NSString *type, NSString *kind, NSData *data) {
  if (!data.length || data.length > 1 << 14) return nil;
  __APXKey *k = [__APXKey new];
  k->_type = type;
  k->_kind = kind;
  k->_data = [data copy];
  BOOL public = [kind isEqual:@"0"];
  if ([kind isEqual:@"2"]) {
    k->_bits = data.length * 8;
  } else if ([type isEqual:@"42"]) {  // PKCS#1: a sequence of numbers, the modulus first (a private key's has a version
                                      // before it)
    Der d = whole(data);
    Element e;
    if (!next(&d, &e) || e.tag != 0x30 || d.p != d.end) return nil;
    d = e.body;
    if ((!public && !next(&d, &e)) || !next(&d, &e) || e.tag != 0x02) return nil;
    const uint8_t *p = e.body.p;
    while (p < e.body.end && !*p) p++;
    if (p == e.body.end) return nil;
    k->_bits = (e.body.end - p) * 8 - __builtin_clz(*p) + 24;
  } else if ([type isEqual:@"73"]) {  // X9.63: 4, x, y and the private number
    NSUInteger coordinate = data.length ? (data.length - 1) / (public ? 2 : 3) : 0;
    if (!data.length || *(const uint8_t *)data.bytes != 4 || data.length != 1 + coordinate * (public ? 2 : 3))
      return nil;
    k->_bits = coordinate == 32 ? 256 : coordinate == 48 ? 384 : coordinate == 66 ? 521 : 0;
    if (!k->_bits) return nil;
    uint8_t point[1 + 2 * 66];  // on the curve, and a private key's own
    ApxBytes given = {(const char *)data.bytes, 1 + 2 * coordinate}, number = {(const char *)data.bytes + 1 + 2 * coordinate, coordinate};
    if (public ? !apx_ec_point((int)coordinate, given, point) : !apx_ec_public(number, point) || memcmp(point, data.bytes, given.len)) return nil;
  } else {
    return nil;
  }
  return k;
}
static SecKeyRef keyOf(NSData *certificate) CF_RETURNS_RETAINED {
  static const uint8_t rsa[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01},
                       ec[] = {0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01};
  Fields f;
  Element algorithm, oid, bits;
  if (!fields(certificate, &f) || !next(&f.key, &algorithm) || !next(&f.key, &bits) || bits.tag != 0x03) return NULL;
  if (!next(&algorithm.body, &oid) || bits.body.p == bits.body.end) return NULL;
  size_t n = oid.body.end - oid.body.p;
  NSString *type = n == sizeof rsa && !memcmp(oid.body.p, rsa, n) ? @"42"
                   : n == sizeof ec && !memcmp(oid.body.p, ec, n) ? @"73"
                                                                  : nil;
  bits.body.p++;  // how many bits of the last byte are unused: none
  return type ? (SecKeyRef)CFBridgingRetain(ApxKeyMake(type, @"0", bytes(bits.body))) : NULL;
}
static NSError *failure(OSStatus code, NSString *text) {
  return [NSError errorWithDomain:NSOSStatusErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : text}];
}
static void fail(CFErrorRef *error, OSStatus code, NSString *text) {
  if (error) *error = (CFErrorRef)CFBridgingRetain(failure(code, text));
}
SecKeyRef SecKeyCreateWithData(CFDataRef data, CFDictionaryRef attributes, CFErrorRef *error) {
  NSDictionary *a = (__bridge NSDictionary *)attributes;
  if (error) *error = NULL;
  id type = a[(__bridge id)kSecAttrKeyType], kind = a[(__bridge id)kSecAttrKeyClass];
  __APXKey *k = ApxKeyMake([type description], [kind description] ?: @"0", (__bridge NSData *)data);
  if (!k) fail(error, errSecParam, @"The data is not a key of the given type and class");
  return (SecKeyRef)CFBridgingRetain(k);
}
CFDataRef SecKeyCopyExternalRepresentation(SecKeyRef k, CFErrorRef *error) {
  if (error) *error = NULL;
  if (k && KEY(k)->_enclave) {
    fail(error, errSecParam, @"The key cannot leave the Secure Enclave");
    return NULL;
  }
  return k ? (CFDataRef)CFBridgingRetain(KEY(k)->_data) : NULL;
}
CFDictionaryRef SecKeyCopyAttributes(SecKeyRef k) {
  if (!k) return NULL;
  __APXKey *key = KEY(k);
  BOOL private = [key->_kind isEqual:@"1"], rsa = [key->_type isEqual:@"42"];
  NSMutableDictionary *a = [@{
    (__bridge id)kSecClass : (__bridge id)kSecClassKey,
    (__bridge id)kSecAttrKeyType : key->_type, (__bridge id)kSecAttrKeyClass : key->_kind,
    (__bridge id)kSecAttrKeySizeInBits : @(key->_bits), (__bridge id)kSecAttrEffectiveKeySize : @(key->_bits),
    (__bridge id)kSecAttrCanSign : @(private), (__bridge id)kSecAttrCanVerify : @(!private), (__bridge id)kSecAttrCanEncrypt : @(!private),
    (__bridge id)kSecAttrCanDecrypt : @(private), (__bridge id)kSecAttrCanDerive : @(private && !rsa),
    (__bridge id)kSecAttrCanWrap : @(!private && rsa), (__bridge id)kSecAttrCanUnwrap : @(private && rsa)
  } mutableCopy];
  a[(__bridge id)kSecAttrApplicationLabel] = ApxKeyHash(key);
  if (key->_enclave) a[(__bridge id)kSecAttrTokenID] = (__bridge id)kSecAttrTokenIDSecureEnclave;
  else a[(__bridge id)kSecValueData] = key->_data;
  return (CFDictionaryRef)CFBridgingRetain(a);
}
size_t SecKeyGetBlockSize(SecKeyRef k) { return k ? (KEY(k)->_bits + 7) / 8 : 0; }
static NSData *taken(ApxOut out) { return out.bytes ? [NSData dataWithBytesNoCopy:out.bytes length:out.len freeWhenDone:YES] : nil; }
static ApxBytes ofData(NSData *d) { return (ApxBytes){d.bytes, d.length}; }
__APXKey *ApxKeyPublic(__APXKey *k) {
  if ([k->_kind isEqual:@"0"]) return k;
  if (![k->_kind isEqual:@"1"]) return nil;
  if ([k->_type isEqual:@"73"]) return ApxKeyMake(@"73", @"0", [k->_data subdataWithRange:NSMakeRange(0, k->_data.length / 3 * 2 + 1)]);
  ApxOut out;
  return apx_rsa_public(ofData(k->_data), &out) ? ApxKeyMake(@"42", @"0", taken(out)) : nil;
}
SecKeyRef SecKeyCopyPublicKey(SecKeyRef k) { return k ? (SecKeyRef)CFBridgingRetain(ApxKeyPublic(KEY(k))) : NULL; }
NSData *ApxKeyHash(__APXKey *k) {
  __APXKey *p = k ? ApxKeyPublic(k) : nil;  // a symmetric key has none
  NSData *public = p ? p->_data : nil;
  uint8_t sha[CC_SHA1_DIGEST_LENGTH];
  if (!public) return nil;
  CC_SHA1(public.bytes, (CC_LONG)public.length, sha);
  return [NSData dataWithBytes:sha length:sizeof sha];
}
NSData *ApxKeyDER(__APXKey *k) {
  if (![k->_kind isEqual:@"1"]) return nil;
  if ([k->_type isEqual:@"42"]) return k->_data;
  uint8_t der[512];
  size_t n = apx_ec_key_der((int)(k->_data.length / 3), ofData(k->_data), 1, der, sizeof der);
  NSData *d = n ? [NSData dataWithBytes:der length:n] : nil;
  memset_s(der, sizeof der, 0, sizeof der);
  return d;
}

// ---- New keys ----
static __APXKey *made(NSDictionary *p, OSStatus *status) {
  NSString *type = [p[(__bridge id)kSecAttrKeyType] description];
  NSDictionary *own = p[(__bridge id)kSecPrivateKeyAttrs];
  id token = p[(__bridge id)kSecAttrTokenID] ?: [own isKindOfClass:[NSDictionary class]] ? own[(__bridge id)kSecAttrTokenID] : nil;
  id size = p[(__bridge id)kSecAttrKeySizeInBits];
  int bits = [size respondsToSelector:@selector(intValue)] ? [size intValue] : 0;
  __APXKey *k = nil;
  *status = errSecParam;
  if ([type isEqual:@"42"] && !token) {
    ApxOut out;
    if (bits >= 512 && bits <= 8192 && apx_rsa_random(bits, &out)) k = ApxKeyMake(type, @"1", taken(out));
  } else if ([type isEqual:@"73"] && (!token || bits == 256)) {
    uint8_t out[1 + 3 * 66];
    int bytes = bits == 256 ? 32 : bits == 384 ? 48 : bits == 521 ? 66 : 0;
    if (bytes && apx_ec_random(bytes, 0, out)) k = ApxKeyMake(type, @"1", [NSData dataWithBytes:out length:1 + 3 * (NSUInteger)bytes]);
    memset_s(out, sizeof out, 0, sizeof out);
  }
  if (!k) return nil;
  k->_enclave = token != nil;
  // As documented for iOS what is said of the keychain is in these two; next to them it is for a Mac's.
  *status = errSecSuccess;
  NSString *const names[] = {(__bridge id)kSecPrivateKeyAttrs, (__bridge id)kSecPublicKeyAttrs};
  for (int i = 0; i < 2 && !*status; i++) {
    NSMutableDictionary *a = [p[names[i]] isKindOfClass:[NSDictionary class]] ? [p[names[i]] mutableCopy] : nil;
    if (![a[(__bridge id)kSecAttrIsPermanent] boolValue]) continue;
    a[(__bridge id)kSecClass] = (__bridge id)kSecClassKey;
    a[(__bridge id)kSecValueRef] = i ? ApxKeyPublic(k) : k;
    *status = SecItemAdd((__bridge CFDictionaryRef)a, NULL);
  }
  return *status ? nil : k;
}
SecKeyRef SecKeyCreateRandomKey(CFDictionaryRef parameters, CFErrorRef *error) {
  if (error) *error = NULL;
  OSStatus status;
  __APXKey *k = made((__bridge NSDictionary *)parameters, &status);
  if (!k) fail(error, status, @"No key of this type and size could be made and stored");
  return (SecKeyRef)CFBridgingRetain(k);
}
OSStatus SecKeyGeneratePair(CFDictionaryRef parameters, SecKeyRef *publicKey, SecKeyRef *privateKey) {
  OSStatus status;
  __APXKey *k = made((__bridge NSDictionary *)parameters, &status);
  if (publicKey) *publicKey = k ? (SecKeyRef)CFBridgingRetain(ApxKeyPublic(k)) : NULL;
  if (privateKey) *privateKey = (SecKeyRef)CFBridgingRetain(k);
  return status;
}

// ---- Algorithms ----
// The constants (Constants.c) say it: algid:sign:RSA:message-PKCS1v15:SHA256.
typedef struct { NSString *use, *type, *scheme, *hash; BOOL message; } Algorithm;
static BOOL algorithm(SecKeyAlgorithm name, Algorithm *a) {
  NSArray<NSString *> *p = [(__bridge NSString *)name componentsSeparatedByString:@":"];
  if (p.count < 4 || ![p[0] isEqual:@"algid"]) return NO;
  *a = (Algorithm){.use = p[1], .type = [p[2] isEqual:@"RSA"] ? @"42" : @"73", .scheme = p[3], .message = [p[3] hasPrefix:@"message-"]};
  if (a->message || [a->scheme hasPrefix:@"digest-"]) a->scheme = [a->scheme substringFromIndex:[a->scheme rangeOfString:@"-"].location + 1];
  for (NSString *s in p) if ([s hasPrefix:@"SHA"]) a->hash = s;
  return ![p.lastObject isEqual:@"AESGCM"] || [a->type isEqual:@"73"];  // RSA with AES: how the two are put together is not documented
}
static NSData *hashed(NSString *hash, NSData *d) {
  uint8_t out[CC_SHA512_DIGEST_LENGTH];
  CC_LONG n = (CC_LONG)d.length;
  size_t size = 0;
  if ([hash isEqual:@"SHA1"]) CC_SHA1(d.bytes, n, out), size = 20;
  else if ([hash isEqual:@"SHA224"]) CC_SHA224(d.bytes, n, out), size = 28;
  else if ([hash isEqual:@"SHA256"]) CC_SHA256(d.bytes, n, out), size = 32;
  else if ([hash isEqual:@"SHA384"]) CC_SHA384(d.bytes, n, out), size = 48;
  else if ([hash isEqual:@"SHA512"]) CC_SHA512(d.bytes, n, out), size = 64;
  return size ? [NSData dataWithBytes:out length:size] : nil;
}
Boolean SecKeyIsAlgorithmSupported(SecKeyRef k, SecKeyOperationType operation, SecKeyAlgorithm name) {
  Algorithm a;
  if (!k || !name || !algorithm(name, &a) || ![a.type isEqual:KEY(k)->_type]) return false;
  BOOL private = [KEY(k)->_kind isEqual:@"1"];
  switch (operation) {
    case kSecKeyOperationTypeSign: return private && [a.use isEqual:@"sign"];
    case kSecKeyOperationTypeVerify: return !private && [a.use isEqual:@"sign"];
    case kSecKeyOperationTypeEncrypt: return !private && [a.use isEqual:@"encrypt"];
    case kSecKeyOperationTypeDecrypt: return private && [a.use isEqual:@"encrypt"];
    case kSecKeyOperationTypeKeyExchange: return private && [a.use isEqual:@"keyexchange"];
  }
  return false;
}
static BOOL usable(SecKeyRef k, SecKeyOperationType operation, SecKeyAlgorithm name, CFDataRef data, Algorithm *a, CFErrorRef *error) {
  if (error) *error = NULL;
  if (data && SecKeyIsAlgorithmSupported(k, operation, name) && algorithm(name, a)) return YES;
  fail(error, errSecParam, @"The key does not support this algorithm for this operation");
  return NO;
}
static int size_of(__APXKey *k) { return (int)((k->_bits + 7) / 8); }

// ---- Signatures ----
static int padding_of(Algorithm *a) { return [a->scheme isEqual:@"PSS"] ? APX_RSA_PSS : [a->scheme isEqual:@"OAEP"] ? APX_RSA_OAEP : [a->scheme isEqual:@"raw"] ? APX_RSA_RAW : APX_RSA_PKCS1; }
static NSData *digest_of(Algorithm *a, NSData *d) {  // nil: a digest of another length than the algorithm's
  if (a->message) return hashed(a->hash, d);
  return !a->hash || d.length == hashed(a->hash, NSData.data).length ? d : nil;
}
CFDataRef SecKeyCreateSignature(SecKeyRef k, SecKeyAlgorithm name, CFDataRef data, CFErrorRef *error) {
  Algorithm a;
  if (!usable(k, kSecKeyOperationTypeSign, name, data, &a, error)) return NULL;
  NSData *digest = digest_of(&a, (__bridge NSData *)data), *out = nil;
  if (digest && [a.type isEqual:@"42"]) {
    ApxOut made;
    if (apx_rsa(APX_RSA_SIGN, padding_of(&a), a.hash.UTF8String, ofData(KEY(k)->_data), ofData(digest), (ApxBytes){0}, &made)) out = taken(made);
  } else if (digest.length) {
    uint8_t raw[2 * 66], der[160];
    int size = size_of(KEY(k));
    size_t n = 2 * (size_t)size;
    if (apx_ec_sign(size, ofData(KEY(k)->_data), ofData(digest), raw)) {
      BOOL plain = [a.scheme isEqual:@"RFC4754"];
      if (!plain) n = apx_ec_signature_der((ApxBytes){raw, n}, 1, size, der, sizeof der);
      out = n ? [NSData dataWithBytes:plain ? raw : der length:n] : nil;
    }
  }
  if (!out) fail(error, errSecParam, @"The data cannot be signed with this key and algorithm");
  return (CFDataRef)CFBridgingRetain(out);
}
Boolean SecKeyVerifySignature(SecKeyRef k, SecKeyAlgorithm name, CFDataRef data, CFDataRef signature, CFErrorRef *error) {
  Algorithm a;
  if (!usable(k, kSecKeyOperationTypeVerify, name, data, &a, error)) return false;
  NSData *digest = digest_of(&a, (__bridge NSData *)data), *given = (__bridge NSData *)signature;
  int ok = 0, size = size_of(KEY(k));
  if (digest && [a.type isEqual:@"42"]) {
    ok = apx_rsa(APX_RSA_VERIFY, padding_of(&a), a.hash.UTF8String, ofData(KEY(k)->_data), ofData(digest), ofData(given), NULL);
  } else if (digest.length && given.length) {
    uint8_t raw[2 * 66];
    BOOL plain = [a.scheme isEqual:@"RFC4754"];
    ok = plain ? given.length == 2 * (size_t)size && apx_ec_verify(size, ofData(KEY(k)->_data), ofData(digest), ofData(given))
               : apx_ec_signature_der(ofData(given), 0, size, raw, sizeof raw) &&
                     apx_ec_verify(size, ofData(KEY(k)->_data), ofData(digest), (ApxBytes){raw, 2 * (size_t)size});
  }
  if (!ok) fail(error, errSecParam, @"The signature is not one of this key for this data");
  return ok != 0;
}

// ---- Agreement and encryption ----
// ANSI X9.63's key derivation: Hash(secret | counter | info), as often as it takes.
static NSData *derived(NSString *hash, NSData *secret, NSData *info, NSUInteger n) {
  NSMutableData *out = [NSMutableData data];
  for (uint32_t i = 1; out.length < n; i++) {
    NSMutableData *d = [secret mutableCopy];
    [d appendBytes:&(uint32_t){__builtin_bswap32(i)} length:4];
    if (info) [d appendData:info];
    NSData *part = hashed(hash, d);
    if (!part) return nil;
    [out appendData:part];
  }
  out.length = n;
  return out;
}
static NSData *agreed(__APXKey *own, NSData *point) {
  uint8_t secret[66];
  int size = size_of(own);
  if (point.length != 1 + 2 * (size_t)size || !apx_ec_agree(size, ofData(own->_data), ofData(point), secret)) return nil;
  NSData *d = [NSData dataWithBytes:secret length:(size_t)size];
  memset_s(secret, sizeof secret, 0, sizeof secret);
  return d;
}
const CFStringRef kSecKeyKeyExchangeParameterRequestedSize = CFSTR("requestedSize"), kSecKeyKeyExchangeParameterSharedInfo = CFSTR("sharedInfo");
CFDataRef SecKeyCopyKeyExchangeResult(SecKeyRef k, SecKeyAlgorithm name, SecKeyRef other, CFDictionaryRef parameters, CFErrorRef *error) {
  Algorithm a;
  if (!usable(k, kSecKeyOperationTypeKeyExchange, name, (__bridge CFDataRef)NSData.data, &a, error)) return NULL;
  __APXKey *peer = other && [KEY(other)->_type isEqual:@"73"] ? ApxKeyPublic(KEY(other)) : nil;
  NSData *secret = peer ? agreed(KEY(k), peer->_data) : nil;
  if (secret && a.hash) {
    NSDictionary *p = (__bridge NSDictionary *)parameters;
    id size = p[(__bridge id)kSecKeyKeyExchangeParameterRequestedSize], info = p[(__bridge id)kSecKeyKeyExchangeParameterSharedInfo];
    NSInteger n = [size isKindOfClass:[NSNumber class]] ? [size integerValue] : 0;
    secret = n > 0 && n <= 1 << 16 && (!info || [info isKindOfClass:[NSData class]]) ? derived(a.hash, secret, info, (NSUInteger)n) : nil;
  }
  if (!secret) fail(error, errSecParam, @"The keys are of different curves, or the parameters do not fit");
  return (CFDataRef)CFBridgingRetain(secret);
}

// ECIES as in SEC 1: a new key for each message, whose public part goes first, then the text under AES-GCM and its tag (16 bytes).
// UNDOCUMENTED: what goes into the derivation (that public part), and that an AES-256 key and the nonce come out of it. Data that is
// exchanged with other systems may need another choice; what this kit made it reads.
enum { TAG = 16, KEY_SIZE = 32, NONCE = 12 };
static NSData *sealed(NSData *secret, NSData *point, NSString *hash, NSData *text, uint8_t *tag, int seal) {
  NSData *both = secret ? derived(hash, secret, point, KEY_SIZE + NONCE) : nil;
  NSMutableData *out = [NSMutableData dataWithLength:text.length];
  const uint8_t *p = both.bytes;
  return p && apx_aead(seal, 0, (ApxBytes){p, KEY_SIZE}, (ApxBytes){p + KEY_SIZE, NONCE}, (ApxBytes){"", 0}, ofData(text), out.mutableBytes, tag) ? out : nil;
}
static NSData *ecies(__APXKey *k, NSString *hash, NSData *d, BOOL encrypt) {
  int size = size_of(k);
  NSUInteger first = 1 + 2 * (NSUInteger)size;
  uint8_t tag[TAG];
  if (encrypt) {
    uint8_t new[1 + 3 * 66];
    if (!apx_ec_random(size, 0, new)) return nil;
    __APXKey *once = ApxKeyMake(@"73", @"1", [NSData dataWithBytes:new length:first + (NSUInteger)size]);
    NSMutableData *out = [NSMutableData dataWithBytes:new length:first];
    memset_s(new, sizeof new, 0, sizeof new);
    NSData *text = sealed(once ? agreed(once, k->_data) : nil, [out copy], hash, d, tag, 1);
    if (!text) return nil;
    [out appendData:text];
    [out appendBytes:tag length:TAG];
    return out;
  }
  if (d.length < first + TAG) return nil;
  NSData *point = [d subdataWithRange:NSMakeRange(0, first)];
  [d getBytes:tag range:NSMakeRange(d.length - TAG, TAG)];
  return sealed(agreed(k, point), point, hash, [d subdataWithRange:NSMakeRange(first, d.length - first - TAG)], tag, 0);
}
static CFDataRef crypt(SecKeyRef k, SecKeyOperationType operation, SecKeyAlgorithm name, CFDataRef data, CFErrorRef *error) {
  Algorithm a;
  if (!usable(k, operation, name, data, &a, error)) return NULL;
  BOOL encrypt = operation == kSecKeyOperationTypeEncrypt;
  NSData *out = nil;
  if ([a.type isEqual:@"73"]) {
    out = ecies(KEY(k), a.hash, (__bridge NSData *)data, encrypt);
  } else {
    ApxOut made;
    if (apx_rsa(encrypt ? APX_RSA_ENCRYPT : APX_RSA_DECRYPT, padding_of(&a), a.hash.UTF8String, ofData(KEY(k)->_data), ofData((__bridge NSData *)data),
                (ApxBytes){0}, &made)) out = taken(made);
  }
  if (!out) fail(error, errSecParam, encrypt ? @"The data is too long for this key and algorithm" : @"The data was not encrypted for this key with this algorithm");
  return (CFDataRef)CFBridgingRetain(out);
}
CFDataRef SecKeyCreateEncryptedData(SecKeyRef k, SecKeyAlgorithm name, CFDataRef data, CFErrorRef *error) {
  return crypt(k, kSecKeyOperationTypeEncrypt, name, data, error);
}
CFDataRef SecKeyCreateDecryptedData(SecKeyRef k, SecKeyAlgorithm name, CFDataRef data, CFErrorRef *error) {
  return crypt(k, kSecKeyOperationTypeDecrypt, name, data, error);
}

// The older functions, which write into a buffer. *n is its size, then what was written.
static SecKeyAlgorithm older(SecKeyRef k, SecPadding padding, BOOL signs) {
  if (k && [KEY(k)->_type isEqual:@"73"]) return kSecKeyAlgorithmECDSASignatureDigestX962;
  switch (padding) {
    case kSecPaddingNone: return signs ? kSecKeyAlgorithmRSASignatureRaw : kSecKeyAlgorithmRSAEncryptionRaw;
    case kSecPaddingPKCS1: return signs ? kSecKeyAlgorithmRSASignatureDigestPKCS1v15Raw : kSecKeyAlgorithmRSAEncryptionPKCS1;
    case kSecPaddingOAEP: return kSecKeyAlgorithmRSAEncryptionOAEPSHA1;
    case kSecPaddingPKCS1SHA1: return kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA1;
    case kSecPaddingPKCS1SHA224: return kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA224;
    case kSecPaddingPKCS1SHA256: return kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256;
    case kSecPaddingPKCS1SHA384: return kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384;
    case kSecPaddingPKCS1SHA512: return kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512;
    default: return NULL;
  }
}
static CFDataRef view(const uint8_t *bytes, size_t n) { return (__bridge CFDataRef)[NSData dataWithBytes:bytes length:bytes ? n : 0]; }
static OSStatus put(CFDataRef made, uint8_t *to, size_t *n) {
  NSData *d = CFBridgingRelease(made);
  if (!d || !to || !n) return errSecParam;
  if (d.length > *n) return errSecBufferTooSmall;
  memcpy(to, d.bytes, d.length);
  *n = d.length;
  return errSecSuccess;
}
OSStatus SecKeyRawSign(SecKeyRef k, SecPadding padding, const uint8_t *data, size_t n, uint8_t *signature, size_t *length) {
  SecKeyAlgorithm a = older(k, padding, YES);
  return a ? put(SecKeyCreateSignature(k, a, view(data, n), NULL), signature, length) : errSecParam;
}
OSStatus SecKeyRawVerify(SecKeyRef k, SecPadding padding, const uint8_t *data, size_t n, const uint8_t *signature, size_t length) {
  SecKeyAlgorithm a = older(k, padding, YES);
  return a && SecKeyVerifySignature(k, a, view(data, n), view(signature, length), NULL) ? errSecSuccess : errSecParam;
}
OSStatus SecKeyEncrypt(SecKeyRef k, SecPadding padding, const uint8_t *data, size_t n, uint8_t *out, size_t *length) {
  SecKeyAlgorithm a = older(k, padding, NO);
  return a ? put(SecKeyCreateEncryptedData(k, a, view(data, n), NULL), out, length) : errSecParam;
}
OSStatus SecKeyDecrypt(SecKeyRef k, SecPadding padding, const uint8_t *data, size_t n, uint8_t *out, size_t *length) {
  SecKeyAlgorithm a = older(k, padding, NO);
  return a ? put(SecKeyCreateDecryptedData(k, a, view(data, n), NULL), out, length) : errSecParam;
}

// ---- Certificates ----
// These two classes are in Foundation/net/SecTrust.m.
@interface __APXCertificate : NSObject
@end
@interface __APXTrust : NSObject
@end
@implementation __APXCertificate (TypeID)
- (CFTypeID)_cfTypeID { return SecCertificateGetTypeID(); }
@end
@implementation __APXTrust (TypeID)
- (CFTypeID)_cfTypeID { return SecTrustGetTypeID(); }
@end
CFTypeID SecCertificateGetTypeID(void) { return (CFTypeID)(__bridge void *)[__APXCertificate class]; }
CFTypeID SecTrustGetTypeID(void) { return (CFTypeID)(__bridge void *)[__APXTrust class]; }
CFStringRef SecCertificateCopySubjectSummary(SecCertificateRef certificate) {
  Fields f;
  if (!certificate || !fields(CFBridgingRelease(SecCertificateCopyData(certificate)), &f)) return NULL;
  static const uint8_t order[] = {3, 11, 10};  // common name, organizational unit, organization
  for (size_t i = 0; i < sizeof order; i++) {
    NSString *s = nameOf(f.subject, order[i]);
    if (s.length) return (CFStringRef)CFBridgingRetain(s);
  }
  return NULL;
}
OSStatus SecCertificateCopyCommonName(SecCertificateRef certificate, CFStringRef *name) {
  if (!certificate || !name) return errSecParam;
  Fields f;
  *name = NULL;
  if (!fields(CFBridgingRelease(SecCertificateCopyData(certificate)), &f)) return errSecDecode;
  *name = (CFStringRef)CFBridgingRetain(nameOf(f.subject, 3));
  return *name ? errSecSuccess : errSecInternalError;
}
CFDataRef SecCertificateCopySerialNumberData(SecCertificateRef certificate, CFErrorRef *error) {
  Fields f;
  if (error) *error = NULL;
  if (certificate && fields(CFBridgingRelease(SecCertificateCopyData(certificate)), &f))
    return (CFDataRef)CFBridgingRetain(bytes(f.serial));
  fail(error, errSecDecode, @"The certificate cannot be read");
  return NULL;
}
CFDataRef SecCertificateCopySerialNumber(SecCertificateRef certificate) {
  return SecCertificateCopySerialNumberData(certificate, NULL);
}
SecKeyRef SecCertificateCopyKey(SecCertificateRef certificate) {
  return certificate ? keyOf(CFBridgingRelease(SecCertificateCopyData(certificate))) : NULL;
}
SecKeyRef SecCertificateCopyPublicKey(SecCertificateRef certificate) { return SecCertificateCopyKey(certificate); }
SecKeyRef SecTrustCopyKey(SecTrustRef trust) {
  return trust && SecTrustGetCertificateCount(trust) ? SecCertificateCopyKey(SecTrustGetCertificateAtIndex(trust, 0))
                                                     : NULL;
}
SecKeyRef SecTrustCopyPublicKey(SecTrustRef trust) { return SecTrustCopyKey(trust); }

// ---- What a certificate says of itself, for the keychain ----
NSDictionary *ApxCertificateAttributes(NSData *der) {
  Fields f;
  if (!fields(der, &f)) return nil;
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[(__bridge id)kSecAttrSerialNumber] = bytes(f.serial);
  a[(__bridge id)kSecAttrIssuer] = bytes((Der){f.issuerStart, f.issuer.end});
  a[(__bridge id)kSecAttrSubject] = bytes((Der){f.subjectStart, f.subject.end});
  a[(__bridge id)kSecAttrCertificateType] = @1;      // the first of the types in Apple's list, X.509 of version 1 to 3: UNDOCUMENTED
  a[(__bridge id)kSecAttrCertificateEncoding] = @3;  // DER
  Der own = extension(&f, 14);
  Element e;
  if (next(&own, &e) && e.tag == 0x04) a[(__bridge id)kSecAttrSubjectKeyID] = bytes(e.body);
  __APXKey *k = CFBridgingRelease(keyOf(der));
  if (k) a[(__bridge id)kSecAttrPublicKeyHash] = ApxKeyHash(k);
  return a;
}
BOOL ApxCertificateValidOn(NSData *der, NSDate *at) {
  Fields f;
  if (!fields(der, &f)) return NO;
  NSDate *from = dateOf(f.from), *to = dateOf(f.to);
  return from && to && [at compare:from] != NSOrderedAscending && [at compare:to] != NSOrderedDescending;
}
NSArray<NSString *> *ApxCertificateSubjects(NSData *der) {
  Fields f;
  return fields(der, &f) ? namesOf(f.subject, NULL, 0) : @[];
}
NSArray<NSString *> *ApxCertificateAddresses(NSData *der) {
  static const uint8_t email[] = {0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x01};  // PKCS #9's emailAddress
  Fields f;
  if (!fields(der, &f)) return @[];
  NSMutableArray *all = [namesOf(f.subject, email, sizeof email) mutableCopy];
  Der names = extension(&f, 17);
  Element e;
  if (next(&names, &e))
    for (names = e.body; next(&names, &e);) {
      NSString *s = e.tag == 0x81 ? [[NSString alloc] initWithData:bytes(e.body) encoding:NSASCIIStringEncoding] : nil;  // rfc822Name
      if (s) [all addObject:s];
    }
  return all;
}
OSStatus SecCertificateCopyEmailAddresses(SecCertificateRef certificate, CFArrayRef *addresses) {
  if (!certificate || !addresses) return errSecParam;
  *addresses = (CFArrayRef)CFBridgingRetain(ApxCertificateAddresses(CFBridgingRelease(SecCertificateCopyData(certificate))));
  return errSecSuccess;
}
