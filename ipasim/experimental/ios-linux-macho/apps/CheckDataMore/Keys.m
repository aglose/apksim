// Keys that are made here, signatures and encryption with them, and identities of PKCS #12 files that check.py wrote with openssl.
#import "Check.h"
#import <Security/Security.h>
#define S(name) ((__bridge id)name)
#define D(dictionary) ((__bridge CFDictionaryRef)(dictionary))
#define DATA(d) ((__bridge CFDataRef)(d))

static NSData *text(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static NSData *external(id key) { return CFBridgingRelease(SecKeyCopyExternalRepresentation((__bridge SecKeyRef)key, NULL)); }
static id newKey(id type, int bits, NSDictionary *own) {
  return CFBridgingRelease(SecKeyCreateRandomKey(D((@{S(kSecAttrKeyType) : type, S(kSecAttrKeySizeInBits) : @(bits), S(kSecPrivateKeyAttrs) : own ?: @{}})), NULL));
}
static id copy(NSDictionary *query, OSStatus wanted) {
  CFTypeRef r = NULL;
  OSStatus status = SecItemCopyMatching(D(query), &r);
  check_result(status == wanted, __FILE__, __LINE__, F(@"%@ gave %d, not %d", query, (int)status, (int)wanted));
  return CFBridgingRelease(r);
}
static void signs(id key, SecKeyAlgorithm algorithm, NSData *data, NSUInteger length) {
  id public = CFBridgingRelease(SecKeyCopyPublicKey((__bridge SecKeyRef)key));
  SecKeyRef k = (__bridge SecKeyRef)key, p = (__bridge SecKeyRef)public;
  CHECK(SecKeyIsAlgorithmSupported(k, kSecKeyOperationTypeSign, algorithm) && !SecKeyIsAlgorithmSupported(p, kSecKeyOperationTypeSign, algorithm));
  CFErrorRef error = NULL;
  NSData *signature = CFBridgingRelease(SecKeyCreateSignature(k, algorithm, DATA(data), &error));
  check_result(signature && !error && (!length || signature.length == length), __FILE__, __LINE__, F(@"%@ gave %@", algorithm, signature ?: (__bridge id)error));
  CHECK(SecKeyVerifySignature(p, algorithm, DATA(data), DATA(signature), &error) && !error);
  NSMutableData *other = [signature mutableCopy];
  ((uint8_t *)other.mutableBytes)[other.length - 1] ^= 1;
  CHECK(!SecKeyVerifySignature(p, algorithm, DATA(data), DATA(other), &error) && error);
  if (error) CFRelease(error);
}
static void encrypts(id key, SecKeyAlgorithm algorithm, NSData *data) {
  id public = CFBridgingRelease(SecKeyCopyPublicKey((__bridge SecKeyRef)key));
  NSData *hidden = CFBridgingRelease(SecKeyCreateEncryptedData((__bridge SecKeyRef)public, algorithm, DATA(data), NULL));
  CHECK(hidden && ![hidden isEqual:data]);
  SAME(CFBridgingRelease(SecKeyCreateDecryptedData((__bridge SecKeyRef)key, algorithm, DATA(hidden), NULL)), data);
}
void check_keys(void) {
  NSData *message = text(@"what is signed"), *digest = unhex("2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae");
  id rsa = newKey(S(kSecAttrKeyTypeRSA), 1024, nil), ec = newKey(S(kSecAttrKeyTypeECSECPrimeRandom), 256, nil);
  CHECK(rsa && ec && !newKey(S(kSecAttrKeyTypeEC), 100, nil) && !newKey(@"77", 256, nil));
  INT(SecKeyGetBlockSize((__bridge SecKeyRef)rsa), 128);
  id public = CFBridgingRelease(SecKeyCopyPublicKey((__bridge SecKeyRef)rsa));
  INT(external(public).length, 140);
  id again = CFBridgingRelease(SecKeyCreateWithData(DATA(external(rsa)), D((@{S(kSecAttrKeyType) : S(kSecAttrKeyTypeRSA), S(kSecAttrKeyClass) : S(kSecAttrKeyClassPrivate)})), NULL));
  SAME(again, rsa);
  signs(rsa, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256, message, 128);
  signs(rsa, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA1, message, 128);
  signs(rsa, kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256, digest, 128);
  signs(rsa, kSecKeyAlgorithmRSASignatureDigestPKCS1v15Raw, message, 128);
  signs(rsa, kSecKeyAlgorithmRSASignatureMessagePSSSHA256, message, 128);
  CHECK(!SecKeyCreateSignature((__bridge SecKeyRef)rsa, kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256, DATA(message), NULL));  // no digest of that length
  CHECK(!SecKeyCreateSignature((__bridge SecKeyRef)rsa, kSecKeyAlgorithmECDSASignatureMessageX962SHA256, DATA(message), NULL));
  signs(ec, kSecKeyAlgorithmECDSASignatureMessageX962SHA256, message, 0);
  signs(ec, kSecKeyAlgorithmECDSASignatureDigestX962, digest, 0);
  signs(ec, kSecKeyAlgorithmECDSASignatureMessageRFC4754SHA256, message, 64);
  signs(newKey(S(kSecAttrKeyTypeEC), 384, nil), kSecKeyAlgorithmECDSASignatureMessageX962SHA384, message, 0);
  signs(newKey(S(kSecAttrKeyTypeEC), 521, nil), kSecKeyAlgorithmECDSASignatureMessageRFC4754SHA512, message, 132);
  encrypts(rsa, kSecKeyAlgorithmRSAEncryptionPKCS1, message);
  encrypts(rsa, kSecKeyAlgorithmRSAEncryptionOAEPSHA1, message);
  encrypts(rsa, kSecKeyAlgorithmRSAEncryptionOAEPSHA256, message);
  encrypts(ec, kSecKeyAlgorithmECIESEncryptionCofactorX963SHA256AESGCM, [NSMutableData dataWithLength:5000]);
  CHECK(!SecKeyIsAlgorithmSupported((__bridge SecKeyRef)public, kSecKeyOperationTypeEncrypt, kSecKeyAlgorithmRSAEncryptionOAEPSHA256AESGCM));

  // Two sides come to the same secret.
  id other = newKey(S(kSecAttrKeyTypeEC), 256, nil), theirs = CFBridgingRelease(SecKeyCopyPublicKey((__bridge SecKeyRef)other));
  id mine = CFBridgingRelease(SecKeyCopyPublicKey((__bridge SecKeyRef)ec));
  NSDictionary *how = @{S(kSecKeyKeyExchangeParameterRequestedSize) : @50, S(kSecKeyKeyExchangeParameterSharedInfo) : text(@"us")};
  SecKeyAlgorithm exchange = kSecKeyAlgorithmECDHKeyExchangeStandardX963SHA256;
  NSData *one = CFBridgingRelease(SecKeyCopyKeyExchangeResult((__bridge SecKeyRef)ec, exchange, (__bridge SecKeyRef)theirs, D(how), NULL));
  NSData *two = CFBridgingRelease(SecKeyCopyKeyExchangeResult((__bridge SecKeyRef)other, exchange, (__bridge SecKeyRef)mine, D(how), NULL));
  INT(one.length, 50);
  SAME(one, two);

  // The older functions.
  uint8_t room[128], back[128];
  size_t n = sizeof room, m = sizeof back;
  INT(SecKeyEncrypt((__bridge SecKeyRef)public, kSecPaddingPKCS1, message.bytes, message.length, room, &n), errSecSuccess);
  INT(SecKeyDecrypt((__bridge SecKeyRef)rsa, kSecPaddingPKCS1, room, n, back, &m), errSecSuccess);
  SAME([NSData dataWithBytes:back length:m], message);
  n = sizeof room;
  INT(SecKeyRawSign((__bridge SecKeyRef)rsa, kSecPaddingPKCS1SHA256, digest.bytes, digest.length, room, &n), errSecSuccess);
  INT(SecKeyRawVerify((__bridge SecKeyRef)public, kSecPaddingPKCS1SHA256, digest.bytes, digest.length, room, n), errSecSuccess);

  // A number that is shorter than the key, without padding.
  n = sizeof room;
  INT(SecKeyRawSign((__bridge SecKeyRef)rsa, kSecPaddingNone, digest.bytes, digest.length, room, &n), errSecSuccess);
  INT(SecKeyRawVerify((__bridge SecKeyRef)public, kSecPaddingNone, digest.bytes, digest.length, room, n), errSecSuccess);
  room[5] ^= 1;
  CHECK(SecKeyRawVerify((__bridge SecKeyRef)public, kSecPaddingNone, digest.bytes, digest.length, room, n) != errSecSuccess);

  // Keys that nobody said the class of, and a symmetric one.
  for (NSArray *one in @[ @[ S(kSecAttrKeyTypeRSA), external(public) ], @[ S(kSecAttrKeyTypeRSA), external(rsa) ], @[ S(kSecAttrKeyTypeEC), external(ec) ] ]) {
    NSDictionary *item = @{S(kSecClass) : S(kSecClassKey), S(kSecAttrKeyType) : one[0], S(kSecValueData) : one[1], S(kSecAttrApplicationTag) : text(@"plain")};
    INT(SecItemAdd(D(item), NULL), errSecSuccess);
    SAME(copy(@{S(kSecClass) : S(kSecClassKey), S(kSecAttrApplicationTag) : text(@"plain"), S(kSecReturnData) : @YES}, errSecSuccess), one[1]);
    INT(SecItemDelete(D((@{S(kSecClass) : S(kSecClassKey), S(kSecAttrApplicationTag) : text(@"plain")}))), errSecSuccess);
  }
  id secret = CFBridgingRelease(SecKeyCreateWithData(DATA(digest), D((@{S(kSecAttrKeyType) : @"2147483649", S(kSecAttrKeyClass) : S(kSecAttrKeyClassSymmetric)})), NULL));
  NSDictionary *about = CFBridgingRelease(SecKeyCopyAttributes((__bridge SecKeyRef)secret));
  INT([about[S(kSecAttrKeySizeInBits)] intValue], 256);
  SAME(about[S(kSecAttrApplicationLabel)], nil);

  // In the keychain, by its tag.
  NSData *tag = text(@"dev.apksim.key");
  NSDictionary *query = @{S(kSecClass) : S(kSecClassKey), S(kSecAttrApplicationTag) : tag, S(kSecReturnRef) : @YES};
  id kept = newKey(S(kSecAttrKeyTypeEC), 256, @{S(kSecAttrIsPermanent) : @YES, S(kSecAttrApplicationTag) : tag});
  SAME(copy(query, errSecSuccess), kept);
  // What cannot be written has not happened.
  unwritable(@"keychain", ^{
    INT(SecItemAdd(D((@{S(kSecClass) : S(kSecClassGenericPassword), S(kSecAttrAccount) : @"lost", S(kSecValueData) : tag})), NULL), errSecIO);
    INT(SecItemUpdate(D((@{S(kSecClass) : S(kSecClassKey), S(kSecAttrApplicationTag) : tag})), D(@{S(kSecAttrLabel) : @"lost"})), errSecIO);
    INT(SecItemDelete(D((@{S(kSecClass) : S(kSecClassKey), S(kSecAttrApplicationTag) : tag}))), errSecIO);
  });
  copy(@{S(kSecClass) : S(kSecClassGenericPassword), S(kSecAttrAccount) : @"lost"}, errSecItemNotFound);
  copy(@{S(kSecClass) : S(kSecClassKey), S(kSecAttrLabel) : @"lost"}, errSecItemNotFound);
  SAME(copy(query, errSecSuccess), kept);
  NSMutableDictionary *all = [query mutableCopy];
  all[S(kSecReturnAttributes)] = all[S(kSecReturnData)] = @YES;
  NSDictionary *got = copy(all, errSecSuccess);
  SAME(got[S(kSecValueRef)], kept);
  SAME(got[S(kSecValueData)], external(kept));
  SAME(got[S(kSecAttrKeyClass)], S(kSecAttrKeyClassPrivate));
  INT([got[S(kSecAttrApplicationLabel)] length], 20);
  INT(SecItemDelete(D((@{S(kSecClass) : S(kSecClassKey), S(kSecAttrApplicationTag) : tag}))), errSecSuccess);
  copy(query, errSecItemNotFound);
  // One that an app says is in the Secure Enclave signs, and does not show itself.
  id enclave = CFBridgingRelease(SecKeyCreateRandomKey(D((@{S(kSecAttrKeyType) : S(kSecAttrKeyTypeEC), S(kSecAttrKeySizeInBits) : @256, S(kSecAttrTokenID) : S(kSecAttrTokenIDSecureEnclave)})), NULL));
  CHECK(enclave && !external(enclave));
  signs(enclave, kSecKeyAlgorithmECDSASignatureMessageX962SHA256, message, 0);
  SecKeyRef a = NULL, b = NULL;
  INT(SecKeyGeneratePair(D((@{S(kSecAttrKeyType) : S(kSecAttrKeyTypeRSA), S(kSecAttrKeySizeInBits) : @"1024"})), &a, &b), errSecSuccess);
  SAME(CFBridgingRelease(SecKeyCopyPublicKey(b)), CFBridgingRelease(a));
  CFRelease(b);
  // Points that are on no curve, and numbers that are not the point's.
  NSMutableData *bad = [external(ec) mutableCopy];
  ((uint8_t *)bad.mutableBytes)[96] ^= 1;
  CHECK(!SecKeyCreateWithData(DATA(bad), D((@{S(kSecAttrKeyType) : S(kSecAttrKeyTypeEC), S(kSecAttrKeyClass) : S(kSecAttrKeyClassPrivate)})), NULL));
}

// ---- Identities ----
static NSData *file(const char *name) { return getenv(name) ? [[NSData alloc] initWithBase64EncodedString:@(getenv(name)) options:0] : nil; }
static NSArray<NSDictionary *> *imported(const char *name, NSString *password, OSStatus wanted) {
  CFArrayRef items = NULL;
  OSStatus status = SecPKCS12Import(DATA(file(name)), D(password ? @{S(kSecImportExportPassphrase) : password} : @{}), &items);
  check_result(status == wanted, __FILE__, __LINE__, F(@"%s gave %d, not %d", name, (int)status, (int)wanted));
  return CFBridgingRelease(items);
}
id identity_named(const char *name) { return imported(name, @"secret", errSecSuccess).firstObject[S(kSecImportItemIdentity)]; }
void check_identities(void) {
  if (!getenv("P12_NEW")) return;  // its test makes the files; a run without it (tests/monkey.py) has none to damage
  NSArray *new = imported("P12_NEW", @"secret", errSecSuccess), *old = imported("P12_OLD", @"secret", errSecSuccess);
  INT(new.count, 1);
  id identity = new[0][S(kSecImportItemIdentity)];
  SAME(old.firstObject[S(kSecImportItemIdentity)], identity);  // the same in the ciphers of older tools
  SAME(new[0][S(kSecImportItemLabel)], @"My identity");
  INT([new[0][S(kSecImportItemKeyID)] length], 20);
  INT([new[0][S(kSecImportItemCertChain)] count], 2);
  CHECK(new[0][S(kSecImportItemTrust)]);
  INT(imported("P12_EC", @"", errSecSuccess).count, 1);
  INT(imported("P12_EC", nil, errSecSuccess).count, 1);
  imported("P12_NEW", @"wrong", errSecAuthFailed);
  imported("P12_NEW", nil, errSecAuthFailed);
  imported("P12_LONG", @"secret", errSecDecode);  // two thousand million rounds of its password
  NSData *whole = file("P12_NEW");
  srandom(7);
  for (int i = 0; i < 400; i++) {  // damaged files are refused, one way or the other
    NSMutableData *d = [whole mutableCopy];
    for (int k = 0; k <= i % 4; k++) ((uint8_t *)d.mutableBytes)[(size_t)random() % (i % 2 ? 80 : d.length)] = (uint8_t)random();
    if (i % 5 == 0) d.length = (size_t)random() % d.length;
    CFArrayRef items = NULL;
    SecPKCS12Import(DATA(d), D(@{S(kSecImportExportPassphrase) : @"secret"}), &items);
    if (items) CFRelease(items);
  }

  SecCertificateRef c = NULL;
  SecKeyRef k = NULL;
  INT(SecIdentityCopyCertificate((__bridge SecIdentityRef)identity, &c), errSecSuccess);
  INT(SecIdentityCopyPrivateKey((__bridge SecIdentityRef)identity, &k), errSecSuccess);
  id certificate = CFBridgingRelease(c), key = CFBridgingRelease(k);
  signs(key, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256, text(@"by the identity"), 256);
  SAME(CFBridgingRelease(SecCertificateCopySubjectSummary((__bridge SecCertificateRef)certificate)), @"Ann");
  CFArrayRef addresses = NULL;
  INT(SecCertificateCopyEmailAddresses((__bridge SecCertificateRef)certificate, &addresses), errSecSuccess);
  SAME(CFBridgingRelease(addresses), @[ @"ann@example.com" ]);
  id stranger = newKey(S(kSecAttrKeyTypeRSA), 1024, nil);
  CHECK(!SecIdentityCreate(NULL, (__bridge SecCertificateRef)certificate, (__bridge SecKeyRef)stranger));
  SAME(CFBridgingRelease(SecIdentityCreate(NULL, (__bridge SecCertificateRef)certificate, (__bridge SecKeyRef)key)), identity);

  // An identity in the keychain is its certificate and its key.
  INT(SecItemAdd(D((@{S(kSecValueRef) : identity, S(kSecAttrLabel) : @"Mine"})), NULL), errSecSuccess);
  INT(SecItemAdd(D(@{S(kSecValueRef) : identity}), NULL), errSecDuplicateItem);
  NSMutableDictionary *query = [@{S(kSecClass) : S(kSecClassIdentity), S(kSecReturnRef) : @YES} mutableCopy];
  SAME(copy(query, errSecSuccess), identity);
  SAME(copy(@{S(kSecClass) : S(kSecClassCertificate), S(kSecAttrLabel) : @"Mine", S(kSecReturnRef) : @YES}, errSecSuccess), certificate);
  SAME(copy(@{S(kSecClass) : S(kSecClassKey), S(kSecReturnRef) : @YES}, errSecSuccess), key);
  void (^asks)(id, id, OSStatus) = ^(id name, id value, OSStatus wanted) {
    NSMutableDictionary *q = [query mutableCopy];
    q[name] = value;
    id got = copy(q, wanted);
    if (!wanted) SAME(got, identity);
  };
  asks(S(kSecMatchSubjectContains), @"nn", errSecSuccess);
  asks(S(kSecMatchSubjectContains), @"Bob", errSecItemNotFound);
  asks(S(kSecMatchEmailAddressIfPresent), @"ann@example.com", errSecSuccess);
  asks(S(kSecMatchEmailAddressIfPresent), @"bob@example.com", errSecItemNotFound);
  asks(S(kSecMatchValidOnDate), NSNull.null, errSecSuccess);
  asks(S(kSecMatchValidOnDate), [NSDate dateWithTimeIntervalSince1970:0], errSecItemNotFound);
  NSData *issuer = copy(@{S(kSecClass) : S(kSecClassCertificate), S(kSecReturnAttributes) : @YES}, errSecSuccess)[S(kSecAttrIssuer)];
  asks(S(kSecMatchIssuers), @[ issuer ], errSecSuccess);
  asks(S(kSecMatchIssuers), @[ text(@"nobody") ], errSecItemNotFound);
  asks(S(kSecMatchTrustedOnly), @YES, getenv("TRUSTED") ? errSecSuccess : errSecItemNotFound);
  asks(S(kSecMatchItemList), @[ certificate ], errSecSuccess);
  INT(SecItemDelete(D(@{S(kSecClass) : S(kSecClassIdentity)})), errSecSuccess);
  copy(@{S(kSecClass) : S(kSecClassKey)}, errSecItemNotFound);
}
