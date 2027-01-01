// The phone's side of calls: who may ring, what the system's call screen asks of the app, and what observers are told.
// The screen itself is a banner while a call rings, and the control command `call` for everything else.
#import "CallKit_Private.h"
#import <AVFoundation/AVFoundation.h>
#include <objc/message.h>
#include <pthread.h>

NSErrorDomain const CXErrorDomain = @"CXErrorDomain", CXErrorDomainIncomingCall = @"CXErrorDomainIncomingCall",
                    CXErrorDomainRequestTransaction = @"CXErrorDomainRequestTransaction",
                    CXErrorDomainCallDirectoryManager = @"CXErrorDomainCallDirectoryManager",
                    CXErrorDomainNotificationServiceExtension = @"CXErrorDomainNotificationServiceExtension";
NSNotificationName const ApxCallsChanged = @"ApxCallsChanged";

static pthread_mutex_t gLock;
static NSMutableArray<ApxCall *> *gCalls;
static NSHashTable<CXCallObserver *> *gObservers;
static NSHashTable<CXProvider *> *gProviders;
static NSMutableSet<NSString *> *gBlocked;  // by the user, not by a call directory
static BOOL gBusy;                          // Do Not Disturb
static double gTimeout = 60;  // UNDOCUMENTED: how long an app has for an action
static NSUInteger gReported;

__attribute__((constructor)) static void setUp(void) {
  pthread_mutexattr_t a;
  pthread_mutexattr_init(&a);
  pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&gLock, &a);
}
void ApxCallsLock(void) { pthread_mutex_lock(&gLock); }
void ApxCallsUnlock(void) { pthread_mutex_unlock(&gLock); }
NSArray<ApxCall *> *ApxCallsNow(void) { return [gCalls copy] ?: @[]; }
NSUInteger ApxCallsReported(void) { return gReported; }
static NSString *digits_of(NSString *s) {
  return [[s componentsSeparatedByCharactersInSet:[NSCharacterSet decimalDigitCharacterSet].invertedSet]
      componentsJoinedByString:@""];
}
@implementation ApxCall
- (NSString *)_apxCaller {
  NSString *value = _update.remoteHandle.value;
  if (_update.localizedCallerName.length) return _update.localizedCallerName;
  NSString *label = _update.remoteHandle.type == CXHandleTypePhoneNumber ? ApxDirectoryLabel(digits_of(value)) : nil;
  return label ?: value.length ? value : @"Unknown";
}
@end
static NSError *failure(NSErrorDomain domain, NSInteger code) { return [NSError errorWithDomain:domain code:code userInfo:nil]; }
static BOOL entitled(void) {
  id modes = [NSBundle mainBundle].infoDictionary[@"UIBackgroundModes"];
  return [modes isKindOfClass:[NSArray class]] && [modes containsObject:@"voip"];
}
static ApxCall *find(NSUUID *uuid) {
  for (ApxCall *c in gCalls) if ([c->_uuid isEqual:uuid]) return c;
  return nil;
}

// ---- What observers see ----
@implementation CXCall
- (instancetype)initApxCall:(ApxCall *)call {
  if ((self = [super init])) {
    _UUID = call->_uuid;
    _outgoing = call->_outgoing;
    _hasConnected = call->_connected;
    _hasEnded = call->_ended;
    _onHold = call->_onHold;
  }
  return self;
}
- (BOOL)isEqualToCall:(CXCall *)c {
  return c && [c.UUID isEqual:_UUID] && c.outgoing == _outgoing && c.hasConnected == _hasConnected &&
         c.hasEnded == _hasEnded && c.onHold == _onHold;
}
- (BOOL)isEqual:(id)other { return [other isKindOfClass:[CXCall class]] && [self isEqualToCall:other]; }
- (NSUInteger)hash { return _UUID.hash; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<CXCall: %p UUID=%@ outgoing=%d hasConnected=%d hasEnded=%d onHold=%d>", self,
                                    _UUID.UUIDString, _outgoing, _hasConnected, _hasEnded, _onHold];
}
@end
@implementation CXCallObserver {
  __weak id<CXCallObserverDelegate> _delegate;
  dispatch_queue_t _queue;
}
- (instancetype)init {
  if ((self = [super init])) {
    ApxCallsLock();
    if (!gObservers) gObservers = [NSHashTable weakObjectsHashTable];
    [gObservers addObject:self];
    ApxCallsUnlock();
  }
  return self;
}
- (void)setDelegate:(id<CXCallObserverDelegate>)delegate queue:(dispatch_queue_t)queue {
  ApxCallsLock();
  _delegate = delegate;
  _queue = queue ?: dispatch_get_main_queue();
  ApxCallsUnlock();
}
- (NSArray<CXCall *> *)calls {
  NSMutableArray *all = [NSMutableArray array];
  ApxCallsLock();
  for (ApxCall *c in gCalls) [all addObject:[[CXCall alloc] initApxCall:c]];
  ApxCallsUnlock();
  return all;
}
- (void)_apxTell:(CXCall *)call {
  id<CXCallObserverDelegate> d = _delegate;
  if (d) dispatch_async(_queue, ^{ [d callObserver:self callChanged:call]; });
}
@end

// ---- The banner of a call that rings ----
static void show_ringing(void);
@interface ApxCallScreen : UIViewController {
 @package
  ApxCall *_call;
  UILabel *_name, *_what;
}
- (void)_apxWords;
@end
static ApxSystemWindow *gWindow;
static void press(ApxCall *call, BOOL accept);
@implementation ApxCallScreen
- (void)viewDidLoad {
  [super viewDidLoad];
  double width = self.view.bounds.size.width;
  UIView *panel = self.view;
  panel.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
  panel.layer.cornerRadius = 28;
  panel.clipsToBounds = YES;
  _name = [[UILabel alloc] initWithFrame:CGRectMake(20, 12, width - 40, 24)];
  _name.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
  _what = [[UILabel alloc] initWithFrame:CGRectMake(20, 36, width - 40, 20)];
  _what.font = [UIFont systemFontOfSize:14];
  _what.textColor = UIColor.secondaryLabelColor;
  [self _apxWords];
  [panel addSubview:_name];
  [panel addSubview:_what];
  NSString *const titles[] = {@"Decline", @"Accept"};
  UIColor *const colors[] = {UIColor.systemRedColor, UIColor.systemGreenColor};
  for (int i = 0; i < 2; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:titles[i] forState:UIControlStateNormal];
    b.backgroundColor = colors[i];
    b.layer.cornerRadius = 20;
    b.tag = i;
    b.frame = CGRectMake(20 + i * (width / 2 - 14), 66, width / 2 - 26, 40);
    [b addTarget:self action:@selector(_apxPress:) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:b];
  }
}
- (void)_apxWords {  // again after each update of the call
  ApxCallsLock();
  NSString *who = [_call _apxCaller], *app = _call->_provider.configuration.localizedName;
  BOOL video = _call->_update.hasVideo, cellular = _call->_cellular;
  ApxCallsUnlock();
  _name.text = who;
  _what.text = cellular ? @"iPhone" : [NSString stringWithFormat:@"%@ %@", app, video ? @"Video" : @"Audio"];
}
- (void)_apxPress:(UIButton *)b {
  gWindow.userInteractionEnabled = NO;  // once
  press(_call, b.tag == 1);
}
@end
static void show_ringing(void) {  // on the main thread: the first call that rings, or none
  ApxCallsLock();
  ApxCall *rings = nil;
  for (ApxCall *c in gCalls) if (!rings && !c->_outgoing && !c->_connected) rings = c;
  ApxCallsUnlock();
  ApxCallScreen *now = (ApxCallScreen *)gWindow.rootViewController;
  if (now && now->_call == rings) return [now _apxWords];
  gWindow.hidden = YES;
  gWindow = nil;
  if (!rings) return;
  double wide = UIScreen.mainScreen.bounds.size.width, w = MIN(wide - 16, 408);
  double top = MAX(8, UIApplication.sharedApplication.windows.firstObject.safeAreaInsets.top);
  gWindow = [[ApxSystemWindow alloc] initWithFrame:CGRectMake((wide - w) / 2, top, w, 120)];
  ApxCallScreen *c = [ApxCallScreen new];
  c->_call = rings;
  gWindow.rootViewController = c;
  gWindow.hidden = NO;
}

// ---- Providers ----
@interface CXProvider () {
 @package
  id<CXProviderDelegate> __weak _delegate;
  dispatch_queue_t _queue;
  NSMutableArray<CXTransaction *> *_pending;
  BOOL _audio, _invalid;
}
- (void)_apxPerform:(CXTransaction *)transaction;
@end
static void tell(CXProvider *p, SEL what, void (^send)(id<CXProviderDelegate> d)) {
  id<CXProviderDelegate> d = p->_delegate;
  if (!p->_invalid && [d respondsToSelector:what]) dispatch_async(p->_queue, ^{ send(d); });
}
// The system gives a provider the sound while one of its calls is connected and not on hold.
static void audio(CXProvider *p) {
  if (!p) return;
  BOOL needs = NO;
  for (ApxCall *c in gCalls) needs |= c->_provider == p && !c->_onHold && (c->_connected || (c->_outgoing && c->_started));
  if (needs == p->_audio) return;
  p->_audio = needs;
  tell(p, needs ? @selector(provider:didActivateAudioSession:) : @selector(provider:didDeactivateAudioSession:),
       ^(id<CXProviderDelegate> d) {
         AVAudioSession *s = [AVAudioSession sharedInstance];
         if (needs) [d provider:p didActivateAudioSession:s];
         else [d provider:p didDeactivateAudioSession:s];
       });
}
// Under the lock, after a change that observers can see.
static void changed(ApxCall *call) {
  CXCall *seen = [[CXCall alloc] initApxCall:call];
  if (call->_ended) [gCalls removeObjectIdenticalTo:call];
  for (CXCallObserver *o in gObservers.allObjects) [o _apxTell:seen];
  audio(call->_provider);
  ApxOnMain(^{
    show_ringing();
    [[NSNotificationCenter defaultCenter] postNotificationName:ApxCallsChanged object:call];
  });
}
static void end(ApxCall *call) {
  if (!call || call->_ended) return;
  call->_ended = YES;
  call->_onHold = NO;
  changed(call);
}
static NSUInteger groups(CXProvider *p) {
  NSMutableSet *all = [NSMutableSet set];
  for (ApxCall *c in gCalls) if (c->_provider == p) [all addObject:c->_group ?: c->_uuid];
  return all.count;
}
// The effect of an action that the provider, or for a cellular call nobody, has performed.
static void apply(CXCallAction *a, BOOL ok) {
  ApxCall *c = find(a.callUUID);
  if (!c) return;
  if ([a isKindOfClass:[CXStartCallAction class]]) {
    if (!ok) { end(c); return; }
    c->_started = a->_when ?: [NSDate date];
    audio(c->_provider);
  } else if ([a isKindOfClass:[CXAnswerCallAction class]]) {
    if (!ok) { end(c); return; }
    c->_connected = YES;
    c->_answered = a->_when ?: [NSDate date];
    changed(c);
  } else if ([a isKindOfClass:[CXEndCallAction class]]) {
    end(c);  // UNDOCUMENTED: also if it failed, as the user has hung up
  } else if (!ok) {
    return;
  } else if ([a isKindOfClass:[CXSetHeldCallAction class]]) {
    if (c->_onHold == ((CXSetHeldCallAction *)a).onHold) return;
    c->_onHold = !c->_onHold;
    changed(c);
  } else if ([a isKindOfClass:[CXSetMutedCallAction class]]) {
    c->_muted = ((CXSetMutedCallAction *)a).muted;
  } else if ([a isKindOfClass:[CXSetGroupCallAction class]]) {
    ApxCall *with = find(((CXSetGroupCallAction *)a).callUUIDToGroupWith);
    if (with && !with->_group) with->_group = with->_uuid;
    c->_group = with ? with->_group : nil;
  }
}
void ApxActionSettled(CXAction *a, BOOL ok) {
  CXProvider *p = a->_provider;
  ApxCallsLock();
  if ([a isKindOfClass:[CXCallAction class]]) apply((CXCallAction *)a, ok);
  if (p) for (CXTransaction *t in [p->_pending copy]) if (t.complete) [p->_pending removeObjectIdenticalTo:t];
  ApxCallsUnlock();
}
@implementation CXProvider
- (instancetype)init { return [self initWithConfiguration:[CXProviderConfiguration new]]; }
- (instancetype)initWithConfiguration:(CXProviderConfiguration *)configuration {
  if ((self = [super init])) {
    _configuration = [configuration copy];
    _queue = dispatch_get_main_queue();
    _pending = [NSMutableArray array];
    if (!entitled())
      apx_log("CallKit: UIBackgroundModes in Info.plist has no \"voip\": calls are refused as unentitled");
    ApxCallsLock();
    if (!gProviders) gProviders = [NSHashTable weakObjectsHashTable];
    if (!gCalls) gCalls = [NSMutableArray array];
    [gProviders addObject:self];
    ApxCallsUnlock();
  }
  return self;
}
- (void)setDelegate:(id<CXProviderDelegate>)delegate queue:(dispatch_queue_t)queue {
  ApxCallsLock();
  _delegate = delegate;
  _queue = queue ?: dispatch_get_main_queue();
  ApxCallsUnlock();
  tell(self, @selector(providerDidBegin:), ^(id<CXProviderDelegate> d) { [d providerDidBegin:self]; });
}
- (NSArray<CXTransaction *> *)pendingTransactions {
  ApxCallsLock();
  NSArray *all = [_pending copy];
  ApxCallsUnlock();
  return all;
}
- (NSArray *)pendingCallActionsOfClass:(Class)kind withCallUUID:(NSUUID *)uuid {
  NSMutableArray *found = [NSMutableArray array];
  for (CXTransaction *t in self.pendingTransactions)
    for (CXCallAction *a in t.actions)
      if (!a.complete && [a isKindOfClass:kind] && [a isKindOfClass:[CXCallAction class]] && [a.callUUID isEqual:uuid]) [found addObject:a];
  return found;
}
- (void)reportNewIncomingCallWithUUID:(NSUUID *)uuid update:(CXCallUpdate *)update completion:(void (^)(NSError *))completion {
  if (!uuid || !update) [NSException raise:NSInvalidArgumentException format:@"%s: the UUID and the update must not be nil", __func__];
  ApxCallsLock();
  gReported++;
  CXHandle *h = update.remoteHandle;
  NSString *number = digits_of(h.value);
  BOOL blocked = h && ([gBlocked containsObject:h.value] || (h.type == CXHandleTypePhoneNumber && ApxDirectoryBlocks(number)));
  NSInteger code = !entitled() || _invalid ? CXErrorCodeIncomingCallErrorUnentitled
                   : find(uuid)            ? CXErrorCodeIncomingCallErrorCallUUIDAlreadyExists
                   : gBusy                 ? CXErrorCodeIncomingCallErrorFilteredByDoNotDisturb
                   : blocked               ? CXErrorCodeIncomingCallErrorFilteredByBlockList
                                           : -1;
  if (code < 0) {
    ApxCall *c = [ApxCall new];
    c->_uuid = [uuid copy];
    c->_provider = self;
    c->_update = [update copy];
    [gCalls addObject:c];
    changed(c);
    apx_log("a call rings and waits for: call answer | call end");
  }
  dispatch_queue_t queue = _queue;
  ApxCallsUnlock();
  if (completion) dispatch_async(queue, ^{ completion(code < 0 ? nil : failure(CXErrorDomainIncomingCall, code)); });
}
+ (void)reportNewIncomingVoIPPushPayload:(NSDictionary *)payload completion:(void (^)(NSError *))completion {
  // This is for a notification service extension, which never runs here.
  if (completion) dispatch_async(dispatch_get_main_queue(), ^{
    completion(failure(CXErrorDomainNotificationServiceExtension, CXErrorCodeNotificationServiceExtensionErrorInvalidClientProcess));
  });
}
- (void)_apxCall:(NSUUID *)uuid change:(void (^)(ApxCall *c))change {
  ApxCallsLock();
  ApxCall *c = find(uuid);
  if (c && c->_provider == self) change(c);
  else apx_log("CallKit: a report about a call that is not there");
  ApxCallsUnlock();
}
- (void)reportOutgoingCallWithUUID:(NSUUID *)uuid startedConnectingAtDate:(NSDate *)date {
  [self _apxCall:uuid change:^(ApxCall *c) { c->_started = date ?: [NSDate date]; }];
}
- (void)reportOutgoingCallWithUUID:(NSUUID *)uuid connectedAtDate:(NSDate *)date {
  [self _apxCall:uuid change:^(ApxCall *c) {
    if (c->_connected) return;
    c->_connected = YES;
    c->_answered = date ?: [NSDate date];
    changed(c);
  }];
}
- (void)reportCallWithUUID:(NSUUID *)uuid updated:(CXCallUpdate *)update {
  [self _apxCall:uuid change:^(ApxCall *c) {
    [c->_update _apxMerge:update];
    ApxOnMain(^{ show_ringing(); });
  }];
}
- (void)reportCallWithUUID:(NSUUID *)uuid endedAtDate:(NSDate *)date reason:(CXCallEndedReason)reason {
  [self _apxCall:uuid change:^(ApxCall *c) { end(c); }];
}
- (void)invalidate {
  ApxCallsLock();
  for (ApxCall *c in ApxCallsNow()) if (c->_provider == self) end(c);
  _invalid = YES;
  [gProviders removeObject:self];
  ApxCallsUnlock();
}
- (void)_apxPerform:(CXTransaction *)t {  // under the lock
  [_pending addObject:t];
  NSArray<CXCallAction *> *actions = t.actions;
  for (CXCallAction *a in actions) {
    __weak CXCallAction *weak = a;
    __weak CXProvider *me = self;
    [a _apxBegin:self seconds:gTimeout timedOut:^{
      CXCallAction *late = weak;
      CXProvider *p = me;
      if (!late || late.complete || !p) return;
      apx_log("CallKit: the app has not completed an action in time");
      tell(p, @selector(provider:timedOutPerformingAction:), ^(id<CXProviderDelegate> d) { [d provider:p timedOutPerformingAction:late]; });
      [late fail];
    }];
  }
  id<CXProviderDelegate> d = _delegate;
  dispatch_async(_queue, ^{
    if ([d respondsToSelector:@selector(provider:executeTransaction:)] && [d provider:self executeTransaction:t]) return;
    for (CXCallAction *a in actions) {
      static const struct {
        const char *kind, *selector;
      } known[] = {{"CXStartCallAction", "provider:performStartCallAction:"},
                   {"CXAnswerCallAction", "provider:performAnswerCallAction:"},
                   {"CXEndCallAction", "provider:performEndCallAction:"},
                   {"CXSetHeldCallAction", "provider:performSetHeldCallAction:"},
                   {"CXSetMutedCallAction", "provider:performSetMutedCallAction:"},
                   {"CXSetGroupCallAction", "provider:performSetGroupCallAction:"},
                   {"CXPlayDTMFCallAction", "provider:performPlayDTMFCallAction:"}};
      SEL s = NULL;
      for (int i = 0; i < 7; i++) if ([a isKindOfClass:objc_getClass(known[i].kind)]) s = sel_registerName(known[i].selector);
      if (s && [d respondsToSelector:s]) ((void (*)(id, SEL, id, id))objc_msgSend)(d, s, self, a);
      else [a fail];  // nobody does it
    }
  });
}
@end

// ---- Requests ----
static CXProvider *provider_for(CXTransaction *t) {
  for (CXCallAction *a in t.actions) {
    ApxCall *c = [a isKindOfClass:[CXCallAction class]] ? find(a.callUUID) : nil;
    if (c && c->_provider) return c->_provider;
  }
  return nil;
}
static NSInteger refusal(CXTransaction *t) {
  if (!entitled()) return CXErrorCodeRequestTransactionErrorUnentitled;
  if (!t.actions.count) return CXErrorCodeRequestTransactionErrorEmptyTransaction;
  CXProvider *any = gProviders.anyObject;
  if (!any) return CXErrorCodeRequestTransactionErrorUnknownCallProvider;
  NSMutableSet *starting = [NSMutableSet set], *ending = [NSMutableSet set];
  for (CXCallAction *a in t.actions) {
    if (![a isKindOfClass:[CXCallAction class]] || a.complete) return CXErrorCodeRequestTransactionErrorInvalidAction;
    ApxCall *c = find(a.callUUID);
    if ([a isKindOfClass:[CXStartCallAction class]]) {
      if (c || [starting containsObject:a.callUUID]) return CXErrorCodeRequestTransactionErrorCallUUIDAlreadyExists;
      [starting addObject:a.callUUID];
      continue;
    }
    if ((!c || c->_cellular) && ![starting containsObject:a.callUUID]) return CXErrorCodeRequestTransactionErrorUnknownCallUUID;
    if ([a isKindOfClass:[CXEndCallAction class]]) [ending addObject:a.callUUID];
    if ([a isKindOfClass:[CXAnswerCallAction class]] && (!c || c->_outgoing || c->_connected)) return CXErrorCodeRequestTransactionErrorInvalidAction;
    NSUUID *with = [a isKindOfClass:[CXSetGroupCallAction class]] ? ((CXSetGroupCallAction *)a).callUUIDToGroupWith : nil;
    if (with && !find(with)) return CXErrorCodeRequestTransactionErrorUnknownCallUUID;
  }
  if (starting.count && groups(any) - MIN(groups(any), ending.count) + starting.count > any.configuration.maximumCallGroups)
    return CXErrorCodeRequestTransactionErrorMaximumCallGroupsReached;
  return -1;
}
static NSInteger request(CXTransaction *asked) {
  CXTransaction *t = [asked copy];
  ApxCallsLock();
  for (CXAction *a in asked.actions) if (a.complete) { t = asked; break; }  // to be refused: a copy is new again
  NSInteger code = refusal(t);
  if (code < 0) {
    CXProvider *p = provider_for(t) ?: gProviders.anyObject;
    for (CXStartCallAction *a in t.actions) {
      if (![a isKindOfClass:[CXStartCallAction class]]) continue;
      ApxCall *c = [ApxCall new];
      c->_uuid = a.callUUID;
      c->_provider = p;
      c->_outgoing = YES;
      c->_update = [CXCallUpdate new];
      c->_update.remoteHandle = a.handle;
      c->_update.hasVideo = a.video;
      [gCalls addObject:c];
      changed(c);
    }
    [p _apxPerform:t];
  }
  ApxCallsUnlock();
  return code;
}
@implementation CXCallController {
  dispatch_queue_t _queue;
}
- (instancetype)init { return [self initWithQueue:dispatch_get_main_queue()]; }
- (instancetype)initWithQueue:(dispatch_queue_t)queue {
  if ((self = [super init])) {
    _queue = queue ?: dispatch_get_main_queue();
    _callObserver = [CXCallObserver new];
  }
  return self;
}
// UNDOCUMENTED: whether the completion comes before the delegate performs the actions. Here it does, on one queue.
- (void)requestTransaction:(CXTransaction *)transaction completion:(void (^)(NSError *))completion {
  __block NSInteger code = -1;
  dispatch_async(_queue, ^{
    code = request(transaction);
    if (completion) completion(code < 0 ? nil : failure(CXErrorDomainRequestTransaction, code));
  });
}
- (void)requestTransactionWithAction:(CXAction *)action completion:(void (^)(NSError *))completion {
  [self requestTransaction:[[CXTransaction alloc] initWithAction:action] completion:completion];
}
- (void)requestTransactionWithActions:(NSArray<CXAction *> *)actions completion:(void (^)(NSError *))completion {
  [self requestTransaction:[[CXTransaction alloc] initWithActions:actions] completion:completion];
}
@end

// ---- The call screen ----
// What the user does there goes to the provider, and to nobody for a cellular call. Several actions of one touch are
// one transaction for each provider.
static void act(NSArray<CXCallAction *> *actions) {
  NSMutableArray<CXProvider *> *providers = [NSMutableArray array];
  NSMutableArray<NSMutableArray *> *asks = [NSMutableArray array];
  for (CXCallAction *a in actions) {
    ApxCall *c = find(a.callUUID);
    if (!c) continue;
    CXProvider *p = c->_provider;
    if (c->_cellular) apply(a, YES);
    else if (!p) end(c);  // its provider is gone
    else {
      NSUInteger i = [providers indexOfObjectIdenticalTo:p];
      if (i != NSNotFound) [asks[i] addObject:a];
      else {
        [providers addObject:p];
        [asks addObject:[NSMutableArray arrayWithObject:a]];
      }
    }
  }
  for (NSUInteger i = 0; i < providers.count; i++) [providers[i] _apxPerform:[[CXTransaction alloc] initWithActions:asks[i]]];
}
static void press(ApxCall *call, BOOL accept) {
  ApxCallsLock();
  if (find(call->_uuid) == call) {
    NSMutableArray *actions = [NSMutableArray array];
    // One call can be talked to at a time: the others go on hold, or end if they cannot.
    if (accept) for (ApxCall *c in gCalls) {
      if (c == call || c->_onHold || !(c->_connected || c->_outgoing)) continue;
      [actions addObject:c->_update.supportsHolding ? [[CXSetHeldCallAction alloc] initWithCallUUID:c->_uuid onHold:YES]
                                                    : [[CXEndCallAction alloc] initWithCallUUID:c->_uuid]];
    }
    [actions addObject:[(accept ? [CXAnswerCallAction alloc] : [CXEndCallAction alloc]) initWithCallUUID:call->_uuid]];
    act(actions);
  }
  ApxCallsUnlock();
}
static NSString *describe(ApxCall *c) {
  NSString *state = !c->_connected ? c->_outgoing ? @"dialing" : @"ringing" : c->_onHold ? @"held" : @"connected";
  return [NSString stringWithFormat:@"%lu %@%@%@%@ %@ \"%@\" %@", (unsigned long)[gCalls indexOfObjectIdenticalTo:c] + 1,
                                    c->_outgoing ? @"outgoing " : @"incoming ", state, c->_muted ? @" muted" : @"",
                                    c->_update.hasVideo ? @" video" : @"", c->_update.remoteHandle.value ?: @"-",
                                    [c _apxCaller], c->_uuid.UUIDString];
}
static ApxCall *chosen(NSString *which, BOOL (^fits)(ApxCall *c)) {
  if (which.length) {
    long n;
    if (ApxInteger(which, 1, (long)gCalls.count, &n)) return gCalls[n - 1];
    return find([[NSUUID alloc] initWithUUIDString:which]);
  }
  for (ApxCall *c in gCalls) if (fits(c)) return c;
  return nil;
}
static NSString *command(NSArray<NSString *> *w) {
  NSString *verb = w.count ? w[0] : @"list", *a = w.count > 1 ? w[1] : nil, *b = w.count > 2 ? w[2] : nil;
  BOOL on = [a isEqual:@"on"];
  if ([verb isEqual:@"list"]) {
    NSMutableArray *all = [NSMutableArray array];
    for (ApxCall *c in gCalls) [all addObject:describe(c)];
    return all.count ? [all componentsJoinedByString:@"; "] : @"no calls";
  }
  if ([verb isEqual:@"answer"] || [verb isEqual:@"end"]) {
    BOOL accept = [verb isEqual:@"answer"];
    ApxCall *c = chosen(a, ^BOOL(ApxCall *c) { return accept ? !c->_outgoing && !c->_connected : !c->_onHold; });
    if (!c && !accept) c = chosen(a, ^BOOL(ApxCall *c) { return YES; });
    if (!c || (accept && (c->_outgoing || c->_connected))) return accept ? @"error: no call rings" : @"error: there is no such call";
    press(c, accept);
    return @"ok";
  }
  if ([verb isEqual:@"hold"] || [verb isEqual:@"mute"]) {
    if (!on && ![a isEqual:@"off"]) return @"error: call hold|mute on|off [N]";
    BOOL hold = [verb isEqual:@"hold"];
    ApxCall *c = chosen(b, ^BOOL(ApxCall *c) { return c->_connected && (hold ? c->_onHold != on : !c->_onHold); });
    if (!c || !c->_connected) return @"error: there is no such call";
    if (hold && !c->_update.supportsHolding) return @"error: the call cannot be held";
    act(@[ hold ? [[CXSetHeldCallAction alloc] initWithCallUUID:c->_uuid onHold:on]
                : [[CXSetMutedCallAction alloc] initWithCallUUID:c->_uuid muted:on] ]);
    return @"ok";
  }
  if ([verb isEqual:@"dtmf"]) {
    ApxCall *c = chosen(b, ^BOOL(ApxCall *c) { return c->_connected && !c->_onHold; });
    if (!c || !a) return @"error: call dtmf DIGITS [N], while a call is connected";
    if (!c->_update.supportsDTMF) return @"error: the call takes no digits";
    act(@[ [[CXPlayDTMFCallAction alloc] initWithCallUUID:c->_uuid digits:a type:CXPlayDTMFCallActionTypeSingleTone] ]);
    return @"ok";
  }
  if ([verb isEqual:@"group"] || [verb isEqual:@"ungroup"]) {
    BOOL join = [verb isEqual:@"group"];
    ApxCall *c = chosen(a, ^BOOL(ApxCall *c) { return c->_connected && (join || c->_group); }), *with = nil;
    for (ApxCall *o in gCalls) if (join && c && o != c && !with && o->_connected && o->_provider == c->_provider) with = o;
    if (!c || (join && !with)) return join ? @"error: two connected calls are needed" : @"error: there is no such call";
    if (!(join ? c->_update.supportsGrouping : c->_update.supportsUngrouping)) return @"error: the call does not allow that";
    NSUInteger size = 1;
    for (ApxCall *o in gCalls) size += join && o != with && o->_group && o->_group == with->_group;
    if (join && size + 1 > c->_provider.configuration.maximumCallsPerCallGroup) return @"error: the group is full";
    act(@[ [[CXSetGroupCallAction alloc] initWithCallUUID:c->_uuid callUUIDToGroupWith:with ? with->_uuid : nil] ]);
    return @"ok";
  }
  if ([verb isEqual:@"dnd"]) {
    gBusy = on;
    return @"ok";
  }
  if ([verb isEqual:@"block"] || [verb isEqual:@"unblock"]) {
    if (!a) return @"error: call block|unblock HANDLE";
    if (!gBlocked) gBlocked = [NSMutableSet set];
    if ([verb isEqual:@"block"]) [gBlocked addObject:a];
    else [gBlocked removeObject:a];
    return @"ok";
  }
  if ([verb isEqual:@"timeout"]) {
    double seconds;
    if (!ApxNumber(a, &seconds) || seconds <= 0) return @"error: call timeout SECONDS";
    gTimeout = MIN(seconds, 3600);
    return @"ok";
  }
  if ([verb isEqual:@"phone"]) {
    if (!a) return @"error: call phone NUMBER";
    if (gCalls.count >= 20) return @"error: there are too many calls";
    if (!gCalls) gCalls = [NSMutableArray array];
    ApxCall *c = [ApxCall new];
    c->_uuid = [NSUUID UUID];
    c->_cellular = YES;
    c->_update = [CXCallUpdate new];
    c->_update.remoteHandle = [[CXHandle alloc] initWithType:CXHandleTypePhoneNumber value:a];
    [gCalls addObject:c];
    changed(c);
    return @"ok";
  }
  if ([verb isEqual:@"reset"]) {  // as when the system's side of the calls starts anew
    for (CXProvider *p in gProviders.allObjects) {
      for (ApxCall *c in ApxCallsNow()) if (c->_provider == p) end(c);
      [p->_pending removeAllObjects];
      tell(p, @selector(providerDidReset:), ^(id<CXProviderDelegate> d) { [d providerDidReset:p]; });
    }
    return @"ok";
  }
  return @"error: call list|answer [N]|end [N]|hold on|off [N]|mute on|off [N]|dtmf DIGITS [N]|group [N]|ungroup [N]|phone NUMBER|"
         @"dnd on|off|block HANDLE|unblock HANDLE|timeout SECONDS|directory ...|reset";
}
char *ApxCallCommand(int argc, char **argv) {
  NSMutableArray *words = [NSMutableArray array];
  for (int i = 1; i < argc; i++) [words addObject:@(argv[i]) ?: @""];
  if ([words.firstObject isEqual:@"directory"]) return ApxDirectoryCommand([words subarrayWithRange:NSMakeRange(1, words.count - 1)]);
  ApxCallsLock();
  NSString *answer = command(words);
  ApxCallsUnlock();
  return strdup(answer.UTF8String);
}
