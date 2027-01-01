// The extensions that Wallet asks, passes that are shared or have a balance, and the rest of the library. There is no Wallet: the control command
// `wallet` asks the extensions in its place, inside the app's process, as extensions have none of their own here.
// UNDOCUMENTED: the texts of the kinds of balance and of the domain of a car's errors; that a permission to add passes is one of the service "wallet".
#import <PassKit/PassKit.h>
#import "ApxSystem_Private.h"
#include <dlfcn.h>
#include <objc/runtime.h>

NSArray<NSData *> *ApxPassesIn(NSData *archive);  // Passes.m
PKStoredValuePassBalanceType const PKStoredValuePassBalanceTypeCash = @"cash";
PKStoredValuePassBalanceType const PKStoredValuePassBalanceTypeLoyaltyPoints = @"loyaltyPoints";
NSErrorDomain const PKShareSecureElementPassErrorDomain = @"PKShareSecureElementPassErrorDomain";
NSErrorDomain const PKVehicleConnectionErrorDomain = @"PKVehicleConnectionErrorDomain";

static NSError *noChip(void) {
  apx_gap("PassKit: a card cannot be added, as there is no chip to hold it");
  return [NSError errorWithDomain:PKAddSecureElementPassErrorDomain code:PKAddSecureElementPassDeviceNotSupportedError userInfo:nil];
}

// ---- A bank's cards ----
@implementation PKIssuerProvisioningExtensionStatus
@end
@interface PKIssuerProvisioningExtensionPassEntry ()
- (instancetype)_initApx:(NSString *)identifier title:(NSString *)title art:(CGImageRef)art;
@end
@implementation PKIssuerProvisioningExtensionPassEntry {
 @package
  CGImageRef _art;
}
- (instancetype)_initApx:(NSString *)identifier title:(NSString *)title art:(CGImageRef)art {
  if ((self = [super init])) _identifier = [identifier copy], _title = [title copy], _art = CGImageRetain(art);
  return self;
}
- (CGImageRef)art { return _art; }
- (void)dealloc { CGImageRelease(_art); }
@end
@implementation PKIssuerProvisioningExtensionPaymentPassEntry
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title art:(CGImageRef)art addRequestConfiguration:(PKAddPaymentPassRequestConfiguration *)configuration {
  if (!identifier.length || !title.length || !art || !configuration || !(self = [super _initApx:identifier title:title art:art])) return nil;
  _addRequestConfiguration = configuration;
  return self;
}
@end
@implementation PKIssuerProvisioningExtensionHandler  // what a subclass does not say: it has nothing to offer
- (void)statusWithCompletion:(void (^)(PKIssuerProvisioningExtensionStatus *))completion { completion([PKIssuerProvisioningExtensionStatus new]); }
- (void)passEntriesWithCompletion:(void (^)(NSArray<PKIssuerProvisioningExtensionPassEntry *> *))completion { completion(@[]); }
- (void)remotePassEntriesWithCompletion:(void (^)(NSArray<PKIssuerProvisioningExtensionPassEntry *> *))completion { completion(@[]); }
- (void)generateAddPaymentPassRequestForPassEntryWithIdentifier:(NSString *)identifier configuration:(PKAddPaymentPassRequestConfiguration *)configuration
                                               certificateChain:(NSArray<NSData *> *)certificates nonce:(NSData *)nonce nonceSignature:(NSData *)signature
                                              completionHandler:(void (^)(PKAddPaymentPassRequest *))completion { completion(nil); }
@end

// ---- Codes ----
@interface PKBarcodeEventConfigurationRequest ()
@property (nonatomic, readwrite) NSString *deviceAccountIdentifier;
@property (nonatomic, readwrite) NSData *configurationData;
@property (nonatomic, readwrite) PKBarcodeEventConfigurationDataType configurationDataType;
@end
@implementation PKBarcodeEventConfigurationRequest
@end
@interface PKBarcodeEventMetadataRequest ()
@property (nonatomic, copy, readwrite) NSString *deviceAccountIdentifier, *lastUsedBarcodeIdentifier;
@end
@implementation PKBarcodeEventMetadataRequest
@end
@implementation PKBarcodeEventMetadataResponse
- (instancetype)initWithPaymentInformation:(NSData *)information {
  if ((self = [super init])) _paymentInformation = [information copy];
  return self;
}
@end
@interface PKBarcodeEventSignatureRequest ()
@property (nonatomic, copy, readwrite) NSString *deviceAccountIdentifier, *transactionIdentifier, *barcodeIdentifier, *rawMerchantName, *merchantName, *currencyCode, *transactionStatus;
@property (nonatomic, strong, readwrite) NSDate *transactionDate;
@property (nonatomic, strong, readwrite) NSNumber *amount;
@property (nonatomic, copy, readwrite) NSData *partialSignature;
@end
@implementation PKBarcodeEventSignatureRequest
@end
@implementation PKBarcodeEventSignatureResponse
- (instancetype)initWithSignedData:(NSData *)data {
  if ((self = [super init])) _signedData = [data copy];
  return self;
}
@end
@implementation PKPaymentInformationEventExtension
@end

// ---- Balances ----
@implementation PKStoredValuePassBalance
- (BOOL)isEqualToBalance:(PKStoredValuePassBalance *)o {
  return o && [_balanceType isEqual:o.balanceType] && [_amount isEqual:o.amount] && (_currencyCode == o.currencyCode || [_currencyCode isEqual:o.currencyCode]) &&
         (_expiryDate == o.expiryDate || [_expiryDate isEqual:o.expiryDate]);
}
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[PKStoredValuePassBalance class]] && [self isEqualToBalance:o]; }
- (NSUInteger)hash { return _amount.hash; }
@end
@implementation PKStoredValuePassProperties
+ (instancetype)passPropertiesForPass:(PKPass *)pass { return nil; }  // of a card in the chip only
@end
@implementation PKTransitPassProperties
@end
@implementation PKSuicaPassProperties
@end

// ---- Describing a pass of the chip ----
@implementation PKAddPassMetadataPreview
- (instancetype)initWithPassThumbnail:(CGImageRef)thumbnail localizedDescription:(NSString *)description {
  if ((self = [super init])) _passThumbnailImage = CGImageRetain(thumbnail), _localizedDescription = [description copy];
  return self;
}
- (void)dealloc { CGImageRelease(_passThumbnailImage); }
@end
@implementation PKShareablePassMetadataPreview
- (instancetype)initWithTemplateIdentifier:(NSString *)identifier {
  if ((self = [super initWithPassThumbnail:NULL localizedDescription:nil])) _provisioningTemplateIdentifier = [identifier copy];
  return self;
}
@end
@implementation PKShareablePassMetadata
- (instancetype)_initApx:(NSString *)credential sharing:(NSString *)sharing preview:(PKShareablePassMetadataPreview *)preview {
  if (!credential || !sharing || !preview || !(self = [super init])) return nil;
  _credentialIdentifier = [credential copy], _sharingInstanceIdentifier = [sharing copy], _preview = preview;
  _cardTemplateIdentifier = _cardConfigurationIdentifier = _accountHash = _relyingPartyIdentifier = _serverEnvironmentIdentifier = @"";
  return self;
}
- (instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credential sharingInstanceIdentifier:(NSString *)sharing
                                  cardTemplateIdentifier:(NSString *)template preview:(PKShareablePassMetadataPreview *)preview {
  if ((self = [self _initApx:credential sharing:sharing preview:preview])) _cardTemplateIdentifier = [template copy];
  return self;
}
- (instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credential sharingInstanceIdentifier:(NSString *)sharing
                             cardConfigurationIdentifier:(NSString *)configuration preview:(PKShareablePassMetadataPreview *)preview {
  if ((self = [self _initApx:credential sharing:sharing preview:preview])) _cardConfigurationIdentifier = [configuration copy];
  return self;
}
static PKShareablePassMetadataPreview *shown(CGImageRef image, NSString *owner, NSString *description) {
  PKShareablePassMetadataPreview *p = [[PKShareablePassMetadataPreview alloc] initWithPassThumbnail:image localizedDescription:description];
  p.ownerDisplayName = owner;
  return p;
}
- (instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credential cardConfigurationIdentifier:(NSString *)configuration sharingInstanceIdentifier:(NSString *)sharing
                                      passThumbnailImage:(CGImageRef)image ownerDisplayName:(NSString *)owner localizedDescription:(NSString *)description {
  return [self initWithProvisioningCredentialIdentifier:credential sharingInstanceIdentifier:sharing cardConfigurationIdentifier:configuration preview:shown(image, owner, description)];
}
- (instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credential sharingInstanceIdentifier:(NSString *)sharing passThumbnailImage:(CGImageRef)image
                                        ownerDisplayName:(NSString *)owner localizedDescription:(NSString *)description accountHash:(NSString *)hash
                                      templateIdentifier:(NSString *)template relyingPartyIdentifier:(NSString *)party requiresUnifiedAccessCapableDevice:(BOOL)unified {
  if (!(self = [self initWithProvisioningCredentialIdentifier:credential sharingInstanceIdentifier:sharing cardTemplateIdentifier:template
                                                      preview:shown(image, owner, description)])) return nil;
  _accountHash = hash, _relyingPartyIdentifier = party, _requiresUnifiedAccessCapableDevice = unified;
  return self;
}
- (NSString *)templateIdentifier { return _cardTemplateIdentifier; }
- (CGImageRef)passThumbnailImage { return _preview.passThumbnailImage; }
- (NSString *)localizedDescription { return _preview.localizedDescription; }
- (NSString *)ownerDisplayName { return _preview.ownerDisplayName; }
@end
@implementation PKAddShareablePassConfiguration
+ (void)configurationForPassMetadata:(NSArray *)metadata primaryAction:(PKAddShareablePassConfigurationPrimaryAction)action
                          completion:(void (^)(PKAddShareablePassConfiguration *, NSError *))completion {
  NSError *error = noChip();
  ApxOnMain(^{ completion(nil, error); });
}
+ (void)configurationForPassMetadata:(NSArray *)metadata provisioningPolicyIdentifier:(NSString *)policy primaryAction:(PKAddShareablePassConfigurationPrimaryAction)action
                          completion:(void (^)(PKAddShareablePassConfiguration *, NSError *))completion {
  [self configurationForPassMetadata:metadata primaryAction:action completion:completion];
}
@end
@implementation PKIdentityDocumentMetadata
- (instancetype)_initApx:(NSString *)credential sharing:(NSString *)sharing template:(NSString *)template configuration:(NSString *)configuration country:(NSString *)country
                    type:(PKAddIdentityDocumentType)type {
  if (!credential || !sharing || !(self = [super init])) return nil;
  _credentialIdentifier = [credential copy], _sharingInstanceIdentifier = [sharing copy], _cardTemplateIdentifier = [template copy] ?: @"";
  _cardConfigurationIdentifier = [configuration copy] ?: @"", _issuingCountryCode = [country copy], _documentType = type, _serverEnvironmentIdentifier = @"";
  return self;
}
@end
@implementation PKAddIdentityDocumentMetadata
- (instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credential sharingInstanceIdentifier:(NSString *)sharing cardTemplateIdentifier:(NSString *)template
                                      issuingCountryCode:(NSString *)country documentType:(PKAddIdentityDocumentType)type preview:(PKAddPassMetadataPreview *)preview {
  if ((self = [super _initApx:credential sharing:sharing template:template configuration:nil country:country type:type])) _preview = preview;
  return self;
}
@end
@implementation PKJapanIndividualNumberCardMetadata
- (instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credential sharingInstanceIdentifier:(NSString *)sharing cardTemplateIdentifier:(NSString *)template
                                                 preview:(PKAddPassMetadataPreview *)preview {
  if ((self = [super _initApx:credential sharing:sharing template:template configuration:nil country:@"JP" type:PKAddIdentityDocumentTypeIDCard])) _preview = preview;
  return self;
}
- (instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credential sharingInstanceIdentifier:(NSString *)sharing cardConfigurationIdentifier:(NSString *)configuration
                                                 preview:(PKAddPassMetadataPreview *)preview {
  if ((self = [super _initApx:credential sharing:sharing template:nil configuration:configuration country:@"JP" type:PKAddIdentityDocumentTypeIDCard])) _preview = preview;
  return self;
}
@end
@implementation PKAddIdentityDocumentConfiguration
+ (void)configurationForMetadata:(PKIdentityDocumentMetadata *)metadata completion:(void (^)(PKAddIdentityDocumentConfiguration *, NSError *))completion {
  NSError *error = noChip();
  ApxOnMain(^{ completion(nil, error); });
}
@end
@implementation PKShareSecureElementPassViewController
- (instancetype)initWithSecureElementPass:(PKSecureElementPass *)pass delegate:(id<PKShareSecureElementPassViewControllerDelegate>)delegate {
  if (!pass || !(self = [super initWithNibName:nil bundle:nil])) return nil;
  _delegate = delegate;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak PKShareSecureElementPassViewController *weak = self;
  ApxPlaceholder(self, @"Wallet", @"Cancel", nil, @"This device cannot hold a card.", ^{
    [weak.delegate shareSecureElementPassViewController:weak didFinishWithResult:PKShareSecureElementPassResultFailed];
  });
}
@end

// ---- A car ----
@implementation PKVehicleConnectionSession
static NSError *noCar(PKVehicleConnectionErrorCode code) { return [NSError errorWithDomain:PKVehicleConnectionErrorDomain code:code userInfo:nil]; }
+ (void)sessionForPass:(PKSecureElementPass *)pass delegate:(id<PKVehicleConnectionDelegate>)delegate completion:(void (^)(PKVehicleConnectionSession *, NSError *))completion {
  ApxOnMain(^{ completion(nil, noCar(PKVehicleConnectionErrorCodeSessionUnableToStart)); });
}
- (PKVehicleConnectionSessionConnectionState)connectionStatus { return PKVehicleConnectionSessionConnectionStateDisconnected; }
- (BOOL)sendData:(NSData *)data error:(NSError **)error {
  if (error) *error = noCar(PKVehicleConnectionErrorCodeSessionNotActive);
  return NO;
}
- (void)invalidate {}
@end

// ---- The library ----
@implementation PKPassLibrary (ApxMore)
- (PKPassLibraryAuthorizationStatus)authorizationStatusForCapability:(PKPassLibraryCapability)capability {
  NSInteger answer = ApxPermission(@"wallet");
  return answer > 0 ? PKPassLibraryAuthorizationStatusAuthorized : answer < 0 ? PKPassLibraryAuthorizationStatusDenied : PKPassLibraryAuthorizationStatusNotDetermined;
}
- (void)requestAuthorizationForCapability:(PKPassLibraryCapability)capability completion:(void (^)(PKPassLibraryAuthorizationStatus))completion {
  ApxPermissionAskSimple(@"wallet", nil, @"Add Passes to Wallet", ^(NSInteger answer) { completion([self authorizationStatusForCapability:capability]); });
}
- (void)addPassesWithData:(NSArray<NSData *> *)all completionHandler:(void (^)(PKPassLibraryAddPassesStatus))completion {
  NSMutableArray *passes = [NSMutableArray array];
  for (NSData *data in all) {
    PKPass *pass = [[PKPass alloc] initWithData:data error:NULL];
    if (pass) [passes addObject:pass];
  }
  if (passes.count) return [self addPasses:passes withCompletionHandler:completion];
  if (completion) ApxOnMain(^{ completion(PKPassLibraryDidCancelAddPasses); });  // UNDOCUMENTED: what is said when there is no pass in it
}
- (void)addPassesFromArchiveWithData:(NSData *)archive completionHandler:(void (^)(PKPassLibraryAddPassesStatus))completion {
  [self addPassesWithData:ApxPassesIn(archive) completionHandler:completion];
}
- (void)addPassesFromArchiveAtFileURL:(NSURL *)url completionHandler:(void (^)(PKPassLibraryAddPassesStatus))completion {
  [self addPassesFromArchiveWithData:url ? [NSData dataWithContentsOfURL:url] : nil completionHandler:completion];
}
- (NSSet<PKSecureElementPass *> *)passesWithReaderIdentifier:(NSString *)identifier { return [NSSet set]; }
- (void)openPaymentSetupWithMerchantIdentifier:(NSString *)identifier { [self openPaymentSetup]; }
static NSError *noCard(void) { return [NSError errorWithDomain:PKPassKitErrorDomain code:PKNotEntitledError userInfo:nil]; }
- (void)serviceProviderDataForSecureElementPass:(PKSecureElementPass *)pass completion:(void (^)(NSData *, NSError *))completion {
  ApxOnMain(^{ completion(nil, noCard()); });
}
- (void)encryptedServiceProviderDataForSecureElementPass:(PKSecureElementPass *)pass completion:(void (^)(NSDictionary *, NSError *))completion {
  ApxOnMain(^{ completion(nil, noCard()); });
}
- (void)signData:(NSData *)data withSecureElementPass:(PKSecureElementPass *)pass completion:(void (^)(NSData *, NSData *, NSError *))completion {
  ApxOnMain(^{ completion(nil, nil, noCard()); });
}
@end

// ---- Wallet's side ----
// The principal object of the first extension of the app whose class passes `fits`. It is kept, as the system keeps one that it has just asked.
static NSMutableDictionary<NSString *, NSBundle *> *gExtensions;
NSBundle *ApxExtensionBundle(NSString *key) { return gExtensions[key]; }
id ApxExtensionPrincipal(NSString *key, BOOL (^fits)(Class)) {
  static NSMutableDictionary *found;
  if (!found) found = [NSMutableDictionary dictionary], gExtensions = [NSMutableDictionary dictionary];
  if (found[key]) return found[key];
  NSString *folder = [[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:@"PlugIns"];
  for (NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
    NSBundle *bundle = [name.pathExtension isEqual:@"appex"] ? [NSBundle bundleWithPath:[folder stringByAppendingPathComponent:name]] : nil;
    NSDictionary *about = bundle.infoDictionary[@"NSExtension"];
    NSString *class = [about isKindOfClass:[NSDictionary class]] ? about[@"NSExtensionPrincipalClass"] : nil, *program = bundle.infoDictionary[@"CFBundleExecutable"];
    if (![class isKindOfClass:[NSString class]]) continue;
    // UNDOCUMENTED here: the names of the extension points. So the class decides, once its code is loaded.
    if (!NSClassFromString(class) && [program isKindOfClass:[NSString class]] && program.length)
      dlopen([bundle.bundlePath stringByAppendingPathComponent:program].fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    Class c = NSClassFromString(class);
    if (!c || !fits(c)) continue;
    gExtensions[key] = bundle;
    return found[key] = [[c alloc] init];
  }
  return nil;
}
// Runs the loop until the extension has answered: 20 s at most (UNDOCUMENTED: how long the system waits).
BOOL ApxExtensionAnswered(void (^ask)(dispatch_block_t done)) {
  __block _Atomic BOOL over = NO;
  ask(^{ over = YES; });
  for (double until = apx_now() + 20; !over && apx_now() < until;)
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  return over;
}
static NSData *noise(NSUInteger length) {
  NSMutableData *d = [NSMutableData dataWithLength:length];
  arc4random_buf(d.mutableBytes, length);
  return d;
}
static NSString *hex(NSData *d) {
  NSMutableString *s = [NSMutableString string];
  for (NSUInteger i = 0; i < MIN(d.length, 64); i++) [s appendFormat:@"%02x", ((const uint8_t *)d.bytes)[i]];
  return s;
}
static NSString *json(NSDictionary *d) {
  return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:NULL] encoding:NSUTF8StringEncoding];
}
static NSString *const kUsage = @"error: wallet cards | wallet add ID | wallet code configure|info [LAST]|sign AMOUNT CURRENCY MERCHANT";
static NSString *const kSilent = @"error: the extension did not answer";

static NSString *cards(NSArray<NSString *> *words) {
  PKIssuerProvisioningExtensionHandler *handler = ApxExtensionPrincipal(@"issuer", ^(Class c) { return [c isSubclassOfClass:[PKIssuerProvisioningExtensionHandler class]]; });
  if (!handler) return @"error: the app has no extension of a bank";
  __block PKIssuerProvisioningExtensionStatus *status;
  __block NSArray<PKIssuerProvisioningExtensionPassEntry *> *here, *remote;
  if (!ApxExtensionAnswered(^(dispatch_block_t done) { [handler statusWithCompletion:^(PKIssuerProvisioningExtensionStatus *s) { status = s, done(); }]; })) return kSilent;
  if (status.passEntriesAvailable && !ApxExtensionAnswered(^(dispatch_block_t done) { [handler passEntriesWithCompletion:^(NSArray *all) { here = all, done(); }]; })) return kSilent;
  if (status.remotePassEntriesAvailable && !ApxExtensionAnswered(^(dispatch_block_t done) { [handler remotePassEntriesWithCompletion:^(NSArray *all) { remote = all, done(); }]; })) return kSilent;
  if ([words[0] isEqual:@"cards"]) {
    NSArray *(^told)(NSArray *) = ^(NSArray<PKIssuerProvisioningExtensionPassEntry *> *all) {
      NSMutableArray *some = [NSMutableArray array];
      for (PKIssuerProvisioningExtensionPassEntry *e in all) [some addObject:@{@"id" : e.identifier ?: @"", @"title" : e.title ?: @""}];
      return some;
    };
    return json(@{@"authentication" : @(status.requiresAuthentication), @"cards" : told(here), @"watch" : told(remote)});
  }
  if (words.count != 2) return kUsage;
  for (PKIssuerProvisioningExtensionPaymentPassEntry *e in [here ?: @[] arrayByAddingObjectsFromArray:remote ?: @[]]) {
    if (![e.identifier isEqual:words[1]] || ![e isKindOfClass:[PKIssuerProvisioningExtensionPaymentPassEntry class]]) continue;
    __block PKAddPaymentPassRequest *request;
    // The certificates and the signature are noise: a server that checks them refuses, as it should.
    if (!ApxExtensionAnswered(^(dispatch_block_t done) {
          [handler generateAddPaymentPassRequestForPassEntryWithIdentifier:e.identifier configuration:e.addRequestConfiguration certificateChain:@[ noise(600), noise(600) ]
              nonce:noise(4) nonceSignature:noise(64) completionHandler:^(PKAddPaymentPassRequest *r) { request = r, done(); }];
        })) return kSilent;
    (void)noChip();
    return request ? json(@{@"encryptedPassData" : @(request.encryptedPassData.length), @"activationData" : @(request.activationData.length),
                            @"ephemeralPublicKey" : @(request.ephemeralPublicKey.length), @"wrappedKey" : @(request.wrappedKey.length)})
                   : @"error: the extension gave no request";
  }
  return @"error: the extension offers no such card";
}
static NSString *code(NSArray<NSString *> *words) {
  id<PKPaymentInformationRequestHandling> handler = ApxExtensionPrincipal(@"code", ^(Class c) { return (BOOL)(class_conformsToProtocol(c, @protocol(PKPaymentInformationRequestHandling)) ||
                                                                                                    [c instancesRespondToSelector:@selector(handleSignatureRequest:completion:)]); });
  if (!handler) return @"error: the app has no extension for codes";
  static NSString *const account = @"apx-account";
  NSString *what = words.count > 1 ? words[1] : @"";
  if ([what isEqual:@"configure"]) {
    PKBarcodeEventConfigurationRequest *r = [PKBarcodeEventConfigurationRequest new];
    r.deviceAccountIdentifier = account, r.configurationData = noise(32), r.configurationDataType = PKBarcodeEventConfigurationDataTypeSigningKeyMaterial;
    return ApxExtensionAnswered(^(dispatch_block_t done) { [handler handleConfigurationRequest:r completion:done]; }) ? @"ok" : kSilent;
  }
  if ([what isEqual:@"info"]) {
    PKBarcodeEventMetadataRequest *r = [PKBarcodeEventMetadataRequest new];
    r.deviceAccountIdentifier = account, r.lastUsedBarcodeIdentifier = words.count > 2 ? words[2] : @"";
    __block PKBarcodeEventMetadataResponse *got;
    if (!ApxExtensionAnswered(^(dispatch_block_t done) { [handler handleInformationRequest:r completion:^(PKBarcodeEventMetadataResponse *a) { got = a, done(); }]; })) return kSilent;
    return json(@{@"paymentInformation" : hex(got.paymentInformation)});
  }
  if ([what isEqual:@"sign"] && words.count >= 5) {
    PKBarcodeEventSignatureRequest *r = [PKBarcodeEventSignatureRequest new];
    NSDecimalNumber *amount = [NSDecimalNumber decimalNumberWithString:words[2]];
    if ([amount isEqual:NSDecimalNumber.notANumber]) return @"error: AMOUNT is a number";
    NSString *merchant = [[words subarrayWithRange:NSMakeRange(4, words.count - 4)] componentsJoinedByString:@" "];
    r.deviceAccountIdentifier = account, r.transactionIdentifier = [NSUUID UUID].UUIDString, r.barcodeIdentifier = @"apx-code", r.transactionStatus = @"approved";
    r.merchantName = r.rawMerchantName = merchant, r.amount = amount, r.currencyCode = words[3], r.transactionDate = [NSDate date], r.partialSignature = noise(64);
    __block PKBarcodeEventSignatureResponse *got;
    if (!ApxExtensionAnswered(^(dispatch_block_t done) { [handler handleSignatureRequest:r completion:^(PKBarcodeEventSignatureResponse *a) { got = a, done(); }]; })) return kSilent;
    return json(@{@"signedData" : hex(got.signedData)});
  }
  return kUsage;
}
char *ApxWalletCommand(int argc, char **argv) {
  NSMutableArray<NSString *> *words = [NSMutableArray array];
  for (int i = 1; i < argc; i++) [words addObject:@(argv[i]) ?: @""];
  NSString *answer = kUsage;
  if ([words.firstObject isEqual:@"cards"] || [words.firstObject isEqual:@"add"]) answer = cards(words);
  else if ([words.firstObject isEqual:@"code"]) answer = code(words);
  return strdup(answer.UTF8String);
}
