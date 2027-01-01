// Calls of an app with CallKit, and the pushes that announce them. check.py plays the other side with the commands
// `call` and `push voip`, and has the app do things by its links, check://NAME/ARGUMENT. What happens is logged.
#import <AVFoundation/AVFoundation.h>
#import <CallKit/CallKit.h>
#import <CoreTelephony/CoreTelephony.h>
#import <PushKit/PushKit.h>
#import <UIKit/UIKit.h>

static void say(NSString *format, ...) {
  va_list a;
  va_start(a, format);
  NSLog(@"* %@", [[NSString alloc] initWithFormat:format arguments:a]);
  va_end(a);
}

@interface Numbers : CXCallDirectoryProvider <CXCallDirectoryExtensionContextDelegate>
@end
static NSString *gPlan = @"good";
@implementation Numbers
- (void)beginRequestWithExtensionContext:(CXCallDirectoryExtensionContext *)c {
  c.delegate = self;
  say(@"directory asked incremental=%d", c.incremental);
  if (c.incremental) [c removeAllIdentificationEntries];
  if ([gPlan isEqual:@"removes"] && !c.incremental) [c removeAllBlockingEntries];
  [c addIdentificationEntryWithNextSequentialPhoneNumber:14085550100 label:@"Pizza"];
  [c addIdentificationEntryWithNextSequentialPhoneNumber:[gPlan isEqual:@"disorder"] ? 5 : [gPlan isEqual:@"twice"] ? 14085550100 : 14085550101 label:@"Taxi"];
  if (!c.incremental) [c addBlockingEntryWithNextSequentialPhoneNumber:14085559999];
  [c completeRequestWithCompletionHandler:^(BOOL expired) { say(@"directory done expired=%d", expired); }];
}
- (void)requestFailedForExtensionContext:(CXCallDirectoryExtensionContext *)c withError:(NSError *)e { say(@"directory failed %ld", (long)e.code); }
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate, CXProviderDelegate, CXCallObserverDelegate, PKPushRegistryDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate {
  CXProvider *_provider, *_second;
  CXCallController *_controller;
  PKPushRegistry *_registry;
  CTCallCenter *_center;
  NSUUID *_last;
  BOOL _lazy, _whole, _silent;
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.backgroundColor = UIColor.systemBackgroundColor;
  [self.window makeKeyAndVisible];
  CXProviderConfiguration *c = [CXProviderConfiguration new];
  say(@"defaults %lu %lu %d %d", (unsigned long)c.maximumCallGroups, (unsigned long)c.maximumCallsPerCallGroup, c.supportsVideo, c.includesCallsInRecents);
  c.supportsVideo = YES;
  c.supportedHandleTypes = [NSSet setWithObject:@(CXHandleTypePhoneNumber)];
  _controller = [CXCallController new];
  [_controller.callObserver setDelegate:self queue:nil];
  [_controller requestTransactionWithAction:[[CXEndCallAction alloc] initWithCallUUID:[NSUUID UUID]]
                                 completion:^(NSError *e) { say(@"without provider %ld", (long)e.code); }];
  dispatch_async(dispatch_get_main_queue(), ^{
    self->_provider = [[CXProvider alloc] initWithConfiguration:c];
    [self->_provider setDelegate:self queue:nil];
  });
  _center = [CTCallCenter new];
  _center.callEventHandler = ^(CTCall *call) { say(@"%@", call.callState); };
  return YES;
}
- (void)request:(CXAction *)a {
  [_controller requestTransaction:[[CXTransaction alloc] initWithAction:a] completion:^(NSError *e) {
    say(@"request %@ %@", NSStringFromClass(a.class), e ? [NSString stringWithFormat:@"%@ %ld", e.domain, (long)e.code] : @"ok");
  }];
}
- (void)incoming:(NSString *)value uuid:(NSUUID *)uuid {
  CXCallUpdate *u = [CXCallUpdate new];
  u.remoteHandle = [[CXHandle alloc] initWithType:CXHandleTypePhoneNumber value:value];
  if ([value isEqual:@"555"]) u.localizedCallerName = @"Ada";
  if ([value isEqual:@"556"]) u.supportsHolding = NO;
  [_provider reportNewIncomingCallWithUUID:uuid update:u completion:^(NSError *e) {
    say(@"incoming %@", e ? [NSString stringWithFormat:@"%@ %ld", e.domain, (long)e.code] : @"ok");
  }];
}
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary *)options {
  NSString *what = url.host, *arg = url.path.length ? [url.path substringFromIndex:1] : @"";
  if ([what isEqual:@"incoming"]) [self incoming:arg uuid:_last = [NSUUID UUID]];
  if ([what isEqual:@"second"]) {
    if (!_second) {
      _second = [[CXProvider alloc] initWithConfiguration:_provider.configuration];
      [_second setDelegate:self queue:nil];
    }
    CXCallUpdate *u = [CXCallUpdate new];
    u.remoteHandle = [[CXHandle alloc] initWithType:CXHandleTypePhoneNumber value:arg];
    [_second reportNewIncomingCallWithUUID:[NSUUID UUID] update:u completion:^(NSError *e) { say(@"second %d", !e); }];
  }
  if ([what isEqual:@"nosecond"]) [_second invalidate];
  if ([what isEqual:@"again"]) [self incoming:arg uuid:_last];
  if ([what isEqual:@"name"]) {
    CXCallUpdate *u = [CXCallUpdate new];
    u.localizedCallerName = arg;
    [_provider reportCallWithUUID:_last updated:u];
  }
  if ([what isEqual:@"start"]) {
    CXStartCallAction *a = [[CXStartCallAction alloc] initWithCallUUID:_last = [NSUUID UUID] handle:[[CXHandle alloc] initWithType:CXHandleTypePhoneNumber value:arg]];
    a.video = YES;
    NSData *d = [NSKeyedArchiver archivedDataWithRootObject:a requiringSecureCoding:YES error:NULL];
    CXStartCallAction *b = [NSKeyedUnarchiver unarchivedObjectOfClass:[CXStartCallAction class] fromData:d error:NULL];
    say(@"archive %d", [b.callUUID isEqual:a.callUUID] && [b.UUID isEqual:a.UUID] && b.video && [b.handle isEqual:a.handle]);
    [self request:a];
  }
  if ([what isEqual:@"connected"]) [_provider reportOutgoingCallWithUUID:_last connectedAtDate:nil];
  if ([what isEqual:@"end"]) [self request:[[CXEndCallAction alloc] initWithCallUUID:_last]];
  if ([what isEqual:@"mute"]) [self request:[[CXSetMutedCallAction alloc] initWithCallUUID:_last muted:YES]];
  if ([what isEqual:@"unknown"]) [self request:[[CXSetMutedCallAction alloc] initWithCallUUID:[NSUUID UUID] muted:YES]];
  if ([what isEqual:@"empty"])
    [_controller requestTransaction:[CXTransaction new] completion:^(NSError *e) { say(@"empty %ld", (long)e.code); }];
  if ([what isEqual:@"remote"]) [_provider reportCallWithUUID:_last endedAtDate:nil reason:CXCallEndedReasonRemoteEnded];
  if ([what isEqual:@"lazy"]) _lazy = arg.boolValue;
  if ([what isEqual:@"whole"]) _whole = arg.boolValue;
  if ([what isEqual:@"silent"]) _silent = arg.boolValue;
  if ([what isEqual:@"observer"]) {
    CXCall *c = _controller.callObserver.calls.firstObject;
    say(@"observer %lu connected=%d held=%d outgoing=%d center=%@", (unsigned long)_controller.callObserver.calls.count, c.hasConnected, c.onHold, c.outgoing,
        [[_center.currentCalls.allObjects valueForKey:@"callState"] componentsJoinedByString:@","]);
  }
  if ([what isEqual:@"directory"]) {
    gPlan = arg;
    NSString *own = @"dev.apksim.CheckCalls.numbers";
    [CXCallDirectoryManager.sharedInstance getEnabledStatusForExtensionWithIdentifier:own completionHandler:^(CXCallDirectoryEnabledStatus s, NSError *e) {
      say(@"directory status %ld %ld", (long)s, (long)e.code);
      [CXCallDirectoryManager.sharedInstance reloadExtensionWithIdentifier:[arg isEqual:@"none"] ? @"nobody" : own completionHandler:^(NSError *e) {
        say(@"directory reload %@", e ? [NSString stringWithFormat:@"%@ %ld", e.domain, (long)e.code] : @"ok");
      }];
    }];
  }
  if ([what isEqual:@"register"]) {
    _registry = [[PKPushRegistry alloc] initWithQueue:dispatch_get_main_queue()];
    _registry.delegate = self;
    say(@"token before %@", [_registry pushTokenForType:PKPushTypeVoIP]);
    _registry.desiredPushTypes = [NSSet setWithObject:PKPushTypeVoIP];
  }
  if ([what isEqual:@"invalidate"]) [_provider invalidate];
  return YES;
}
- (void)callObserver:(CXCallObserver *)observer callChanged:(CXCall *)c {
  say(@"changed outgoing=%d connected=%d held=%d ended=%d", c.outgoing, c.hasConnected, c.onHold, c.hasEnded);
}
// ---- Provider ----
- (void)providerDidBegin:(CXProvider *)provider { say(@"begin"); }
- (void)providerDidReset:(CXProvider *)provider { say(@"reset"); }
- (BOOL)provider:(CXProvider *)provider executeTransaction:(CXTransaction *)t {
  say(@"transaction %lu pending=%lu", (unsigned long)t.actions.count, (unsigned long)provider.pendingTransactions.count);
  if (_whole) for (CXAction *a in t.actions) [a fulfill];
  return _whole;
}
- (void)did:(CXAction *)a what:(NSString *)what {
  say(@"perform %@", what);
  if (!_lazy) [a fulfill];
  if (!_lazy) [a fail];  // has no effect
}
- (void)provider:(CXProvider *)provider performStartCallAction:(CXStartCallAction *)a {
  say(@"asked %lu", (unsigned long)[provider pendingCallActionsOfClass:[CXStartCallAction class] withCallUUID:a.callUUID].count);
  [self did:a what:[@"start " stringByAppendingString:a.handle.value]];
  [provider reportOutgoingCallWithUUID:a.callUUID startedConnectingAtDate:nil];
}
- (void)provider:(CXProvider *)provider performAnswerCallAction:(CXAnswerCallAction *)a { [self did:a what:@"answer"]; }
- (void)provider:(CXProvider *)provider performEndCallAction:(CXEndCallAction *)a { [self did:a what:@"end"]; }
- (void)provider:(CXProvider *)provider performSetHeldCallAction:(CXSetHeldCallAction *)a { [self did:a what:a.onHold ? @"hold" : @"unhold"]; }
- (void)provider:(CXProvider *)provider performSetMutedCallAction:(CXSetMutedCallAction *)a { [self did:a what:a.muted ? @"mute" : @"unmute"]; }
- (void)provider:(CXProvider *)provider performSetGroupCallAction:(CXSetGroupCallAction *)a { [self did:a what:a.callUUIDToGroupWith ? @"group" : @"ungroup"]; }
- (void)provider:(CXProvider *)provider performPlayDTMFCallAction:(CXPlayDTMFCallAction *)a { [self did:a what:[@"digits " stringByAppendingString:a.digits]]; }
- (void)provider:(CXProvider *)provider timedOutPerformingAction:(CXAction *)a { say(@"timed out %@", a.class); }
- (void)provider:(CXProvider *)provider didActivateAudioSession:(AVAudioSession *)s { say(@"audio on %d", s == AVAudioSession.sharedInstance); }
- (void)provider:(CXProvider *)provider didDeactivateAudioSession:(AVAudioSession *)s { say(@"audio off"); }
// ---- Pushes ----
- (void)pushRegistry:(PKPushRegistry *)r didUpdatePushCredentials:(PKPushCredentials *)c forType:(PKPushType)type {
  say(@"credentials %lu %d", (unsigned long)c.token.length, [c.token isEqual:[r pushTokenForType:type]]);
}
- (void)pushRegistry:(PKPushRegistry *)r didReceiveIncomingPushWithPayload:(PKPushPayload *)p forType:(PKPushType)type withCompletionHandler:(void (^)(void))done {
  say(@"push %@ %@", p.dictionaryPayload[@"from"], type);
  if (!_silent) [self incoming:p.dictionaryPayload[@"from"] uuid:_last = [NSUUID UUID]];
  done();
}
@end
int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
