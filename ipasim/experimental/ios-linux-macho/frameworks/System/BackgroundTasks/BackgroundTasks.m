// The app's background tasks. Nothing here decides by itself that it is time for one: the control command `background`
// launches it. What was submitted is kept in the container, as an app that is launched for a task expects.
#import <BackgroundTasks/BackgroundTasks.h>
#import "ApxSystem_Private.h"

NSErrorDomain const BGTaskSchedulerErrorDomain = @"BGTaskSchedulerErrorDomain";
@implementation BGTaskRequest
- (instancetype)initWithIdentifier:(NSString *)identifier {
  if ((self = [super init])) _identifier = [identifier copy];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  BGTaskRequest *r = [[self.class alloc] initWithIdentifier:_identifier];
  r.earliestBeginDate = _earliestBeginDate;
  return r;
}
@end
@implementation BGAppRefreshTaskRequest @end
@implementation BGProcessingTaskRequest
- (id)copyWithZone:(NSZone *)zone {
  BGProcessingTaskRequest *r = [super copyWithZone:zone];
  r.requiresNetworkConnectivity = _requiresNetworkConnectivity;
  r.requiresExternalPower = _requiresExternalPower;
  return r;
}
@end
@implementation BGHealthResearchTaskRequest @end
@implementation BGContinuedProcessingTaskRequest
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title subtitle:(NSString *)subtitle {
  if ((self = [super initWithIdentifier:identifier])) { _title = [title copy]; _subtitle = [subtitle copy]; }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  BGContinuedProcessingTaskRequest *r = [[self.class alloc] initWithIdentifier:self.identifier title:_title subtitle:_subtitle];
  r.earliestBeginDate = self.earliestBeginDate;
  r.strategy = _strategy;
  r.requiredResources = _requiredResources;
  return r;
}
@end

// ---- What there is ----
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, BGTaskRequest *> *gPending;
static NSMutableDictionary<NSString *, NSArray *> *gHandlers;  // by identifier: the block and its queue, if it has one
static NSMutableDictionary<NSString *, BGTask *> *gRunning;
static NSMutableDictionary<NSString *, NSString *> *gEnded;    // how the last of each identifier ended
static NSArray<Class> *kinds(void) {
  return @[ [BGAppRefreshTaskRequest class], [BGProcessingTaskRequest class], [BGHealthResearchTaskRequest class] ];
}
static void load(void) {  // with the lock held
  gPending = [NSMutableDictionary dictionary];
  NSArray *kept = ApxStoreRead(@"background-tasks");
  if (![kept isKindOfClass:[NSArray class]]) return;
  for (NSDictionary *one in kept) {
    NSInteger kind = [one isKindOfClass:[NSDictionary class]] && [one[@"kind"] isKindOfClass:[NSNumber class]] ? [one[@"kind"] integerValue] : -1;
    if (kind < 0 || kind >= (NSInteger)kinds().count || ![one[@"id"] isKindOfClass:[NSString class]]) continue;
    BGTaskRequest *r = [[kinds()[(NSUInteger)kind] alloc] initWithIdentifier:one[@"id"]];
    if ([one[@"after"] isKindOfClass:[NSDate class]]) r.earliestBeginDate = one[@"after"];
    if (kind > 0) {
      ((BGProcessingTaskRequest *)r).requiresNetworkConnectivity = [one[@"network"] isEqual:@YES];
      ((BGProcessingTaskRequest *)r).requiresExternalPower = [one[@"power"] isEqual:@YES];
    }
    gPending[r.identifier] = r;
  }
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&gLock, load); }
static void lock(void) {
  os_unfair_lock_lock(&gLock);
  if (!gPending) load();
  if (!gHandlers) gHandlers = [NSMutableDictionary dictionary], gRunning = [NSMutableDictionary dictionary], gEnded = [NSMutableDictionary dictionary];
}
static void unlock(void) { os_unfair_lock_unlock(&gLock); }
static void save(void) {  // with the lock held
  NSMutableArray *all = [NSMutableArray array];
  for (BGTaskRequest *r in gPending.allValues) {
    NSUInteger kind = [kinds() indexOfObject:r.class];
    if (kind == NSNotFound) continue;
    NSMutableDictionary *one = [@{@"id" : r.identifier, @"kind" : @(kind)} mutableCopy];
    one[@"after"] = r.earliestBeginDate;
    if (kind) {
      one[@"network"] = @(((BGProcessingTaskRequest *)r).requiresNetworkConnectivity);
      one[@"power"] = @(((BGProcessingTaskRequest *)r).requiresExternalPower);
    }
    [all addObject:one];
  }
  ApxStoreWrite(@"background-tasks", all.count ? all : nil);
}
// As Info.plist lists them. One that ends with a star stands for all that begin so, which tasks that continue use.
static BOOL permitted(NSString *identifier) {
  id all = [NSBundle.mainBundle objectForInfoDictionaryKey:@"BGTaskSchedulerPermittedIdentifiers"];
  if (![all isKindOfClass:[NSArray class]]) return NO;
  for (NSString *one in all) {
    if (![one isKindOfClass:[NSString class]]) continue;
    if ([one isEqual:identifier] || ([one hasSuffix:@"*"] && [identifier hasPrefix:[one substringToIndex:one.length - 1]])) return YES;
  }
  return NO;
}

// ---- Tasks ----
@interface BGTask () {
 @package
  BOOL _over;
}
- (instancetype)_apxInitFor:(BGTaskRequest *)request __attribute__((objc_method_family(init)));
@end
@implementation BGTask
- (instancetype)_apxInitFor:(BGTaskRequest *)request {
  if ((self = [super init])) _identifier = request.identifier;
  return self;
}
- (void)setTaskCompletedWithSuccess:(BOOL)success {
  lock();
  BOOL first = !_over;
  _over = YES;
  if (first) {
    gEnded[_identifier] = success ? @"done" : @"failed";
    if (gRunning[_identifier] == self) gRunning[_identifier] = nil;
  }
  unlock();
  if (first) apx_log([NSString stringWithFormat:@"BackgroundTasks: %@ %@", _identifier, success ? @"is done" : @"has failed"].UTF8String);
}
@end
@implementation BGAppRefreshTask @end
@implementation BGProcessingTask @end
@implementation BGHealthResearchTask @end
@implementation BGContinuedProcessingTask
@synthesize progress = _progress;
- (instancetype)_apxInitFor:(BGTaskRequest *)request {
  if ((self = [super _apxInitFor:request])) {
    _title = ((BGContinuedProcessingTaskRequest *)request).title;
    _subtitle = ((BGContinuedProcessingTaskRequest *)request).subtitle;
    _progress = [NSProgress progressWithTotalUnitCount:0];
  }
  return self;
}
- (void)updateTitle:(NSString *)title subtitle:(NSString *)subtitle {
  _title = [title copy];
  _subtitle = [subtitle copy];
}
@end

// Gives the app a task of the request, which is no longer pending then. NO: nobody has registered for it, or one runs.
static BOOL launch(BGTaskRequest *request) {
  Class type = [request isKindOfClass:[BGContinuedProcessingTaskRequest class]] ? [BGContinuedProcessingTask class]
             : [request isKindOfClass:[BGHealthResearchTaskRequest class]]      ? [BGHealthResearchTask class]
             : [request isKindOfClass:[BGProcessingTaskRequest class]]          ? [BGProcessingTask class]
                                                                                : [BGAppRefreshTask class];
  NSString *identifier = request.identifier;
  lock();
  NSArray *handler = gHandlers[identifier];
  BGTask *task = handler && !gRunning[identifier] ? [[type alloc] _apxInitFor:request] : nil;
  if (task) {
    gRunning[identifier] = task;
    if (gPending[identifier]) {
      gPending[identifier] = nil;
      save();
    }
  }
  unlock();
  if (!task) return NO;
  void (^run)(BGTask *) = handler[0];
  // As documented a queue of the system's own runs it if the app names none.
  dispatch_async(handler.count > 1 ? handler[1] : dispatch_get_global_queue(0, 0), ^{ run(task); });
  return YES;
}

@implementation BGTaskScheduler
+ (instancetype)sharedScheduler {
  static BGTaskScheduler *scheduler;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ scheduler = [self new]; });
  return scheduler;
}
- (BOOL)registerForTaskWithIdentifier:(NSString *)identifier usingQueue:(dispatch_queue_t)queue launchHandler:(void (^)(BGTask *))handler {
  if (!identifier || !handler || !permitted(identifier)) return NO;
  lock();
  BOOL again = gHandlers[identifier] != nil;
  if (!again) gHandlers[identifier] = queue ? @[ [handler copy], queue ] : @[ [handler copy] ];
  unlock();
  if (again)  // as documented the app does not survive it
    [NSException raise:NSInternalInconsistencyException format:@"Launch handler for task with identifier %@ has already been registered", identifier];
  return YES;
}
- (BOOL)submitTaskRequest:(BGTaskRequest *)request error:(NSError **)error {
  BGTaskSchedulerErrorCode code = 0;
  BOOL continues = [request isKindOfClass:[BGContinuedProcessingTaskRequest class]];
  if (!request.identifier || !permitted(request.identifier)) code = BGTaskSchedulerErrorCodeNotPermitted;
  else if (!continues) {
    BOOL refresh = [request isKindOfClass:[BGAppRefreshTaskRequest class]];
    lock();
    NSUInteger others = 0;
    for (NSString *one in gPending)
      others += ![one isEqual:request.identifier] && [gPending[one] isKindOfClass:[BGAppRefreshTaskRequest class]] == refresh;
    if (others >= (refresh ? 1 : 10)) code = BGTaskSchedulerErrorCodeTooManyPendingTaskRequests;
    else {
      gPending[request.identifier] = [request copy];
      save();
    }
    unlock();
  } else if (!launch([request copy])) code = BGTaskSchedulerErrorCodeImmediateRunIneligible;  // such a task starts at once
  if (code && error) *error = [NSError errorWithDomain:BGTaskSchedulerErrorDomain code:code userInfo:nil];
  return !code;
}
- (void)getPendingTaskRequestsWithCompletionHandler:(void (^)(NSArray<BGTaskRequest *> *))handler {
  lock();
  NSArray *all = [[NSArray alloc] initWithArray:gPending.allValues copyItems:YES];
  unlock();
  ApxOnMain(^{ handler(all); });
}
- (void)cancelTaskRequestWithIdentifier:(NSString *)identifier {
  if (!identifier) return;
  lock();
  if (gPending[identifier]) {
    gPending[identifier] = nil;
    save();
  }
  unlock();
}
- (void)cancelAllTaskRequests {
  lock();
  [gPending removeAllObjects];
  save();
  unlock();
}
- (void)_apxExpire:(NSString *)identifier {
  lock();
  BGTask *task = identifier ? gRunning[identifier] : nil;
  unlock();
  if (!task) return;
  void (^expired)(void) = task.expirationHandler;
  if (expired) dispatch_async(dispatch_get_global_queue(0, 0), expired);
  else [task setTaskCompletedWithSuccess:NO];  // as documented, for want of a handler
}
@end

// `background tasks`: one after the other, what is pending, runs or has ended. `background launch ID` starts a pending
// one, whatever its earliest date says, and `background expire ID` tells a running one that its time is up.
// NULL: another word, which SwiftUI answers.
char *ApxBackgroundCommand(int argc, char **argv) {
  if (argc == 2 && !strcmp(argv[1], "tasks")) {
    NSMutableDictionary *states = [NSMutableDictionary dictionary];
    lock();
    [states addEntriesFromDictionary:gEnded];
    for (NSString *one in gPending) states[one] = @"pending";
    for (NSString *one in gRunning) states[one] = @"running";
    unlock();
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *one in [states.allKeys sortedArrayUsingSelector:@selector(compare:)]) [lines addObject:[NSString stringWithFormat:@"%@ %@", one, states[one]]];
    return strdup(lines.count ? [lines componentsJoinedByString:@"; "].UTF8String : "none");
  }
  BOOL starts = argc > 1 && !strcmp(argv[1], "launch");
  if (!starts && !(argc > 1 && !strcmp(argv[1], "expire"))) return NULL;
  if (argc != 3) return strdup("error: background launch|expire IDENTIFIER");
  NSString *identifier = @(argv[2]);
  lock();
  BGTaskRequest *request = gPending[identifier];
  BOOL runs = gRunning[identifier] != nil, known = gHandlers[identifier] != nil;
  unlock();
  if (!starts) {
    if (!runs) return strdup([NSString stringWithFormat:@"error: %@ is not running", identifier].UTF8String);
    [BGTaskScheduler.sharedScheduler _apxExpire:identifier];
    return strdup("OK");
  }
  if (!request) return strdup([NSString stringWithFormat:@"error: no request for %@ is pending", identifier].UTF8String);
  if (!known) return strdup([NSString stringWithFormat:@"error: the app has registered nothing for %@", identifier].UTF8String);
  return strdup(launch(request) ? "OK" : [NSString stringWithFormat:@"error: %@ is running", identifier].UTF8String);
}
