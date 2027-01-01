#import "Check.h"
#import <Accelerate/Accelerate.h>
#import <AdSupport/AdSupport.h>
#import <AppTrackingTransparency/AppTrackingTransparency.h>
#import <AssetsLibrary/AssetsLibrary.h>
#import <ContactsUI/ContactsUI.h>
#import <CoreData/CoreData.h>
#import <CoreMotion/CoreMotion.h>
#import <CoreTelephony/CoreTelephony.h>
#import <EventKit/EventKit.h>
#import <MessageUI/MessageUI.h>
#import <MobileCoreServices/MobileCoreServices.h>
#import <PhotosUI/PhotosUI.h>
#import <SafariServices/SafariServices.h>
#import <StoreKit/StoreKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/qos.h>
#include <mach/mach.h>

// NSValue's structures of UIKit and Core Graphics in an archive.
static void check_values(void) {
  NSArray *all = @[
    [NSValue valueWithCGPoint:CGPointMake(1, 2.5)], [NSValue valueWithCGRect:CGRectMake(1, 2, 3, 4)],
    [NSValue valueWithUIEdgeInsets:UIEdgeInsetsMake(4, 3, 2, 1)], [NSValue valueWithUIOffset:UIOffsetMake(5, 6)],
    [NSValue valueWithCGAffineTransform:CGAffineTransformMake(1, 2, 3, 4, 5, 6.25)]
  ];
  NSError *error = nil;
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:all requiringSecureCoding:YES error:&error];
  NSSet *classes = [NSSet setWithObjects:NSArray.class, NSValue.class, nil];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error], all);
  SAME(error, nil);
}

void check_types(void) {
  check_values();
  SAME([UTType typeWithFilenameExtension:@"jpg"].identifier, @"public.jpeg");
  SAME([UTType typeWithFilenameExtension:@"JPEG"], UTTypeJPEG);
  SAME([UTType typeWithFilenameExtension:@"pdf"].identifier, @"com.adobe.pdf");
  SAME([UTType typeWithFilenameExtension:@"json"], UTTypeJSON);
  SAME([UTType typeWithFilenameExtension:@"txt"], UTTypePlainText);
  SAME([UTType typeWithFilenameExtension:@"mov"].identifier, @"com.apple.quicktime-movie");
  SAME([UTType typeWithMIMEType:@"text/html"], UTTypeHTML);
  SAME(UTTypePNG.preferredMIMEType, @"image/png");
  SAME(UTTypeJPEG.preferredFilenameExtension, @"jpeg");
  CHECK([UTTypePNG conformsToType:UTTypeImage]);
  CHECK([UTTypePNG conformsToType:UTTypeData]);
  CHECK([UTTypePNG conformsToType:UTTypePNG]);
  CHECK(![UTTypePNG isSubtypeOfType:UTTypePNG]);
  CHECK([UTTypeImage isSupertypeOfType:UTTypeJPEG]);
  CHECK(![UTTypePDF conformsToType:UTTypeImage]);
  CHECK([UTTypeMPEG4Movie conformsToType:UTTypeMovie]);
  CHECK([UTTypeHTML conformsToType:UTTypeText]);
  SAME([UTType typeWithIdentifier:@"public.nothing.of.the.kind"], nil);

  UTType *unknown = [UTType typeWithFilenameExtension:@"zork"];
  CHECK([unknown.identifier hasPrefix:@"dyn.a"]);
  CHECK(unknown.isDynamic && !unknown.isDeclared);
  SAME(unknown.preferredFilenameExtension, @"zork");
  SAME([UTType typeWithIdentifier:unknown.identifier].preferredFilenameExtension, @"zork");
  CHECK([unknown conformsToType:UTTypeData]);
  SAME([UTType typeWithFilenameExtension:@"zork" conformingToType:UTTypeImage].preferredFilenameExtension, @"zork");

  UTType *own = [UTType typeWithFilenameExtension:@"sketchy"];
  SAME(own.identifier, @"dev.apksim.sketch");
  SAME(own.localizedDescription, @"Sketch of a test");
  CHECK([own conformsToType:UTTypeJSON] && [own conformsToType:UTTypeText] && !own.isPublicType);
  SAME([UTType typeWithMIMEType:@"application/x-sketchy"], own);
  SAME([UTType exportedTypeWithIdentifier:@"dev.apksim.sketch"], own);
  // Tags do not care for capitals, neither the app's nor those asked for.
  SAME([UTType typeWithFilenameExtension:@"myBoard"].identifier, @"dev.apksim.board");
  SAME([UTType typeWithFilenameExtension:@"MYBOARD"].identifier, @"dev.apksim.board");
  SAME([UTType typeWithMIMEType:@"application/vnd.Board+Data"].identifier, @"dev.apksim.board");
  SAME([UTType typeWithMIMEType:@"application/vnd.board+data"].preferredFilenameExtension, @"myBoard");

  NSString *made =
      CFBridgingRelease(UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, CFSTR("png"), NULL));
  SAME(made, (__bridge NSString *)kUTTypePNG);
  SAME(CFBridgingRelease(UTTypeCopyPreferredTagWithClass(kUTTypePNG, kUTTagClassMIMEType)), @"image/png");
  CHECK(UTTypeConformsTo(kUTTypeJPEG, kUTTypeImage) && !UTTypeConformsTo(kUTTypeImage, kUTTypeJPEG));
}

@interface Shop : NSObject <SKProductsRequestDelegate, SKPaymentTransactionObserver>
@property (nonatomic) NSMutableArray *said;
@end
@implementation Shop
- (void)productsRequest:(SKProductsRequest *)r didReceiveResponse:(SKProductsResponse *)a {
  [_said addObject:F(@"%d products, %@", (int)a.products.count,
                     [a.invalidProductIdentifiers componentsJoinedByString:@"+"])];
}
- (void)requestDidFinish:(SKRequest *)r { [_said addObject:@"finished"]; }
- (void)paymentQueue:(SKPaymentQueue *)queue updatedTransactions:(NSArray<SKPaymentTransaction *> *)all {
  for (SKPaymentTransaction *t in all) {
    [_said addObject:F(@"%@ %d %d", t.payment.productIdentifier, (int)t.transactionState, (int)t.error.code)];
    if (t.transactionState == SKPaymentTransactionStateFailed) [queue finishTransaction:t];
  }
}
@end
// What a monitor of the app's load asks for all the time, and gives back by its count: nothing of it stays mapped.
static vm_size_t mapped(void) {
  mach_task_basic_info_data_t info = {0};
  mach_msg_type_number_t n = MACH_TASK_BASIC_INFO_COUNT;
  INT(task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &n), KERN_SUCCESS);
  return info.virtual_size;
}
// What is worked out when it is first asked for, asked for by many threads at once. It has to be the app's first part.
void check_first(void) {
  enum { N = 8 };
  __block atomic_int ready = 0;
  dispatch_group_t all = dispatch_group_create();
  NSMutableArray *ids = [NSMutableArray array];
  for (int i = 0; i < N; i++) {
    dispatch_group_enter(all);
    [NSThread detachNewThreadWithBlock:^{
      ready++;
      while (ready < N) {}
      @autoreleasepool {
        NSUUID *mine = UIDevice.currentDevice.identifierForVendor;
        for (NSString *tag in @[ @"none", @"nor-this" ]) {  // each goes through every type there is
          [UTType typeWithFilenameExtension:tag];
          [UTType typeWithMIMEType:tag];
        }
        [UTTypePNG conformsToType:UTTypeAudio];
        @synchronized(ids) { [ids addObject:mine]; }
      }
      dispatch_group_leave(all);
    }];
  }
  dispatch_group_wait(all, DISPATCH_TIME_FOREVER);
  INT([NSSet setWithArray:ids].count, 1);
  INT(ids.count, N);
}
void check_threads(void) {
  unsigned service = 0;
  int relative = -1;
  INT(pthread_get_qos_class_np(pthread_self(), &service, &relative), 0);
  pthread_mutexattr_t fair;
  pthread_mutex_t lock;
  INT(pthread_mutexattr_init(&fair), 0);
  INT(pthread_mutexattr_setpolicy_np(&fair, PTHREAD_MUTEX_POLICY_FAIRSHARE_NP), 0);
  INT(pthread_mutex_init(&lock, &fair) || pthread_mutex_lock(&lock) || pthread_mutex_unlock(&lock), 0);
  CHECK(service == QOS_CLASS_USER_INTERACTIVE && relative == 0);
  pthread_override_t raised = pthread_override_qos_class_start_np(pthread_self(), QOS_CLASS_USER_INTERACTIVE, 0);
  CHECK(raised != NULL);
  INT(pthread_override_qos_class_end_np(raised), 0);
  long long least = LLONG_MAX;  // of a few rounds: other threads map something too
  for (int round = 0; round < 5; round++) {
    long long before = (long long)mapped();
    for (int i = 0; i < 300; i++) {
      thread_act_array_t list = NULL;
      mach_msg_type_number_t n = 0;
      if (task_threads(mach_task_self(), &list, &n) != KERN_SUCCESS || !list || !n || !list[n - 1]) INT(i, -1);
      vm_deallocate(mach_task_self(), (vm_address_t)list, n * sizeof *list);
    }
    least = MIN(least, (long long)mapped() - before);
  }
  CHECK(least < 1 << 20);
}

void check_absent(void) {
  CHECK(![MFMailComposeViewController canSendMail]);
  CHECK(![MFMessageComposeViewController canSendText]);
  SAME([MFMailComposeViewController new], nil);

  CMMotionManager *motion = [CMMotionManager new];
  CHECK(!motion.accelerometerAvailable && !motion.gyroAvailable && !motion.deviceMotionAvailable &&
        !motion.magnetometerAvailable);
  SAME(motion.accelerometerData, nil);
  CHECK(![CMPedometer isStepCountingAvailable] && ![CMMotionActivityManager isActivityAvailable] &&
        ![CMAltimeter isRelativeAltitudeAvailable]);
  CTTelephonyNetworkInfo *phone = [CTTelephonyNetworkInfo new];
  SAME(phone.subscriberCellularProvider, nil);
  SAME(phone.currentRadioAccessTechnology, nil);
  __block int answers = 0;
  [CTCellularPlanStatus requestAuthorizationForPhoneNumber:@"+15550001234" completion:^(CTCellularPlanStatusAuthorization s, NSError *e) { answers += s == CTCellularPlanStatusAuthorizationRestricted && !e; }];
  [CTCellularPlanStatus getStatusHintForPhoneNumber:@"+15550001234" completion:^(CTCellularPlanStatusAvailability a, CTCellularPlanStatusAvailabilityConfidence c, NSError *e) { answers += a == CTCellularPlanStatusAvailabilityUnavailable && e; }];
  [CTCellularPlanStatus getTokenWithCompletion:^(NSString *t, NSError *e) { answers += !t && e; }];
  [CTCellularPlanStatus checkValidityOfToken:@"x" completionHandler:^(BOOL valid, NSError *e) { answers += !valid && e; }];
  [[CTQuickSwitchManager new] getDeviceState:^(CTQuickSwitchState s, NSError *e) { answers += s == CTQuickSwitchStateNotEnrolled && !e; }];
  CTCellularPlanProperties *plan = [CTCellularPlanProperties new];
  plan.associatedIccid = @"89", plan.simCapability = CTCellularPlanCapabilityDataOnly, plan.supportedRegionCodes = @[ @"DE" ], plan.lifecycleProperties = [CTCellularPlanLifecycleProperties new];
  plan.lifecycleProperties.expirationDate.year = 2030;
  [[CTCellularPlanProvisioning new] updateCellularPlanProperties:plan completionHandler:^(NSError *e) { answers += e != nil; }];
  WAIT(answers == 6);
  plan = [NSKeyedUnarchiver unarchivedObjectOfClass:CTCellularPlanProperties.class fromData:[NSKeyedArchiver archivedDataWithRootObject:plan requiringSecureCoding:YES error:NULL] error:NULL];
  CHECK([plan.associatedIccid isEqual:@"89"] && plan.simCapability == CTCellularPlanCapabilityDataOnly && [plan.supportedRegionCodes isEqual:@[ @"DE" ]] && plan.lifecycleProperties.expirationDate.year == 2030);
  if (ATTrackingManager.trackingAuthorizationStatus == ATTrackingManagerAuthorizationStatusNotDetermined)
    SAME(ASIdentifierManager.sharedManager.advertisingIdentifier.UUIDString, @"00000000-0000-0000-0000-000000000000");

  Shop *shop = [Shop new];
  shop.said = [NSMutableArray array];
  SKProductsRequest *request = [[SKProductsRequest alloc] initWithProductIdentifiers:[NSSet setWithObject:@"gems"]];
  request.delegate = shop;
  [request start];
  WAIT(shop.said.count == 2);
  SAME([shop.said componentsJoinedByString:@", "], @"0 products, gems, finished");
  [shop.said removeAllObjects];
  SKPaymentQueue *queue = SKPaymentQueue.defaultQueue;
  CHECK([SKPaymentQueue canMakePayments]);
  [queue addTransactionObserver:shop];
  SKMutablePayment *payment = [SKMutablePayment new];
  payment.productIdentifier = @"gems";
  INT(payment.quantity, 1);
  [queue addPayment:payment];
  WAIT(shop.said.count == 2);
  SAME([shop.said componentsJoinedByString:@", "], @"gems 0 0, gems 2 0");
  INT(queue.transactions.count, 0);
  [queue removeTransactionObserver:shop];

  NSPersistentContainer *data = [NSPersistentContainer persistentContainerWithName:@"Model"];
  __block NSError *error = nil;
  [data loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *e) { error = e; }];
  SAME(error.domain, NSCocoaErrorDomain);
  NSError *fetch = nil;
  SAME([data.viewContext executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Note"] error:&fetch], nil);
  CHECK(fetch != nil);

  SAME(thrown(^{ (void)[[SFSafariViewController alloc] initWithURL:[NSURL URLWithString:@"ftp://example.com"]]; }),
       NSInvalidArgumentException);
  UIActivityIndicatorView *spinner = [UIActivityIndicatorView new];
  CHECK(!spinner.isAnimating);

  __block id loaded = nil;
  NSItemProvider *item = [[NSItemProvider alloc] initWithObject:@"text"];
  CHECK([item canLoadObjectOfClass:[NSString class]] && ![item canLoadObjectOfClass:[UIImage class]]);
  CHECK([item hasItemConformingToTypeIdentifier:@"public.text"]);
  [item loadObjectOfClass:[NSString class] completionHandler:^(id o, NSError *e) { loaded = o ?: e; }];
  WAIT(loaded);
  SAME(loaded, @"text");

  // Registered representations.
  item = [[NSItemProvider alloc] init];
  CHECK(item.registeredTypeIdentifiers.count == 0 && ![item canLoadObjectOfClass:[NSString class]]);
  [item registerObject:@"given" visibility:NSItemProviderRepresentationVisibilityAll];
  [item registerDataRepresentationForTypeIdentifier:@"public.json" visibility:NSItemProviderRepresentationVisibilityAll
                                        loadHandler:^NSProgress *(void (^done)(NSData *, NSError *)) {
                                          done([@"[1]" dataUsingEncoding:NSUTF8StringEncoding], nil);
                                          return nil;
                                        }];
  loaded = nil;
  [item loadObjectOfClass:[NSString class] completionHandler:^(id o, NSError *e) { loaded = o ?: e; }];
  WAIT(loaded);
  SAME(loaded, @"given");
  loaded = nil;
  [item loadFileRepresentationForTypeIdentifier:@"public.json" completionHandler:^(NSURL *u, NSError *e) {
    loaded = u ? [u.pathExtension stringByAppendingString:[NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:NULL]] : (id)e;
  }];
  WAIT(loaded);
  SAME(loaded, @"json[1]");
  item.suggestedName = @"12/25";  // no folder
  loaded = nil;
  [item loadFileRepresentationForTypeIdentifier:@"public.json" completionHandler:^(NSURL *u, NSError *e) { loaded = u.lastPathComponent ?: (id)e; }];
  WAIT(loaded);
  SAME(loaded, @"12-25.json");
  loaded = nil;
  [item loadDataRepresentationForTypeIdentifier:@"public.png" completionHandler:^(NSData *d, NSError *e) { loaded = d ?: (id)e; }];
  WAIT(loaded);
  CHECK([loaded isKindOfClass:[NSError class]] && [loaded code] == NSItemProviderItemUnavailableError);

  // As a link a file is its address, as anything else its bytes.
  NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"bytes.txt"]];
  [@"bytes" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  for (NSString *type in @[ @"public.file-url", @"public.url", @"public.plain-text" ]) {
    item = [[NSItemProvider alloc] initWithItem:file typeIdentifier:type];
    loaded = nil;
    [item loadDataRepresentationForTypeIdentifier:type
                                completionHandler:^(NSData *d, NSError *e) { loaded = d ?: (id)e; }];
    WAIT(loaded);
    NSString *text = [loaded isKindOfClass:[NSData class]] ? [[NSString alloc] initWithData:loaded encoding:4] : nil;
    SAME(text, [type hasSuffix:@"url"] ? file.absoluteString : @"bytes");
  }
}

static id again(id<NSSecureCoding> o) {  // archived and read
  NSError *error = nil;
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:YES error:&error];
  id read = d ? [NSKeyedUnarchiver unarchivedObjectOfClass:[(id)o class] fromData:d error:&error] : nil;
  return read ?: error;
}
static NSString *rights(void) {
  return F(@"photos %d add %d calendar %d reminders %d contacts %d",
           (int)[PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite],
           (int)[PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly],
           (int)[EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent],
           (int)[EKEventStore authorizationStatusForEntityType:EKEntityTypeReminder],
           (int)[CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts]);
}

@interface Picks : NSObject <PHPickerViewControllerDelegate, CNContactPickerDelegate, SFSafariViewControllerDelegate>
@end
@implementation Picks
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
  [picker dismissViewControllerAnimated:YES completion:nil];
  status(F(@"picked %d", (int)results.count));
}
- (void)contactPickerDidCancel:(CNContactPickerViewController *)picker { status(@"no contact"); }
- (void)safariViewController:(SFSafariViewController *)c didCompleteInitialLoad:(BOOL)fine {
  NSLog(@"safari loaded %d", fine);
}
- (void)safariViewControllerDidFinish:(SFSafariViewController *)c { status(@"safari done"); }
@end
void check_libraries(void) {
  static Picks *picks;
  picks = [Picks new];
  if ([PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite] == PHAuthorizationStatusNotDetermined)
    INT([CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts], CNAuthorizationStatusNotDetermined);
  NSError *error = nil;
  if ([CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts] != CNAuthorizationStatusAuthorized) {
    SAME([[CNContactStore new] unifiedContactsMatchingPredicate:[CNContact predicateForContactsMatchingName:@"A"]
                                                    keysToFetch:@[]
                                                          error:&error],
         nil);
    INT(error.code, CNErrorCodeAuthorizationDenied);
  }
  CNMutableContact *ada = [CNMutableContact new];
  ada.givenName = @"Ada";
  ada.familyName = @"Lovelace";
  ada.phoneNumbers = @[ [CNLabeledValue labeledValueWithLabel:CNLabelHome
                                                        value:[CNPhoneNumber phoneNumberWithStringValue:@"555 1234"]] ];
  CNContact *copy = [ada copy];
  ada.givenName = @"Augusta";
  SAME([CNContactFormatter stringFromContact:copy style:CNContactFormatterStyleFullName], @"Ada Lovelace");
  SAME(copy.phoneNumbers.firstObject.value.stringValue, @"555 1234");
  SAME([CNLabeledValue localizedStringForLabel:CNLabelHome], @"home");
  SAME(copy.nickname, @"");
  SAME(CNContactGivenNameKey, @"givenName");
  SAME([ada copy], ada);
  CHECK(![copy isEqual:ada]);
  INT([[ada copy] hash], ada.hash);
  SAME(again(copy), copy);
  CNMutablePostalAddress *home = [CNMutablePostalAddress new];
  home.street = @"12 St James's Square";
  home.city = @"London";
  CNPostalAddress *there = [home copy];
  SAME(there, home);
  INT(there.hash, home.hash);
  SAME(((CNPostalAddress *)again(there)).city, @"London");
  home.city = @"Paris";
  CHECK(![there isEqual:home]);
  CNLabeledValue *labeled = [CNLabeledValue labeledValueWithLabel:CNLabelWork value:there];
  SAME(again(labeled), labeled);
  CHECK(![labeled isEqual:[CNLabeledValue labeledValueWithLabel:CNLabelWork value:there]]);  // of another identifier

  EKEventStore *store = [EKEventStore new];
  EKEvent *event = [EKEvent eventWithEventStore:store];
  event.startDate = [NSDate dateWithTimeIntervalSince1970:86400];
  SAME(event.occurrenceDate, event.startDate);
  CHECK(![store saveEvent:event span:EKSpanThisEvent error:&error]);
  SAME(error.domain, EKErrorDomain);
  INT(error.code, EKErrorNoCalendar);
  INT([PHAsset fetchAssetsWithOptions:nil].count, 0);
  SAME([PHAsset fetchAssetsWithMediaType:PHAssetMediaTypeImage options:nil].firstObject, nil);

  if ([PHPhotoLibrary authorizationStatus] == PHAuthorizationStatusNotDetermined)
    INT([ALAssetsLibrary authorizationStatus], ALAuthorizationStatusNotDetermined);
  button(@"Photos", ^{
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:^(PHAuthorizationStatus s) {
      status(F(@"photos %d main %d old %d", (int)s, NSThread.isMainThread, (int)[PHPhotoLibrary authorizationStatus]));
    }];
  });
  button(@"Contacts", ^{
    [[CNContactStore new]
        requestAccessForEntityType:CNEntityTypeContacts
                 completionHandler:^(BOOL granted, NSError *e) { status(F(@"contacts %d %d", granted, (int)e.code)); }];
  });
  button(@"Calendar", ^{
    [store requestAccessToEntityType:EKEntityTypeEvent completion:^(BOOL granted, NSError *e) {
      status(F(@"calendar %d %d", granted, (int)[EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent]));
    }];
  });
  void (^told)(BOOL, NSError *) = ^(BOOL granted, NSError *e) { status(F(@"%d %@", granted, rights())); };
  button(@"Add event", ^{ [store requestWriteOnlyAccessToEventsWithCompletion:told]; });
  button(@"All events", ^{ [store requestFullAccessToEventsWithCompletion:told]; });
  button(@"Reminders", ^{ [store requestFullAccessToRemindersWithCompletion:told]; });
  button(@"Add photo", ^{
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly
                                               handler:^(PHAuthorizationStatus s) { told(s > 2, nil); }];
  });
  button(@"Rights", ^{ status(rights()); });
  button(@"Track", ^{
    [ATTrackingManager requestTrackingAuthorizationWithCompletionHandler:^(ATTrackingManagerAuthorizationStatus s) {
      BOOL zeros = [ASIdentifierManager.sharedManager.advertisingIdentifier.UUIDString hasPrefix:@"00000000-"];
      status(F(@"tracking %d zeros %d", (int)s, zeros));
    }];
  });
  button(@"Pick", ^{
    PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:[PHPickerConfiguration new]];
    p.delegate = picks;
    [root() presentViewController:p animated:YES completion:nil];
  });
  button(@"Person", ^{
    CNContactPickerViewController *p = [CNContactPickerViewController new];
    p.delegate = picks;
    [root() presentViewController:p animated:YES completion:nil];
  });
  button(@"Safari", ^{
    SFSafariViewController *p =
        [[SFSafariViewController alloc] initWithURL:[NSURL URLWithString:@"http://127.0.0.1:9/page"]];
    p.delegate = picks;
    [root() presentViewController:p animated:YES completion:nil];
  });
}

void check_accelerate(void) {
  float a[4] = {1, 2, 3, 4}, b[4] = {4, 3, 2, 1}, c[4], one;
  vDSP_vsub(b, 1, a, 1, c, 1, 4);  // a - b
  NEAR(c[0], -3, 0);
  NEAR(c[3], 3, 0);
  vDSP_dotpr(a, 1, b, 1, &one, 4);
  NEAR(one, 20, 0);
  vDSP_rmsqv(a, 1, &one, 4);
  NEAR(one, sqrt(7.5), 1e-6);
  // The packed transform of a cosine of one turn in 8 samples: twice n/2 in the first bin.
  float x[8], re[4], im[4];
  for (int i = 0; i < 8; i++) x[i] = cosf(2 * (float)M_PI * i / 8);
  DSPSplitComplex z = {re, im};
  FFTSetup setup = vDSP_create_fftsetup(3, kFFTRadix2);
  vDSP_ctoz((DSPComplex *)x, 2, &z, 1, 4);
  vDSP_fft_zrip(setup, &z, 1, 3, kFFTDirection_Forward);
  NEAR(re[1], 8, 1e-5);
  NEAR(re[0] + im[0] + re[2] + im[2] + re[3] + im[3] + im[1], 0, 1e-5);
  vDSP_destroy_fftsetup(setup);

  // A box of three over 0, 90, 90 (in every channel): what each style makes of the pixel outside.
  uint8_t row[12] = {0, 0, 0, 0, 90, 90, 90, 90, 90, 90, 90, 90}, made[12];
  vImage_Buffer from = {row, 1, 3, 12}, to = {made, 1, 3, 12};
  struct { vImage_Flags style; int want[3]; } boxes[] = {{kvImageEdgeExtend, {30, 60, 90}},
                                                         {kvImageBackgroundColorFill, {33, 60, 63}},
                                                         {kvImageTruncateKernel, {45, 60, 90}},
                                                         {kvImageCopyInPlace, {0, 60, 90}}};
  uint8_t ten[4] = {10, 10, 10, 10};
  for (int i = 0; i < 4; i++) {
    INT(vImageBoxConvolve_ARGB8888(&from, &to, NULL, 0, 0, 1, 3, ten, boxes[i].style), kvImageNoError);
    for (int x = 0; x < 3; x++) INT(made[4 * x + 2], boxes[i].want[x]);
  }

  // One pixel of 16 bits, gray and alpha, in both byte orders: nothing is written beyond it.
  uint8_t white[4] = {0, 0, 0, 255};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(), gray = CGColorSpaceCreateDeviceGray();
  CGContextRef context = CGBitmapContextCreate(white, 1, 1, 8, 4, rgb, kCGImageAlphaPremultipliedLast);
  CGImageRef black = CGBitmapContextCreateImage(context);
  for (int little = 0; little < 2; little++) {
    uint8_t pixel[4] = {7, 7, 7, 7};
    vImage_Buffer one = {pixel, 1, 1, 2};
    vImage_CGImageFormat format = {
        .bitsPerComponent = 8, .bitsPerPixel = 16, .colorSpace = gray,
        .bitmapInfo = (CGBitmapInfo)kCGImageAlphaLast | (little ? kCGBitmapByteOrder16Little : 0)};
    INT(vImageBuffer_InitWithCGImage(&one, &format, NULL, black, kvImageNoAllocate), kvImageNoError);
    SAME(hex(pixel, 4), little ? @"ff000707" : @"00ff0707");
  }
  CGImageRelease(black);
  CGContextRelease(context);
  CGColorSpaceRelease(gray);
  CGColorSpaceRelease(rgb);
}
