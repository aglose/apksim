// Asking for access: a sheet with a switch for each kind of data. The answers are permissions of the runner,
// "health/share/TYPE" and "health/read/TYPE", so that `permission grant health` answers for all of them. For what is allowed one by one,
// a medication or a prescription, they are "health/read/medication:NAME" and "health/read/object:UUID".
#import "HK_Private.h"

static NSString *key(NSString *verb, HKObjectType *type) {
  return [NSString stringWithFormat:@"health/%@/%@", verb, type.identifier];
}
static NSArray<HKObjectType *> *sorted(NSArray<HKObjectType *> *types) {
  return [types sortedArrayUsingComparator:^NSComparisonResult(HKObjectType *a, HKObjectType *b) {
    return [[a _apxTitle] localizedCaseInsensitiveCompare:[b _apxTitle]];
  }];
}

@interface ApxHealthRow : NSObject
@property (nonatomic) NSString *title, *key;
@end
@implementation ApxHealthRow
@end
static ApxHealthRow *row(NSString *title, NSString *key) {
  ApxHealthRow *r = [ApxHealthRow new];
  r.title = title, r.key = key;
  return r;
}
static NSArray<ApxHealthRow *> *rows(NSString *verb, NSArray<HKObjectType *> *types) {
  NSMutableArray *all = [NSMutableArray array];
  for (HKObjectType *t in types) [all addObject:row([t _apxTitle], key(verb, t))];
  return all;
}

@interface ApxHealthSheet : UITableViewController
@property (nonatomic) NSArray<ApxHealthRow *> *share, *read;
@property (nonatomic) NSString *what, *usage;  // of the question; the key of Info.plist that explains the reading
@property (nonatomic, copy) void (^refused)(void);  // for who wants to know that nothing was chosen
@property (nonatomic) NSMutableSet<NSString *> *on;
@property (nonatomic, copy) void (^done)(NSDictionary<NSString *, NSNumber *> *answers);
@end
@implementation ApxHealthSheet
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Health Access";
  self.on = self.on ?: [NSMutableSet set];
  self.modalInPresentation = YES;  // it wants an answer
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Don’t Allow" style:UIBarButtonItemStylePlain
                                                                          target:self action:@selector(refuse)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Allow" style:UIBarButtonItemStyleDone
                                                                           target:self action:@selector(allow)];
  self.navigationItem.rightBarButtonItem.enabled = self.on.count > 0;
  UILabel *text = [[UILabel alloc] initWithFrame:CGRectInset(CGRectMake(0, 0, self.view.bounds.size.width, 70), 20, 10)];
  text.text = [NSString stringWithFormat:@"“%@” would like to access %@.", ApxAppName(), self.what ?: @"and update your Health data"];
  text.numberOfLines = 0;
  text.textAlignment = NSTextAlignmentCenter;
  text.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 70)];
  [header addSubview:text];
  self.tableView.tableHeaderView = header;
}
- (NSString *)keyAt:(NSIndexPath *)at {
  return ([self sharesIn:at.section] ? self.share : self.read)[at.row].key;
}
- (BOOL)sharesIn:(NSInteger)section { return section == 1 && self.share.count; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 1 + (self.share.count > 0) + (self.read.count > 0); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
  return !s ? 1 : [self sharesIn:s] ? self.share.count : self.read.count;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
  return !s ? nil : [NSString stringWithFormat:@"Allow “%@” to %@", ApxAppName(), [self sharesIn:s] ? @"write" : @"read"];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  if (!s) return nil;
  NSString *why = ApxUsage([self sharesIn:s] ? @"NSHealthUpdateUsageDescription" : self.usage ?: @"NSHealthShareUsageDescription");
  return [@"App Explanation: " stringByAppendingString:why ?: @""];
}
- (NSUInteger)total { return self.share.count + self.read.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)at {
  UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  if (!at.section) {
    cell.textLabel.text = self.on.count == [self total] ? @"Turn Off All" : @"Turn On All";
    cell.textLabel.textColor = t.tintColor;
    return cell;
  }
  cell.textLabel.text = ([self sharesIn:at.section] ? self.share : self.read)[at.row].title;
  cell.selectionStyle = UITableViewCellSelectionStyleNone;
  UISwitch *s = [UISwitch new];
  s.on = [self.on containsObject:[self keyAt:at]];
  s.accessibilityLabel = cell.textLabel.text;
  [s addAction:[UIAction actionWithHandler:^(UIAction *a) { [self turn:[self keyAt:at] on:((UISwitch *)a.sender).on]; }]
      forControlEvents:UIControlEventValueChanged];
  cell.accessoryView = s;
  return cell;
}
- (void)turn:(NSString *)one on:(BOOL)on {
  if (on) [self.on addObject:one];
  else [self.on removeObject:one];
  self.navigationItem.rightBarButtonItem.enabled = self.on.count > 0;
  [self.tableView reloadRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:0 inSection:0] ] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)at {
  [t deselectRowAtIndexPath:at animated:YES];
  if (at.section) return;
  BOOL on = self.on.count < [self total];
  [self.on removeAllObjects];
  if (on) {
    for (ApxHealthRow *r in self.share) [self.on addObject:r.key];
    for (ApxHealthRow *r in self.read) [self.on addObject:r.key];
  }
  self.navigationItem.rightBarButtonItem.enabled = on;
  [t reloadData];
}
- (void)end {
  NSMutableDictionary *answers = [NSMutableDictionary dictionary];
  for (ApxHealthRow *r in self.share) answers[r.key] = [self.on containsObject:r.key] ? @1 : @-1;
  for (ApxHealthRow *r in self.read) answers[r.key] = [self.on containsObject:r.key] ? @1 : @-1;
  void (^done)(NSDictionary *) = self.done;
  [self.navigationController dismissViewControllerAnimated:YES completion:^{ done(answers); }];
}
- (void)allow { [self end]; }
- (void)refuse {
  if (self.refused) return [self.navigationController dismissViewControllerAnimated:YES completion:self.refused];
  [self.on removeAllObjects];
  [self end];
}
@end

static NSArray<HKObjectType *> *unanswered(NSString *verb, NSSet<HKObjectType *> *types) {  // those without an answer
  ApxHealthBegin();
  NSMutableArray *out = [NSMutableArray array];
  for (HKObjectType *t in types)
    if (!ApxPermission(key(verb, t))) [out addObject:t];
  return sorted(out);
}
static BOOL isRecord(HKObjectType *t) { return [t isKindOfClass:[HKClinicalType class]]; }
static NSSet<HKObjectType *> *records(NSSet<HKObjectType *> *types, BOOL which) {
  return [types objectsPassingTest:^BOOL(HKObjectType *t, BOOL *stop) { return isRecord(t) == which; }];
}
static void need(NSSet<HKObjectType *> *types, NSString *usage, NSString *what) {
  if (types.count && !ApxUsage(usage).length)
    ApxHKRaise(@"%@ must be set in the app's Info.plist in order to request %@ authorization for the following types: %@", usage,
               what, [[types.allObjects valueForKey:@"identifier"] componentsJoinedByString:@", "]);
}
static void check(NSSet<HKObjectType *> *share, NSSet<HKObjectType *> *read) {
  for (HKObjectType *t in share)  // clinical records are only read
    if ([t isKindOfClass:[HKCorrelationType class]] || isRecord(t)) ApxHKRaise(@"Authorization to share the following types is disallowed: %@", t);
  for (HKObjectType *t in read)
    if ([t isKindOfClass:[HKCorrelationType class]]) ApxHKRaise(@"Authorization to read the following types is disallowed: %@", t);
  need(share, @"NSHealthUpdateUsageDescription", @"share");
  need(records(read, NO), @"NSHealthShareUsageDescription", @"read");
  need(records(read, YES), @"NSHealthClinicalHealthRecordsShareUsageDescription", @"read");
}
static NSError *oneByOne(NSSet<HKObjectType *> *read) {
  for (HKObjectType *t in read)
    if (t.requiresPerObjectAuthorization) return ApxHKError(HKErrorInvalidArgument, [NSString stringWithFormat:@"%@ is authorized object by object", t]);
  return nil;
}
// Shows the sheets that `make` gives, one after the other, behind those that others wait for; it gets the number of the one, and gives nil after the last.
static void show(UIViewController *presenter, ApxHealthSheet * (^make)(int number, void (^next)(void)), void (^done)(void)) {
  static NSMutableArray<void (^)(void)> *waiting;  // one question at a time
  void (^end)(void) = ^{
    done();
    [waiting removeObjectAtIndex:0];
    if (waiting.count) waiting[0]();
  };
  __block int number = 0;
  __block void (^step)(void);
  void (^ask)(void) = ^{
    ApxHealthSheet *sheet = make(number++, ^{ step(); });
    UIViewController *from = presenter;
    for (UIWindow *w in UIApplication.sharedApplication.windows)
      if (!from && w.isKeyWindow) from = w.rootViewController;
    if (!from) from = UIApplication.sharedApplication.windows.firstObject.rootViewController;
    while (from.presentedViewController && !from.presentedViewController.isBeingDismissed) from = from.presentedViewController;
    if (sheet && !from) apx_log("HealthKit: no window to ask in: access stays undetermined");
    if (sheet && from) return [from presentViewController:[[UINavigationController alloc] initWithRootViewController:sheet] animated:YES completion:nil];
    end();
    step = nil;
  };
  step = ask;
  ApxOnMain(^{
    if (!waiting) waiting = [NSMutableArray array];
    [waiting addObject:ask];
    if (waiting.count == 1) ask();
  });
}

@implementation HKHealthStore (HKAuthorization)
- (void)getRequestStatusForAuthorizationToShareTypes:(NSSet<HKSampleType *> *)share readTypes:(NSSet<HKObjectType *> *)read
                                          completion:(void (^)(HKAuthorizationRequestStatus, NSError *))completion {
  check(share, read);
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    NSError *error = oneByOne(read);
    if (error) return completion(HKAuthorizationRequestStatusUnknown, error);
    BOOL asks = unanswered(@"share", share).count || unanswered(@"read", read).count;
    completion(asks ? HKAuthorizationRequestStatusShouldRequest : HKAuthorizationRequestStatusUnnecessary, nil);
  });
}
- (void)requestAuthorizationToShareTypes:(NSSet<HKSampleType *> *)share readTypes:(NSSet<HKObjectType *> *)read
                              completion:(void (^)(BOOL, NSError *))completion {
  check(share, read);
  void (^answer)(NSError *) = ^(NSError *error) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ completion(!error, error); });
  };
  NSError *wrong = oneByOne(read);
  if (wrong) return answer(wrong);
  show(self.authorizationViewControllerPresenter, ^ApxHealthSheet *(int number, void (^next)(void)) {
    for (; number < 2; number++) {  // clinical records have a sheet of their own, as documented
      ApxHealthSheet *sheet = [[ApxHealthSheet alloc] initWithStyle:UITableViewStyleInsetGrouped];
      sheet.share = number ? nil : rows(@"share", unanswered(@"share", share));
      sheet.read = rows(@"read", unanswered(@"read", records(read, number == 1)));
      if (number) sheet.what = @"your health records", sheet.usage = @"NSHealthClinicalHealthRecordsShareUsageDescription";
      sheet.done = ^(NSDictionary *answers) { ApxPermissionSetAll(answers), next(); };
      if (sheet.share.count || sheet.read.count) return sheet;
    }
    return nil;
  }, ^{
    // Without an error nothing says what was allowed, but for the records that the app says it cannot do without: three or more, as documented.
    NSArray *needed = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSHealthRequiredReadAuthorizationTypeIdentifiers"];
    BOOL refused = NO;
    if ([needed isKindOfClass:[NSArray class]] && needed.count >= 3)
      for (HKObjectType *t in records(read, YES)) refused |= [needed containsObject:t.identifier] && ApxPermission(key(@"read", t)) < 0;
    answer(refused ? ApxHKError(HKErrorRequiredAuthorizationDenied, @"The user has not allowed all that the app requires") : nil);
  });
}
- (void)requestPerObjectReadAuthorizationForType:(HKObjectType *)type predicate:(NSPredicate *)predicate completion:(void (^)(BOOL, NSError *))completion {
  void (^answer)(NSError *) = ^(NSError *error) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ completion(!error, error); });
  };
  if (!type.requiresPerObjectAuthorization) return answer(ApxHKError(HKErrorInvalidArgument, [NSString stringWithFormat:@"%@ is not authorized object by object", type]));
  need([NSSet setWithObject:type], @"NSHealthShareUsageDescription", @"read");
  NSMutableArray<ApxHealthRow *> *all = [NSMutableArray array];
  if ([type isKindOfClass:[HKUserAnnotatedMedicationType class]]) {
    for (HKUserAnnotatedMedication *m in ApxHKMedications())
      if (!predicate || [predicate evaluateWithObject:m]) [all addObject:row([m _apxTitle], [@"health/read/medication:" stringByAppendingString:[m _apxName]])];
  } else
    for (HKSample *s in ApxHKAll((HKSampleType *)type))  // the app's own it may read anyway
      if (![s.source isEqual:[HKSource defaultSource]] && (!predicate || [predicate evaluateWithObject:s]))
        [all addObject:row([NSString stringWithFormat:@"%@, %@", [type _apxTitle], [NSDateFormatter localizedStringFromDate:s.startDate dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle]],
                           [@"health/read/object:" stringByAppendingString:s.UUID.UUIDString])];
  if (ApxPermission(@"health")) return answer(nil);  // answered for all
  if (!all.count) apx_log("HealthKit: nothing in the store that could be allowed: `health medication NAME` adds one");
  __block NSError *cancelled = nil;
  show(self.authorizationViewControllerPresenter, ^ApxHealthSheet *(int number, void (^next)(void)) {
    if (number || !all.count) return nil;
    ApxHealthSheet *sheet = [[ApxHealthSheet alloc] initWithStyle:UITableViewStyleInsetGrouped];
    sheet.read = all, sheet.what = [type isKindOfClass:[HKUserAnnotatedMedicationType class]] ? @"your medications" : @"your prescriptions";
    sheet.on = [NSMutableSet set];
    for (ApxHealthRow *r in all) if (ApxPermission(r.key) > 0) [sheet.on addObject:r.key];
    sheet.done = ^(NSDictionary *answers) { ApxPermissionSetAll(answers), next(); };
    sheet.refused = ^{ cancelled = ApxHKError(HKErrorUserCanceled, @"The user has cancelled"), next(); };
    return sheet;
  }, ^{ answer(cancelled); });
}
@end
