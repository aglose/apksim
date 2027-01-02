// The values of WebAuthn's extensions "prf" and "largeBlob", and what the authenticator does with them.
#import "Passkeys_Private.h"
#include <CommonCrypto/CommonDigest.h>
#include <CommonCrypto/CommonHMAC.h>
#include <CryptoKit/Bridge.h>

@interface ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput ()
- (instancetype)_initApx:(BOOL)supported;
@end
@interface ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput ()
- (instancetype)_initApxWritten:(BOOL)written read:(NSData *)data;
@end
@interface ASAuthorizationPublicKeyCredentialPRFRegistrationOutput ()
- (instancetype)_initApx:(NSData *)first and:(NSData *)second;
@end
@interface ASAuthorizationPublicKeyCredentialPRFAssertionOutput ()
- (instancetype)_initApx:(NSData *)first and:(NSData *)second;
@end

@implementation ASAuthorizationPublicKeyCredentialLargeBlobRegistrationInput
- (instancetype)initWithSupportRequirement:(ASAuthorizationPublicKeyCredentialLargeBlobSupportRequirement)r {
  if ((self = [super init])) _supportRequirement = r;
  return self;
}
@end
@implementation ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_initApx:(BOOL)supported {
  if ((self = [super init])) _isSupported = supported;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c { return [self _initApx:[c decodeBoolForKey:@"supported"]]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeBool:_isSupported forKey:@"supported"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation ASAuthorizationPublicKeyCredentialLargeBlobAssertionInput
- (instancetype)initWithOperation:(ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperation)o {
  if ((self = [super init])) _operation = o;
  return self;
}
@end
@implementation ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_initApxWritten:(BOOL)written read:(NSData *)data {
  if ((self = [super init])) _didWrite = written, _readData = [data copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c { return [self _initApxWritten:[c decodeBoolForKey:@"written"] read:[c decodeObjectOfClass:[NSData class] forKey:@"read"]]; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeBool:_didWrite forKey:@"written"];
  [c encodeObject:_readData forKey:@"read"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation ASAuthorizationPublicKeyCredentialPRFAssertionInputValues
- (instancetype)initWithSaltInput1:(NSData *)one saltInput2:(NSData *)two {
  if ((self = [super init])) _saltInput1 = [one copy], _saltInput2 = [two copy];
  return self;
}
@end
@implementation ASAuthorizationPublicKeyCredentialPRFRegistrationInput
+ (instancetype)checkForSupport { return [[self alloc] initWithInputValues:nil]; }
- (instancetype)initWithInputValues:(ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *)values {
  if ((self = [super init])) _inputValues = values;
  return self;
}
- (BOOL)shouldCheckForSupport { return YES; }  // UNDOCUMENTED: whether it is so with values too
@end
@implementation ASAuthorizationPublicKeyCredentialPRFRegistrationOutput
- (instancetype)_initApx:(NSData *)first and:(NSData *)second {
  if ((self = [super init])) _isSupported = YES, _first = first, _second = second;
  return self;
}
@end
@implementation ASAuthorizationPublicKeyCredentialPRFAssertionInput
- (instancetype)initWithInputValues:(ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *)values
           perCredentialInputValues:(NSDictionary<NSData *, ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *> *)each {
  if ((self = [super init])) _inputValues = values, _perCredentialInputValues = [each copy];
  return self;
}
@end
@implementation ASAuthorizationPublicKeyCredentialPRFAssertionOutput
- (instancetype)_initApx:(NSData *)first and:(NSData *)second {
  if ((self = [super init])) _first = first, _second = second;
  return self;
}
@end

@implementation ASPasskeyRegistrationCredentialExtensionInput
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init]) && [c containsValueForKey:@"requirement"])
    _largeBlob = [[ASAuthorizationPublicKeyCredentialLargeBlobRegistrationInput alloc] initWithSupportRequirement:[c decodeIntegerForKey:@"requirement"]];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { if (_largeBlob) [c encodeInteger:_largeBlob.supportRequirement forKey:@"requirement"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation ASPasskeyAssertionCredentialExtensionInput
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init]) || ![c containsValueForKey:@"operation"]) return self;
  _largeBlob = [[ASAuthorizationPublicKeyCredentialLargeBlobAssertionInput alloc] initWithOperation:[c decodeIntegerForKey:@"operation"]];
  _largeBlob.dataToWrite = [c decodeObjectOfClass:[NSData class] forKey:@"write"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  if (!_largeBlob) return;
  [c encodeInteger:_largeBlob.operation forKey:@"operation"];
  [c encodeObject:_largeBlob.dataToWrite forKey:@"write"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
#define OUTPUT(Class, Blob, property)                                                                                            \
  @implementation Class                                                                                                          \
  +(BOOL)supportsSecureCoding { return YES; }                                                                                    \
  -(instancetype)initWithLargeBlobOutput : (Blob *)blob {                                                                        \
    if ((self = [super init])) _##property = [blob copy];                                                                        \
    return self;                                                                                                                 \
  }                                                                                                                              \
  -(instancetype)initWithCoder : (NSCoder *)c { return [self initWithLargeBlobOutput:[c decodeObjectOfClass:[Blob class] forKey:@"blob"]]; } \
  -(void)encodeWithCoder : (NSCoder *)c { [c encodeObject:_##property forKey:@"blob"]; }                                         \
  -(id)copyWithZone : (NSZone *)zone { return self; }                                                                            \
  @end
OUTPUT(ASPasskeyRegistrationCredentialExtensionOutput, ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput, largeBlobRegistrationOutput)
OUTPUT(ASPasskeyAssertionCredentialExtensionOutput, ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput, largeBlobAssertionOutput)

// ---- The authenticator's part: a credential keeps "secret" for prf, and "blob", empty at first, if it was made for large blobs ----
// WebAuthn Level 3, 10.1.4: the salt is SHA-256("WebAuthn PRF" || 0 || input), and the answer is HMAC-SHA-256 of it with a secret of the credential's (CTAP 2.1, 12.5).
static NSData *derived(NSData *secret, NSData *input) {
  if (!input) return nil;
  NSMutableData *text = [NSMutableData dataWithBytes:"WebAuthn PRF" length:13];
  [text appendData:input];
  uint8_t salt[CC_SHA256_DIGEST_LENGTH], key[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(text.bytes, (CC_LONG)text.length, salt);
  CCHmac(kCCHmacAlgSHA256, secret.bytes, secret.length, salt, sizeof salt, key);
  return [NSData dataWithBytes:key length:sizeof key];
}
static NSData *secretOf(NSMutableDictionary *credential, BOOL *changed) {  // made at the first question: a credential may be older than the extension
  NSData *secret = credential[@"secret"];
  if ([secret isKindOfClass:[NSData class]] && secret.length == 32) return secret;
  uint8_t fresh[32];
  if (!apx_random_bytes(fresh, sizeof fresh)) return nil;
  *changed = YES;
  return credential[@"secret"] = [NSData dataWithBytes:fresh length:sizeof fresh];
}
BOOL ApxPasskeyExtendNew(NSMutableDictionary *credential, ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest *r,
                         ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput *__strong *blob, ASAuthorizationPublicKeyCredentialPRFRegistrationOutput *__strong *prf) {
  BOOL changed = NO;
  if (r.largeBlob) {
    credential[@"blob"] = [NSData data], changed = YES;
    *blob = [[ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput alloc] _initApx:YES];
  }
  NSData *secret = r.prf ? secretOf(credential, &changed) : nil;
  if (secret) *prf = [[ASAuthorizationPublicKeyCredentialPRFRegistrationOutput alloc] _initApx:derived(secret, r.prf.inputValues.saltInput1) and:derived(secret, r.prf.inputValues.saltInput2)];
  return changed;
}
enum { MostOfBlob = 1 << 20 };  // UNDOCUMENTED: how much one holds
BOOL ApxPasskeyExtend(NSMutableDictionary *credential, ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *r,
                      ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput *__strong *blob, ASAuthorizationPublicKeyCredentialPRFAssertionOutput *__strong *prf) {
  BOOL changed = NO;
  if (r.largeBlob) {
    NSData *kept = [credential[@"blob"] isKindOfClass:[NSData class]] ? credential[@"blob"] : nil, *new = r.largeBlob.dataToWrite;  // nil: not made for blobs
    BOOL writes = r.largeBlob.operation == ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperationWrite && kept && new && new.length <= MostOfBlob;
    if (writes) credential[@"blob"] = [new copy], changed = YES;
    BOOL reads = r.largeBlob.operation == ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperationRead && kept.length;
    *blob = [[ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput alloc] _initApxWritten:writes read:reads ? kept : nil];
  }
  ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *values = r.prf.perCredentialInputValues[credential[@"id"]] ?: r.prf.inputValues;
  NSData *secret = values.saltInput1 ? secretOf(credential, &changed) : nil;
  if (secret) *prf = [[ASAuthorizationPublicKeyCredentialPRFAssertionOutput alloc] _initApx:derived(secret, values.saltInput1) and:derived(secret, values.saltInput2)];
  return changed;
}
