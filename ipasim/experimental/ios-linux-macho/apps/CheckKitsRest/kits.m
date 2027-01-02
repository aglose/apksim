// PassKit, StoreKit's advertising, the accounts of a password manager, Vision's film reader and edits of a photo.
#import <AuthenticationServices/AuthenticationServices.h>
#import <CommonCrypto/CommonDigest.h>
#import <PassKit/PassKit.h>
#import <Photos/Photos.h>
#import <StoreKit/StoreKit.h>
#import <Vision/Vision.h>
#import "Check.h"

// ---- A ZIP archive whose files are stored as they are ----
static void put(NSMutableData *d, uint32_t v, int n) { for (int i = 0; i < n; i++, v >>= 8) [d appendBytes:&(uint8_t){v} length:1]; }
static NSData *zip(NSDictionary<NSString *, NSData *> *files) {
  NSMutableData *all = [NSMutableData new], *index = [NSMutableData new];
  for (NSString *name in files) {
    NSData *n = [name dataUsingEncoding:NSUTF8StringEncoding], *f = files[name];
    uint32_t at = (uint32_t)all.length;
    put(all, 0x04034b50, 4), put(all, 20, 2), put(all, 0, 2), put(all, 0, 2), put(all, 0, 4), put(all, 0, 4);
    put(all, (uint32_t)f.length, 4), put(all, (uint32_t)f.length, 4), put(all, (uint32_t)n.length, 2), put(all, 0, 2);
    [all appendData:n], [all appendData:f];
    put(index, 0x02014b50, 4), put(index, 20, 2), put(index, 20, 2), put(index, 0, 2), put(index, 0, 2), put(index, 0, 4), put(index, 0, 4);
    put(index, (uint32_t)f.length, 4), put(index, (uint32_t)f.length, 4), put(index, (uint32_t)n.length, 2);
    put(index, 0, 2), put(index, 0, 2), put(index, 0, 2), put(index, 0, 2), put(index, 0, 4), put(index, at, 4);
    [index appendData:n];
  }
  uint32_t at = (uint32_t)all.length;
  [all appendData:index];
  put(all, 0x06054b50, 4), put(all, 0, 2), put(all, 0, 2), put(all, (uint32_t)files.count, 2), put(all, (uint32_t)files.count, 2);
  put(all, (uint32_t)index.length, 4), put(all, at, 4), put(all, 0, 2);
  return all;
}
static UIImage *plain(UIColor *color, CGFloat w, CGFloat h) {
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [color setFill];
    [c fillRect:CGRectMake(0, 0, w, h)];
  }];
}
static NSData *passData(NSString *number, NSString *gate, BOOL damaged) {
  NSDictionary *d = @{@"formatVersion": @1, @"passTypeIdentifier": @"pass.test.trip", @"serialNumber": number, @"organizationName": @"Test Air", @"description": @"DESC",
    @"teamIdentifier": @"TEST", @"relevantDate": @"2030-05-06T07:08+02:00", @"webServiceURL": @"https://localhost/passes", @"authenticationToken": @"token",
    @"userInfo": @{@"seat": @"1A"}, @"boardingPass": @{@"transitType": @"PKTransitTypeAir", @"primaryFields": @[@{@"key": @"gate", @"label": @"GATE", @"value": gate}],
    @"backFields": @[@{@"key": @"terms", @"value": @"TERMS"}]}};
  NSMutableDictionary *files = [@{@"pass.json": [NSJSONSerialization dataWithJSONObject:d options:0 error:NULL],
    @"en.lproj/pass.strings": [@"\"DESC\" = \"A flight\";\n\"TERMS\" = \"None at all\";\n" dataUsingEncoding:NSUTF8StringEncoding],
    @"icon.png": UIImagePNGRepresentation(plain(UIColor.redColor, 29, 29))} mutableCopy];
  NSMutableDictionary *sums = [NSMutableDictionary new];
  for (NSString *name in files) {
    uint8_t sum[20];
    CC_SHA1([files[name] bytes], (CC_LONG)[files[name] length], sum);
    NSMutableString *hex = [NSMutableString new];
    for (int i = 0; i < 20; i++) [hex appendFormat:@"%02x", sum[i]];
    sums[name] = hex;
  }
  if (damaged) sums[@"icon.png"] = @"0000";
  files[@"manifest.json"] = [NSJSONSerialization dataWithJSONObject:sums options:0 error:NULL];
  files[@"signature"] = [@"-" dataUsingEncoding:NSUTF8StringEncoding];
  return zip(files);
}
@interface Finish : NSObject <PKAddPassesViewControllerDelegate, SKOverlayDelegate>
@property int times;
@property NSError *error;
@end
@implementation Finish
- (void)addPassesViewControllerDidFinish:(PKAddPassesViewController *)c { self.times++; }
- (void)storeOverlay:(SKOverlay *)overlay didFailToLoadWithError:(NSError *)error { self.error = error; }
@end

void passes(void) {
  NSError *error = nil;
  CHECK(![[PKPass alloc] initWithData:[NSData data] error:&error]);
  CHECK(error.code == PKInvalidDataError && [error.domain isEqual:PKPassKitErrorDomain]);
  CHECK(![[PKPass alloc] initWithData:passData(@"0", @"-", YES) error:&error] && error.code == PKInvalidSignature);
  PKPass *a = [[PKPass alloc] initWithData:passData(@"1", @"B7", NO) error:&error], *b = [[PKPass alloc] initWithData:passData(@"1", @"C9", NO) error:NULL];
  CHECK(a && !error);
  SAME(a.serialNumber, @"1");
  SAME(a.passTypeIdentifier, @"pass.test.trip");
  SAME(a.organizationName, @"Test Air");
  SAME(a.localizedDescription, @"A flight");
  SAME([a localizedValueForFieldKey:@"gate"], @"B7");
  SAME([a localizedValueForFieldKey:@"terms"], @"None at all");
  SAME([a localizedValueForFieldKey:@"none"], nil);
  SAME(a.userInfo[@"seat"], @"1A");
  SAME(a.webServiceURL.path, @"/passes");
  NEAR(a.relevantDate.timeIntervalSince1970, 1904274480, 0);
  NEAR(a.icon.size.width, 29, 0);
  PKPassLibrary *library = [PKPassLibrary new];
  CHECK([PKPassLibrary isPassLibraryAvailable] && PKAddPassesViewController.canAddPasses && !library.passes.count);
  CHECK(![library replacePassWithPass:a]);
  NSMutableArray *told = [NSMutableArray new];
  id observer = [NSNotificationCenter.defaultCenter addObserverForName:PKPassLibraryDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) { [told addObject:n.userInfo]; }];
  // The page: its Add button puts the pass into the library and tells the delegate.
  UIViewController *root = UIApplication.sharedApplication.delegate.window.rootViewController;
  PKAddPassesViewController *page = [[PKAddPassesViewController alloc] initWithPass:a];
  Finish *finish = [Finish new];
  page.delegate = finish;
  [root presentViewController:page animated:NO completion:nil];
  NSLog(@"PLEASE tap-text Add");
  NEED(waits(^{ return (BOOL)(finish.times == 1); }));
  [root dismissViewControllerAnimated:NO completion:nil];
  CHECK([library containsPass:a] && library.passes.count == 1 && [library passesOfType:PKPassTypeSecureElement].count == 0);
  CHECK([library replacePassWithPass:b]);
  SAME([[library passWithPassTypeIdentifier:@"pass.test.trip" serialNumber:@"1"] localizedValueForFieldKey:@"gate"], @"C9");
  [library removePass:a];
  CHECK(!library.passes.count);
  NEED(waits(^{ return (BOOL)(told.count == 3); }));
  SAME([told[0][PKPassLibraryAddedPassesUserInfoKey] firstObject], a);
  SAME([told[1][PKPassLibraryReplacementPassesUserInfoKey] firstObject], b);
  SAME([told[2][PKPassLibraryRemovedPassInfosUserInfoKey] firstObject][PKPassLibrarySerialNumberUserInfoKey], @"1");
  [NSNotificationCenter.defaultCenter removeObserver:observer];
  // Many at once, for an app that may add them without a question
  __block NSInteger may = -1, added = -1;
  [library requestAuthorizationForCapability:PKPassLibraryCapabilityBackgroundAddPasses completion:^(PKPassLibraryAuthorizationStatus status) { may = status; }];
  CHECK(waits(^{ return (BOOL)(may == PKPassLibraryAuthorizationStatusAuthorized); }));
  NSData *many = zip(@{@"one.pkpass": passData(@"1", @"B7", NO), @"two.pkpass": passData(@"2", @"C9", NO), @"three.pkpass": passData(@"3", @"-", YES), @"read me": [NSData data]});
  [library addPassesFromArchiveWithData:many completionHandler:^(PKPassLibraryAddPassesStatus status) { added = status; }];
  CHECK(waits(^{ return (BOOL)(added == PKPassLibraryDidAddPasses); }) && library.passes.count == 2);  // the damaged one is left out
  for (PKPass *p in library.passes) [library removePass:p];
  CHECK(!library.passes.count);

  NSError *street = [PKPaymentRequest paymentShippingAddressInvalidErrorWithKey:CNPostalAddressStreetKey localizedDescription:@"No street"];
  SAME(street.localizedDescription, @"No street");
  SAME(street.userInfo[PKPaymentErrorPostalAddressUserInfoKey], CNPostalAddressStreetKey);
  PKPaymentRequestShippingContactUpdate *update = [[PKPaymentRequestShippingContactUpdate alloc] initWithErrors:@[street] paymentSummaryItems:@[] shippingMethods:@[[PKShippingMethod summaryItemWithLabel:@"Post" amount:NSDecimalNumber.one]]];
  CHECK(update.errors.count == 1 && update.status == PKPaymentAuthorizationStatusFailure);
  SAME(update.shippingMethods[0].label, @"Post");
  CHECK([PKAddPassButton addPassButtonWithStyle:PKAddPassButtonStyleBlack].intrinsicContentSize.height > 20);
}

void stores(void) {
  Finish *delegate = [Finish new];
  SKOverlay *overlay = [[SKOverlay alloc] initWithConfiguration:[[SKOverlayAppConfiguration alloc] initWithAppIdentifier:@"1" position:SKOverlayPositionBottom]];
  overlay.delegate = delegate;
  [overlay presentInScene:UIApplication.sharedApplication.delegate.window.windowScene];
  NEED(waits(^{ return (BOOL)(delegate.error != nil); }));
  __block NSInteger code = -1;
  [SKAdNetwork updatePostbackConversionValue:64 completionHandler:^(NSError *e) { code = e.code; }];
  NEED(waits(^{ return (BOOL)(code == SKANErrorInvalidConversionValue); }));
  [SKAdNetwork updatePostbackConversionValue:5 coarseValue:SKAdNetworkCoarseConversionValueHigh completionHandler:^(NSError *e) { code = e ? -2 : 100; }];
  NEED(waits(^{ return (BOOL)(code == 100); }));

  ASCredentialServiceIdentifier *site = [[ASCredentialServiceIdentifier alloc] initWithIdentifier:@"example.com" type:ASCredentialServiceIdentifierTypeDomain];
  ASPasswordCredentialIdentity *one = [ASPasswordCredentialIdentity identityWithServiceIdentifier:site user:@"me" recordIdentifier:@"r1"];
  ASPasskeyCredentialIdentity *key = [ASPasskeyCredentialIdentity identityWithRelyingPartyIdentifier:@"example.com" userName:@"me" credentialID:[NSData dataWithBytes:"1" length:1] userHandle:[NSData dataWithBytes:"2" length:1] recordIdentifier:nil];
  one.rank = 3;
  __block NSArray<id<ASCredentialIdentity>> *found = nil;
  ASCredentialIdentityStore *store = ASCredentialIdentityStore.sharedStore;
  [store saveCredentialIdentityEntries:@[one, key] completion:^(BOOL ok, NSError *e) {
    [store getCredentialIdentitiesForService:site credentialIdentityTypes:ASCredentialIdentityTypesPassword completionHandler:^(NSArray *all) { found = all; }];
  }];
  NEED(waits(^{ return (BOOL)(found != nil); }));
  SAME(found, @[one]);
  CHECK(found.firstObject.rank == 3);
  found = nil;
  [store removeCredentialIdentityEntries:@[one] completion:^(BOOL ok, NSError *e) {
    [store getCredentialIdentitiesForService:nil credentialIdentityTypes:ASCredentialIdentityTypesAll completionHandler:^(NSArray *all) { found = all; }];
  }];
  NEED(waits(^{ return (BOOL)(found != nil); }));
  SAME(found, @[key]);

  VNVideoProcessor *film = [[VNVideoProcessor alloc] initWithURL:[NSURL fileURLWithPath:@"/none.mov"]];
  VNDetectBarcodesRequest *codes = [VNDetectBarcodesRequest new];
  VNVideoProcessorRequestProcessingOptions *options = [VNVideoProcessorRequestProcessingOptions new];
  options.cadence = [[VNVideoProcessorFrameRateCadence alloc] initWithFrameRate:2];
  NSError *error = nil;
  CHECK([film addRequest:codes processingOptions:options error:&error]);
  CHECK(![film analyzeTimeRange:CMTimeRangeMake(kCMTimeZero, kCMTimePositiveInfinity) error:&error] && error);
  CHECK([film removeRequest:codes error:NULL] && ![film removeRequest:codes error:NULL]);
}

static PHContentEditingInput *input(PHAsset *asset, BOOL knows) {
  PHContentEditingInputRequestOptions *o = [PHContentEditingInputRequestOptions new];
  o.canHandleAdjustmentData = ^BOOL(PHAdjustmentData *d) { return knows && [d.formatIdentifier isEqual:@"test.edit"]; };
  __block PHContentEditingInput *got = nil;
  [asset requestContentEditingInputWithOptions:o completionHandler:^(PHContentEditingInput *i, NSDictionary *info) { got = i; }];
  CHECK(waits(^{ return (BOOL)(got != nil); }));
  return got;
}
void photos(void) {
  __block NSString *identifier;
  PHPhotoLibrary *library = PHPhotoLibrary.sharedPhotoLibrary;
  __block BOOL may = NO;
  [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:^(PHAuthorizationStatus s) { may = s == PHAuthorizationStatusAuthorized; }];
  NEED(waits(^{ return may; }));
  CHECK([library performChangesAndWait:^{
    identifier = [PHAssetChangeRequest creationRequestForAssetFromImage:plain(UIColor.redColor, 40, 20)].placeholderForCreatedAsset.localIdentifier;
  } error:NULL]);
  PHAsset * (^now)(void) = ^{ return [PHAsset fetchAssetsWithLocalIdentifiers:@[identifier] options:nil].firstObject; };
  CHECK(now().playbackStyle == PHAssetPlaybackStyleImage && [now() canPerformEditOperation:PHAssetEditOperationContent] && !now().hasAdjustments);
  PHContentEditingInput *i = input(now(), NO);
  NEAR(i.displaySizeImage.size.width, 40, 0);
  CHECK(i.fullSizeImageURL && i.fullSizeImageOrientation == 1 && !i.adjustmentData);
  PHContentEditingOutput *output = [[PHContentEditingOutput alloc] initWithContentEditingInput:i];
  NSError *error = nil;
  CHECK(![library performChangesAndWait:^{ [PHAssetChangeRequest changeRequestForAsset:now()].contentEditingOutput = output; } error:&error] && error);
  CHECK([UIImageJPEGRepresentation(plain(UIColor.blueColor, 20, 20), 1) writeToURL:output.renderedContentURL atomically:YES]);
  output.adjustmentData = [[PHAdjustmentData alloc] initWithFormatIdentifier:@"test.edit" formatVersion:@"1" data:[NSData dataWithBytes:"crop" length:4]];
  CHECK([library performChangesAndWait:^{ [PHAssetChangeRequest changeRequestForAsset:now()].contentEditingOutput = output; } error:&error]);
  CHECK(now().pixelWidth == 20 && now().hasAdjustments);
  i = input(now(), YES);
  NEAR(i.displaySizeImage.size.width, 40, 0);
  SAME(i.adjustmentData.data, [NSData dataWithBytes:"crop" length:4]);
  i = input(now(), NO);
  NEAR(i.displaySizeImage.size.width, 20, 0);
  CHECK(!i.adjustmentData);
  CHECK([library performChangesAndWait:^{ [[PHAssetChangeRequest changeRequestForAsset:now()] revertAssetContentToOriginal]; } error:NULL]);
  CHECK(now().pixelWidth == 40 && !now().hasAdjustments);
}
