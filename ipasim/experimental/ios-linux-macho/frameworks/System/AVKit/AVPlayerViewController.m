// The system's player: a film's place, what the app puts over it, and the controls. UNDOCUMENTED, so a guess: how the controls look and what
// VoiceOver calls them. They do not fade away, so that a test finds them whenever it looks.
#import <AVKit/AVKit.h>
#import "../../QuartzCore/QuartzCore_Private.h"
#import "../AVFoundation/AVPlayer_Private.h"

@interface ApxFilmView : UIView
@end
@implementation ApxFilmView
+ (Class)layerClass { return AVPlayerLayer.class; }
@end

// What is not a button lets touches through, to what the app has put over the film.
@interface ApxFilmControls : UIView
@end
@implementation ApxFilmControls
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
  UIView *v = [super hitTest:p withEvent:e];
  return v == self ? nil : v;
}
@end

@interface AVPlayerViewController ()
- (void)_apxLayOut;
- (void)_apxStageBegins:(BOOL)begins coordinator:(id<UIViewControllerTransitionCoordinator>)coordinator;
- (void)_apxStageGone;
@end
// The film with all that is over it: in the player's own view, or on the stage while a player from inside another view fills the screen.
@interface ApxFilmContent : UIView {
 @package
  __weak AVPlayerViewController *_owner;
}
@end
@implementation ApxFilmContent
- (void)layoutSubviews {
  [super layoutSubviews];
  [_owner _apxLayOut];
}
- (void)safeAreaInsetsDidChange {
  [super safeAreaInsetsDidChange];
  [self setNeedsLayout];
}
@end
@interface ApxFilmStage : UIViewController {
 @package
  __weak AVPlayerViewController *_owner;
  ApxFilmContent *_content;
}
@end
@implementation ApxFilmStage
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  _content.frame = self.view.bounds;
  [self.view addSubview:_content];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (self.isBeingPresented) [_owner _apxStageBegins:YES coordinator:self.transitionCoordinator];
}
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  if (self.isBeingDismissed) [_owner _apxStageBegins:NO coordinator:self.transitionCoordinator];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (!self.isBeingDismissed) return;
  _content = nil;
  [_owner _apxStageGone];
}
- (BOOL)prefersStatusBarHidden { return YES; }
// One that lay behind another screen when both were dismissed has disappeared before, and hears nothing of it.
- (void)dealloc {
  if (_content) [_owner _apxStageGone];
}
@end

NSArray<UIAction *> *ApxOptionActions(AVPlayerItem *item, AVMediaCharacteristic kind);  // AVKitMore.m
static NSString *clockText(double seconds) {
  long s = seconds > 0 && seconds < 1e9 ? (long)seconds : 0;
  return s >= 3600 ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", s / 3600, s / 60 % 60, s % 60] : [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60];
}

@implementation AVPlayerViewController {
  ApxFilmContent *_content;
  __weak ApxFilmStage *_stage;
  ApxFilmView *_film;
  UIView *_overlay;
  ApxFilmControls *_controls;
  UIButton *_close, *_play, *_back, *_forward, *_mute, *_full;
  UISlider *_place;
  UILabel *_gone, *_left, *_title;
  UIImageView *_broken;
  UIButton *_more;
  NSMutableArray<UIView *> *_marks;  // on the slider, where other films are put in
  NSArray<AVInterstitialTimeRange *> *_ranges;
  AVInterstitialTimeRange *_shown;   // the one that is on
  AVPlayerInterstitialEvent *_event;
  AVPlayer *_watched;  // whose changes the controls follow
  id _time, _end;
  AVPlayerInterstitialEventMonitor *_monitor;  // of other films; most players have none
  NSMutableArray *_others;                     // who hears it
  BOOL _skips, _mutes, _lists, _scrubs, _tells;  // whether there is room for them
}
- (void)_apxSetUp {
  _showsPlaybackControls = _allowsPictureInPicturePlayback = _updatesNowPlayingInfoCenter = _allowsVideoFrameAnalysis = YES;
  _videoGravity = AVLayerVideoGravityResizeAspect;
  _videoFrameAnalysisTypes = AVVideoFrameAnalysisTypeDefault;
}
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    [self _apxSetUp];
    self.modalPresentationStyle = UIModalPresentationFullScreen;
  }
  return self;
}
// UNDOCUMENTED: the names of AVKit's own settings in a storyboard. They are not read: the defaults count.
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    if (![c containsValueForKey:@"UIModalPresentationStyle"]) self.modalPresentationStyle = UIModalPresentationFullScreen;
  }
  return self;
}
- (void)dealloc {
  _shown = nil;  // the delegate is told nothing any more: it must not keep who is about to go
  [self _apxWatch:nil];
}
- (AVPlayerLayer *)_apxLayer { return (AVPlayerLayer *)_film.layer; }
- (void)setPlayer:(AVPlayer *)player {
  _player = player;
  self._apxLayer.player = player;
  if (!_controls) return;
  [self _apxWatch:player];
  [self _apxShow];  // also that there is none
}
- (void)setVideoGravity:(AVLayerVideoGravity)gravity {
  _videoGravity = [gravity copy];
  self._apxLayer.videoGravity = gravity;
}
- (UIView *)contentOverlayView {
  [self loadViewIfNeeded];
  return _overlay;
}
- (void)setShowsPlaybackControls:(BOOL)shows {
  _showsPlaybackControls = shows;
  _controls.hidden = !shows;
}
- (void)setRequiresLinearPlayback:(BOOL)linear {
  _requiresLinearPlayback = linear;
  if (_controls) [self _apxShow];
}
- (void)setCanStartPictureInPictureAutomaticallyFromInline:(BOOL)can {
  _canStartPictureInPictureAutomaticallyFromInline = can;
  if (can) apx_gap("AVPlayerViewController: picture in picture");
}
- (void)setShowsTimecodes:(BOOL)shows {
  _showsTimecodes = shows;
  if (shows) apx_gap("AVPlayerViewController: showsTimecodes (timecode tracks are not read)");
}
@synthesize toggleLookupAction = _lookup;
- (UIAction *)toggleLookupAction {
  if (!_lookup) {
    _lookup = [UIAction actionWithTitle:@"Show Text" image:nil identifier:nil handler:^(UIAction *a) {}];
    _lookup.attributes = UIMenuElementAttributesDisabled;
  }
  return _lookup;
}
- (void)setPixelBufferAttributes:(NSDictionary *)attributes {
  _pixelBufferAttributes = [attributes copy];
  if (attributes) apx_gap("AVPlayerViewController: pixelBufferAttributes (they change nothing)");
}
+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key {
  return [key isEqual:@"readyForDisplay"] ? [NSSet setWithObject:@"_apxLayer.readyForDisplay"] : [super keyPathsForValuesAffectingValueForKey:key];
}
- (BOOL)isReadyForDisplay { return self._apxLayer.isReadyForDisplay; }
- (CGRect)videoBounds { return self._apxLayer.videoRect; }

// ---- The views ----
- (UIButton *)_apxButton:(NSString *)symbol size:(double)size label:(NSString *)label action:(SEL)action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
  b.tintColor = UIColor.whiteColor;
  b.accessibilityLabel = label;
  [b setPreferredSymbolConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size] forImageInState:UIControlStateNormal];
  [b setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
  [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [_controls addSubview:b];
  return b;
}
- (UILabel *)_apxLabel:(NSTextAlignment)alignment {
  UILabel *l = [UILabel new];
  l.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
  l.textColor = UIColor.whiteColor;
  l.textAlignment = alignment;
  [_controls addSubview:l];
  return l;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  [self willChangeValueForKey:@"_apxLayer"];  // who observes readyForDisplay since before there was a view
  _content = [[ApxFilmContent alloc] initWithFrame:self.view.bounds];
  _content->_owner = self;
  _film = [[ApxFilmView alloc] initWithFrame:self.view.bounds];
  [self didChangeValueForKey:@"_apxLayer"];
  _overlay = [[UIView alloc] initWithFrame:self.view.bounds];
  _controls = [[ApxFilmControls alloc] initWithFrame:self.view.bounds];
  for (UIView *v in @[ _content, _film, _overlay, _controls ]) {
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [v == _content ? self.view : _content addSubview:v];
  }
  self._apxLayer.videoGravity = _videoGravity;
  self._apxLayer.player = _player;
  _close = [self _apxButton:@"xmark" size:17 label:@"Close" action:@selector(_apxClose)];
  _full = [self _apxButton:@"arrow.up.left.and.arrow.down.right" size:15 label:@"Full Screen" action:@selector(_apxFull)];
  _mute = [self _apxButton:@"speaker.wave.2.fill" size:17 label:@"Mute" action:@selector(_apxMute)];
  _more = [self _apxButton:@"ellipsis.circle" size:17 label:@"More Controls" action:NULL];
  _more.showsMenuAsPrimaryAction = YES;
  __weak AVPlayerViewController *weak = self;
  _more.menu = [UIMenu menuWithChildren:@[ [UIDeferredMenuElement elementWithUncachedProvider:^(void (^done)(NSArray<UIMenuElement *> *)) { done(weak ? [weak _apxMore] : @[]); }] ]];
  _back = [self _apxButton:@"gobackward.10" size:26 label:@"Skip Backward 10 Seconds" action:@selector(_apxBack)];
  _play = [self _apxButton:@"play.fill" size:36 label:@"Play" action:@selector(_apxPlay)];
  _forward = [self _apxButton:@"goforward.10" size:26 label:@"Skip Forward 10 Seconds" action:@selector(_apxForward)];
  _place = [UISlider new];
  _place.minimumTrackTintColor = UIColor.whiteColor;
  _place.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.35];
  _place.accessibilityLabel = @"Current position";
  [_place addTarget:self action:@selector(_apxMove) forControlEvents:UIControlEventValueChanged];
  [_controls addSubview:_place];
  _gone = [self _apxLabel:NSTextAlignmentLeft];
  _left = [self _apxLabel:NSTextAlignmentRight];
  _title = [self _apxLabel:NSTextAlignmentCenter];
  _title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
  _broken = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"play.slash"]];
  _broken.tintColor = UIColor.grayColor;
  [_controls addSubview:_broken];
  _controls.hidden = !_showsPlaybackControls;
  [self _apxWatch:_player];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (self.isBeingPresented && !self.parentViewController) [self _apxStageBegins:YES coordinator:self.transitionCoordinator];
  [self _apxShow];
}
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  if (self.isBeingDismissed && !self.parentViewController) [self _apxStageBegins:NO coordinator:self.transitionCoordinator];
}
- (void)_apxLayOut {
  CGRect r = UIEdgeInsetsInsetRect(_content.bounds, _content.safeAreaInsets);
  double w = r.size.width, h = r.size.height, x = CGRectGetMidX(r), y = CGRectGetMidY(r), bottom = CGRectGetMaxY(r) - 30;
  _close.frame = _full.frame = CGRectMake(r.origin.x + 8, r.origin.y + 4, 44, 44);
  _title.frame = CGRectMake(r.origin.x + 56, r.origin.y + 4, MAX(0, w - 112), 44);
  _mute.frame = CGRectMake(CGRectGetMaxX(r) - 52, r.origin.y + 4, 44, 44);
  _more.frame = CGRectOffset(_mute.frame, -44, 0);
  _play.frame = CGRectMake(x - 30, y - 30, 60, 60);
  _back.frame = CGRectMake(x - 30 - 74, y - 25, 50, 50);
  _forward.frame = CGRectMake(x + 30 + 24, y - 25, 50, 50);
  _broken.center = CGPointMake(x, y);
  _gone.frame = CGRectMake(r.origin.x + 16, bottom, 56, 20);
  _left.frame = CGRectMake(CGRectGetMaxX(r) - 72, bottom, 56, 20);
  _place.frame = CGRectMake(r.origin.x + 76, bottom - 5, MAX(0, w - 152), 30);
  // In a small player only what lies beside the large button, inside the view and not on top of something else.
  _skips = w >= 208 && (w >= 312 || h >= 146);
  _mutes = w >= 164 || h >= 156;
  _lists = _mutes && w >= 180;
  _tells = w >= 144 && h >= 78 && (w >= 204 || h >= 120) && (!_skips || w >= 352 || h >= 110);
  _scrubs = _tells && h >= 130 && w >= 212;
  [self _apxShow];
}

// ---- What they show ----
- (NSArray *)_apxKeys { return @[ @"timeControlStatus", @"muted", @"currentItem.status" ]; }
- (void)_apxWatch:(AVPlayer *)player {
  if (player == _watched) return;
  for (NSString *key in _watched ? self._apxKeys : @[]) [_watched removeObserver:self forKeyPath:key];
  if (_time) [_watched removeTimeObserver:_time];
  if (_end) [[NSNotificationCenter defaultCenter] removeObserver:_end];
  for (id one in _others) [[NSNotificationCenter defaultCenter] removeObserver:one];
  _others = nil;
  _monitor = nil;
  [self _apxPresents:nil];
  _time = _end = nil;
  _watched = player;
  if (player) {
    __weak AVPlayerViewController *weak = self;
    for (NSString *key in self._apxKeys) [player addObserver:self forKeyPath:key options:0 context:NULL];
    _time = [player addPeriodicTimeObserverForInterval:CMTimeMake(1, 2) queue:nil usingBlock:^(CMTime t) { [weak _apxShowTime]; }];
    _end = [[NSNotificationCenter defaultCenter] addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:nil queue:nil
                                                         usingBlock:^(NSNotification *n) { [weak _apxEnded:n.object]; }];
    [self _apxShow];
  }
}
// ---- Other films in the middle of it ----
- (void)_apxListen {
  if (_monitor || !_watched || !([ApxInterstitials any:_watched] || _watched.currentItem.asset._apxStream)) return;  // a playlist may have some at any time
  _monitor = [AVPlayerInterstitialEventMonitor interstitialEventMonitorWithPrimaryPlayer:_watched];
  _others = [NSMutableArray array];
  __weak AVPlayerViewController *weak = self;
  for (NSNotificationName name in @[ AVPlayerInterstitialEventMonitorEventsDidChangeNotification, AVPlayerInterstitialEventMonitorCurrentEventDidChangeNotification ])
    [_others addObject:[[NSNotificationCenter defaultCenter] addObserverForName:name object:_monitor queue:nil usingBlock:^(NSNotification *n) { [weak _apxOther]; }]];
  if (_monitor.currentEvent) [self _apxOther];
}
- (void)_apxOther {
  AVPlayerInterstitialEvent *e = _monitor.currentEvent;
  AVInterstitialTimeRange *range = nil;
  if (e && CMTIME_IS_NUMERIC(e.time)) range = [[AVInterstitialTimeRange alloc] initWithTimeRange:CMTimeRangeMake(e.time, CMTIME_IS_NUMERIC(e.resumptionOffset) ? CMTimeMaximum(kCMTimeZero, e.resumptionOffset) : kCMTimeZero)];
  else if (e) {  // at a date, or before or behind the film: where it stands now
    CMTime now = _watched.currentTime;
    range = [[AVInterstitialTimeRange alloc] initWithTimeRange:CMTimeRangeMake(CMTIME_IS_NUMERIC(now) ? now : kCMTimeZero, kCMTimeZero)];
  }
  if (e != _event) [self _apxPresents:range];
  _event = e;
  [self _apxShow];
}
- (void)_apxPresents:(AVInterstitialTimeRange *)range {
  AVInterstitialTimeRange *before = _shown;
  id<AVPlayerViewControllerDelegate> d = _delegate;
  _shown = range;
  if (before && [d respondsToSelector:@selector(playerViewController:didPresentInterstitialTimeRange:)]) [d playerViewController:self didPresentInterstitialTimeRange:before];
  if (range && [d respondsToSelector:@selector(playerViewController:willPresentInterstitialTimeRange:)]) [d playerViewController:self willPresentInterstitialTimeRange:range];
}
- (void)_apxMark {  // UNDOCUMENTED: how they look
  [self _apxListen];
  AVPlayerItem *item = _player.currentItem;
  NSArray *ranges = item.interstitialTimeRanges;
  if (!_marks) _marks = [NSMutableArray array];
  if (![ranges isEqual:_ranges]) {
    _ranges = ranges;
    [_marks makeObjectsPerformSelector:@selector(removeFromSuperview)];
    [_marks removeAllObjects];
    for (NSUInteger i = 0; i < MIN(ranges.count, 200); i++) {
      UIView *v = [UIView new];
      v.backgroundColor = UIColor.systemYellowColor;
      v.layer.cornerRadius = 2;
      v.userInteractionEnabled = NO;
      [_controls insertSubview:v belowSubview:_place];
      [_marks addObject:v];
    }
  }
  CGRect r = [_place convertRect:[_place trackRectForBounds:_place.bounds] toView:_controls];
  double length = _place.maximumValue;
  [_marks enumerateObjectsUsingBlock:^(UIView *v, NSUInteger i, BOOL *stop) {
    CMTimeRange range = self->_ranges[i].timeRange;
    double at = CMTimeGetSeconds(range.start), lasts = CMTimeGetSeconds(range.duration);
    v.hidden = self->_place.hidden || at > length;
    v.frame = CGRectMake(r.origin.x + r.size.width * at / length - 2, CGRectGetMidY(r) - 6, MAX(4, r.size.width * MIN(lasts, length - at) / length), 4);
  }];
}

// ---- The menu ----
- (UIMenu *)_apxOptions:(AVMediaCharacteristic)kind title:(NSString *)title symbol:(NSString *)symbol {
  AVPlayerItem *item = _player.currentItem;
  NSArray *all = item ? ApxOptionActions(item, kind) : nil;
  return all ? [UIMenu menuWithTitle:title image:[UIImage systemImageNamed:symbol] identifier:nil options:UIMenuOptionsSingleSelection children:all] : nil;
}
- (NSArray<UIMenuElement *> *)_apxMore {
  NSMutableArray *all = [NSMutableArray array], *speeds = [NSMutableArray array];
  __weak AVPlayerViewController *weak = self;
  AVPlaybackSpeed *now = self.selectedSpeed;
  for (AVPlaybackSpeed *s in _requiresLinearPlayback ? @[] : self.speeds) {
    UIAction *a = [UIAction actionWithTitle:s.localizedName image:nil identifier:nil handler:^(UIAction *action) { [weak selectSpeed:s]; }];
    a.state = s == now ? UIMenuElementStateOn : UIMenuElementStateOff;
    [speeds addObject:a];
  }
  if (speeds.count) [all addObject:[UIMenu menuWithTitle:@"Playback Speed" image:[UIImage systemImageNamed:@"gauge"] identifier:nil options:UIMenuOptionsSingleSelection children:speeds]];
  UIMenu *texts = [self _apxOptions:AVMediaCharacteristicLegible title:@"Subtitles" symbol:@"captions.bubble"];
  UIMenu *sounds = [self _apxOptions:AVMediaCharacteristicAudible title:@"Audio" symbol:@"waveform"];
  if (texts) [all addObject:texts];
  if (sounds.children.count > 1) [all addObject:sounds];
  return all;
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  if (object != _watched) return [super observeValueForKeyPath:key ofObject:object change:change context:context];
  __weak AVPlayerViewController *weak = self;
  ApxOnMainNow(^{ [weak _apxShow]; });
}
- (BOOL)_apxChoices {
  AVAsset *a = _player.currentItem.asset;
  return [a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible].options.count || [a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible].options.count > 1;
}
- (BOOL)_apxFills { return _stage || (!self.parentViewController && (self.presentingViewController || self.view.window.rootViewController == self)); }
- (void)_apxShow {
  AVPlayerItem *item = _player.currentItem;
  BOOL failed = item.status == AVPlayerItemStatusFailed, runs = _player.rate != 0, ready = item._apxReady;
  _play.accessibilityLabel = runs ? @"Pause" : @"Play";
  [_play setImage:[UIImage systemImageNamed:runs ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
  _mute.accessibilityLabel = _player.muted ? @"Unmute" : @"Mute";
  [_mute setImage:[UIImage systemImageNamed:_player.muted ? @"speaker.slash.fill" : @"speaker.wave.2.fill"] forState:UIControlStateNormal];
  _play.hidden = !item || failed;
  _mute.hidden = _play.hidden || !_mutes;
  _more.hidden = _mute.hidden || !_lists || !ready || (!self._apxChoices && (_requiresLinearPlayback || !self.speeds.count));
  _broken.hidden = !failed;
  _back.hidden = _forward.hidden = !_skips || !ready || CMTIME_IS_INDEFINITE(item.duration) || _requiresLinearPlayback;
  BOOL fills = self._apxFills;
  _close.hidden = !_stage && (self.parentViewController || !self.presentingViewController);  // embedded there is nothing to close
  _full.hidden = fills || !_mutes || !item || failed;
  _title.text = fills ? [self _apxTitle] : nil;
  _title.hidden = !_title.text.length;
  [self _apxShowTime];
}
// What the app says of the item goes before what the film says of itself. UNDOCUMENTED: where it stands, and that a player inside another view shows none.
- (NSString *)_apxTitle {
  AVPlayerItem *item = _player.currentItem;
  for (NSArray<AVMetadataItem *> *all in @[ item.externalMetadata ?: @[], item._apxReady ? item.asset.commonMetadata : @[] ])
    for (AVMetadataItem *m in all)
      if ([m.identifier isEqual:AVMetadataCommonIdentifierTitle] || [m.commonKey isEqual:AVMetadataCommonKeyTitle]) return m.stringValue;
  return nil;
}
- (void)_apxShowTime {
  AVPlayerItem *item = _player.currentItem;
  BOOL ready = item._apxReady, live = CMTIME_IS_INDEFINITE(item.duration);
  double length = ready && !live ? CMTimeGetSeconds(item.duration) : 0, now = CMTimeGetSeconds(_player.currentTime);
  int endless = _player.timeControlStatus == AVPlayerTimeControlStatusPlaying;  // `settle` does not wait for the clock of a film that plays
  ApxCAEndless(endless);
  _place.hidden = !_scrubs || !ready || live;
  _place.userInteractionEnabled = !_requiresLinearPlayback;
  _gone.hidden = !_tells || !ready;
  _left.hidden = !_tells || !ready || live;
  _gone.text = live ? @"LIVE" : clockText(now);
  _left.text = [@"-" stringByAppendingString:clockText(ceil(length - floor(now) - 1e-6))];
  _place.maximumValue = length > 0 ? length : 1;
  if (!_place.isTracking) _place.value = now;
  [_place layoutIfNeeded];
  [self _apxMark];
  ApxCAEndless(-endless);
}
- (void)_apxEnded:(AVPlayerItem *)item {
  if (item != _player.currentItem || !_exitsFullScreenWhenPlaybackEnds) return;
  if (_stage) [self _apxLeave];
  else if (!self.parentViewController && self.presentingViewController) [self dismissViewControllerAnimated:YES completion:nil];
}

// ---- Full screen ----
- (void)_apxFull {
  if (_stage || !self.view.window) return;
  UIViewController *from = self;  // or, for one whose view alone is somewhere, the controller of that place
  if (!self.parentViewController) {
    UIResponder *r = self.view.superview;
    while (r && ![r isKindOfClass:UIViewController.class]) r = r.nextResponder;
    from = (UIViewController *)r ?: self.view.window.rootViewController;
  }
  if (!from || from.presentedViewController) return;
  ApxFilmStage *stage = [ApxFilmStage new];
  stage->_owner = self;
  stage->_content = _content;
  stage.modalPresentationStyle = UIModalPresentationFullScreen;
  _stage = stage;
  [from presentViewController:stage animated:YES completion:nil];
  [self _apxShow];
}
- (void)_apxLeave {
  if ([_delegate respondsToSelector:@selector(playerViewController:restoreUserInterfaceForFullScreenExitWithCompletionHandler:)])
    [_delegate playerViewController:self restoreUserInterfaceForFullScreenExitWithCompletionHandler:^(BOOL restored) {}];  // nothing here waits for it
  [_stage.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}
- (void)_apxStageBegins:(BOOL)begins coordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
  id<AVPlayerViewControllerDelegate> d = _delegate;
  if (begins && [d respondsToSelector:@selector(playerViewController:willBeginFullScreenPresentationWithAnimationCoordinator:)])
    [d playerViewController:self willBeginFullScreenPresentationWithAnimationCoordinator:coordinator];
  if (!begins && [d respondsToSelector:@selector(playerViewController:willEndFullScreenPresentationWithAnimationCoordinator:)])
    [d playerViewController:self willEndFullScreenPresentationWithAnimationCoordinator:coordinator];
}
- (void)_apxStageGone {
  _stage = nil;
  _content.frame = self.view.bounds;
  [self.view addSubview:_content];
  [self _apxShow];
}

// ---- What they do ----
- (void)_apxPlay {
  AVPlayerItem *item = _player.currentItem;
  if (_player.rate) [_player pause];
  else if (item && item._apxPlace >= item._apxStop) {  // at its end, or at the one that the app has set: from the beginning again
    AVPlayer *player = _player;
    [player seekToTime:kCMTimeZero completionHandler:^(BOOL finished) { if (finished) [player play]; }];
  } else [_player play];
  if (_player.rate && _entersFullScreenWhenPlaybackBegins && !self._apxFills) [self _apxFull];
}
- (void)_apxSkip:(double)seconds {
  double length = CMTimeGetSeconds(_player.currentItem.duration), to = CMTimeGetSeconds(_player.currentTime) + seconds;
  [_player seekToTime:CMTimeMakeWithSeconds(MAX(0, MIN(to, length)), 1000) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
}
- (void)_apxBack { [self _apxSkip:-10]; }
- (void)_apxForward { [self _apxSkip:10]; }
- (void)_apxMove { [_player seekToTime:CMTimeMakeWithSeconds(_place.value, 1000)]; }
- (void)_apxMute { _player.muted = !_player.muted; }
- (void)_apxClose {
  if (_stage) {
    [self _apxLeave];  // UNDOCUMENTED: whether it stops. Here it goes on where it was.
    return;
  }
  [_player pause];
  if (self.presentingViewController) [self dismissViewControllerAnimated:YES completion:nil];
}
@end
