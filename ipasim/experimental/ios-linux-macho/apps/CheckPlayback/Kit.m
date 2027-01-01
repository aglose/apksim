// AVKit: the system's player with its menu and its marks, and what an app's own controls take from there.
#import "Check.h"

@interface Follower : NSObject <AVPlayerViewControllerDelegate, AVLegibleMediaOptionsMenuControllerDelegate, AVInputPickerInteractionDelegate>
@property NSMutableArray<NSString *> *said;
@end
@implementation Follower
- (instancetype)init {
  if ((self = [super init])) _said = [NSMutableArray array];
  return self;
}
- (void)playerViewController:(AVPlayerViewController *)p willPresentInterstitialTimeRange:(AVInterstitialTimeRange *)r { [_said addObject:F(@"will %.1f", CMTimeGetSeconds(r.timeRange.start))]; }
- (void)playerViewController:(AVPlayerViewController *)p didPresentInterstitialTimeRange:(AVInterstitialTimeRange *)r { [_said addObject:F(@"did %.1f", CMTimeGetSeconds(r.timeRange.start))]; }
- (void)legibleMenuController:(AVLegibleMediaOptionsMenuController *)c didChangeMenuState:(AVLegibleMediaOptionsMenuState)s { [_said addObject:F(@"menu %d %d", s.enabled, (int)s.reason)]; }
- (void)inputPickerInteractionWillBeginPresenting:(AVInputPickerInteraction *)i { [_said addObject:@"will show"]; }
- (void)inputPickerInteractionDidEndPresenting:(AVInputPickerInteraction *)i { [_said addObject:@"did show"]; }
- (void)inputPickerInteractionWillBeginDismissing:(AVInputPickerInteraction *)i { [_said addObject:@"will go"]; }
- (void)inputPickerInteractionDidEndDismissing:(AVInputPickerInteraction *)i { [_said addObject:@"did go"]; }
@end
static UIView *named(UIView *in, NSString *label) {
  if (!in.hidden && [in.accessibilityLabel isEqual:label]) return in;
  for (UIView *v in in.hidden ? @[] : in.subviews) {
    UIView *found = named(v, label);
    if (found) return found;
  }
  return nil;
}
static NSString *lines(UIMenu *m) {  // the titles, with a star at those that are on
  NSMutableArray *all = [NSMutableArray array];
  for (UIMenuElement *e in m.children) [all addObject:[e isKindOfClass:UIMenu.class] ? F(@"%@(%@)", e.title, lines((UIMenu *)e)) : F(@"%@%@", e.title, ((UIAction *)e).state == UIMenuElementStateOn ? @"*" : @"")];
  return [all componentsJoinedByString:@" "];
}

void check_screen(void) {
  UIWindow *window = UIApplication.sharedApplication.delegate.window;
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"told.m3u8")];
  AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
  AVPlayerViewController *c = [AVPlayerViewController new];
  Follower *f = [Follower new];
  c.delegate = f;
  c.player = player;
  UIViewController *root = window.rootViewController;
  [root presentViewController:c animated:NO completion:nil];
  WAIT(named(c.view, @"More Controls"));
  SAME([item.interstitialTimeRanges valueForKey:@"description"] ? @(item.interstitialTimeRanges.count) : nil, @1);
  AVInterstitialTimeRange *r = item.interstitialTimeRanges.firstObject;
  NEAR(CMTimeGetSeconds(r.timeRange.start), 0.5, 1e-3);
  NEAR(CMTimeGetSeconds(r.timeRange.duration), 1, 1e-3);
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:r requiringSecureCoding:YES error:NULL];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:AVInterstitialTimeRange.class fromData:d error:NULL], r);
  // One mark, a third of the slider long.
  [c.view layoutIfNeeded];
  UIView *slider = named(c.view, @"Current position"), *mark = nil;
  for (UIView *v in slider.superview.subviews) if ([v.backgroundColor isEqual:UIColor.systemYellowColor]) mark = v;
  CHECK(slider && mark && !mark.hidden);
  NEAR(mark.frame.size.width / slider.frame.size.width, 1 / 3.0, 0.03);
  NEAR((mark.frame.origin.x - slider.frame.origin.x) / slider.frame.size.width, 0.5 / 3, 0.03);

  AVLegibleMediaOptionsMenuController *m = [[AVLegibleMediaOptionsMenuController alloc] initWithPlayer:player];
  CHECK(m.menuState.enabled);
  SAME(lines([m menuWithContents:AVLegibleMediaOptionsMenuContentsLegible]), @"Off* English Deutsch");
  AVMediaSelectionGroup *g = [item.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible];
  [item selectMediaOption:g.options.lastObject inMediaSelectionGroup:g];
  SAME(lines([m menuWithContents:0]), @"Off English Deutsch*");
  SAME([m menuWithContents:AVLegibleMediaOptionsMenuContentsCaptionAppearance], nil);
  m.delegate = f;
  m.player = nil;
  SAME(f.said, @[ @"menu 0 0" ]);
  SAME([m menuWithContents:0], nil);
  [f.said removeAllObjects];

  [player play];
  WAIT(f.said.count >= 2);
  SAME(f.said, (@[ @"will 0.5", @"did 0.5" ]));
  // One that goes in the middle of it says nothing: nobody could keep it.
  __weak AVPlayerViewController *gone;
  Follower *last = [Follower new];
  AVPlayer *another = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithURL:remote(@"told.m3u8")]];
  @autoreleasepool {
    AVPlayerViewController *brief = [AVPlayerViewController new];
    gone = brief;
    brief.delegate = last;
    brief.player = another;
    [brief loadViewIfNeeded];
    [another play];
    WAIT(last.said.count == 1);
  }
  WAIT(!gone);
  SAME(last.said, @[ @"will 0.5" ]);
  [another pause];
  [player pause];
  CHECK(c.toggleLookupAction.attributes & UIMenuElementAttributesDisabled);
  c.speeds = @[];
  c.requiresLinearPlayback = YES;
  CHECK(named(c.view, @"More Controls"));  // for the languages
  [player replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithURL:remote(@"short.m3u8")]];
  WAIT(player.currentItem.status && player.currentItem.asset);
  rest(0.1);
  CHECK(!named(c.view, @"More Controls"));  // which this one has not
  [root dismissViewControllerAnimated:NO completion:nil];
  WAIT(!root.presentedViewController);

  AVInputPickerInteraction *i = [AVInputPickerInteraction new];
  i.delegate = f;
  [f.said removeAllObjects];
  [i present];
  CHECK(!i.presented);  // it is in no view
  [root.view addInteraction:i];
  [i present];
  WAIT(f.said.count == 2);
  CHECK(i.presented && root.presentedViewController);
  [i dismiss];
  WAIT(f.said.count == 4);
  SAME([f.said componentsJoinedByString:@", "], @"will show, did show, will go, did go");
  CHECK(!i.presented && !root.presentedViewController);
  [root.view removeInteraction:i];
  __block int route = -1;
  [AVAudioSession.sharedInstance prepareRouteSelectionForPlaybackWithCompletionHandler:^(BOOL start, AVAudioSessionRouteSelection to) { route = start ? (int)to : -2; }];
  WAIT(route != -1);
  INT(route, AVAudioSessionRouteSelectionLocal);
  NSError *error;
  SAME([[AVCaptureEventSound alloc] initWithURL:[NSURL fileURLWithPath:@"/none.wav"] error:&error], nil);
  CHECK(error && AVCaptureEventSound.cameraShutterSound);
}
