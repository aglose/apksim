#import "Check.h"
#include <CommonCrypto/CommonDigest.h>
#include <CommonCrypto/CommonHMAC.h>
#import <AuthenticationServices/AuthenticationServices.h>
#import <FileProvider/FileProvider.h>
#import <HomeKit/HomeKit.h>
#import <PassKit/PassKit.h>

// ---- File provider domains ----
static NSArray<NSFileProviderDomain *> *domains(void) {
  __block NSArray *found;
  [NSFileProviderManager getDomainsWithCompletionHandler:^(NSArray *all, NSError *e) { found = all; }];
  waits(^{ return (BOOL)(found != nil); });
  return found;
}
static NSError *after(void (^call)(void (^done)(NSError *))) {
  __block BOOL over = NO;
  __block NSError *error;
  call(^(NSError *e) { error = e, over = YES; });
  if (!waits(^{ return over; })) error = [NSError errorWithDomain:@"no answer" code:0 userInfo:nil];
  return error;
}
void checkDomains(void) {
  NSFileProviderDomain *work = [[NSFileProviderDomain alloc] initWithIdentifier:@"work/1" displayName:@"Work"];
  NSFileProviderDomain *home = [[NSFileProviderDomain alloc] initWithIdentifier:@"home" displayName:@"Home" pathRelativeToDocumentStorage:@"home"];
  CHECK(work.replicated && !home.replicated && work.userEnabled);
  work.userInfo = @{@"a" : @1};
  SAME(after(^(void (^done)(NSError *)) { [NSFileProviderManager addDomain:work completionHandler:done]; }), nil);
  SAME(after(^(void (^done)(NSError *)) { [NSFileProviderManager addDomain:home completionHandler:done]; }), nil);
  SAME([domains() valueForKey:@"identifier"], (@[ @"home", @"work/1" ]));
  SAME(domains().lastObject.userInfo, @{@"a" : @1});
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:work];
  SAME(after(^(void (^done)(NSError *)) { [m disconnectWithReason:@"signed out" options:0 completionHandler:done]; }), nil);
  CHECK(domains().lastObject.disconnected && work.disconnected);
  SAME(after(^(void (^done)(NSError *)) { [m signalEnumeratorForContainerItemIdentifier:NSFileProviderRootContainerItemIdentifier completionHandler:done]; }), nil);
  NSError *none = after(^(void (^done)(NSError *)) { [m evictItemWithIdentifier:@"x" completionHandler:done]; });
  CHECK([none.domain isEqual:NSFileProviderErrorDomain] && none.code == NSFileProviderErrorNoSuchItem);
  NSURL *temporary = [m temporaryDirectoryURLWithError:NULL];
  CHECK([temporary checkResourceIsReachableAndReturnError:NULL] && [temporary.path hasPrefix:m.documentStorageURL.path]);
  SAME(after(^(void (^done)(NSError *)) { [NSFileProviderManager removeDomain:work completionHandler:done]; }), nil);
  CHECK(after(^(void (^done)(NSError *)) { [NSFileProviderManager removeDomain:work completionHandler:done]; }).code == NSFileProviderErrorProviderDomainNotFound);
  SAME(after(^(void (^done)(NSError *)) { [NSFileProviderManager removeAllDomainsWithCompletionHandler:done]; }), nil);
  CHECK(domains().count == 0);
  NSString *no = nil;
  SAME([[NSFileProviderDomain alloc] initWithIdentifier:@"bare" displayName:no].displayName, @"");
  CHECK(after(^(void (^done)(NSError *)) { [NSFileProviderManager addDomain:[[NSFileProviderDomain alloc] initWithIdentifier:no displayName:@"x"] completionHandler:done]; }) != nil);
  CHECK(NSFileProviderInitialPageSortedByName.length && ![NSFileProviderInitialPageSortedByName isEqual:NSFileProviderInitialPageSortedByDate]);
  CHECK([[NSFileProviderExtension new] URLForItemWithPersistentIdentifier:@"x"] == nil);
}

// ---- Home ----
// The codes of Matter. The first two are the example of the published specification: discriminator 3840, passcode 20202021.
static void setupCodes(void) {
  NSError *error = nil;
  MTRSetupPayload *p = [[MTRSetupPayload alloc] initWithPayload:@"34970112332"];
  CHECK(p.hasShortDiscriminator && p.discriminator.intValue == 0xf && p.setupPasscode.intValue == 20202021 && p.rendezvousInformation == nil);
  SAME([[MTRSetupPayload alloc] initWithPayload:@"3497-011-2332"], p);
  SAME(p.manualEntryCode, @"34970112332");
  SAME([p qrCodeString:&error], nil);  // half a discriminator is not enough for one
  CHECK(error.domain == MTRErrorDomain && error.code == MTRErrorCodeInvalidArgument);
  p = [MTROnboardingPayloadParser setupPayloadForOnboardingPayload:@"MT:Y.K9042C00KA0648G00" error:&error];
  CHECK(p.vendorID.intValue == 0xfff1 && p.productID.intValue == 0x8000 && p.discriminator.intValue == 3840 && p.setUpPINCode.intValue == 20202021);
  CHECK(p.commissioningFlow == MTRCommissioningFlowStandard && p.discoveryCapabilities == MTRDiscoveryCapabilitiesBLE && !p.isConcatenated);
  SAME(p.qrCodeString, @"MT:Y.K9042C00KA0648G00");
  SAME(p.manualEntryCode, @"34970112332");

  // What the maker adds, a serial number, and the long manual code
  p.serialNumber = @"SN-7";
  [p addOrReplaceVendorElement:[[MTROptionalQRCodeInfo alloc] initWithTag:@0x81 stringValue:@"blå"]];
  [p addOrReplaceVendorElement:[[MTROptionalQRCodeInfo alloc] initWithTag:@0x80 int32Value:-5]];
  p.commissioningFlow = MTRCommissioningFlowCustom;
  MTRSetupPayload *back = [[MTRSetupPayload alloc] initWithPayload:p.qrCodeString];
  SAME(back, p);
  CHECK([back vendorElementWithTag:@0x80].integerValue.intValue == -5 && back.vendorElements.count == 2);
  SAME([back vendorElementWithTag:@0x81].stringValue, @"blå");
  SAME(back.serialNumber, @"SN-7");
  CHECK(back.manualEntryCode.length == 21);
  MTRSetupPayload *typed = [[MTRSetupPayload alloc] initWithPayload:back.manualEntryCode];
  CHECK(typed.vendorID.intValue == 0xfff1 && typed.productID.intValue == 0x8000);
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:p requiringSecureCoding:YES error:NULL];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:[MTRSetupPayload class] fromData:kept error:NULL], p);
  [back removeVendorElementWithTag:@0x80];
  CHECK(![back isEqual:p] && ![back vendorElementWithTag:@0x80]);

  // Two in one code
  MTRSetupPayload *two = [MTRSetupPayload new];
  two.subPayloads = @[ p, back ];
  two = [[MTRSetupPayload alloc] initWithPayload:two.qrCodeString];
  CHECK(two.isConcatenated && two.subPayloads.count == 2 && [two.subPayloads[1] isEqual:back] && [two.vendorID isEqual:p.vendorID]);
  two.subPayloads = (id)@[ p, @[] ];  // what an archive that was tampered with says
  NSData *tampered = [NSKeyedArchiver archivedDataWithRootObject:two requiringSecureCoding:YES error:NULL];
  CHECK(tampered && ![NSKeyedUnarchiver unarchivedObjectOfClass:[MTRSetupPayload class] fromData:tampered error:NULL]);
  two.subPayloads = @[ p, back ];
  two.vendorID = @1;
  CHECK(!two.isConcatenated);

  // A number of 64 bits, small and too large for an element
  CHECK([[[MTRSetupPayload alloc] initWithPayload:@"MT:Y.K9042C00KA064IJ3P0TF-800000000000Q940"] vendorElementWithTag:@0x80].integerValue.intValue == 7);
  SAME([[MTRSetupPayload alloc] initWithPayload:@"MT:Y.K9042C00KA064IJ3P0FY518PLS18PLS18FG40"], nil);
  // What is none: another check digit, characters that are not of it, cut, a passcode that is too easy
  for (NSString *bad in @[ @"", @"MT:", @"34970112333", @"MT:Y.K9042C00KA0648G0", @"MT:Y.K9042c00KA0648G00", @"MT:Y.K90", @"MT:Y.K9042C00KA0648G00*", @"9497011233å" ])
    SAME([MTRSetupPayload setupPayloadWithOnboardingPayload:bad error:&error], nil);
  CHECK(![MTRSetupPayload isValidSetupPasscode:@11111111] && ![MTRSetupPayload isValidSetupPasscode:@0] && [MTRSetupPayload isValidSetupPasscode:@20202021]);
  SAME([[MTRSetupPayload alloc] initWithSetupPasscode:@12345678 discriminator:@1].qrCodeString, nil);
  CHECK([MTRSetupPayload isValidSetupPasscode:[MTRSetupPayload generateRandomSetupPasscode]]);
}
void checkHome(void) {
  NSDateComponents *seven = [NSDateComponents new];
  seven.hour = 7;
  HMCalendarEvent *at = [[HMCalendarEvent alloc] initWithFireDateComponents:seven];
  HMMutableCalendarEvent *eight = [at mutableCopy];
  eight.fireDateComponents = ({ NSDateComponents *c = [NSDateComponents new]; c.hour = 8; c; });
  CHECK(at.fireDateComponents.hour == 7 && eight.fireDateComponents.hour == 8);
  HMSignificantTimeEvent *sunset = [[HMSignificantTimeEvent alloc] initWithSignificantEvent:HMSignificantEventSunset offset:nil];
  HMMutablePresenceEvent *leaving = [[HMMutablePresenceEvent alloc] initWithPresenceEventType:HMPresenceEventTypeLastExit presenceUserType:HMPresenceEventUserTypeHomeUsers];
  leaving.presenceEventType = HMPresenceEventTypeFirstEntry;
  CHECK(leaving.presenceEventType == HMPresenceEventTypeAtHome);
  NSPredicate *dark = [HMEventTrigger predicateForEvaluatingTriggerOccurringAfterSignificantEvent:sunset];
  NSPredicate *both = [NSCompoundPredicate andPredicateWithSubpredicates:@[ dark, [HMEventTrigger predicateForEvaluatingTriggerOccurringBeforeDateWithComponents:seven] ]];
  HMEventTrigger *trigger = [[HMEventTrigger alloc] initWithName:@"Evening" events:@[ sunset, leaving ] predicate:both];
  SAME(trigger.name, @"Evening");
  CHECK(trigger.events.count == 2 && trigger.endEvents.count == 0 && trigger.triggerActivationState == HMEventTriggerActivationStateDisabled);
  CHECK(after(^(void (^done)(NSError *)) { [trigger addEvent:at completionHandler:done]; }).code == HMErrorCodeObjectNotAssociatedToAnyHome);
  HMNumberRange *warm = [HMNumberRange numberRangeWithMinValue:@25];
  CHECK([warm.minValue isEqual:@25] && !warm.maxValue);
  SAME([[HMAccessorySetupPayload alloc] initWithURL:[NSURL URLWithString:@"https://example.com"]], nil);
  SAME([[HMAccessorySetupPayload alloc] initWithURL:[NSURL URLWithString:@"0023ISYWY1234"]], nil);
  HMAccessorySetupRequest *request = [HMAccessorySetupRequest new];
  request.payload = [[HMAccessorySetupPayload alloc] initWithURL:[NSURL URLWithString:@"X-HM://0023ISYWY1234"]];
  CHECK(request.payload != nil);
  CHECK(after(^(void (^done)(NSError *)) {
    [[HMAccessorySetupManager new] performAccessorySetupUsingRequest:request completionHandler:^(HMAccessorySetupResult *r, NSError *e) { done(e); }];
  }).code == HMErrorCodeNotSignedIntoiCloud);
  request.matterPayload = [[MTRSetupPayload alloc] initWithPayload:@"34970112332"];
  CHECK([request copy] != request && [((HMAccessorySetupRequest *)[request copy]).matterPayload isEqual:request.matterPayload]);
  HMAccessoryOwnershipToken *token = [[HMAccessoryOwnershipToken alloc] initWithData:[NSData dataWithBytes:"mine" length:4]];
  CHECK([[HMAddAccessoryRequest new] payloadWithOwnershipToken:token] != nil);
  SAME([[HMAddAccessoryRequest new] payloadWithURL:[NSURL URLWithString:@"https://example.com"] ownershipToken:token], nil);
  CHECK(![HMNetworkConfigurationProfile new].networkAccessRestricted);
  CHECK([HMCameraView new].cameraSource == nil);
  setupCodes();
}

// ---- Wallet ----
@interface CardListener : NSObject <PKAddPaymentPassViewControllerDelegate>
@property NSError *error;
@end
@implementation CardListener
- (void)addPaymentPassViewController:(PKAddPaymentPassViewController *)c generateRequestWithCertificateChain:(NSArray<NSData *> *)chain nonce:(NSData *)n
                      nonceSignature:(NSData *)s completionHandler:(void (^)(PKAddPaymentPassRequest *))handler {}
- (void)addPaymentPassViewController:(PKAddPaymentPassViewController *)c didFinishAddingPaymentPass:(PKPaymentPass *)p error:(NSError *)e {
  self.error = e;
  [c.presentingViewController dismissViewControllerAnimated:NO completion:nil];
}
@end
// The extensions of a bank and of a shop with codes. check.py asks them with `wallet`, and compares.
@interface BankHandler : PKIssuerProvisioningExtensionHandler
@end
@implementation BankHandler
- (void)statusWithCompletion:(void (^)(PKIssuerProvisioningExtensionStatus *))completion {
  PKIssuerProvisioningExtensionStatus *s = [PKIssuerProvisioningExtensionStatus new];
  s.passEntriesAvailable = s.requiresAuthentication = YES;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ completion(s); });
}
- (void)passEntriesWithCompletion:(void (^)(NSArray<PKIssuerProvisioningExtensionPassEntry *> *))completion {
  UIImage *art = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 5)] imageWithActions:^(UIGraphicsImageRendererContext *c) { [c fillRect:CGRectMake(0, 0, 8, 5)]; }];
  PKAddPaymentPassRequestConfiguration *about = [[PKAddPaymentPassRequestConfiguration alloc] initWithEncryptionScheme:PKEncryptionSchemeECC_V2];
  about.primaryAccountSuffix = @"1234";
  completion(@[ [[PKIssuerProvisioningExtensionPaymentPassEntry alloc] initWithIdentifier:@"card-1" title:@"Debit" art:art.CGImage addRequestConfiguration:about] ]);
}
- (void)generateAddPaymentPassRequestForPassEntryWithIdentifier:(NSString *)identifier configuration:(PKAddPaymentPassRequestConfiguration *)configuration
                                               certificateChain:(NSArray<NSData *> *)certificates nonce:(NSData *)nonce nonceSignature:(NSData *)signature
                                              completionHandler:(void (^)(PKAddPaymentPassRequest *))completion {
  PKAddPaymentPassRequest *r = [PKAddPaymentPassRequest new];
  if (certificates.count == 2 && nonce.length && signature.length) r.encryptedPassData = [configuration.primaryAccountSuffix dataUsingEncoding:NSUTF8StringEncoding];
  completion(r);
}
@end
@interface CodesHandler : PKPaymentInformationEventExtension <PKPaymentInformationRequestHandling>
@end
@implementation CodesHandler {
  NSUInteger _key;
}
- (void)handleConfigurationRequest:(PKBarcodeEventConfigurationRequest *)r completion:(void (^)(void))completion {
  _key = r.configurationDataType == PKBarcodeEventConfigurationDataTypeSigningKeyMaterial ? r.configurationData.length : 0;
  completion();
}
- (void)handleInformationRequest:(PKBarcodeEventMetadataRequest *)r completion:(PKInformationRequestCompletionBlock)completion {
  completion([[PKBarcodeEventMetadataResponse alloc] initWithPaymentInformation:[r.lastUsedBarcodeIdentifier dataUsingEncoding:NSUTF8StringEncoding]]);
}
- (void)handleSignatureRequest:(PKBarcodeEventSignatureRequest *)r completion:(PKSignatureRequestCompletionBlock)completion {
  NSString *all = [NSString stringWithFormat:@"%lu %@ %@ %@", (unsigned long)_key, r.amount, r.currencyCode, r.merchantName];
  completion([[PKBarcodeEventSignatureResponse alloc] initWithSignedData:[all dataUsingEncoding:NSUTF8StringEncoding]]);
}
@end
static void walletMore(void) {
  PKPass *_Nonnull pass = (id _Nonnull)(id)[PKPass new];
  CHECK([PKStoredValuePassProperties passPropertiesForPass:pass] == nil && [PKTransitPassProperties passPropertiesForPass:pass] == nil);
  CGImageRef none = NULL;
  PKShareablePassMetadata *key = [[PKShareablePassMetadata alloc] initWithProvisioningCredentialIdentifier:@"c" cardConfigurationIdentifier:@"k" sharingInstanceIdentifier:@"s"
                                                                                        passThumbnailImage:none ownerDisplayName:@"A Person" localizedDescription:@"Room 12"];
  SAME(key.preview.ownerDisplayName, @"A Person");
  SAME(key.localizedDescription, @"Room 12");
  SAME(key.cardConfigurationIdentifier, @"k");
  CHECK(after(^(void (^done)(NSError *)) {
    [PKAddShareablePassConfiguration configurationForPassMetadata:@[ key ] primaryAction:PKAddShareablePassConfigurationPrimaryActionShare
                                                       completion:^(PKAddShareablePassConfiguration *c, NSError *e) { done(e); }];
  }).code == PKAddSecureElementPassDeviceNotSupportedError);
  PKJapanIndividualNumberCardMetadata *japan = [[PKJapanIndividualNumberCardMetadata alloc] initWithProvisioningCredentialIdentifier:@"c" sharingInstanceIdentifier:@"s" cardTemplateIdentifier:@"t"
      preview:[[PKAddPassMetadataPreview alloc] initWithPassThumbnail:none localizedDescription:@"Card"]];
  SAME(japan.issuingCountryCode, @"JP");
  CHECK(after(^(void (^done)(NSError *)) {
    [PKAddIdentityDocumentConfiguration configurationForMetadata:japan completion:^(PKAddIdentityDocumentConfiguration *c, NSError *e) { done(e); }];
  }).code == PKAddSecureElementPassDeviceNotSupportedError);
  NSError *car = after(^(void (^done)(NSError *)) {
    [PKVehicleConnectionSession sessionForPass:[PKSecureElementPass new] delegate:(id)[NSObject new] completion:^(PKVehicleConnectionSession *s, NSError *e) { done(e); }];
  });
  CHECK([car.domain isEqual:PKVehicleConnectionErrorDomain] && car.code == PKVehicleConnectionErrorCodeSessionUnableToStart);
  PKPassLibrary *library = [PKPassLibrary new];
  __block NSInteger status = -1, added = -1;
  [library requestAuthorizationForCapability:PKPassLibraryCapabilityBackgroundAddPasses completion:^(PKPassLibraryAuthorizationStatus s) { status = s; }];
  CHECK(waits(^{ return (BOOL)(status >= 0); }) && status == PKPassLibraryAuthorizationStatusAuthorized);
  [library addPassesFromArchiveWithData:[@"not one" dataUsingEncoding:NSUTF8StringEncoding] completionHandler:^(PKPassLibraryAddPassesStatus s) { added = s; }];
  CHECK(waits(^{ return (BOOL)(added >= 0); }) && added == PKPassLibraryDidCancelAddPasses);
}
void checkWallet(void) {
  walletMore();
  CHECK(![PKAddPaymentPassViewController canAddPaymentPass]);
  SAME([[PKAddPaymentPassRequestConfiguration alloc] initWithEncryptionScheme:@"rot13"], nil);
  PKAddPaymentPassRequestConfiguration *about = [[PKAddPaymentPassRequestConfiguration alloc] initWithEncryptionScheme:PKEncryptionSchemeECC_V2];
  about.cardholderName = @"A Person";
  CardListener *l = [CardListener new];
  UIViewController *root = UIApplication.sharedApplication.delegate.window.rootViewController;
  [root presentViewController:[[PKAddPaymentPassViewController alloc] initWithRequestConfiguration:about delegate:l] animated:NO completion:nil];
  PLEASE(@"tap-text Cancel");
  CHECK(waits(^{ return (BOOL)(l.error != nil); }));
  CHECK(l.error.code == PKAddPaymentPassErrorUnsupported);
  CHECK(waits(^{ return (BOOL)(root.presentedViewController == nil); }));

  PKIdentityDriversLicenseDescriptor *license = [PKIdentityDriversLicenseDescriptor new];
  [license addElements:@[ PKIdentityElement.givenNameElement, [PKIdentityElement ageThresholdElementWithAge:21] ] withIntentToStore:PKIdentityIntentToStore.willNotStoreIntent];
  [license addElements:@[ PKIdentityElement.givenNameElement ] withIntentToStore:[PKIdentityIntentToStore mayStoreIntentForDays:3]];
  CHECK(license.elements.count == 2);
  SAME([license intentToStoreForElement:PKIdentityElement.givenNameElement], [PKIdentityIntentToStore mayStoreIntentForDays:3]);
  SAME([license intentToStoreForElement:[PKIdentityElement ageThresholdElementWithAge:21]], PKIdentityIntentToStore.willNotStoreIntent);
  SAME([license intentToStoreForElement:PKIdentityElement.sexElement], nil);
  PKIdentityAuthorizationController *c = [PKIdentityAuthorizationController new];
  __block int can = -1;
  [c checkCanRequestDocument:license completion:^(BOOL yes) { can = yes; }];
  CHECK(waits(^{ return (BOOL)(can == 0); }));
  PKIdentityRequest *request = [PKIdentityRequest new];
  request.descriptor = license;
  CHECK(after(^(void (^done)(NSError *)) { [c requestDocument:request completion:^(PKIdentityDocument *d, NSError *e) { done(e); }]; }).code == PKIdentityErrorNotSupported);
  SAME([PKIdentityButton buttonWithLabel:PKIdentityButtonLabelVerifyAge style:PKIdentityButtonStyleBlack].accessibilityLabel, @"Verify Age with Apple Wallet");
  NSError *wrong = [PKDisbursementRequest disbursementContactInvalidErrorWithContactField:PKContactFieldName localizedDescription:@"Who?"];
  CHECK(wrong.code == PKDisbursementRecipientContactInvalidError && [wrong.localizedDescription isEqual:@"Who?"]);
}

// ---- Sign-in ----
@interface Vault : ASCredentialProviderViewController
@property ASPasswordCredentialIdentity *asked;
@end
@implementation Vault
- (void)provideCredentialWithoutUserInteractionForIdentity:(ASPasswordCredentialIdentity *)identity { self.asked = identity; }
@end
@interface Asker : NSObject <ASAuthorizationControllerDelegate>
@property id answer;
@end
@implementation Asker
- (void)authorizationController:(ASAuthorizationController *)c didCompleteWithAuthorization:(ASAuthorization *)a { self.answer = a.credential; }
- (void)authorizationController:(ASAuthorizationController *)c didCompleteWithError:(NSError *)e { self.answer = e; }
@end
static id asked(ASAuthorizationRequest *request) {
  Asker *a = [Asker new];
  ASAuthorizationController *c = [[ASAuthorizationController alloc] initWithAuthorizationRequests:@[ request ]];
  c.delegate = a;
  [c performRequests];
  PLEASE(@"tap-text Continue");
  CHECK(waits(^{ return (BOOL)(a.answer != nil); }));
  return a.answer;
}
static void passkeyExtensions(void) {
  NSData *word = [@"word" dataUsingEncoding:NSUTF8StringEncoding], *other = [@"other" dataUsingEncoding:NSUTF8StringEncoding], *user = [@"me" dataUsingEncoding:NSUTF8StringEncoding];
  ASAuthorizationPlatformPublicKeyCredentialProvider *site = [[ASAuthorizationPlatformPublicKeyCredentialProvider alloc] initWithRelyingPartyIdentifier:@"keys.example"];
  ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *values = [[ASAuthorizationPublicKeyCredentialPRFAssertionInputValues alloc] initWithSaltInput1:word saltInput2:other];
  ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest *make = [site createCredentialRegistrationRequestWithChallenge:word name:@"me" userID:user];
  make.largeBlob = [[ASAuthorizationPublicKeyCredentialLargeBlobRegistrationInput alloc] initWithSupportRequirement:ASAuthorizationPublicKeyCredentialLargeBlobSupportRequirementRequired];
  make.prf = [[ASAuthorizationPublicKeyCredentialPRFRegistrationInput alloc] initWithInputValues:values];
  ASAuthorizationPlatformPublicKeyCredentialRegistration *made = asked(make);
  NEED([made isKindOfClass:[ASAuthorizationPlatformPublicKeyCredentialRegistration class]]);
  CHECK(made.largeBlob.isSupported && made.prf.isSupported);
  CHECK(made.prf.first.length == 32 && made.prf.second.length == 32 && ![made.prf.first isEqual:made.prf.second]);
  // WebAuthn's rule, done again with the secret that the store has
  NSDictionary *kept = nil;
  for (NSDictionary *c in [NSArray arrayWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/.apksim/passkeys.plist"]])
    if ([c[@"id"] isEqual:made.credentialID]) kept = c;
  NEED([kept[@"secret"] length] == 32);
  NSMutableData *salted = [NSMutableData dataWithBytes:"WebAuthn PRF\0" length:13];
  [salted appendData:word];
  uint8_t salt[32], key[32];
  CC_SHA256(salted.bytes, (CC_LONG)salted.length, salt);
  CCHmac(kCCHmacAlgSHA256, [kept[@"secret"] bytes], 32, salt, 32, key);
  SAME(made.prf.first, [NSData dataWithBytes:key length:32]);

  ASAuthorizationPlatformPublicKeyCredentialAssertionRequest * (^use)(NSInteger, NSData *) = ^(NSInteger operation, NSData *write) {
    ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *r = [site createCredentialAssertionRequestWithChallenge:word];
    if (operation < 0) return r;
    r.largeBlob = [[ASAuthorizationPublicKeyCredentialLargeBlobAssertionInput alloc] initWithOperation:operation];
    r.largeBlob.dataToWrite = write;
    return r;
  };
  NSInteger reads = ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperationRead, writes = ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperationWrite;
  ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *r = use(reads, nil);
  r.prf = [[ASAuthorizationPublicKeyCredentialPRFAssertionInput alloc] initWithInputValues:[[ASAuthorizationPublicKeyCredentialPRFAssertionInputValues alloc] initWithSaltInput1:other saltInput2:nil]
                                                                  perCredentialInputValues:nil];
  ASAuthorizationPlatformPublicKeyCredentialAssertion *got = asked(r);
  NEED([got isKindOfClass:[ASAuthorizationPlatformPublicKeyCredentialAssertion class]]);
  SAME(got.prf.first, made.prf.second);  // the same input, the same key
  SAME(got.prf.second, nil);
  CHECK(got.largeBlob && !got.largeBlob.readData);  // nothing was written yet
  r = use(writes, [@"a certificate" dataUsingEncoding:NSUTF8StringEncoding]);
  r.prf = [[ASAuthorizationPublicKeyCredentialPRFAssertionInput alloc] initWithInputValues:nil perCredentialInputValues:@{made.credentialID : values}];
  got = asked(r);
  CHECK(got.largeBlob.didWrite);
  SAME(got.prf.first, made.prf.first);
  got = asked(use(reads, nil));
  SAME(got.largeBlob.readData, [@"a certificate" dataUsingEncoding:NSUTF8StringEncoding]);
  SAME(got.prf, nil);
  make = [site createCredentialRegistrationRequestWithChallenge:word name:@"me" userID:user];  // takes the place of the first, and nobody asked for blobs
  made = asked(make);
  CHECK(made.credentialID && !made.largeBlob && !made.prf);
  got = asked(use(writes, word));
  CHECK(got.largeBlob && !got.largeBlob.didWrite);
}
static void passwords(void) {
  ASCredentialServiceIdentifier *site = [[ASCredentialServiceIdentifier alloc] initWithIdentifier:@"example.com" type:ASCredentialServiceIdentifierTypeDomain displayName:@"Example"];
  ASGeneratePasswordsRequest *wish = [[ASGeneratePasswordsRequest alloc] initWithServiceIdentifier:site passwordFieldPasswordRules:@"minlength: 12;" confirmPasswordFieldPasswordRules:nil passwordRulesFromQuirks:nil];
  NSData *coded = [NSKeyedArchiver archivedDataWithRootObject:wish requiringSecureCoding:YES error:NULL];
  wish = [NSKeyedUnarchiver unarchivedObjectOfClass:[ASGeneratePasswordsRequest class] fromData:coded error:NULL];
  SAME(wish.passwordFieldPasswordRules, @"minlength: 12;");
  SAME(wish.serviceIdentifier.displayName, @"Example");
  ASSavePasswordRequest *save = [[ASSavePasswordRequest alloc] initWithServiceIdentifier:site credential:[ASPasswordCredential credentialWithUser:@"me" password:@"x y"] title:@"Example" sessionID:@"7"
                                                                                   event:ASSavePasswordRequestEventGeneratedPasswordFilled passwordKind:ASGeneratedPasswordKindStrong];
  save = [NSKeyedUnarchiver unarchivedObjectOfClass:[ASSavePasswordRequest class] fromData:[NSKeyedArchiver archivedDataWithRootObject:save requiringSecureCoding:YES error:NULL] error:NULL];
  SAME(save.credential.password, @"x y");
  SAME(save.passwordKind, ASGeneratedPasswordKindStrong);
  CHECK(save.event == ASSavePasswordRequestEventGeneratedPasswordFilled);
  Vault *vault = [Vault new];
  [vault performGeneratePasswordsRequestWithoutUserInteraction:wish];  // one that knows no such request says that it needs the user
  __block BOOL expired = NO;
  ASGeneratedPassword *one = [[ASGeneratedPassword alloc] initWithKind:ASGeneratedPasswordKindStrong value:@"tR4-pLu9-xeQ2"];
  CHECK(one.localizedName.length > 0);
  [vault.extensionContext completeGeneratePasswordRequestWithResults:@[ one ] completionHandler:^(BOOL e) { expired = e; }];
  CHECK(waits(^{ return expired; }));
}
void checkSignIn(void) {
  passkeyExtensions();
  passwords();
  ASCredentialServiceIdentifier *site = [[ASCredentialServiceIdentifier alloc] initWithIdentifier:@"example.com" type:ASCredentialServiceIdentifierTypeDomain];
  ASPasswordCredentialIdentity *me = [ASPasswordCredentialIdentity identityWithServiceIdentifier:site user:@"me" recordIdentifier:@"1"];
  ASPasswordCredentialRequest *request = [[ASPasswordCredentialRequest alloc] initWithCredentialIdentity:me];
  CHECK(request.type == ASCredentialRequestTypePassword);
  Vault *vault = [Vault new];
  [vault provideCredentialWithoutUserInteractionForRequest:request];
  SAME(vault.asked, me);
  NSData *data = [@"abc" dataUsingEncoding:NSUTF8StringEncoding];
  ASPasskeyCredentialIdentity *key = [ASPasskeyCredentialIdentity identityWithRelyingPartyIdentifier:@"example.com" userName:@"me" credentialID:data userHandle:data recordIdentifier:nil];
  ASPasskeyCredentialRequest *assertion = [ASPasskeyCredentialRequest requestWithCredentialIdentity:key clientDataHash:data
      userVerificationPreference:ASAuthorizationPublicKeyCredentialUserVerificationPreferenceRequired supportedAlgorithms:@[ @(ASCOSEAlgorithmIdentifierES256) ]];
  CHECK(assertion.type == ASCredentialRequestTypePasskeyAssertion);
  NSData *coded = [NSKeyedArchiver archivedDataWithRootObject:assertion requiringSecureCoding:YES error:NULL];
  ASPasskeyCredentialRequest *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[ASPasskeyCredentialRequest class] fromData:coded error:NULL];
  SAME(back.clientDataHash, data);
  SAME(back.supportedAlgorithms, assertion.supportedAlgorithms);
  ASPasskeyAssertionCredential *answer = [ASPasskeyAssertionCredential credentialWithUserHandle:data relyingParty:@"example.com" signature:data clientDataHash:data authenticatorData:data credentialID:data];
  SAME(answer.extensionOutput, nil);
  __block BOOL expired = NO;
  [vault.extensionContext completeRequestWithSelectedCredential:[ASPasswordCredential credentialWithUser:@"me" password:@"x"] completionHandler:^(BOOL e) { expired = e; }];
  CHECK(waits(^{ return expired; }));
  ASAuthorizationSingleSignOnProvider *company = [ASAuthorizationSingleSignOnProvider authorizationProviderWithIdentityProviderURL:[NSURL URLWithString:@"https://example.com"]];
  CHECK(!company.canPerformAuthorization && company.createRequest.userInterfaceEnabled);
  ASAuthorizationWebBrowserPublicKeyCredentialManager *keys = [ASAuthorizationWebBrowserPublicKeyCredentialManager new];
  __block NSInteger state = -1;
  [keys requestAuthorizationForPublicKeyCredentials:^(ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState s) { state = s; }];
  CHECK(waits(^{ return (BOOL)(state == ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateAuthorized); }));
  CHECK(!ASWebAuthenticationSessionWebBrowserSessionManager.sharedManager.wasLaunchedByAuthenticationServices);
}
