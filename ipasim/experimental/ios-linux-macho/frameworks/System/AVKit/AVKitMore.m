// Menus and lists for an app's own controls, and what a film says of others in the middle of it.
#import <AVKit/AVKit.h>
#import "../AVFoundation/AVPlayer_Private.h"
#import <objc/message.h>
#include "apx.h"

@implementation AVInterstitialTimeRange
- (instancetype)initWithTimeRange:(CMTimeRange)range {
  if ((self = [super init])) _timeRange = range;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)other { return [other isKindOfClass:AVInterstitialTimeRange.class] && CMTimeRangeEqual(_timeRange, ((AVInterstitialTimeRange *)other).timeRange); }
- (NSUInteger)hash { return (NSUInteger)_timeRange.start.value; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, %g + %g>", self.class, self, CMTimeGetSeconds(_timeRange.start), CMTimeGetSeconds(_timeRange.duration)]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:CFBridgingRelease(CMTimeCopyAsDictionary(_timeRange.start, NULL)) forKey:@"start"];
  [c encodeObject:CFBridgingRelease(CMTimeCopyAsDictionary(_timeRange.duration, NULL)) forKey:@"duration"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  CMTime (^time)(NSString *) = ^CMTime(NSString *key) {
    NSDictionary *d = [c decodeObjectOfClasses:[NSSet setWithObjects:NSDictionary.class, NSString.class, NSNumber.class, nil] forKey:key];
    return [d isKindOfClass:NSDictionary.class] ? CMTimeMakeFromDictionary((__bridge CFDictionaryRef)d) : kCMTimeInvalid;
  };
  return [self initWithTimeRange:CMTimeRangeMake(time(@"start"), time(@"duration"))];
}
@end
@implementation AVPlayerItem (AVKitAdditions)
- (NSArray *)interstitialTimeRanges {
  NSMutableArray *all = [NSMutableArray array];
  for (NSValue *v in [ApxInterstitials ranges:self]) [all addObject:[[AVInterstitialTimeRange alloc] initWithTimeRange:v.CMTimeRangeValue]];
  return all;
}
@end

// ---- Subtitles and languages ----
// One action for each choice; nil when there is none. UNDOCUMENTED: the words, and that subtitles which are only for foreign words have none.
NSArray<UIAction *> *ApxOptionActions(AVPlayerItem *item, AVMediaCharacteristic kind) {
  AVMediaSelectionGroup *g = [item.asset mediaSelectionGroupForMediaCharacteristic:kind];
  if (!g.options.count) return nil;
  AVMediaSelectionOption *now = [item.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:g];
  NSMutableArray *all = [NSMutableArray array];
  void (^add)(NSString *, AVMediaSelectionOption *) = ^(NSString *title, AVMediaSelectionOption *o) {
    __weak AVPlayerItem *weak = item;
    UIAction *a = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *action) { [weak selectMediaOption:o inMediaSelectionGroup:g]; }];
    a.state = now == o || [now isEqual:o] ? UIMenuElementStateOn : UIMenuElementStateOff;
    [all addObject:a];
  };
  BOOL texts = [kind isEqual:AVMediaCharacteristicLegible];
  if (texts && g.allowsEmptySelection) add(@"Off", nil);
  for (AVMediaSelectionOption *o in g.options) if (!texts || ![o hasMediaCharacteristic:AVMediaCharacteristicContainsOnlyForcedSubtitles]) add(o.displayName, o);
  return all;
}
@implementation AVLegibleMediaOptionsMenuController {
  AVPlayer *_watched;
}
- (instancetype)init { return [self initWithPlayer:nil]; }
- (instancetype)initWithPlayer:(AVPlayer *)player {
  if ((self = [super init])) self.player = player;
  return self;
}
- (void)dealloc { [_watched removeObserver:self forKeyPath:@"currentItem.status"]; }
- (void)setPlayer:(AVPlayer *)player {
  _player = player;
  if (player != _watched) {
    [_watched removeObserver:self forKeyPath:@"currentItem.status"];
    _watched = player;
    [player addObserver:self forKeyPath:@"currentItem.status" options:0 context:NULL];
  }
  [self _apxLook];
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  __weak AVLegibleMediaOptionsMenuController *weak = self;
  ApxOnMainNow(^{ [weak _apxLook]; });
}
// UNDOCUMENTED: what the state means. Here the menu is enabled when there is something to choose; the reason says that none of it is in the user's languages.
- (void)_apxLook {
  AVPlayerItem *item = _player.currentItem;
  NSArray *all = item.status == AVPlayerItemStatusReadyToPlay ? [item.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible].options : @[];
  BOOL ours = [AVMediaSelectionGroup mediaSelectionOptionsFromArray:all filteredAndSortedAccordingToPreferredLanguages:NSLocale.preferredLanguages].count > 0;
  AVLegibleMediaOptionsMenuState s = {all.count > 0, all.count && !ours ? AVLegibleMediaOptionsMenuStateChangeReasonLanguageMismatch : AVLegibleMediaOptionsMenuStateChangeReasonNone};
  if (s.enabled == _menuState.enabled && s.reason == _menuState.reason) return;
  _menuState = s;
  if ([_delegate respondsToSelector:@selector(legibleMenuController:didChangeMenuState:)]) [_delegate legibleMenuController:self didChangeMenuState:s];
}
- (UIMenu *)menuWithContents:(AVLegibleMediaOptionsMenuContents)contents {
  if (!contents) contents = AVLegibleMediaOptionsMenuContentsAll;
  if (contents & AVLegibleMediaOptionsMenuContentsCaptionAppearance) apx_gap("AVLegibleMediaOptionsMenuController: how captions look (its menu has only the languages)");
  NSArray *all = contents & AVLegibleMediaOptionsMenuContentsLegible && _player.currentItem ? ApxOptionActions((AVPlayerItem *_Nonnull)_player.currentItem, AVMediaCharacteristicLegible) : nil;
  return all ? [UIMenu menuWithTitle:@"Subtitles" image:[UIImage systemImageNamed:@"captions.bubble"] identifier:nil options:UIMenuOptionsSingleSelection children:all] : nil;
}
@end

@implementation AVInputPickerInteraction {
  __weak UIAlertController *_list;
}
@synthesize view = _view;
- (instancetype)init { return [self initWithAudioSession:AVAudioSession.sharedInstance]; }
- (instancetype)initWithAudioSession:(AVAudioSession *)session {
  if ((self = [super init])) _audioSession = session;
  return self;
}
- (void)willMoveToView:(UIView *)view {
  if (!view) [self dismiss];
}
- (void)didMoveToView:(UIView *)view { _view = view; }
- (void)_apxTell:(SEL)what {
  id d = _delegate;
  if ([d respondsToSelector:what]) ((void (*)(id, SEL, id))objc_msgSend)(d, what, self);
}
- (void)present {
  UIView *view = _view;
  UIViewController *from = view.window.rootViewController;
  while (from.presentedViewController) from = from.presentedViewController;
  if (_presented || !from) return;
  _presented = YES;
  [self _apxTell:@selector(inputPickerInteractionWillBeginPresenting:)];
  NSArray<AVAudioSessionPortDescription *> *all = _audioSession.availableInputs;
  UIAlertController *list = [UIAlertController alertControllerWithTitle:@"Input" message:all.count ? nil : @"No Inputs Available" preferredStyle:UIAlertControllerStyleActionSheet];
  AVAudioSession *session = _audioSession;
  for (AVAudioSessionPortDescription *p in all)
    [list addAction:[UIAlertAction actionWithTitle:p.portName style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
      [session setPreferredInput:p error:NULL];
      [self _apxGone];
    }]];
  [list addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) { [self _apxGone]; }]];
  list.popoverPresentationController.sourceView = view;
  _list = list;
  [from presentViewController:list animated:YES completion:^{ [self _apxTell:@selector(inputPickerInteractionDidEndPresenting:)]; }];
}
- (void)_apxGone {  // by one of its own buttons
  if (!_presented) return;
  [self _apxTell:@selector(inputPickerInteractionWillBeginDismissing:)];
  _presented = NO;
  [self _apxTell:@selector(inputPickerInteractionDidEndDismissing:)];
}
- (void)dismiss {
  UIAlertController *list = _list;
  if (!_presented || !list.presentingViewController) return;
  [self _apxTell:@selector(inputPickerInteractionWillBeginDismissing:)];
  [list.presentingViewController dismissViewControllerAnimated:YES completion:^{
    self->_presented = NO;
    [self _apxTell:@selector(inputPickerInteractionDidEndDismissing:)];
  }];
}
@end

// ---- Sounds of buttons ----
@implementation AVCaptureEventSound {
 @package
  AVAudioPlayer *_player;
}
#define SOUND(name) \
  + (AVCaptureEventSound *)name { \
    static AVCaptureEventSound *one; \
    static dispatch_once_t once; \
    dispatch_once(&once, ^{ one = [[self class] new]; }); \
    return one; \
  }
SOUND(cameraShutterSound) SOUND(beginVideoRecordingSound) SOUND(endVideoRecordingSound)
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error {
  if ((self = [super init]) && !(_player = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:error])) return nil;
  return self;
}
@end
@implementation AVCaptureEvent (ApxSound)
- (BOOL)playSound:(AVCaptureEventSound *)sound { return self.shouldPlaySound && sound && [sound->_player play]; }
@end
