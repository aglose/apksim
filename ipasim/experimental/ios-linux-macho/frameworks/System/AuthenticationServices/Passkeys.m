// Passkeys and security keys by WebAuthn (W3C, Level 2): the requests, a sheet of ours, and an authenticator of ours. Its keys are P-256 (ES256)
// and stay in the app's data, so they go with it and no other app has them. It attests nothing ("none").
//
// UNDOCUMENTED: the sheet, and what of a device's is a matter of accounts: a passkey says that it is backed up, as those of iCloud do, though
// it is not; a security key counts its signatures. That the app belongs to the relying party (associated domains) is not checked: a device
// asks the domain's server through Apple.
#import "ApxSystem_Private.h"
#import "Passkeys_Private.h"
#import "../LocalAuthentication/Biometrics_Private.h"
#include "UIKitCore_Private.h"
#include <CommonCrypto/CommonDigest.h>
#include <CryptoKit/Bridge.h>

ASAuthorizationPublicKeyCredentialUserVerificationPreference const ASAuthorizationPublicKeyCredentialUserVerificationPreferencePreferred = @"preferred",
    ASAuthorizationPublicKeyCredentialUserVerificationPreferenceRequired = @"required", ASAuthorizationPublicKeyCredentialUserVerificationPreferenceDiscouraged = @"discouraged";
ASAuthorizationPublicKeyCredentialAttestationKind const ASAuthorizationPublicKeyCredentialAttestationKindNone = @"none",
    ASAuthorizationPublicKeyCredentialAttestationKindDirect = @"direct", ASAuthorizationPublicKeyCredentialAttestationKindIndirect = @"indirect",
    ASAuthorizationPublicKeyCredentialAttestationKindEnterprise = @"enterprise";
ASAuthorizationPublicKeyCredentialResidentKeyPreference const ASAuthorizationPublicKeyCredentialResidentKeyPreferenceDiscouraged = @"discouraged",
    ASAuthorizationPublicKeyCredentialResidentKeyPreferencePreferred = @"preferred", ASAuthorizationPublicKeyCredentialResidentKeyPreferenceRequired = @"required";
ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport const ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransportUSB = @"usb",
    ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransportNFC = @"nfc", ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransportBluetooth = @"ble";
NSArray *ASAuthorizationAllSupportedPublicKeyCredentialDescriptorTransports(void) { return @[ @"usb", @"nfc", @"ble" ]; }

// ---- What apps ask with ----
@implementation ASAuthorizationPlatformPublicKeyCredentialDescriptor
@synthesize credentialID = _credentialID;
- (instancetype)initWithCredentialID:(NSData *)c { if ((self = [super init])) _credentialID = [c copy]; return self; }
@end
@implementation ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor
@synthesize credentialID = _credentialID;
- (instancetype)initWithCredentialID:(NSData *)c transports:(NSArray *)t { if ((self = [super init])) _credentialID = [c copy], _transports = [t copy]; return self; }
@end
@implementation ASAuthorizationPublicKeyCredentialParameters
- (instancetype)initWithAlgorithm:(ASCOSEAlgorithmIdentifier)a { if ((self = [super init])) _algorithm = a; return self; }
@end

// The parts that both kinds of request have.
#define REGISTRATION \
  @synthesize relyingPartyIdentifier = _relyingPartyIdentifier, challenge = _challenge, userID = _userID, displayName = _displayName, name = _name, \
              userVerificationPreference = _userVerificationPreference, attestationPreference = _attestationPreference; \
  - (instancetype)_initApx:(NSString *)party challenge:(NSData *)challenge name:(NSString *)name display:(NSString *)display user:(NSData *)user { \
    if (!(self = [super init])) return nil; \
    _relyingPartyIdentifier = [party copy], _challenge = [challenge copy], _name = [name copy], _displayName = [display copy], _userID = [user copy]; \
    _userVerificationPreference = @"preferred", _attestationPreference = @"none"; \
    return self; \
  }
#define ASSERTION \
  @synthesize relyingPartyIdentifier = _relyingPartyIdentifier, challenge = _challenge, userVerificationPreference = _userVerificationPreference, \
              allowedCredentials = _allowedCredentials; \
  - (instancetype)_initApx:(NSString *)party challenge:(NSData *)challenge { \
    if (!(self = [super init])) return nil; \
    _relyingPartyIdentifier = [party copy], _challenge = [challenge copy], _allowedCredentials = @[], _userVerificationPreference = @"preferred"; \
    return self; \
  }
@implementation ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest
REGISTRATION
@end
@implementation ASAuthorizationPlatformPublicKeyCredentialAssertionRequest
ASSERTION
@end
@implementation ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest
REGISTRATION
- (NSArray *)credentialParameters { return _credentialParameters ?: @[]; }
- (NSArray *)excludedCredentials { return _excludedCredentials ?: @[]; }
- (NSString *)residentKeyPreference { return _residentKeyPreference ?: @"discouraged"; }
@end
@implementation ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest
ASSERTION
@end
@implementation ASAuthorizationPlatformPublicKeyCredentialProvider
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)p { if ((self = [super init])) _relyingPartyIdentifier = [p copy]; return self; }
- (ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest *)createCredentialRegistrationRequestWithChallenge:(NSData *)c name:(NSString *)name userID:(NSData *)user {
  return [[ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest alloc] _initApx:_relyingPartyIdentifier challenge:c name:name display:nil user:user];
}
- (ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *)createCredentialAssertionRequestWithChallenge:(NSData *)c {
  return [[ASAuthorizationPlatformPublicKeyCredentialAssertionRequest alloc] _initApx:_relyingPartyIdentifier challenge:c];
}
@end
@implementation ASAuthorizationSecurityKeyPublicKeyCredentialProvider
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)p { if ((self = [super init])) _relyingPartyIdentifier = [p copy]; return self; }
- (ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest *)createCredentialRegistrationRequestWithChallenge:(NSData *)c displayName:(NSString *)display
                                                                                                                  name:(NSString *)name userID:(NSData *)user {
  return [[ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest alloc] _initApx:_relyingPartyIdentifier challenge:c name:name display:display user:user];
}
- (ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest *)createCredentialAssertionRequestWithChallenge:(NSData *)c {
  return [[ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest alloc] _initApx:_relyingPartyIdentifier challenge:c];
}
@end

// ---- What they get ----
#define REGISTERED \
  @synthesize rawClientDataJSON = _rawClientDataJSON, credentialID = _credentialID, rawAttestationObject = _rawAttestationObject; \
  - (instancetype)_initApx:(NSData *)credential client:(NSData *)client object:(NSData *)object { \
    if ((self = [super init])) _credentialID = credential, _rawClientDataJSON = client, _rawAttestationObject = object; \
    return self; \
  }
#define ASSERTED \
  @synthesize rawClientDataJSON = _rawClientDataJSON, credentialID = _credentialID, rawAuthenticatorData = _rawAuthenticatorData, userID = _userID, signature = _signature; \
  - (instancetype)_initApx:(NSData *)credential client:(NSData *)client data:(NSData *)data user:(NSData *)user signature:(NSData *)signature { \
    if ((self = [super init])) _credentialID = credential, _rawClientDataJSON = client, _rawAuthenticatorData = data, _userID = user, _signature = signature; \
    return self; \
  }
@interface ASAuthorizationPlatformPublicKeyCredentialRegistration () {
 @public
  ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput *_largeBlob;
  ASAuthorizationPublicKeyCredentialPRFRegistrationOutput *_prf;
}
@end
@interface ASAuthorizationPlatformPublicKeyCredentialAssertion () {
 @public
  ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput *_largeBlob;
  ASAuthorizationPublicKeyCredentialPRFAssertionOutput *_prf;
}
@end
@implementation ASAuthorizationPlatformPublicKeyCredentialRegistration
REGISTERED
@end
@implementation ASAuthorizationPlatformPublicKeyCredentialAssertion
ASSERTED
@end
@implementation ASAuthorizationSecurityKeyPublicKeyCredentialRegistration
REGISTERED
- (NSArray *)transports { return @[ @"usb" ]; }
@end
@implementation ASAuthorizationSecurityKeyPublicKeyCredentialAssertion
ASSERTED
@end

// ---- The authenticator ----
// A credential: id, party, user (data), name, display, key (X9.63 point and number), count, removable, resident.
static NSMutableArray<NSMutableDictionary *> *credentials(void) { return ApxStoreRead(@"passkeys") ?: [NSMutableArray array]; }
static ApxBytes span(NSData *d) { return (ApxBytes){d.bytes, d.length}; }
static NSData *sha256(NSData *d) {
  NSMutableData *out = [NSMutableData dataWithLength:32];
  CC_SHA256(d.bytes, (CC_LONG)d.length, out.mutableBytes);
  return out;
}
static NSData *clientData(NSString *type, NSData *challenge, NSString *party) {
  NSString *c = [challenge base64EncodedStringWithOptions:0];
  c = [[c stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
  c = [c stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"="]];
  NSData *origin = [NSJSONSerialization dataWithJSONObject:[@"https://" stringByAppendingString:party] options:NSJSONWritingFragmentsAllowed | NSJSONWritingWithoutEscapingSlashes error:NULL];
  return [[NSString stringWithFormat:@"{\"type\":\"%@\",\"challenge\":\"%@\",\"origin\":%@}", type, c, [[NSString alloc] initWithData:origin encoding:NSUTF8StringEncoding]]
      dataUsingEncoding:NSUTF8StringEncoding];
}
enum { Present = 1, Verified = 4, CanBackUp = 8, BackedUp = 16, HasKey = 0x40 };
static NSMutableData *authenticatorData(NSString *party, int flags, uint32_t count) {
  NSMutableData *d = [sha256([party dataUsingEncoding:NSUTF8StringEncoding]) mutableCopy];
  uint8_t rest[5] = {(uint8_t)flags, count >> 24, count >> 16, count >> 8, count};
  [d appendBytes:rest length:5];
  return d;
}
// CBOR (RFC 8949) of what an attestation object holds: a text, bytes, or the head of a map.
static void cbor(NSMutableData *to, int major, size_t n) {
  uint8_t head[3] = {(uint8_t)(major << 5 | (n < 24 ? n : n < 256 ? 24 : 25)), n < 256 ? n : n >> 8, n};
  [to appendBytes:head length:n < 24 ? 1 : n < 256 ? 2 : 3];
}
static void cborText(NSMutableData *to, const char *text) { cbor(to, 3, strlen(text)); [to appendBytes:text length:strlen(text)]; }
static void cborBytes(NSMutableData *to, const void *bytes, size_t n) { cbor(to, 2, n); [to appendBytes:bytes length:n]; }

static NSData *attestation(NSString *party, int flags, NSData *identifier, const uint8_t point[65]) {
  NSMutableData *d = authenticatorData(party, flags | HasKey, 0);
  uint8_t aaguid[18] = {[16] = (uint8_t)(identifier.length >> 8), [17] = (uint8_t)identifier.length};
  [d appendBytes:aaguid length:18];
  [d appendData:identifier];
  // COSE_Key (RFC 9052): 1 (kty): 2 (EC2), 3 (alg): -7 (ES256), -1 (crv): 1 (P-256), -2 (x), -3 (y)
  [d appendBytes:"\xa5\x01\x02\x03\x26\x20\x01\x21" length:8];
  cborBytes(d, point + 1, 32);
  [d appendBytes:"\x22" length:1];
  cborBytes(d, point + 33, 32);
  NSMutableData *object = [NSMutableData data];
  cbor(object, 5, 3);
  cborText(object, "fmt");
  cborText(object, "none");
  cborText(object, "attStmt");
  cbor(object, 5, 0);
  cborText(object, "authData");
  cborBytes(object, d.bytes, d.length);
  return object;
}

// ---- The sheet ----
@interface ApxPasskeySheet : UIViewController
@end
@implementation ApxPasskeySheet {
 @public
  NSString *_heading, *_text, *_accept;
  NSArray<NSString *> *_choices;
  void (^_done)(NSInteger choice);  // -1: cancelled
  ApxSystemWindow *_window;
  NSInteger _chosen;
  NSMutableArray<UIButton *> *_rows;
  UIView *_card;
}
- (void)loadView {
  UIView *back = [UIView new];
  back.backgroundColor = [UIColor colorWithWhite:0 alpha:0.3];
  _card = [UIView new];
  _card.backgroundColor = UIColor.secondarySystemBackgroundColor;
  _card.layer.cornerRadius = 24;
  UIStackView *stack = [UIStackView new];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 14;
  UILabel *(^label)(NSString *, UIFont *, UIColor *) = ^(NSString *text, UIFont *font, UIColor *color) {
    UILabel *l = [UILabel new];
    l.text = text, l.font = font, l.textColor = color, l.numberOfLines = 0, l.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:l];
    return l;
  };
  UIImageView *image = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"person.badge.key.fill"]];
  image.contentMode = UIViewContentModeScaleAspectFit;
  image.tintColor = UIColor.systemBlueColor;
  [image.heightAnchor constraintEqualToConstant:44].active = YES;
  if (image.image) [stack addArrangedSubview:image];
  label(_heading, [UIFont systemFontOfSize:22 weight:UIFontWeightBold], UIColor.labelColor);
  label(_text, [UIFont systemFontOfSize:15], UIColor.secondaryLabelColor);
  _rows = [NSMutableArray array];
  for (NSString *choice in _choices) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:choice forState:UIControlStateNormal];
    [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:17];
    b.backgroundColor = UIColor.tertiarySystemBackgroundColor;
    b.layer.cornerRadius = 10;
    [b.heightAnchor constraintEqualToConstant:44].active = YES;
    [b addTarget:self action:@selector(choose:) forControlEvents:UIControlEventTouchUpInside];
    [_rows addObject:b];
    [stack addArrangedSubview:b];
  }
  [self mark];
  for (int i = _accept ? 0 : 1; i < 2; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:i ? @"Cancel" : _accept forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:17 weight:i ? UIFontWeightRegular : UIFontWeightSemibold];
    if (!i) b.backgroundColor = UIColor.systemBlueColor, b.layer.cornerRadius = 12, [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [b.heightAnchor constraintEqualToConstant:i ? 36 : 50].active = YES;
    [b addTarget:self action:i ? @selector(cancel) : @selector(accept) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:b];
  }
  stack.translatesAutoresizingMaskIntoConstraints = _card.translatesAutoresizingMaskIntoConstraints = NO;
  [_card addSubview:stack];
  [back addSubview:_card];
  self.view = back;
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor constraintEqualToAnchor:_card.topAnchor constant:24], [stack.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-16],
    [stack.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:20], [stack.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-20],
    [_card.centerXAnchor constraintEqualToAnchor:back.centerXAnchor], [_card.widthAnchor constraintLessThanOrEqualToConstant:420],
    [_card.bottomAnchor constraintEqualToAnchor:back.safeAreaLayoutGuide.bottomAnchor constant:-8],
  ]];
  NSLayoutConstraint *wide = [_card.widthAnchor constraintEqualToAnchor:back.widthAnchor constant:-16];
  wide.priority = 900;
  wide.active = YES;
}
- (void)mark {
  [_rows enumerateObjectsUsingBlock:^(UIButton *b, NSUInteger i, BOOL *stop) {
    BOOL on = (NSInteger)i == self->_chosen;
    b.layer.borderWidth = on && self->_rows.count > 1 ? 2 : 0;
    b.layer.borderColor = UIColor.systemBlueColor.CGColor;
    b.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
  }];
}
- (void)choose:(UIButton *)b {
  _chosen = (NSInteger)[_rows indexOfObject:b];
  [self mark];
}
- (void)accept { [self end:_chosen]; }
- (void)cancel { [self end:-1]; }
- (void)close {
  if (!_window) return;
  _window.hidden = YES;
  _window = nil;
  if (ApxAppState() == UIApplicationStateInactive) ApxAppForeground();
}
- (void)end:(NSInteger)choice {
  void (^done)(NSInteger) = _done;
  _done = nil;
  [self close];
  if (done) done(choice);
}
- (void)show {
  _window = [[ApxSystemWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _window.rootViewController = self;
  ApxAppResignActive();
  _window.hidden = NO;
}
@end

// ---- One authorization ----
static NSError *failure(ASAuthorizationError code, NSString *why) {
  return [NSError errorWithDomain:ASAuthorizationErrorDomain code:code userInfo:why ? @{NSLocalizedFailureReasonErrorKey : why, NSLocalizedDescriptionKey : [@"The operation couldn’t be completed. " stringByAppendingString:why]} : nil];
}
static BOOL creates(id r) { return [r conformsToProtocol:@protocol(ASAuthorizationPublicKeyCredentialRegistrationRequest)]; }
static BOOL asserts(id r) { return [r conformsToProtocol:@protocol(ASAuthorizationPublicKeyCredentialAssertionRequest)]; }
static BOOL removable(id r) {
  return [r isKindOfClass:ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest.class] || [r isKindOfClass:ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest.class];
}
BOOL ApxPasskeyWanted(NSArray *requests) {
  for (id r in requests) if (creates(r) || asserts(r)) return YES;
  return NO;
}
static BOOL named(NSArray<id<ASAuthorizationPublicKeyCredentialDescriptor>> *list, NSData *identifier) {
  for (id<ASAuthorizationPublicKeyCredentialDescriptor> d in list) if ([d.credentialID isEqual:identifier]) return YES;
  return NO;
}

typedef void (^Done)(id<ASAuthorizationProvider>, id<ASAuthorizationCredential>, NSError *);
// Asks who is there; `next` gets whether it is known, or the request ends.
static void verify(id owner, NSString *preference, Done done, void (^next)(BOOL verified)) {
  if ([preference isEqual:@"discouraged"]) { next(NO); return; }
  ApxBiometricsPrompt(owner, YES, ^(ApxBiometricsResult result) {
    ApxOnMain(^{
      if (result == ApxBiometricsMatch) next(YES);
      else if (result != ApxBiometricsAppCancel) done(nil, nil, failure(ASAuthorizationErrorCanceled, nil));
    });
  });
}
static void create(id owner, ASAuthorizationRequest<ASAuthorizationPublicKeyCredentialRegistrationRequest> *r, Done done) {
  BOOL key = removable(r);
  NSString *party = r.relyingPartyIdentifier;
  verify(owner, key ? r.userVerificationPreference : @"required", done, ^(BOOL verified) {
    NSMutableArray<NSMutableDictionary *> *all = credentials();
    NSArray *excluded = [(id)r excludedCredentials];
    for (NSDictionary *c in all)
      if ([c[@"party"] isEqual:party] && [c[@"removable"] boolValue] == key && named(excluded, c[@"id"])) {
        done(nil, nil, failure(ASAuthorizationErrorMatchedExcludedCredential, @"One of the excluded credentials is on this device."));
        return;
      }
    uint8_t secret[97], identifier[32];
    if (!apx_ec_random(32, 0, secret) || !apx_random_bytes(identifier, key ? 32 : 20)) { done(nil, nil, failure(ASAuthorizationErrorFailed, nil)); return; }
    NSData *name = [NSData dataWithBytes:identifier length:key ? 32 : 20];
    BOOL resident = !key || ![[(ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest *)r residentKeyPreference] isEqual:@"discouraged"];
    // Another of the same user at the same party takes the place of the first: WebAuthn, 6.3.2.
    if (resident) [all filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *c, NSDictionary *b) {
      return !([c[@"party"] isEqual:party] && [c[@"user"] isEqual:r.userID] && [c[@"removable"] boolValue] == key && [c[@"resident"] boolValue]);
    }]];
    NSMutableDictionary *new = [@{@"id" : name, @"party" : party, @"user" : r.userID ?: [NSData data], @"name" : r.name ?: @"", @"display" : r.displayName ?: @"", @"key" : [NSData dataWithBytes:secret length:97],
                      @"count" : @0, @"removable" : @(key), @"resident" : @(resident)} mutableCopy];
    ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput *blob = nil;
    ASAuthorizationPublicKeyCredentialPRFRegistrationOutput *prf = nil;
    if (!key) ApxPasskeyExtendNew(new, (id)r, &blob, &prf);
    [all addObject:new];
    ApxStoreWrite(@"passkeys", all);
    NSData *client = clientData(@"webauthn.create", r.challenge, party);
    NSData *object = attestation(party, Present | (verified ? Verified : 0) | (key ? 0 : CanBackUp | BackedUp), name, secret);
    Class provider = key ? ASAuthorizationSecurityKeyPublicKeyCredentialProvider.class : ASAuthorizationPlatformPublicKeyCredentialProvider.class;
    Class made = key ? ASAuthorizationSecurityKeyPublicKeyCredentialRegistration.class : ASAuthorizationPlatformPublicKeyCredentialRegistration.class;
    id credential = [[made alloc] _initApx:name client:client object:object];
    if (!key) ((ASAuthorizationPlatformPublicKeyCredentialRegistration *)credential)->_largeBlob = blob, ((ASAuthorizationPlatformPublicKeyCredentialRegistration *)credential)->_prf = prf;
    done([[provider alloc] initWithRelyingPartyIdentifier:party], credential, nil);
  });
}
static void sign(id owner, ASAuthorizationRequest<ASAuthorizationPublicKeyCredentialAssertionRequest> *r, NSData *identifier, Done done) {
  BOOL key = removable(r);
  NSString *party = r.relyingPartyIdentifier;
  verify(owner, key ? r.userVerificationPreference : @"required", done, ^(BOOL verified) {
    NSMutableArray<NSMutableDictionary *> *all = credentials();
    for (NSMutableDictionary *c in all) {
      if (![c[@"id"] isEqual:identifier]) continue;
      uint32_t count = key ? [c[@"count"] unsignedIntValue] + 1 : 0;
      c[@"count"] = @(count);
      ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput *blob = nil;
      ASAuthorizationPublicKeyCredentialPRFAssertionOutput *prf = nil;
      if (key || ApxPasskeyExtend(c, (id)r, &blob, &prf)) ApxStoreWrite(@"passkeys", all);
      NSData *client = clientData(@"webauthn.get", r.challenge, party);
      NSData *data = authenticatorData(party, Present | (verified ? Verified : 0) | (key ? 0 : CanBackUp | BackedUp), count);
      NSMutableData *signed_ = [data mutableCopy];
      [signed_ appendData:sha256(client)];
      uint8_t raw[64], der[80];
      size_t n = apx_ec_sign(32, span(c[@"key"]), span(sha256(signed_)), raw) ? apx_ec_signature_der((ApxBytes){raw, 64}, 1, 32, der, sizeof der) : 0;
      if (!n) break;
      Class provider = key ? ASAuthorizationSecurityKeyPublicKeyCredentialProvider.class : ASAuthorizationPlatformPublicKeyCredentialProvider.class;
      Class made = key ? ASAuthorizationSecurityKeyPublicKeyCredentialAssertion.class : ASAuthorizationPlatformPublicKeyCredentialAssertion.class;
      id credential = [[made alloc] _initApx:identifier client:client data:data user:c[@"user"] signature:[NSData dataWithBytes:der length:n]];
      if (!key) ((ASAuthorizationPlatformPublicKeyCredentialAssertion *)credential)->_largeBlob = blob, ((ASAuthorizationPlatformPublicKeyCredentialAssertion *)credential)->_prf = prf;
      done([[provider alloc] initWithRelyingPartyIdentifier:party], credential, nil);
      return;
    }
    done(nil, nil, failure(ASAuthorizationErrorFailed, nil));
  });
}

void (^ApxPasskeyPerform(NSArray<ASAuthorizationRequest *> *requests, BOOL silent, Done answer))(void) {
  __block BOOL over = NO;
  ApxPasskeySheet *sheet = [ApxPasskeySheet new];
  id owner = sheet;  // of the prompts; the sheet lets go of its block when it ends
  Done done = ^(id provider, id credential, NSError *error) {
    if (over) return;
    over = YES;
    answer(provider, credential, error);
  };
  ApxOnMain(^{
    if (over) return;
    // One that makes a credential is alone in practice; of those that ask for one, whichever has a credential is offered.
    ASAuthorizationRequest *making = nil;
    NSMutableArray *choices = [NSMutableArray array], *rows = [NSMutableArray array];
    NSString *party = nil;
    BOOL key = NO;
    for (id r in requests) {
      if (!creates(r) && !asserts(r)) continue;
      if (!party) party = [r relyingPartyIdentifier], key = removable(r);
      if (creates(r)) { making = r; break; }
      NSArray *allowed = [r allowedCredentials];
      for (NSDictionary *c in credentials()) {
        if (![c[@"party"] isEqual:[r relyingPartyIdentifier]] || [c[@"removable"] boolValue] != removable(r)) continue;
        if (allowed.count ? !named(allowed, c[@"id"]) : ![c[@"resident"] boolValue]) continue;
        [choices addObject:@[ r, c[@"id"] ]];
        [rows addObject:c[@"name"]];
      }
    }
    if (!party.length) { done(nil, nil, failure(ASAuthorizationErrorFailed, @"The relying party has no identifier.")); return; }
    if (making) {
      ASAuthorizationRequest<ASAuthorizationPublicKeyCredentialRegistrationRequest> *r = (id)making;
      key = removable(r);
      party = r.relyingPartyIdentifier;
      if (key) {
        BOOL known = NO;
        for (ASAuthorizationPublicKeyCredentialParameters *p in [(id)r credentialParameters]) known |= p.algorithm == ASCOSEAlgorithmIdentifierES256;
        if (!known) { done(nil, nil, failure(ASAuthorizationErrorFailed, @"No supported algorithm is among the request's.")); return; }
      }
      sheet->_heading = key ? @"Use a Security Key?" : @"Create a Passkey?";
      sheet->_text = [NSString stringWithFormat:key ? @"“%@” will be registered with a security key for %@. It is a stand-in, kept in this app’s data."
                                                    : @"A passkey for “%@” will be saved for %@, in this app’s data.", r.name, party];
      sheet->_choices = @[];
      sheet->_accept = key ? @"Touch Security Key" : @"Continue";
      sheet->_done = ^(NSInteger choice) {
        if (choice < 0) done(nil, nil, failure(ASAuthorizationErrorCanceled, nil));
        else create(owner, r, done);
      };
    } else {
      if (!choices.count && silent) { done(nil, nil, failure(ASAuthorizationErrorCanceled, @"No credentials available for login.")); return; }
      sheet->_heading = @"Sign In";
      sheet->_text = [NSString stringWithFormat:!choices.count ? @"There is no passkey for %@ in this app’s data." : key ? @"Use a security key for %@?" : @"Use a passkey for %@?", party];
      sheet->_choices = rows;
      sheet->_accept = !choices.count ? nil : key ? @"Touch Security Key" : @"Continue";
      sheet->_done = ^(NSInteger choice) {
        if (choice < 0) done(nil, nil, failure(ASAuthorizationErrorCanceled, nil));
        else sign(owner, choices[choice][0], choices[choice][1], done);
      };
    }
    [sheet show];
  });
  return ^{
    ApxOnMain(^{
      over = YES;
      sheet->_done = nil;
      [sheet close];
      ApxBiometricsWithdraw(sheet);
    });
  };
}
