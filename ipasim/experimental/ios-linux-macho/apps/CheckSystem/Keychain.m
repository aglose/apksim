#import "Check.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>
#define S(name) ((__bridge id)name)
#define D(dictionary) ((__bridge CFDictionaryRef)(dictionary))
// Self-signed, made with openssl: O=Example Org, OU=Tests, CN=check.example.com, P-256, and O=Only An Org, RSA 1024.
static const char kEC[] =
    "308201cd30820172a00302010202051234567890300a06082a8648ce3d040302304231143012060355040a0c0b4578616d70"
    "6c65204f7267310e300c060355040b0c055465737473311a301806035504030c11636865636b2e6578616d706c652e636f6d"
    "3020170d3236313232333034313433375a180f32313236313132393034313433375a304231143012060355040a0c0b457861"
    "6d706c65204f7267310e300c060355040b0c055465737473311a301806035504030c11636865636b2e6578616d706c652e63"
    "6f6d3059301306072a8648ce3d020106082a8648ce3d030107034200046199fc298aa999eb6a4e812205ef7744e10e375b61"
    "3b48ddd18b4b235874ecd711ae97e252652065017b531ba673c0bb6e40babf430854eb5c5fb08be6487976a3533051301d06"
    "03551d0e0416041427a6dff9a99994701b24d20fae67d1516f9a2448301f0603551d2304183016801427a6dff9a99994701b"
    "24d20fae67d1516f9a2448300f0603551d130101ff040530030101ff300a06082a8648ce3d0403020349003046022100b565"
    "4bf36fbddbd2b6afd074b51936aad7f9e914fa568580975d16b1df484acc022100f0ee068db24db2790ad5130d4fc14a4acb"
    "9e980f769d8de3759b428c5f5a69cf";
static const char kRSA[] =
    "308201f730820160a003020102020107300d06092a864886f70d01010b0500301631143012060355040a0c0b4f6e6c792041"
    "6e204f72673020170d3236313232333034313433375a180f32313236313132393034313433375a301631143012060355040a"
    "0c0b4f6e6c7920416e204f726730819f300d06092a864886f70d010101050003818d0030818902818100a3596edfa11b016a"
    "7bb2c77baa37d479090361c5fccac28596a4f3675d4394aa085866794465a3f88363af5ffd1af09159ace8d7493e3015dfbb"
    "ae0cf21a62877a0e6619e65189ae1449c0224c7daa02bb6f0f8dd4da2786207f8273e032e05c53254b7c638dee87b383f9ae"
    "b063d8d81388d65aabf7e144be63b6ee5e525b4f0203010001a3533051301d0603551d0e04160414fc0c4b334ac7f043035c"
    "8ae13f19611a89b29c92301f0603551d23041830168014fc0c4b334ac7f043035c8ae13f19611a89b29c92300f0603551d13"
    "0101ff040530030101ff300d06092a864886f70d01010b0500038181004c3607fef8e200e3dcda236508403f57ec330ab4f6"
    "4e0467dd125c580991b7f64900178980cd9651ba6a50cacb0917f42b4f448175da8b2741a9738b3eb20266675a59c45ae151"
    "f80c80fe6aca63df138f4f10af610e65843813b952fa9e4469fdc1ad6d3e492d5537705c78cea7e3a82db268b1eed70f21ac"
    "de4f375122bd73";

static NSData *data(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static OSStatus copy(NSDictionary *query, id *out) {
  CFTypeRef r = NULL;
  OSStatus status = SecItemCopyMatching(D(query), &r);
  *out = CFBridgingRelease(r);
  return status;
}
static NSMutableDictionary *password(NSString *service, NSString *account) {
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObject:S(kSecClassGenericPassword) forKey:S(kSecClass)];
  if (service) d[S(kSecAttrService)] = service;
  if (account) d[S(kSecAttrAccount)] = account;
  return d;
}
static NSMutableDictionary *with(NSDictionary *d, id key, id value) {
  NSMutableDictionary *m = [d mutableCopy];
  m[key] = value;
  return m;
}
void check_keychain(void) {
  id got = nil;
  if ([NSUserDefaults.standardUserDefaults boolForKey:@"second"]) {  // it was there before the relaunch
    INT(copy(with(password(@"kept", @"ann"), S(kSecReturnData), @YES), &got), errSecSuccess);
    SAME(got, data(@"secret"));
    INT(SecItemDelete(D(password(@"kept", nil))), errSecSuccess);
    INT(SecItemDelete(D(password(@"kept", nil))), errSecItemNotFound);
    return;
  }
  INT(SecItemAdd(D(with(password(@"kept", @"ann"), S(kSecValueData), data(@"secret"))), NULL), errSecSuccess);

  NSDictionary *ann = password(@"mail", @"ann"), *bob = password(@"mail", @"bob");
  INT(copy(with(ann, S(kSecReturnData), @YES), &got), errSecItemNotFound);
  SAME(got, nil);
  INT(SecItemUpdate(D(ann), D(@{S(kSecValueData) : data(@"x")})), errSecItemNotFound);
  INT(SecItemAdd(D(with(ann, S(kSecValueData), data(@"one"))), NULL), errSecSuccess);
  INT(SecItemAdd(D(with(ann, S(kSecValueData), data(@"two"))), NULL), errSecDuplicateItem);
  INT(SecItemAdd(D(with(bob, S(kSecValueData), data(@"two"))), NULL), errSecSuccess);
  INT(copy(with(ann, S(kSecReturnData), @YES), &got), errSecSuccess);
  SAME(got, data(@"one"));
  INT(SecItemCopyMatching(D(ann), NULL), errSecSuccess);  // is it there?

  INT(copy(with(with(ann, S(kSecReturnAttributes), @YES), S(kSecReturnData), @YES), &got), errSecSuccess);
  SAME(got[S(kSecAttrAccount)], @"ann");
  SAME(got[S(kSecAttrService)], @"mail");
  SAME(got[S(kSecValueData)], data(@"one"));
  SAME(got[S(kSecAttrAccessible)], S(kSecAttrAccessibleWhenUnlocked));
  SAME(got[S(kSecAttrSynchronizable)], @0);
  CHECK([got[S(kSecAttrCreationDate)] isKindOfClass:[NSDate class]]);
  CHECK([got[S(kSecAttrAccessGroup)] hasSuffix:NSBundle.mainBundle.bundleIdentifier]);

  // All of a service: attributes come as an array, and with a limit of one as a dictionary.
  NSMutableDictionary *all =
      with(with(password(@"mail", nil), S(kSecMatchLimit), S(kSecMatchLimitAll)), S(kSecReturnAttributes), @YES);
  INT(copy(all, &got), errSecSuccess);
  SAME([got valueForKey:S(kSecAttrAccount)], (@[ @"ann", @"bob" ]));
  INT(copy(with(all, S(kSecMatchLimit), S(kSecMatchLimitOne)), &got), errSecSuccess);
  CHECK([got isKindOfClass:[NSDictionary class]]);
  INT(copy(with(all, S(kSecAttrService), @"MAIL"), &got), errSecItemNotFound);
  INT(copy(with(with(all, S(kSecAttrService), @"MAIL"), S(kSecMatchCaseInsensitive), @YES), &got), errSecSuccess);

  // Updates: a new password, a new name, and one that is taken.
  INT(SecItemUpdate(D(ann), D((@{S(kSecValueData) : data(@"three"), S(kSecAttrLabel) : @"Mail"}))), errSecSuccess);
  INT(copy(with(ann, S(kSecReturnData), @YES), &got), errSecSuccess);
  SAME(got, data(@"three"));
  INT(SecItemUpdate(D(ann), D(@{S(kSecAttrAccount) : @"bob"})), errSecDuplicateItem);
  INT(SecItemUpdate(D(ann), D(@{S(kSecAttrAccount) : @"cid"})), errSecSuccess);
  INT(copy(ann, &got), errSecItemNotFound);
  INT(copy(password(@"mail", @"cid"), &got), errSecSuccess);

  // Items that synchronize are apart.
  NSDictionary *cloud = with(bob, S(kSecAttrSynchronizable), @YES);
  INT(copy(cloud, &got), errSecItemNotFound);
  INT(SecItemAdd(D(with(cloud, S(kSecValueData), data(@"cloud"))), NULL), errSecSuccess);
  INT(copy(with(bob, S(kSecReturnData), @YES), &got), errSecSuccess);
  SAME(got, data(@"two"));
  INT(copy(with(with(all, S(kSecAttrAccount), @"bob"), S(kSecAttrSynchronizable), S(kSecAttrSynchronizableAny)), &got),
      errSecSuccess);
  INT([got count], 2);
  // Any is also an answer where something is added or changed, as if nothing was said.
  NSDictionary *any = with(password(@"any", @"ann"), S(kSecAttrSynchronizable), S(kSecAttrSynchronizableAny));
  INT(SecItemAdd(D(with(any, S(kSecValueData), data(@"one"))), NULL), errSecSuccess);
  INT(SecItemUpdate(D(any),
                    D((@{S(kSecValueData) : data(@"two"), S(kSecAttrSynchronizable) : S(kSecAttrSynchronizableAny)}))),
      errSecSuccess);
  INT(copy(with(password(@"any", @"ann"), S(kSecReturnData), @YES), &got), errSecSuccess);
  SAME(got, data(@"two"));
  INT(SecItemDelete(D(any)), errSecSuccess);

  // References that last.
  CFTypeRef added = NULL;
  NSDictionary *web = @{
    S(kSecClass) : S(kSecClassInternetPassword), S(kSecAttrServer) : @"example.com", S(kSecAttrAccount) : @"ann",
    S(kSecAttrProtocol) : S(kSecAttrProtocolHTTPS), S(kSecAttrPort) : @443, S(kSecValueData) : data(@"web"),
    S(kSecReturnPersistentRef) : @YES
  };
  INT(SecItemAdd(D(web), &added), errSecSuccess);
  NSData *reference = CFBridgingRelease(added);
  CHECK([reference isKindOfClass:[NSData class]]);
  INT(copy(@{S(kSecValuePersistentRef) : reference, S(kSecReturnData) : @YES}, &got), errSecSuccess);
  SAME(got, data(@"web"));
  INT(SecItemAdd(D(with(web, S(kSecAttrPort), @8443)), NULL), errSecSuccess);  // the port makes it another one

  // Mistakes.
  INT(SecItemAdd(D(@{S(kSecAttrAccount) : @"ann"}), NULL), errSecParam);  // no class
  INT(SecItemAdd(D(with(ann, S(kSecValueData), @"text")), NULL), errSecParam);
  INT(SecItemAdd(D(with(password(@"x", @"x"), S(kSecAttrServer), @"example.com")), NULL), errSecNoSuchAttr);

  INT(SecItemDelete(D(password(@"mail", nil))), errSecSuccess);
  INT(copy(all, &got), errSecItemNotFound);
  INT(copy(cloud, &got), errSecSuccess);
  INT(SecItemDelete(D(cloud)), errSecSuccess);
  INT(SecItemDelete(D(@{S(kSecClass) : S(kSecClassInternetPassword)})), errSecSuccess);

  uint8_t a[16] = {0}, b[16] = {0};
  INT(SecRandomCopyBytes(kSecRandomDefault, 16, a), errSecSuccess);
  INT(SecRandomCopyBytes(kSecRandomDefault, 16, b), errSecSuccess);
  CHECK(memcmp(a, b, 16));
}
void check_certificates(void) {
  SecCertificateRef ec = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)unhex(kEC));
  SecCertificateRef rsa = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)unhex(kRSA));
  CHECK(ec && rsa && !SecCertificateCreateWithData(NULL, (__bridge CFDataRef)data(@"no certificate")));
  SAME(CFBridgingRelease(SecCertificateCopySubjectSummary(ec)), @"check.example.com");
  SAME(CFBridgingRelease(SecCertificateCopySubjectSummary(rsa)), @"Only An Org");
  SAME(CFBridgingRelease(SecCertificateCopySerialNumberData(ec, NULL)), unhex("1234567890"));
  SecKeyRef key = SecCertificateCopyKey(ec), other = SecCertificateCopyKey(rsa);
  SAME(CFBridgingRelease(SecKeyCopyExternalRepresentation(key, NULL)),
       unhex("046199fc298aa999eb6a4e812205ef7744e10e375b613b48ddd18b4b235874ecd711ae97e252652065017b531ba673c0bb6e40bab"
             "f430854eb5c5fb08be6487976"));
  NSDictionary *attributes = CFBridgingRelease(SecKeyCopyAttributes(key));
  SAME(attributes[S(kSecAttrKeyType)], S(kSecAttrKeyTypeECSECPrimeRandom));
  INT([attributes[S(kSecAttrKeySizeInBits)] integerValue], 256);
  NSData *modulus = CFBridgingRelease(SecKeyCopyExternalRepresentation(other, NULL));
  INT(modulus.length, 140);
  INT(SecKeyGetBlockSize(other), 128);
  SecKeyRef again = SecKeyCreateWithData((__bridge CFDataRef)modulus, D((@{
    S(kSecAttrKeyType) : S(kSecAttrKeyTypeRSA), S(kSecAttrKeyClass) : S(kSecAttrKeyClassPublic)})), NULL);
  SAME((__bridge id)again, (__bridge id)other);
  CFRelease(again);
  CFRelease(key);
  CFRelease(other);
  CFRelease(ec);
  CFRelease(rsa);
}

// ---- Face ID: check.py answers ----
static void ask(LAPolicy policy) {
  LAContext *context = [LAContext new];
  NSError *error = nil;
  if (![context canEvaluatePolicy:policy error:&error]) {
    status(F(@"cannot %ld type %ld", (long)error.code, (long)context.biometryType));
    return;
  }
  status(@"asking");
  [context evaluatePolicy:policy localizedReason:@"to check" reply:^(BOOL success, NSError *e) {
    CHECK(![NSThread isMainThread]);
    CHECK(success == (e == nil));
    if (e) SAME(e.domain, LAErrorDomain);
    status(success ? F(@"face matched, type %ld", (long)context.biometryType) : F(@"face error %ld", (long)e.code));
  }];
}
void check_face(void) {
  button(@"Face", ^{ ask(LAPolicyDeviceOwnerAuthenticationWithBiometrics); });
  button(@"Withdraw", ^{
    LAContext *context = [LAContext new];
    [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:@"to check"
                      reply:^(BOOL success, NSError *e) { status(F(@"withdrawn %d %ld", success, (long)e.code)); }];
    [context invalidate];
  });
  button(@"Vault", ^{  // an item that needs the face
    SecAccessControlRef control = SecAccessControlCreateWithFlags(NULL, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                                  kSecAccessControlUserPresence, NULL);
    NSDictionary *item = password(@"vault", @"ann");
    SecItemDelete(D(item));
    INT(SecItemAdd(
            D(with(with(item, S(kSecAttrAccessControl), CFBridgingRelease(control)), S(kSecValueData), data(@"gold"))),
            NULL),
        errSecSuccess);
    id got = nil;
    INT(copy(with(with(item, S(kSecReturnData), @YES), S(kSecUseAuthenticationUI), S(kSecUseAuthenticationUIFail)),
             &got),
        errSecInteractionNotAllowed);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      id gold = nil;
      OSStatus s = copy(with(item, S(kSecReturnData), @YES), &gold);
      status(
          F(@"vault %d %@", (int)s, gold ? [[NSString alloc] initWithData:gold encoding:NSUTF8StringEncoding] : @"-"));
    });
  });
}
