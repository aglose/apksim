// Rights, and the store that keeps a key and a secret behind each. There is no Secure Enclave: both are in a file of
// the app's container, and only this code keeps them from an app that has not authorized the right.
#import <LocalAuthentication/LocalAuthentication.h>
#import "ApxSystem_Private.h"
#import "Biometrics_Private.h"

enum { kDefault, kBiometry, kCurrentSet, kBiometryOrPasscode };
@implementation LABiometryFallbackRequirement
+ (LABiometryFallbackRequirement *)defaultRequirement { return [self new]; }
+ (LABiometryFallbackRequirement *)devicePasscodeRequirement { return [self new]; }  // the default one is no other
@end
@interface LAAuthenticationRequirement () {
 @package
  int _kind;
}
@end
@implementation LAAuthenticationRequirement
static LAAuthenticationRequirement *requirement(int kind) {
  LAAuthenticationRequirement *r = [LAAuthenticationRequirement new];
  r->_kind = kind;
  return r;
}
+ (LAAuthenticationRequirement *)defaultRequirement { return requirement(kDefault); }
+ (LAAuthenticationRequirement *)biometryRequirement { return requirement(kBiometry); }
+ (LAAuthenticationRequirement *)biometryCurrentSetRequirement { return requirement(kCurrentSet); }
+ (instancetype)biometryRequirementWithFallback:(LABiometryFallbackRequirement *)fallback { return requirement(kBiometryOrPasscode); }
@end

static void later(void (^block)(void)) { dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), block); }
static NSError *failure(NSInteger code) { return [NSError errorWithDomain:LAErrorDomain code:code userInfo:nil]; }
@interface LARight () {
 @package
  LAAuthenticationRequirement *_requirement;
}
@property (nonatomic, readwrite) LARightState state;
@end
@implementation LARight {
  LAContext *_context;
}
- (instancetype)init { return [self initWithRequirement:LAAuthenticationRequirement.defaultRequirement]; }
- (instancetype)initWithRequirement:(LAAuthenticationRequirement *)r {
  if ((self = [super init])) {
    _requirement = r ?: LAAuthenticationRequirement.defaultRequirement;
    _state = LARightStateUnknown;
  }
  return self;
}
- (LAPolicy)_apxPolicy {
  return _requirement->_kind == kBiometry || _requirement->_kind == kCurrentSet ? LAPolicyDeviceOwnerAuthenticationWithBiometrics
                                                                                 : LAPolicyDeviceOwnerAuthentication;
}
- (void)authorizeWithLocalizedReason:(NSString *)reason completion:(void (^)(NSError *))handler {
  LAContext *context = [LAContext new];
  @synchronized(self) { _context = context; }
  self.state = LARightStateAuthorizing;
  [context evaluatePolicy:[self _apxPolicy] localizedReason:reason reply:^(BOOL ok, NSError *error) {
    @synchronized(self) {
      if (self->_context == context) self->_context = nil;
      else ok = NO;  // it was deauthorized meanwhile
    }
    self.state = ok ? LARightStateAuthorized : LARightStateNotAuthorized;
    handler(ok ? nil : error ?: failure(LAErrorAppCancel));
  }];
}
- (void)authorizeWithLocalizedReason:(NSString *)reason inPresentationContext:(LAPresentationContext)window completion:(void (^)(NSError *))handler {
  [self authorizeWithLocalizedReason:reason completion:handler];
}
- (void)checkCanAuthorizeWithCompletion:(void (^)(NSError *))handler {
  NSError *error = nil;
  BOOL can = [[LAContext new] canEvaluatePolicy:[self _apxPolicy] error:&error];
  later(^{ handler(can ? nil : error); });
}
- (void)deauthorizeWithCompletion:(void (^)(void))handler {
  LAContext *context;
  @synchronized(self) {
    context = _context;
    _context = nil;
  }
  [context invalidate];
  self.state = LARightStateNotAuthorized;
  later(handler);
}
@end

// ---- Keys ----
static void give(void (^handler)(NSData *, NSError *), CFTypeRef data, CFErrorRef error) {
  NSData *d = CFBridgingRelease(data);
  NSError *e = CFBridgingRelease(error);
  later(^{ handler(d, d ? nil : e ?: failure(LAErrorNotInteractive)); });
}
@interface LAPublicKey () {
 @package
  id _key;  // a SecKeyRef
}
@end
@implementation LAPublicKey
#define KEY ((__bridge SecKeyRef)_key)
- (BOOL)canEncryptUsingSecKeyAlgorithm:(SecKeyAlgorithm)a { return SecKeyIsAlgorithmSupported(KEY, kSecKeyOperationTypeEncrypt, a); }
- (BOOL)canVerifyUsingSecKeyAlgorithm:(SecKeyAlgorithm)a { return SecKeyIsAlgorithmSupported(KEY, kSecKeyOperationTypeVerify, a); }
- (void)exportBytesWithCompletion:(void (^)(NSData *, NSError *))handler {
  CFErrorRef e = NULL;
  CFDataRef d = SecKeyCopyExternalRepresentation(KEY, &e);
  give(handler, d, e);
}
- (void)encryptData:(NSData *)data secKeyAlgorithm:(SecKeyAlgorithm)a completion:(void (^)(NSData *, NSError *))handler {
  CFErrorRef e = NULL;
  CFDataRef d = SecKeyCreateEncryptedData(KEY, a, (__bridge CFDataRef)data, &e);
  give(handler, d, e);
}
- (void)verifyData:(NSData *)data signature:(NSData *)signature secKeyAlgorithm:(SecKeyAlgorithm)a completion:(void (^)(NSError *))handler {
  CFErrorRef e = NULL;
  BOOL ok = SecKeyVerifySignature(KEY, a, (__bridge CFDataRef)data, (__bridge CFDataRef)signature, &e);
  NSError *error = CFBridgingRelease(e);
  later(^{ handler(ok ? nil : error ?: failure(LAErrorAuthenticationFailed)); });
}
@end
@interface LAPrivateKey () {
 @package
  id _key;
  __weak LARight *_right;
}
@end
@implementation LAPrivateKey
// Without the authorized right there is only the public half.
- (BOOL)_apxLocked:(void (^)(NSData *, NSError *))handler {
  if (_right.state == LARightStateAuthorized) return NO;
  later(^{ handler(nil, failure(LAErrorNotInteractive)); });  // UNDOCUMENTED: which error
  return YES;
}
- (LAPublicKey *)publicKey {
  LAPublicKey *k = [LAPublicKey new];
  k->_key = CFBridgingRelease(SecKeyCopyPublicKey(KEY));
  return k;
}
- (BOOL)canSignUsingSecKeyAlgorithm:(SecKeyAlgorithm)a { return SecKeyIsAlgorithmSupported(KEY, kSecKeyOperationTypeSign, a); }
- (BOOL)canDecryptUsingSecKeyAlgorithm:(SecKeyAlgorithm)a { return SecKeyIsAlgorithmSupported(KEY, kSecKeyOperationTypeDecrypt, a); }
- (BOOL)canExchangeKeysUsingSecKeyAlgorithm:(SecKeyAlgorithm)a { return SecKeyIsAlgorithmSupported(KEY, kSecKeyOperationTypeKeyExchange, a); }
- (void)signData:(NSData *)data secKeyAlgorithm:(SecKeyAlgorithm)a completion:(void (^)(NSData *, NSError *))handler {
  if ([self _apxLocked:handler]) return;
  CFErrorRef e = NULL;
  CFDataRef d = SecKeyCreateSignature(KEY, a, (__bridge CFDataRef)data, &e);
  give(handler, d, e);
}
- (void)decryptData:(NSData *)data secKeyAlgorithm:(SecKeyAlgorithm)a completion:(void (^)(NSData *, NSError *))handler {
  if ([self _apxLocked:handler]) return;
  CFErrorRef e = NULL;
  CFDataRef d = SecKeyCreateDecryptedData(KEY, a, (__bridge CFDataRef)data, &e);
  give(handler, d, e);
}
- (void)exchangeKeysWithPublicKey:(NSData *)other secKeyAlgorithm:(SecKeyAlgorithm)a secKeyParameters:(NSDictionary *)parameters
                       completion:(void (^)(NSData *, NSError *))handler {
  if ([self _apxLocked:handler]) return;
  CFErrorRef e = NULL;
  NSDictionary *kind = @{(id)kSecAttrKeyType : (id)kSecAttrKeyTypeECSECPrimeRandom, (id)kSecAttrKeyClass : (id)kSecAttrKeyClassPublic};
  id theirs = CFBridgingRelease(SecKeyCreateWithData((__bridge CFDataRef)other, (__bridge CFDictionaryRef)kind, &e));
  CFDataRef d = theirs ? SecKeyCopyKeyExchangeResult(KEY, a, (__bridge SecKeyRef)theirs, (__bridge CFDictionaryRef)parameters, &e) : NULL;
  give(handler, d, e);
}
@end
@interface LASecret () {
 @package
  NSData *_data;
  __weak LARight *_right;
}
@end
@implementation LASecret
- (void)loadDataWithCompletion:(void (^)(NSData *, NSError *))handler {
  BOOL may = _right.state == LARightStateAuthorized;
  NSData *data = may ? _data : nil;
  later(^{ handler(data, may ? nil : failure(LAErrorNotInteractive)); });
}
@end

// ---- The store ----
static NSString *const kFile = @"rights.plist";
@interface LAPersistedRight () {
 @package
  NSString *_identifier;
}
@end
@implementation LAPersistedRight
static LAPersistedRight *persisted(NSString *identifier, NSDictionary *kept) {
  if (![kept isKindOfClass:[NSDictionary class]] || ![kept[@"key"] isKindOfClass:[NSData class]]) return nil;
  NSDictionary *kind = @{(id)kSecAttrKeyType : (id)kSecAttrKeyTypeECSECPrimeRandom, (id)kSecAttrKeyClass : (id)kSecAttrKeyClassPrivate};
  id key = CFBridgingRelease(SecKeyCreateWithData((__bridge CFDataRef)kept[@"key"], (__bridge CFDictionaryRef)kind, NULL));
  if (!key) return nil;
  LAPersistedRight *r = [[LAPersistedRight alloc] initWithRequirement:requirement([kept[@"requirement"] intValue])];
  r->_identifier = identifier;
  r->_key = [LAPrivateKey new];
  r->_key->_key = key;
  r->_key->_right = r;
  r->_secret = [LASecret new];
  r->_secret->_data = kept[@"secret"];
  r->_secret->_right = r;
  return r;
}
@end
@implementation LARightStore
+ (LARightStore *)sharedStore {
  static LARightStore *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [LARightStore new]; });
  return shared;
}
// Changes what is kept, one at a time. NO: it could not be written.
- (BOOL)_apxChange:(void (^)(NSMutableDictionary *all))change {
  @synchronized(self) {
    id kept = ApxStoreRead(kFile);
    NSMutableDictionary *all = [kept isKindOfClass:[NSDictionary class]] ? [kept mutableCopy] : [NSMutableDictionary dictionary];
    change(all);
    return ApxStoreWrite(kFile, all.count ? all : nil);
  }
}
- (void)rightForIdentifier:(NSString *)identifier completion:(void (^)(LAPersistedRight *, NSError *))handler {
  id kept = ApxStoreRead(kFile);
  LAPersistedRight *r = [kept isKindOfClass:[NSDictionary class]] ? persisted(identifier, kept[identifier]) : nil;
  // UNDOCUMENTED: the error for an identifier that nobody has saved. Here it is the keychain's, where a phone keeps them.
  later(^{ handler(r, r ? nil : [NSError errorWithDomain:NSOSStatusErrorDomain code:errSecItemNotFound userInfo:nil]); });
}
- (void)saveRight:(LARight *)right identifier:(NSString *)identifier completion:(void (^)(LAPersistedRight *, NSError *))handler {
  [self saveRight:right identifier:identifier secret:[NSData data] completion:handler];
}
- (void)saveRight:(LARight *)right identifier:(NSString *)identifier secret:(NSData *)secret
       completion:(void (^)(LAPersistedRight *, NSError *))handler {
  if (!right || !identifier) return later(^{ handler(nil, [NSError errorWithDomain:NSOSStatusErrorDomain code:errSecParam userInfo:nil]); });
  CFErrorRef e = NULL;
  NSDictionary *kind = @{(id)kSecAttrKeyType : (id)kSecAttrKeyTypeECSECPrimeRandom, (id)kSecAttrKeySizeInBits : @256};
  id key = CFBridgingRelease(SecKeyCreateRandomKey((__bridge CFDictionaryRef)kind, &e));
  NSData *bytes = key ? CFBridgingRelease(SecKeyCopyExternalRepresentation((__bridge SecKeyRef)key, &e)) : nil;
  NSError *error = CFBridgingRelease(e);
  NSDictionary *kept = bytes ? @{@"key" : bytes, @"secret" : [secret copy] ?: [NSData data], @"requirement" : @(right->_requirement->_kind)} : nil;
  if (kept && ![self _apxChange:^(NSMutableDictionary *all) { all[identifier] = kept; }])
    error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
  LAPersistedRight *r = error ? nil : persisted(identifier, kept);
  r.tag = right.tag;
  later(^{ handler(r, error); });
}
- (void)removeRight:(LAPersistedRight *)right completion:(void (^)(NSError *))handler {
  [self removeRightForIdentifier:right ? right->_identifier : nil completion:handler];
}
- (void)removeRightForIdentifier:(NSString *)identifier completion:(void (^)(NSError *))handler {
  __block BOOL there = NO;
  [self _apxChange:^(NSMutableDictionary *all) {
    there = identifier && all[identifier];
    if (there) [all removeObjectForKey:identifier];
  }];
  later(^{ handler(there ? nil : [NSError errorWithDomain:NSOSStatusErrorDomain code:errSecItemNotFound userInfo:nil]); });
}
- (void)removeAllRightsWithCompletion:(void (^)(NSError *))handler {
  [self _apxChange:^(NSMutableDictionary *all) { [all removeAllObjects]; }];
  later(^{ handler(nil); });
}
@end

// ---- What is enrolled, as a hash ----
@implementation LADomainStateBiometry
- (LABiometryType)biometryType { return LABiometryTypeFaceID; }
- (NSData *)stateHash {
  LAContext *c = [LAContext new];
  [c canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:NULL];
  return c.evaluatedPolicyDomainState;
}
@end
@implementation LADomainStateCompanion
- (NSSet<NSNumber *> *)availableCompanionTypes { return [NSSet set]; }
- (NSData *)stateHash { return nil; }
- (NSData *)stateHashForCompanionType:(LACompanionType)type { return nil; }
@end
@implementation LADomainState
- (LADomainStateBiometry *)biometry { return [LADomainStateBiometry new]; }
- (LADomainStateCompanion *)companion { return [LADomainStateCompanion new]; }
- (NSData *)stateHash { return self.biometry.stateHash; }
@end
@implementation LAContext (ApxDomainState)
- (LADomainState *)domainState { return [LADomainState new]; }
@end
