// What the app keeps of contacts, events, pictures, its search index and its background tasks. The second launch finds
// what the first one saved, and the buttons open the pickers.
#import "Check.h"
#import <BackgroundTasks/BackgroundTasks.h>
#import <ContactsUI/ContactsUI.h>
#import <CoreSpotlight/CoreSpotlight.h>
#import <EventKit/EventKit.h>
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>

static BOOL again(void) { return [NSUserDefaults.standardUserDefaults boolForKey:@"stores"]; }

// ---- Contacts ----
static CNMutableContact *person(NSString *given, NSString *family, NSString *phone, NSString *mail) {
  CNMutableContact *c = [CNMutableContact new];
  c.givenName = given;
  c.familyName = family;
  if (phone) c.phoneNumbers = @[ [CNLabeledValue labeledValueWithLabel:CNLabelHome value:[CNPhoneNumber phoneNumberWithStringValue:phone]] ];
  if (mail) c.emailAddresses = @[ [CNLabeledValue labeledValueWithLabel:CNLabelWork value:mail] ];
  return c;
}
static NSString *names(NSArray<CNContact *> *all) { return [[all valueForKey:@"givenName"] componentsJoinedByString:@" "]; }
static NSString *sorted(CNContactStore *store, CNContactSortOrder order) {
  CNContactFetchRequest *r = [[CNContactFetchRequest alloc] initWithKeysToFetch:@[ CNContactGivenNameKey ]];
  r.sortOrder = order;
  NSMutableArray *all = [NSMutableArray array];
  CHECK([store enumerateContactsWithFetchRequest:r error:NULL usingBlock:^(CNContact *c, BOOL *stop) { [all addObject:c]; }]);
  return names(all);
}
void check_contacts(void) {
  CNContactStore *store = [CNContactStore new];
  NSArray *keys = @[ CNContactGivenNameKey, CNContactPhoneNumbersKey ];
  NSError *error = nil;
  if (again()) {
    SAME(sorted(store, CNContactSortOrderFamilyName), @"Zoë Ada");
    CNContact *zoe = [store unifiedContactsMatchingPredicate:[CNContact predicateForContactsMatchingName:@"zoe"] keysToFetch:keys error:&error].firstObject;
    SAME(zoe.phoneNumbers.firstObject.value.stringValue, @"+44 20 7946 0999");
    SAME(zoe.phoneNumbers.firstObject.label, CNLabelHome);
    return;
  }
  __block int told = 0;
  id seen = [NSNotificationCenter.defaultCenter addObserverForName:CNContactStoreDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) { told++; }];
  CNMutableContact *ada = person(@"Ada", @"Lovelace", @"(020) 7946-0123", @"ada@example.com"), *bob = person(@"Bob", @"Moss", nil, nil),
                   *zoe = person(@"Zoë", @"Adams", @"+44 20 7946 0999", nil);
  ada.birthday = [NSDateComponents new];
  ada.birthday.month = 12;
  ada.birthday.day = 10;
  ada.note = @"first";
  CNSaveRequest *save = [CNSaveRequest new];
  for (CNMutableContact *c in @[ ada, bob, zoe ]) [save addContact:c toContainerWithIdentifier:nil];
  CHECK([store executeSaveRequest:save error:&error]);
  SAME(error, nil);
  WAIT(told == 1);
  SAME(sorted(store, CNContactSortOrderNone), @"Ada Bob Zoë");
  SAME(sorted(store, CNContactSortOrderFamilyName), @"Zoë Ada Bob");
  SAME(sorted(store, CNContactSortOrderGivenName), @"Ada Bob Zoë");
#define FOUND(predicate) names([store unifiedContactsMatchingPredicate:[CNContact predicate] keysToFetch:keys error:NULL])
  SAME(FOUND(predicateForContactsMatchingName:@"lov AD"), @"Ada");
  SAME(FOUND(predicateForContactsMatchingName:@"da"), @"");
  SAME(FOUND(predicateForContactsMatchingName:@""), @"");
  SAME(FOUND(predicateForContactsMatchingEmailAddress:@"ADA@example.com"), @"Ada");
  SAME(FOUND(predicateForContactsMatchingPhoneNumber:[CNPhoneNumber phoneNumberWithStringValue:@"2079460999"]), @"Zoë");
  SAME(FOUND(predicateForContactsMatchingPhoneNumber:[CNPhoneNumber phoneNumberWithStringValue:@"0999"]), @"");
  SAME(FOUND(predicateForContactsWithIdentifiers:@[ bob.identifier ]), @"Bob");
  SAME(FOUND(predicateForContactsInContainerWithIdentifier:store.defaultContainerIdentifier), @"Ada Bob Zoë");
  INT([store containersMatchingPredicate:nil error:NULL].count, 1);

  // Only what was asked for can be read, and saving it leaves the rest alone.
  CNMutableContact *part = [[store unifiedContactWithIdentifier:ada.identifier keysToFetch:keys error:&error] mutableCopy];
  CHECK([part isKeyAvailable:CNContactGivenNameKey] && ![part isKeyAvailable:CNContactNoteKey]);
  SAME(thrown(^{ (void)part.note; }), CNContactPropertyNotFetchedExceptionName);
  part.givenName = @"Augusta Ada";
  part.nickname = @"Countess";
  save = [CNSaveRequest new];
  [save updateContact:part];
  CHECK([store executeSaveRequest:save error:&error]);
  CNContact *whole = [store unifiedContactWithIdentifier:ada.identifier
                                            keysToFetch:@[ [CNContactFormatter descriptorForRequiredKeysForStyle:CNContactFormatterStyleFullName],
                                                           CNContactNoteKey, CNContactBirthdayKey ] error:&error];
  SAME([CNContactFormatter stringFromContact:whole style:CNContactFormatterStyleFullName], @"Augusta Ada Lovelace");
  SAME(whole.note, @"first");
  SAME(whole.nickname, @"Countess");
  INT(whole.birthday.day, 10);

  // A request is carried out whole or not at all.
  save = [CNSaveRequest new];
  part.givenName = @"Ada";
  [save updateContact:part];
  [save addContact:zoe toContainerWithIdentifier:nil];
  CHECK(![store executeSaveRequest:save error:&error]);
  INT(error.code, CNErrorCodeInsertedRecordAlreadyExists);
  SAME([error.userInfo[CNErrorUserInfoAffectedRecordIdentifiersKey] firstObject], zoe.identifier);
  SAME(sorted(store, CNContactSortOrderNone), @"Augusta Ada Bob Zoë");
  save = [CNSaveRequest new];
  [save updateContact:part];
  [save deleteContact:bob];
  CHECK([store executeSaveRequest:save error:&error]);
  SAME(sorted(store, CNContactSortOrderNone), @"Ada Zoë");
  CHECK(![store unifiedContactWithIdentifier:bob.identifier keysToFetch:keys error:&error]);
  INT(error.code, CNErrorCodeRecordDoesNotExist);
  save = [CNSaveRequest new];
  [save deleteContact:bob];
  CHECK(![store executeSaveRequest:save error:&error]);
  INT(error.code, CNErrorCodeRecordDoesNotExist);

  CNSaveRequest *nothing = nil;
  CHECK([store executeSaveRequest:nothing error:NULL]);

  // One that was fetched in part, taken away and added again is whole, with only that part.
  part = [[store unifiedContactWithIdentifier:ada.identifier keysToFetch:@[ CNContactGivenNameKey ] error:&error] mutableCopy];
  save = [CNSaveRequest new];
  [save deleteContact:part];
  CHECK([store executeSaveRequest:save error:&error]);
  save = [CNSaveRequest new];
  [save addContact:part toContainerWithIdentifier:nil];
  CHECK([store executeSaveRequest:save error:&error]);
  SAME(thrown(^{ SAME(sorted(store, CNContactSortOrderGivenName), @"Ada Zoë"); }), nil);
  SAME(thrown(^{ SAME(FOUND(predicateForContactsMatchingName:@"ada"), @"Zoë Ada"); }), nil);
  save = [CNSaveRequest new];
  [save deleteContact:part];
  CHECK([store executeSaveRequest:save error:&error]);
  save = [CNSaveRequest new];
  [save addContact:ada toContainerWithIdentifier:nil];
  unwritable(@"contacts", ^{
    NSError *failed = nil;
    CHECK(![store executeSaveRequest:save error:&failed]);
    INT(failed.code, CNErrorCodeDataAccessError);
  });
  SAME(sorted(store, CNContactSortOrderNone), @"Zoë");
  CHECK([store executeSaveRequest:save error:&error]);
  [NSNotificationCenter.defaultCenter removeObserver:seen];
}

// ---- Events ----
static NSString *titles(NSArray<EKCalendarItem *> *all) { return [[all valueForKey:@"title"] componentsJoinedByString:@" "]; }
void check_calendar(void) {
  EKEventStore *store = [EKEventStore new];
  NSDate *day = [NSDate dateWithTimeIntervalSinceReferenceDate:800000000];
#define ON(from, to, calendars_) [store eventsMatchingPredicate:[store predicateForEventsWithStartDate:[day dateByAddingTimeInterval:(from) * 3600] \
    endDate:[day dateByAddingTimeInterval:(to) * 3600] calendars:calendars_]]
  NSError *error = nil;
  if (again()) {
    SAME(titles(ON(0, 48, nil)), @"Lunch");
    SAME([ON(0, 48, nil).firstObject location], @"Rome");
    return;
  }
  EKCalendar *usual = store.defaultCalendarForNewEvents;
  CHECK(usual && usual.allowsContentModifications && usual.CGColor);
  SAME(usual.source.title, store.sources.firstObject.title);
  INT([store calendarsForEntityType:EKEntityTypeEvent].count, 1);
  EKCalendar *work = [EKCalendar calendarForEntityType:EKEntityTypeEvent eventStore:store];
  work.title = @"Work";
  work.CGColor = UIColor.redColor.CGColor;
  CHECK(![store saveCalendar:work commit:YES error:&error]);
  INT(error.code, EKErrorCalendarHasNoSource);
  work.source = usual.source;
  CHECK([store saveCalendar:work commit:YES error:&error]);
  SAME([store calendarWithIdentifier:work.calendarIdentifier].title, @"Work");

  EKEvent *(^event)(NSString *, double, double, EKCalendar *) = ^(NSString *title, double from, double to, EKCalendar *in) {
    EKEvent *e = [EKEvent eventWithEventStore:store];
    e.title = title;
    e.startDate = [day dateByAddingTimeInterval:from * 3600];
    e.endDate = [day dateByAddingTimeInterval:to * 3600];
    e.calendar = in;
    return e;
  };
  EKEvent *lunch = event(@"Lunch", 12, 13, usual), *meeting = event(@"Meeting", 9, 10, work), *late = event(@"Late", 72, 73, work);
  lunch.alarms = @[ [EKAlarm alarmWithRelativeOffset:-600] ];
  lunch.URL = [NSURL URLWithString:@"https://example.com/lunch"];
  CHECK(lunch.isNew && !lunch.eventIdentifier);
  CHECK([store saveEvent:lunch span:EKSpanThisEvent error:&error]);
  CHECK(!lunch.isNew && !lunch.hasChanges && lunch.eventIdentifier);
  CHECK([store saveEvent:meeting span:EKSpanThisEvent commit:NO error:&error] && [store saveEvent:late span:EKSpanThisEvent commit:NO error:&error]);
  SAME(titles(ON(0, 48, nil)), @"Lunch");  // the others are not committed
  __block int told = 0;
  id seen = [NSNotificationCenter.defaultCenter addObserverForName:EKEventStoreChangedNotification object:store queue:nil usingBlock:^(NSNotification *n) { told++; }];
  CHECK([store commit:&error]);
  WAIT(told);
  SAME(titles(ON(0, 48, nil)), @"Meeting Lunch");
  SAME(titles(ON(0, 100, @[ work ])), @"Meeting Late");
  SAME(titles(ON(10, 12, nil)), @"");
  SAME(titles(ON(9.5, 12.5, nil)), @"Meeting Lunch");
  EKEvent *there = [store eventWithIdentifier:lunch.eventIdentifier];
  SAME(there, lunch);
  SAME(there.URL.path, @"/lunch");
  NEAR(there.alarms.firstObject.relativeOffset, -600, 0);
  there.location = @"Rome";
  CHECK(there.hasChanges);
  CHECK([store saveEvent:there span:EKSpanThisEvent error:&error]);
  lunch.title = @"Dinner";
  CHECK([lunch refresh]);  // what is new there, and what was changed here
  SAME(lunch.location, @"Rome");
  SAME(lunch.title, @"Dinner");
  [lunch reset];
  SAME(lunch.title, @"Lunch");
  CHECK([store removeCalendar:work commit:YES error:&error]);  // with its events
  SAME(titles(ON(0, 100, nil)), @"Lunch");
  CHECK(![meeting refresh]);
  SAME(thrown(^{ [[EKEventStore new] saveEvent:lunch span:EKSpanThisEvent error:NULL]; }), NSInvalidArgumentException);

  EKEvent *nothing = nil;
  CHECK(![store saveEvent:nothing span:EKSpanThisEvent error:&error]);
  INT(error.code, EKErrorInternalFailure);
  EKEvent *tea = event(@"Tea", 16, 17, usual), *supper = event(@"Supper", 19, 20, usual);
  CHECK([store saveEvent:tea span:EKSpanThisEvent commit:NO error:&error]);
  unwritable(@"calendar", ^{
    NSError *failed = nil;
    CHECK(![store saveEvent:supper span:EKSpanThisEvent error:&failed] && failed);
  });
  CHECK(supper.isNew && !supper.eventIdentifier);
  SAME(titles(ON(0, 100, nil)), @"Lunch");
  CHECK([store commit:&error]);  // the one that waited
  SAME(titles(ON(0, 100, nil)), @"Lunch Tea");
  CHECK([store removeEvent:tea span:EKSpanThisEvent error:&error]);

  EKReminder *milk = [EKReminder reminderWithEventStore:store], *tax = [EKReminder reminderWithEventStore:store];
  milk.title = @"Milk";
  tax.title = @"Tax";
  milk.calendar = usual;
  CHECK(![store saveReminder:milk commit:YES error:&error]);
  INT(error.code, EKErrorCalendarDoesNotAllowReminders);
  milk.calendar = tax.calendar = store.defaultCalendarForNewReminders;
  tax.dueDateComponents = [NSCalendar.currentCalendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:day];
  milk.completed = YES;
  CHECK(milk.completionDate);
  CHECK([store saveReminder:milk commit:YES error:&error] && [store saveReminder:tax commit:YES error:&error]);
  __block NSArray *all, *open, *done;
  [store fetchRemindersMatchingPredicate:[store predicateForRemindersInCalendars:nil] completion:^(NSArray *r) { all = r; }];
  [store fetchRemindersMatchingPredicate:[store predicateForCompletedRemindersWithCompletionDateStarting:nil ending:nil calendars:nil]
                              completion:^(NSArray *r) { done = r; }];
  [store fetchRemindersMatchingPredicate:[store predicateForIncompleteRemindersWithDueDateStarting:[day dateByAddingTimeInterval:-86400] ending:day calendars:nil]
                              completion:^(NSArray *r) { open = r; }];
  WAIT(all && open && done);
  INT(all.count, 2);
  SAME(titles(done), @"Milk");
  SAME(titles(open), @"Tax");
  INT([open.firstObject dueDateComponents].day, tax.dueDateComponents.day);
  CHECK([store removeReminder:milk commit:YES error:&error] && ![store calendarItemWithIdentifier:milk.calendarItemIdentifier]);
  [NSNotificationCenter.defaultCenter removeObserver:seen];
}

// ---- Photos ----
@interface Watcher : NSObject <PHPhotoLibraryChangeObserver>
@property PHFetchResult *result;
@property PHFetchResultChangeDetails *details;
@property (atomic) int told;
@end
@implementation Watcher
- (void)photoLibraryDidChange:(PHChange *)change {
  self.details = [change changeDetailsForFetchResult:self.result];
  self.told++;
}
- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)context { self.told += error ? 100 : *(int *)context; }
@end
static UIImage *painted(UIColor *color, CGFloat w, CGFloat h) {
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  f.opaque = YES;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [color setFill];
    [c fillRect:CGRectMake(0, 0, w, h)];
  }];
}
void check_photos(void) {
  PHPhotoLibrary *library = PHPhotoLibrary.sharedPhotoLibrary;
  NSError *error = nil;
  if (again()) {
    INT([PHAsset fetchAssetsWithOptions:nil].count, 3);
    PHAssetCollection *trip = [PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeAlbum subtype:PHAssetCollectionSubtypeAny options:nil].firstObject;
    SAME(trip.localizedTitle, @"Rome");
    INT([PHAsset fetchAssetsInAssetCollection:trip options:nil].count, 1);
    return;
  }
  SAME(thrown(^{ [PHAssetChangeRequest creationRequestForAssetFromImage:painted(UIColor.redColor, 4, 4)]; }), NSInternalInconsistencyException);
  Watcher *watcher = [Watcher new];
  watcher.result = [PHAsset fetchAssetsWithOptions:nil];
  INT(watcher.result.count, 0);
  [library registerChangeObserver:watcher];
  __block NSString *red, *blue, *trip;
  CHECK([library performChangesAndWait:^{
    PHAssetChangeRequest *r = [PHAssetChangeRequest creationRequestForAssetFromImage:painted(UIColor.redColor, 60, 30)];
    r.creationDate = [NSDate dateWithTimeIntervalSinceReferenceDate:1000];
    r.location = [[CLLocation alloc] initWithLatitude:41.9 longitude:12.5];
    red = r.placeholderForCreatedAsset.localIdentifier;
    PHAssetCreationRequest *b = [PHAssetCreationRequest creationRequestForAsset];
    PHAssetResourceCreationOptions *o = [PHAssetResourceCreationOptions new];
    o.originalFilename = @"sea.png";
    [b addResourceWithType:PHAssetResourceTypePhoto data:UIImagePNGRepresentation(painted(UIColor.blueColor, 20, 40)) options:o];
    b.favorite = YES;
    blue = b.placeholderForCreatedAsset.localIdentifier;
    PHAssetCollectionChangeRequest *album = [PHAssetCollectionChangeRequest creationRequestForAssetCollectionWithTitle:@"Trip"];
    [album addAssets:@[ r.placeholderForCreatedAsset, b.placeholderForCreatedAsset ]];
    trip = album.placeholderForCreatedAssetCollection.localIdentifier;
  } error:&error]);
  SAME(error, nil);
  WAIT(watcher.told == 1);
  INT(watcher.details.insertedIndexes.count, 2);
  CHECK(watcher.details.hasIncrementalChanges && !watcher.details.removedIndexes.count);
  PHAsset *a = [PHAsset fetchAssetsWithLocalIdentifiers:@[ red ] options:nil].firstObject;
  INT(a.pixelWidth, 60);
  INT(a.pixelHeight, 30);
  INT(a.mediaType, PHAssetMediaTypeImage);
  NEAR(a.location.coordinate.latitude, 41.9, 1e-9);
  NEAR(a.creationDate.timeIntervalSinceReferenceDate, 1000, 0);
  PHFetchOptions *o = [PHFetchOptions new];
  o.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"creationDate" ascending:NO] ];
  SAME([PHAsset fetchAssetsWithOptions:o].firstObject.localIdentifier, blue);
  o.fetchLimit = 1;
  INT([PHAsset fetchAssetsWithOptions:o].count, 1);
  o = [PHFetchOptions new];
  o.predicate = [NSPredicate predicateWithFormat:@"favorite == YES AND mediaType == %d", PHAssetMediaTypeImage];
  SAME([PHAsset fetchAssetsWithOptions:o].firstObject.localIdentifier, blue);
  INT([[PHAsset fetchAssetsWithOptions:nil] countOfAssetsWithMediaType:PHAssetMediaTypeImage], 2);
  PHAssetCollection *favorites = [PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeSmartAlbum
                                                                         subtype:PHAssetCollectionSubtypeSmartAlbumFavorites options:nil].firstObject;
  INT([PHAsset fetchAssetsInAssetCollection:favorites options:nil].count, 1);

  // Pictures
  PHImageRequestOptions *now = [PHImageRequestOptions new];
  now.synchronous = YES;
  __block UIImage *got;
  [PHImageManager.defaultManager requestImageForAsset:a targetSize:CGSizeMake(20, 20) contentMode:PHImageContentModeAspectFit options:now
                                        resultHandler:^(UIImage *i, NSDictionary *info) { got = i; }];
  NEAR(got.size.width * got.scale, 20, 0.5);
  NEAR(got.size.height * got.scale, 10, 0.5);
  got = nil;
  __block BOOL main = NO;
  [PHImageManager.defaultManager requestImageForAsset:a targetSize:PHImageManagerMaximumSize contentMode:PHImageContentModeDefault options:nil
                                        resultHandler:^(UIImage *i, NSDictionary *info) { got = i, main = NSThread.isMainThread; }];
  CHECK(!got);
  WAIT(got);
  CHECK(main && got.size.width == 60);
  __block NSString *type;
  PHAsset *sea = [PHAsset fetchAssetsWithLocalIdentifiers:@[ blue ] options:nil].firstObject;
  [PHImageManager.defaultManager requestImageDataAndOrientationForAsset:sea options:now
      resultHandler:^(NSData *data, NSString *uti, CGImagePropertyOrientation way, NSDictionary *info) { type = data.length ? uti : nil; }];
  SAME(type, @"public.png");
  PHAssetResource *resource = [PHAssetResource assetResourcesForAsset:sea].firstObject;
  SAME(resource.originalFilename, @"sea.png");
  __block BOOL cancelled = NO;
  PHImageRequestID request = [PHImageManager.defaultManager requestImageForAsset:a targetSize:CGSizeMake(5, 5) contentMode:PHImageContentModeAspectFit options:nil
      resultHandler:^(UIImage *i, NSDictionary *info) { cancelled = !i && [info[PHImageCancelledKey] boolValue]; }];
  [PHImageManager.defaultManager cancelImageRequest:request];
  WAIT(cancelled);

  // A block that fails leaves nothing behind.
  NSURL *bad = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"bad.jpg"]];
  [[@"no picture" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:bad atomically:YES];
  CHECK(![library performChangesAndWait:^{
    [PHAssetChangeRequest creationRequestForAssetFromImage:painted(UIColor.greenColor, 5, 5)];
    [PHAssetChangeRequest creationRequestForAssetFromImageAtFileURL:bad];
  } error:&error]);
  SAME(error.domain, PHPhotosErrorDomain);
  INT([PHAsset fetchAssetsWithOptions:nil].count, 2);
  NSString *folder = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/.apksim/photos"];
  INT([NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL].count, 2);

  [library unregisterChangeObserver:watcher];
  // An album asks for a picture that is only made after it, and keeps what the app does not see of it.
  __block NSString *green;
  PHAsset *(^fetched)(NSString *) = ^(NSString *identifier) {
    PHFetchOptions *every = [PHFetchOptions new];
    every.includeHiddenAssets = YES;
    return [PHAsset fetchAssetsWithLocalIdentifiers:@[ identifier ] options:every].firstObject;
  };
  NSArray *(^members)(void) = ^{
    PHFetchOptions *every = [PHFetchOptions new];
    every.includeHiddenAssets = YES;
    PHAssetCollection *now = [PHAssetCollection fetchAssetCollectionsWithLocalIdentifiers:@[ trip ] options:nil].firstObject;
    NSMutableArray *all = [NSMutableArray array];
    for (PHAsset *one in [PHAsset fetchAssetsInAssetCollection:now options:every])
      [all addObject:[one.localIdentifier isEqual:red] ? @"red" : [one.localIdentifier isEqual:blue] ? @"blue" : @"green"];
    return all;
  };
#define CHANGE(...) CHECK([library performChangesAndWait:^{ __VA_ARGS__; } error:&error])
  PHAssetCollection *mine = [PHAssetCollection fetchAssetCollectionsWithLocalIdentifiers:@[ trip ] options:nil].firstObject;
  CHANGE(PHAssetCollectionChangeRequest *c = [PHAssetCollectionChangeRequest changeRequestForAssetCollection:mine];
         PHAssetChangeRequest *g = [PHAssetChangeRequest creationRequestForAssetFromImage:painted(UIColor.greenColor, 5, 5)];
         green = g.placeholderForCreatedAsset.localIdentifier;
         [c insertAssets:@[ g.placeholderForCreatedAsset ] atIndexes:[NSIndexSet indexSetWithIndex:1]]);
  SAME(members(), (@[ @"red", @"green", @"blue" ]));
  PHAsset *early = fetched(green);
  CHANGE([PHAssetChangeRequest changeRequestForAsset:early].favorite = YES);
  CHANGE([PHAssetChangeRequest changeRequestForAsset:early].hidden = YES);  // the object is of before it was a favorite
  CHECK(fetched(green).favorite && fetched(green).hidden);
  INT([PHAsset fetchAssetsInAssetCollection:mine options:nil].count, 2);
  CHANGE([PHAssetCollectionChangeRequest changeRequestForAssetCollection:mine].title = @"Trip 2");
  SAME(members(), (@[ @"red", @"green", @"blue" ]));
  CHANGE([[PHAssetCollectionChangeRequest changeRequestForAssetCollection:mine] moveAssetsAtIndexes:[NSIndexSet indexSetWithIndex:1] toIndex:0]);
  SAME(members(), (@[ @"blue", @"red", @"green" ]));
  o = [PHFetchOptions new];
  o.predicate = [NSPredicate predicateWithFormat:@"favorite == YES"];
  CHANGE([[PHAssetCollectionChangeRequest changeRequestForAssetCollection:mine assets:[PHAsset fetchAssetsInAssetCollection:mine options:o]] removeAssetsAtIndexes:[NSIndexSet indexSetWithIndex:0]]);
  SAME(members(), (@[ @"red", @"green" ]));
  CHANGE([[PHAssetCollectionChangeRequest changeRequestForAssetCollection:mine] removeAssets:@[ early ]];
         [[PHAssetCollectionChangeRequest changeRequestForAssetCollection:mine] addAssets:@[ sea ]]);
  SAME(members(), (@[ @"red", @"blue" ]));
  CHANGE([PHAssetCollectionChangeRequest changeRequestForAssetCollection:mine].title = @"Trip");

  // What cannot be written has not happened, and no file is gone.
  NSURL *moved = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"moved.png"]];
  [UIImagePNGRepresentation(painted(UIColor.redColor, 5, 5)) writeToURL:moved atomically:YES];
  unwritable(@"photos", ^{
    NSError *failed = nil;
    CHECK(![library performChangesAndWait:^{
      PHAssetResourceCreationOptions *move = [PHAssetResourceCreationOptions new];
      move.shouldMoveFile = YES;
      [[PHAssetCreationRequest creationRequestForAsset] addResourceWithType:PHAssetResourceTypePhoto fileURL:moved options:move];
      [PHAssetChangeRequest deleteAssets:@[ sea ]];
    } error:&failed]);
    INT(failed.code, PHPhotosErrorInternalError);
  });
  CHECK([NSFileManager.defaultManager fileExistsAtPath:moved.path] && fetched(blue));
  INT([NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL].count, 3);
  CHANGE([PHAssetChangeRequest deleteAssets:@[ early ]]);
  INT([NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL].count, 2);

  // Changes and deletions
  [library registerChangeObserver:watcher];
  watcher.result = [PHAsset fetchAssetsWithOptions:nil];
  watcher.told = 0;
  PHAssetCollection *album = [PHAssetCollection fetchAssetCollectionsWithLocalIdentifiers:@[ trip ] options:nil].firstObject;
  SAME(album.localizedTitle, @"Trip");
  INT([PHAsset fetchAssetsInAssetCollection:album options:nil].count, 2);
  CHECK([library performChangesAndWait:^{
    [PHAssetChangeRequest changeRequestForAsset:a].favorite = YES;
    [PHAssetChangeRequest deleteAssets:@[ sea ]];
    [PHAssetCollectionChangeRequest changeRequestForAssetCollection:album].title = @"Rome";
  } error:&error]);
  WAIT(watcher.told == 1);
  INT(watcher.details.removedIndexes.firstIndex, 1);
  INT(watcher.details.changedIndexes.firstIndex, 0);
  CHECK([PHAsset fetchAssetsWithLocalIdentifiers:@[ red ] options:nil].firstObject.favorite && !a.favorite);
  INT([PHAsset fetchAssetsInAssetCollection:album options:nil].count, 1);
  INT([NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:NULL].count, 1);

  // UIKit's way in, and a video
  static int one = 1;
  watcher.told = 0;
  [library unregisterChangeObserver:watcher];
  UIImageWriteToSavedPhotosAlbum(painted(UIColor.greenColor, 30, 30), watcher, @selector(image:didFinishSavingWithError:contextInfo:), &one);
  WAIT(watcher.told == 1);
  NSString *clip = [NSTemporaryDirectory() stringByAppendingPathComponent:@"clip.mp4"];
  [[[NSData alloc] initWithBase64EncodedString:@(getenv("DATA_CLIP") ?: "") options:0] writeToFile:clip atomically:YES];
  CHECK(UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(clip) && !UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(bad.path));
  UISaveVideoAtPathToSavedPhotosAlbum(clip, watcher, @selector(image:didFinishSavingWithError:contextInfo:), &one);
  WAIT(watcher.told == 2);
  PHAsset *video = [PHAsset fetchAssetsWithMediaType:PHAssetMediaTypeVideo options:nil].firstObject;
  CHECK(video.duration > 0.1 && video.pixelWidth > 0);
  __block AVAsset *movie;
  [PHImageManager.defaultManager requestAVAssetForVideo:video options:nil resultHandler:^(AVAsset *asset, AVAudioMix *mix, NSDictionary *info) { movie = asset; }];
  WAIT(movie);
  INT([movie tracksWithMediaType:AVMediaTypeVideo].count, 1);
  // The second launch finds an index with assets that have no file of their own: they are none.
  NSString *index = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/.apksim/photos.plist"];
  NSMutableDictionary *kept = [NSMutableDictionary dictionaryWithContentsOfFile:index];
  NSArray *damaged = @[ @{@"id" : @"1", @"type" : @1, @"file" : @""}, @{@"id" : @"2", @"type" : @1}, @{@"id" : @"3", @"type" : @1, @"file" : @".."},
                        @{@"id" : @"4", @"type" : @1, @"file" : @"/"} ];
  kept[@"assets"] = [kept[@"assets"] arrayByAddingObjectsFromArray:damaged];
  CHECK([kept writeToFile:index atomically:YES]);
}

// ---- The search index ----
static NSString *found(NSString *text) {
  CSSearchQueryContext *c = [CSSearchQueryContext new];
  c.fetchAttributes = @[ @"title" ];
  CSSearchQuery *q = [[CSSearchQuery alloc] initWithQueryString:text queryContext:c];
  NSMutableArray *all = [NSMutableArray array];
  __block NSString *result;
  q.foundItemsHandler = ^(NSArray<CSSearchableItem *> *items) {
    for (CSSearchableItem *i in items) [all addObject:i.attributeSet.contentDescription ? @"too much" : i.attributeSet.title ?: @"-"];
  };
  q.completionHandler = ^(NSError *e) {
    result = e ? F(@"error %ld", (long)e.code) : [[all sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"|"];
  };
  [q start];
  WAIT(result);
  return result;
}
static NSString *typed(NSString *text, NSInteger most) {
  CSUserQueryContext *c = CSUserQueryContext.userQueryContext;
  c.fetchAttributes = @[ @"title" ];
  c.enableRankedResults = YES, c.maxResultCount = most;
  CSUserQuery *q = [[CSUserQuery alloc] initWithUserQueryString:text userQueryContext:c];
  NSMutableArray *all = [NSMutableArray array];
  __block NSString *result;
  q.foundItemsHandler = ^(NSArray<CSSearchableItem *> *items) { for (CSSearchableItem *i in items) [all addObject:i.attributeSet.title ?: @"-"]; };
  q.foundSuggestionsHandler = ^(NSArray<CSSuggestion *> *some) { for (CSSuggestion *s in some) [all addObject:[@"+" stringByAppendingString:s.localizedAttributedSuggestion.string]]; };
  q.completionHandler = ^(NSError *e) { result = [all componentsJoinedByString:@"|"]; };
  [q start];
  WAIT(result);
  return result;
}
@protocol Greets
- (NSString *)uppercaseString;
- (id)self;
@end
static void check_checker(void) {
  NSString *text = @"hello";
  id c = [[NSProtocolChecker alloc] initWithTarget:text protocol:@protocol(Greets)];
  SAME([c uppercaseString], @"HELLO");
  CHECK([c respondsToSelector:@selector(uppercaseString)] && ![c respondsToSelector:@selector(lowercaseString)]);
  BOOL refused = NO;
  @try { [c lowercaseString]; } @catch (NSException *e) { refused = [e.name isEqual:NSInvalidArgumentException]; }
  CHECK(refused);
  SAME(([[CSLocalizedString alloc] initWithLocalizedStrings:@{@"en" : @"Song", @"fr" : @"Chanson"}].localizedString), @"Song");
}
void check_search(void) {
  CSSearchableIndex *index = CSSearchableIndex.defaultSearchableIndex;
  if (again()) {
    SAME(found(@"title == \"*\""), @"Paris");
    return;
  }
  CHECK(CSSearchableIndex.isIndexingAvailable);
  NSMutableArray *items = [NSMutableArray array];
  void (^add)(NSString *, NSString *, void (^)(CSSearchableItemAttributeSet *)) = ^(NSString *title, NSString *domain, void (^more)(CSSearchableItemAttributeSet *)) {
    CSSearchableItemAttributeSet *a = [[CSSearchableItemAttributeSet alloc] initWithItemContentType:@"public.text"];
    a.title = title;
    a.contentDescription = @"not asked for";
    more(a);
    [items addObject:[[CSSearchableItem alloc] initWithUniqueIdentifier:title domainIdentifier:domain attributeSet:a]];
  };
  CSCustomAttributeKey *key = [[CSCustomAttributeKey alloc] initWithKeyName:@"com_example_stars"];
  CHECK(![[CSCustomAttributeKey alloc] initWithKeyName:@"com.example"]);
  add(@"Paris", @"places.france", ^(CSSearchableItemAttributeSet *a) { a.duration = @5, a.authorNames = @[ @"Frédéric", @"Tim" ]; });
  add(@"I love Paris", @"places", ^(CSSearchableItemAttributeSet *a) { a.duration = @15, a.completionDate = [NSDate date]; });
  add(@"Comparison", @"words", ^(CSSearchableItemAttributeSet *a) { a.completionDate = [NSDate dateWithTimeIntervalSinceNow:-20 * 86400]; });
  add(@"MyWindowClass", @"wordsmith", ^(CSSearchableItemAttributeSet *a) { [a setValue:@4 forCustomKey:key]; });
  add(@"NSWindow", nil, ^(CSSearchableItemAttributeSet *a) { a.keywords = @[ @"a*b" ]; });
  add(@"gone", nil, ^(CSSearchableItemAttributeSet *a) {});
  [items.lastObject setExpirationDate:[NSDate dateWithTimeIntervalSinceNow:-1]];
  __block int done = 0;
  [index indexSearchableItems:items completionHandler:^(NSError *e) { done += e ? 100 : 1; }];
  WAIT(done == 1);
  __block NSInteger failed = 0;
  unwritable(@"spotlight", ^{ [index deleteAllSearchableItemsWithCompletionHandler:^(NSError *e) { failed = e.code; }]; });
  WAIT(failed == CSIndexErrorCodeIndexUnavailableError);
  SAME(found(@"title == \"Paris\""), @"Paris");
  SAME(found(@"title == 'paris'"), @"");
  SAME(found(@"title == \"paris\"wc"), @"I love Paris|Paris");
  SAME(found(@"title == \"*paris*\"c"), @"Comparison|I love Paris|Paris");
  SAME(found(@"title == \"par*\"c"), @"Paris");
  SAME(found(@"title == \"*paris\"c"), @"I love Paris|Paris");
  SAME(found(@"title == \"Window\"w"), @"MyWindowClass");
  SAME(found(@"title != \"*Window*\""), @"Comparison|I love Paris|Paris");
  SAME(found(@"authorNames == \"frederic\"cd && (duration < 3 || duration >= 5)"), @"Paris");
  SAME(found(@"authorNames == \"frederic\"c"), @"");
  SAME(found(@"InRange(duration, 10, 15)"), @"I love Paris");
  SAME(found(@"InRange(completionDate,$time.today(-10),$time.today)"), @"I love Paris");
  SAME(found(@"completionDate < $time.today"), @"Comparison");
  SAME(found(@"completionDate != \"*\" && com_example_stars == 4"), @"MyWindowClass");
  SAME(found(@"keywords == \"a\\*b\""), @"NSWindow");
  SAME(found(@"keywords == \"a*\\*\""), @"");
  for (NSString *bad in @[ @"", @"title", @"title == ", @"title == \"x", @"(title == \"x\"", @"title == \"x\" &&", @"title < \"x\"", @"title == \"x\" y",
                           [@"" stringByPaddingToLength:2000 withString:@"(" startingAtIndex:0] ])
    SAME(found(bad), F(@"error %d", (int)CSSearchQueryErrorCodeInvalidQuery));

  CSSearchableIndex *own = [[CSSearchableIndex alloc] initWithName:@"own"];
  [own beginIndexBatch];
  [own indexSearchableItems:@[ items[0] ] completionHandler:nil];
  SAME(found(@"title == \"Paris\""), @"Paris");
  [own endIndexBatchWithClientState:[NSData dataWithBytes:"7" length:1] completionHandler:^(NSError *e) { done += e ? 100 : 1; }];
  WAIT(done == 2);
  SAME(found(@"title == \"Paris\""), @"Paris|Paris");
  check_checker();
  SAME(typed(@"par", 1), @"Paris|+paris");
  SAME(typed(@"love PAR", 9), @"I love Paris|+love paris");
  SAME(typed(@"nothing like it", 9), @"");
  SAME(typed(@"", 9), @"");
  __block NSData *state;
  [own fetchLastClientStateWithCompletionHandler:^(NSData *d, NSError *e) { state = d; }];
  WAIT(state);
  INT(*(const char *)state.bytes, '7');
  [own deleteAllSearchableItemsWithCompletionHandler:^(NSError *e) { done++; }];
  [index deleteSearchableItemsWithDomainIdentifiers:@[ @"word", @"words" ] completionHandler:^(NSError *e) { done++; }];
  [index deleteSearchableItemsWithIdentifiers:@[ @"I love Paris", @"NSWindow" ] completionHandler:^(NSError *e) { done++; }];
  WAIT(done == 5);
  SAME(found(@"title == \"*\""), @"MyWindowClass|Paris");
  [index deleteSearchableItemsWithDomainIdentifiers:@[ @"wordsmith" ] completionHandler:^(NSError *e) { done++; }];
  WAIT(done == 6);
}

// ---- Background tasks, which check.py launches ----
void check_background(void) {
  BGTaskScheduler *scheduler = BGTaskScheduler.sharedScheduler;
  __block NSArray<BGTaskRequest *> *pending;
#define PENDING() (pending = nil, [scheduler getPendingTaskRequestsWithCompletionHandler:^(NSArray *all) { pending = all; }])
  CHECK(![scheduler registerForTaskWithIdentifier:@"other" usingQueue:nil launchHandler:^(BGTask *t) {}]);
  CHECK([scheduler registerForTaskWithIdentifier:@"refresh" usingQueue:dispatch_get_main_queue() launchHandler:^(BGTask *t) {
    fprintf(stderr, "launched %s %s main %d\n", t.identifier.UTF8String, class_getName(t.class), NSThread.isMainThread);
    [t setTaskCompletedWithSuccess:YES];
  }]);
  CHECK([scheduler registerForTaskWithIdentifier:@"clean" usingQueue:nil launchHandler:^(BGTask *t) {
    __weak BGTask *weak = t;
    t.expirationHandler = ^{
      fprintf(stderr, "expired %s\n", weak.identifier.UTF8String);
      [weak setTaskCompletedWithSuccess:NO];
    };
    fprintf(stderr, "launched %s main %d\n", t.identifier.UTF8String, NSThread.isMainThread);
  }]);
  if (again()) {
    PENDING();
    WAIT(pending);
    SAME([[pending valueForKey:@"identifier"] firstObject], @"clean");
    CHECK([pending.firstObject isKindOfClass:[BGProcessingTaskRequest class]] && ((BGProcessingTaskRequest *)pending.firstObject).requiresExternalPower);
    return;
  }
  SAME(thrown(^{ [scheduler registerForTaskWithIdentifier:@"clean" usingQueue:nil launchHandler:^(BGTask *t) {}]; }), NSInternalInconsistencyException);
  NSError *error = nil;
  CHECK(![scheduler submitTaskRequest:[[BGAppRefreshTaskRequest alloc] initWithIdentifier:@"other"] error:&error]);
  INT(error.code, BGTaskSchedulerErrorCodeNotPermitted);
  BGAppRefreshTaskRequest *refresh = [[BGAppRefreshTaskRequest alloc] initWithIdentifier:@"refresh"];
  refresh.earliestBeginDate = [NSDate dateWithTimeIntervalSinceNow:900];
  CHECK([scheduler submitTaskRequest:refresh error:&error] && [scheduler submitTaskRequest:refresh error:&error]);  // replaces the first
  CHECK(![scheduler submitTaskRequest:[[BGAppRefreshTaskRequest alloc] initWithIdentifier:@"clean"] error:&error]);
  INT(error.code, BGTaskSchedulerErrorCodeTooManyPendingTaskRequests);
  BGProcessingTaskRequest *clean = [[BGProcessingTaskRequest alloc] initWithIdentifier:@"clean"];
  clean.requiresExternalPower = YES;
  CHECK([scheduler submitTaskRequest:clean error:&error]);
  PENDING();
  WAIT(pending.count == 2);
  [scheduler cancelTaskRequestWithIdentifier:@"refresh"];
  PENDING();
  WAIT(pending.count == 1);
  CHECK([scheduler submitTaskRequest:refresh error:&error]);
  __block BGContinuedProcessingTask *running;
  CHECK([scheduler registerForTaskWithIdentifier:@"export.1" usingQueue:nil launchHandler:^(BGTask *t) { running = (id)t; }]);
  CHECK([scheduler submitTaskRequest:[[BGContinuedProcessingTaskRequest alloc] initWithIdentifier:@"export.1" title:@"Export" subtitle:@"of all"] error:&error]);
  WAIT(running);
  SAME(running.title, @"Export");
  running.progress.totalUnitCount = 1;
  [running setTaskCompletedWithSuccess:YES];
}

// ---- The pickers ----
@interface Pickers : NSObject <CNContactPickerDelegate, PHPickerViewControllerDelegate, UINavigationControllerDelegate, UIImagePickerControllerDelegate>
@end
@implementation Pickers
- (void)contactPicker:(CNContactPickerViewController *)p didSelectContact:(CNContact *)c { NSLog(@"picked %@ %@", c.givenName, c.phoneNumbers.firstObject.value.stringValue); }
- (void)contactPicker:(CNContactPickerViewController *)p didSelectContactProperty:(CNContactProperty *)c { NSLog(@"picked %@ %@ %@", c.contact.givenName, c.key, c.value); }
- (void)contactPickerDidCancel:(CNContactPickerViewController *)p { NSLog(@"picked nobody"); }
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
  [picker dismissViewControllerAnimated:YES completion:nil];
  NSLog(@"picked %lu named %d", (unsigned long)results.count, results.firstObject.assetIdentifier != nil);
  for (PHPickerResult *r in results) {
    NSItemProvider *p = r.itemProvider;
    if ([p canLoadObjectOfClass:[UIImage class]])
      [p loadObjectOfClass:[UIImage class] completionHandler:^(UIImage *image, NSError *error) { NSLog(@"image %g", image.size.width * image.scale); }];
    else [p loadFileRepresentationForTypeIdentifier:@"public.movie" completionHandler:^(NSURL *url, NSError *error) {
      NSLog(@"movie %@ %d", url.pathExtension, (int)[NSData dataWithContentsOfURL:url].length > 100);
    }];
  }
}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
  [picker dismissViewControllerAnimated:YES completion:nil];
  UIImage *whole = info[UIImagePickerControllerOriginalImage];
  NSLog(@"old picker %@ %g file %d asset %d", info[UIImagePickerControllerMediaType], whole.size.width * whole.scale,
        [NSFileManager.defaultManager fileExistsAtPath:[info[UIImagePickerControllerImageURL] path]], info[UIImagePickerControllerPHAsset] != nil);
}
@end
void check_buttons(void) {
  static Pickers *pickers;
  pickers = [Pickers new];
  UIViewController *root = UIApplication.sharedApplication.delegate.window.rootViewController;
  UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectMake(20, 100, 300, 300)];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.distribution = UIStackViewDistributionFillEqually;
  [root.view addSubview:stack];
  void (^button)(NSString *, UIViewController * (^)(void)) = ^(NSString *title, UIViewController * (^make)(void)) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem
                             primaryAction:[UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *a) {
      [root presentViewController:make() animated:NO completion:nil];
    }]];
    [stack addArrangedSubview:b];
  };
  CNContactPickerViewController * (^person)(void) = ^{
    CNContactPickerViewController *p = [CNContactPickerViewController new];
    p.delegate = pickers;
    return p;
  };
  button(@"Person", ^UIViewController * { return person(); });
  button(@"Number", ^UIViewController * {
    CNContactPickerViewController *p = person();
    p.predicateForEnablingContact = [NSPredicate predicateWithFormat:@"emailAddresses.@count > 0"];
    p.predicateForSelectionOfContact = [NSPredicate predicateWithValue:NO];
    p.predicateForSelectionOfProperty = [NSPredicate predicateWithFormat:@"key == 'emailAddresses'"];
    return p;
  });
  UIViewController * (^photos)(NSInteger, PHPickerFilter *) = ^UIViewController *(NSInteger limit, PHPickerFilter *filter) {
    PHPickerConfiguration *c = limit ? [PHPickerConfiguration new] : [[PHPickerConfiguration alloc] initWithPhotoLibrary:PHPhotoLibrary.sharedPhotoLibrary];
    c.selectionLimit = limit;
    c.filter = filter;
    PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:c];
    p.delegate = pickers;
    return p;
  };
  button(@"One photo", ^UIViewController * { return photos(1, PHPickerFilter.imagesFilter); });
  button(@"All photos", ^UIViewController * { return photos(0, nil); });
  button(@"Old picker", ^UIViewController * {
    UIImagePickerController *p = [UIImagePickerController new];
    p.delegate = pickers;
    return p;
  });
  [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"stores"];
}
