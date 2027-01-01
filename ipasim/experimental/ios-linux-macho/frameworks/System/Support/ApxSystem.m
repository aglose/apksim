#import "ApxSystem_Private.h"
#import <objc/runtime.h>
#include "UIKitCore_Private.h"
#include <assert.h>

NSString *ApxAppName(void) {
  NSBundle *b = [NSBundle mainBundle];
  return [b objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [b objectForInfoDictionaryKey:@"CFBundleName"]
      ?: [NSProcessInfo processInfo].processName;
}
NSString *ApxUsage(NSString *key) {
  id s = [[NSBundle mainBundle] objectForInfoDictionaryKey:key];
  return [s isKindOfClass:[NSString class]] ? s : nil;
}
static void runBlock(void *block) { ((void (^)(void))CFBridgingRelease(block))(); }
void ApxOnMain(void (^block)(void)) {  // not a block of the main queue: it runs in a run loop inside one of those, too
  apx_main_async(runBlock, (void *)CFBridgingRetain([block copy]));
}
@interface ApxDelay : NSObject {
 @public
  ApxTimer *_timer;
  void (^_block)(void);  // until it ran or was cancelled
}
@end
@implementation ApxDelay
@end
static void (^take(ApxDelay *d))(void) {
  @synchronized(d) {
    void (^block)(void) = d->_block;
    d->_block = nil;
    return block;
  }
}
static void delayOver(void *ctx) {
  void (^block)(void) = take(CFBridgingRelease(ctx));
  if (block) block();
}
id ApxAfter(double seconds, void (^block)(void)) {
  ApxDelay *d = [ApxDelay new];
  d->_block = [block copy];
  d->_timer = apx_timer_start(apx_now() + MAX(0, seconds), 0, delayOver, (void *)CFBridgingRetain(d));
  return d;
}
void ApxCancel(id token) {  // the timer stays and does nothing: stopping it would race with it firing
  if (token) take(token);
}
void ApxParameterObserve(NSString *key, void (^changed)(void)) {
  [[NSNotificationCenter defaultCenter] addObserverForName:@"ApxParameterDidChange" object:nil queue:nil
                                                usingBlock:^(NSNotification *n) {
                                                  if ([n.object isEqual:key]) changed();
                                                }];
}

// ---- Files ----
static NSString *storePath(NSString *name) {
  return [NSString stringWithFormat:@"%@/Library/.apksim/%@.plist", NSHomeDirectory(), name];
}
id ApxStoreRead(NSString *name) {
  NSData *d = [NSData dataWithContentsOfFile:storePath(name)];
  return d ? [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListMutableContainers format:NULL
                                                         error:NULL]
           : nil;
}
BOOL ApxStoreWrite(NSString *name, id plist) {
  NSString *path = storePath(name);
  NSFileManager *files = [NSFileManager defaultManager];
  if (!plist) {
    [files removeItemAtPath:path error:NULL];
    return YES;
  }
  [files createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil
                            error:NULL];
  NSError *error;
  NSData *d = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0
                                                          error:&error];
  if (d && [d writeToFile:path options:NSDataWritingAtomic error:&error]) return YES;
  apx_log([NSString stringWithFormat:@"cannot save %@: %@", path, error].UTF8String);
  return NO;
}
BOOL ApxNumber(NSString *word, double *to) {
  const char *s = word.UTF8String;
  char *end;
  if (!s || !*s || s[strspn(s, "0123456789+-.eE")]) return NO;  // no spaces, "inf" or "0x"
  *to = strtod(s, &end);
  return !*end && isfinite(*to);
}
BOOL ApxInteger(NSString *word, long low, long high, long *to) {
  const char *s = word.UTF8String;
  char *end;
  if (!s || !*s || s[strspn(s, "0123456789+-")]) return NO;
  errno = 0;
  *to = strtol(s, &end, 10);
  return !*end && !errno && *to >= low && *to <= high;
}
static struct { os_unfair_lock *lock; void (*load)(void); } gKept[32];
static int gKeptCount;
void ApxStoreKeep(os_unfair_lock *lock, void (*load)(void)) {
  assert(gKeptCount < 32);
  gKept[gKeptCount].lock = lock;
  gKept[gKeptCount++].load = load;
}
@interface ApxStores : NSObject
@end
@implementation ApxStores  // see NSUserDefaults, which has these methods too
+ (void)_apxHoldFiles {
  for (int i = 0; i < gKeptCount; i++) os_unfair_lock_lock(gKept[i].lock);
}
+ (void)_apxLoadFiles {
  for (int i = 0; i < gKeptCount; i++) gKept[i].load();
}
+ (void)_apxLetGoOfFiles {
  for (int i = gKeptCount; i--;) os_unfair_lock_unlock(gKept[i].lock);
}
@end

// ---- Permissions ----
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSNumber *> *gAnswers;  // service, or "*" for all, to answer
static NSArray *kServices(void) {
  return @[ @"location", @"camera", @"microphone", @"notifications", @"photos", @"contacts", @"calendar", @"reminders",
            @"tracking", @"motion", @"speech", @"local-network", @"photos-add", @"calendar-add", @"health", @"home", @"bluetooth", @"passkeys", @"wallet" ];
}
static void save(void) {
  NSMutableDictionary *kept = [gAnswers mutableCopy];
  for (NSString *service in gAnswers)
    if ([gAnswers[service] integerValue] == ApxPermissionThisTime) kept[service] = @0;  // not what "*" says
  ApxStoreWrite(@"permissions", kept);
}
static void load(void) { gAnswers = ApxStoreRead(@"permissions") ?: [NSMutableDictionary dictionary]; }
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&gLock, load); }
static void applyParameter(void) {  // with the lock held
  if (!gAnswers) load();
  const char *p = apx_param("permissions");
  if (!p) return;
  apx_set_param("permissions", NULL);  // each is applied once: the answers are saved, and `restart` keeps parameters
  for (NSString *one in [@(p) componentsSeparatedByString:@","]) {
    NSMutableArray<NSString *> *words = [[one componentsSeparatedByString:@" "] mutableCopy];
    [words removeObject:@""];
    NSString *verb = words.firstObject.lowercaseString, *name = words.count > 1 ? words[1].lowercaseString : @"all";
    if ([name isEqualToString:@"calendars"]) name = @"calendar";
    BOOL yes = [@[ @"grant", @"allow", @"all", @"yes" ] containsObject:verb ?: @""];
    BOOL no = [@[ @"deny", @"revoke", @"none", @"no" ] containsObject:verb ?: @""],
         reset = [verb isEqualToString:@"reset"];
    if (![name isEqualToString:@"all"] && ![kServices() containsObject:name]) {
      apx_log([NSString stringWithFormat:@"permissions: no service is called %@", name].UTF8String);
    } else if (!yes && !no && !reset) {
      if (verb && ![verb isEqualToString:@"ask"] && ![verb isEqualToString:@"prompt"])
        apx_log([NSString stringWithFormat:@"permissions: %@ is not grant, deny or reset", one].UTF8String);
    } else if ([name isEqualToString:@"all"]) {
      [gAnswers removeAllObjects];
      if (!reset) gAnswers[@"*"] = yes ? @1 : @-1;
    } else {
      NSString *parts = [name stringByAppendingString:@"/"];  // its single answers give way to one for all
      for (NSString *key in gAnswers.allKeys)
        if ([key hasPrefix:parts]) [gAnswers removeObjectForKey:key];
      gAnswers[name] = reset ? @0 : yes ? @1 : @-1;
      NSString *add = [name stringByAppendingString:@"-add"];  // a question of its own, which `name` answers too
      if ([kServices() containsObject:add]) gAnswers[add] = gAnswers[name];
    }
  }
  save();
}
void ApxPermissionApply(void) {
  os_unfair_lock_lock(&gLock);
  applyParameter();
  os_unfair_lock_unlock(&gLock);
}
NSInteger ApxPermission(NSString *service) {
  os_unfair_lock_lock(&gLock);
  applyParameter();
  NSRange slash = [service rangeOfString:@"/"];
  NSNumber *whole = slash.length ? gAnswers[[service substringToIndex:slash.location]] : nil;
  NSInteger a = [gAnswers[service] ?: whole ?: gAnswers[@"*"] integerValue];
  os_unfair_lock_unlock(&gLock);
  return a;
}
void ApxPermissionSet(NSString *service, NSInteger answer) { ApxPermissionSetAll(@{service : @(answer)}); }
void ApxPermissionSetAll(NSDictionary<NSString *, NSNumber *> *answers) {
  os_unfair_lock_lock(&gLock);
  applyParameter();
  [gAnswers addEntriesFromDictionary:answers];
  save();
  os_unfair_lock_unlock(&gLock);
}
void ApxPermissionAsk(NSString *service, NSString *usageKey, NSString *title, NSString *message,
                      NSArray<NSString *> *buttons, NSArray<NSNumber *> *answers, void (^done)(NSInteger)) {
  if (usageKey && !ApxUsage(usageKey).length) {
    apx_log([NSString stringWithFormat:
                          @"This app has crashed because it attempted to access privacy-sensitive data without a usage "
                          @"description.  The app's Info.plist must contain an %@ key with a string value explaining "
                          @"to the user how the app "
                          @"uses this data.",
                          usageKey]
                .UTF8String);
    abort();
  }
  ApxOnMain(^{
    // Another request of the same service may have got its answer in the meantime.
    static NSMutableDictionary<NSString *, NSMutableArray *> *waiting;
    NSInteger known = ApxPermission(service);
    if (known) {
      done(known);
      return;
    }
    if (!waiting) waiting = [NSMutableDictionary dictionary];
    if (waiting[service]) {
      [waiting[service] addObject:[done copy]];
      return;
    }
    waiting[service] = [NSMutableArray arrayWithObject:[done copy]];
    ApxSystemAlert(title, message, buttons, ^(NSInteger index) {
      NSInteger answer = answers[index].integerValue;
      ApxPermissionSet(service, answer);
      NSArray *all = waiting[service];
      [waiting removeObjectForKey:service];
      for (void (^one)(NSInteger) in all) one(answer);
    });
  });
}
void ApxPermissionAskSimple(NSString *service, NSString *usageKey, NSString *what, void (^done)(NSInteger)) {
  ApxPermissionAsk(service, usageKey, [NSString stringWithFormat:@"“%@” Would Like to %@", ApxAppName(), what],
                   usageKey ? ApxUsage(usageKey) : nil, @[ @"Don’t Allow", @"Allow" ], @[ @-1, @1 ], done);
}

// ---- System windows ----
@implementation ApxSystemWindow
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.windowLevel = 1e7;
    self.backgroundColor = nil;
    self.windowScene = ApxScene;
  }
  return self;
}
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)_apxIsSystem { return YES; }
@end

static NSMutableArray<void (^)(void)> *gAlerts;  // the first one is on the screen
static void nextAlert(void) {
  [gAlerts removeObjectAtIndex:0];
  if (gAlerts.count) gAlerts[0]();
  else if (ApxAppState() == UIApplicationStateInactive) ApxAppForeground();
}
void ApxSystemAlert(NSString *title, NSString *message, NSArray<NSString *> *buttons, void (^done)(NSInteger)) {
  void (^show)(void) = ^{
    __block ApxSystemWindow *window = [[ApxSystemWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    window.rootViewController = [UIViewController new];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [buttons enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
      [alert addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        window.hidden = YES;
        window = nil;
        done(i);
        nextAlert();
      }]];
    }];
    ApxAppResignActive();
    window.hidden = NO;
    [window.rootViewController presentViewController:alert animated:YES completion:nil];
  };
  if (!gAlerts) gAlerts = [NSMutableArray array];
  [gAlerts addObject:show];
  if (gAlerts.count == 1) show();
}

// ---- Placeholders ----
@interface ApxPressTarget : NSObject
@property(nonatomic, copy) void (^press)(void);
@end
@implementation ApxPressTarget
- (void)run { _press(); }
@end
UINavigationItem *ApxPlaceholder(UIViewController *vc, NSString *title, NSString *button, UIView *content,
                                 NSString *text, void (^press)(void)) {
  UIView *v = vc.view;
  v.backgroundColor = UIColor.systemBackgroundColor;
  ApxPressTarget *target = [ApxPressTarget new];
  target.press = press;
  if (press) vc.modalInPresentation = YES;  // the app waits for the button: a swipe would tell it nothing
  static char key;
  objc_setAssociatedObject(vc, &key, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  UINavigationBar *bar = [[UINavigationBar alloc] initWithFrame:CGRectZero];
  UINavigationItem *item = [[UINavigationItem alloc] initWithTitle:title];
  item.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:button style:UIBarButtonItemStyleDone target:target
                                                           action:@selector(run)];
  bar.items = @[ item ];
  UIView *body = content;
  if (!body) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = UIColor.secondaryLabelColor;
    body = label;
  }
  for (UIView *one in @[ body, bar ]) {
    one.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:one];
    [one.leadingAnchor constraintEqualToAnchor:v.leadingAnchor].active = YES;
    [one.trailingAnchor constraintEqualToAnchor:v.trailingAnchor].active = YES;
  }
  [bar.topAnchor constraintEqualToAnchor:v.safeAreaLayoutGuide.topAnchor].active = YES;
  [body.topAnchor constraintEqualToAnchor:bar.bottomAnchor].active = YES;
  [body.bottomAnchor constraintEqualToAnchor:v.bottomAnchor].active = YES;
  return item;
}
void ApxDismiss(UIViewController *vc) {
  if (vc.presentingViewController) [vc.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}
