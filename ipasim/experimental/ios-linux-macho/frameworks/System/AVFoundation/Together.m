// Players that keep together. The groups of a call are not here, so nobody else takes part; players of one app are joined by a medium. And what a player
// chooses by itself.
#import "AVPlayer_Private.h"
#import <objc/runtime.h>
#include "apx.h"

#define R(name) AVCoordinatedPlaybackSuspensionReason const name = @ #name;
R(AVCoordinatedPlaybackSuspensionReasonAudioSessionInterrupted) R(AVCoordinatedPlaybackSuspensionReasonStallRecovery) R(AVCoordinatedPlaybackSuspensionReasonPlayingInterstitial)
R(AVCoordinatedPlaybackSuspensionReasonCoordinatedPlaybackNotPossible) R(AVCoordinatedPlaybackSuspensionReasonUserActionRequired) R(AVCoordinatedPlaybackSuspensionReasonUserIsChangingCurrentTime)
NSNotificationName const AVPlaybackCoordinatorOtherParticipantsDidChangeNotification = @"AVPlaybackCoordinatorOtherParticipantsDidChangeNotification";
NSNotificationName const AVPlaybackCoordinatorSuspensionReasonsDidChangeNotification = @"AVPlaybackCoordinatorSuspensionReasonsDidChangeNotification";

@interface AVPlaybackCoordinator ()
- (instancetype)_initApx;
- (void)_apxEnd:(AVCoordinatedPlaybackSuspension *)one at:(CMTime)time;
- (void)_apxGoOnAt:(CMTime)time;  // no suspension is left; invalid: wherever the others are
@end
@implementation AVCoordinatedPlaybackParticipant
@end
@implementation AVCoordinatedPlaybackSuspension {
 @package
  __weak AVPlaybackCoordinator *_home;
}
- (instancetype)_initApxOf:(AVPlaybackCoordinator *)home reason:(AVCoordinatedPlaybackSuspensionReason)reason {
  if ((self = [super init])) _home = home, _reason = [reason copy], _beginDate = [NSDate date];
  return self;
}
- (void)end { [_home _apxEnd:self at:kCMTimeInvalid]; }
- (void)endProposingNewTime:(CMTime)time { [_home _apxEnd:self at:time]; }
@end
@implementation AVPlaybackCoordinator {
  NSMutableArray<AVCoordinatedPlaybackSuspension *> *_suspensions;  // the main thread's
  NSMutableDictionary<NSString *, NSNumber *> *_limits;
}
- (instancetype)_initApx {
  if ((self = [super init])) {
    _suspensions = [NSMutableArray array];
    _limits = [NSMutableDictionary dictionary];
    _suspensionReasonsThatTriggerWaiting = @[];
  }
  return self;
}
- (NSArray *)otherParticipants { return @[]; }
- (NSArray *)suspensionReasons {
  @synchronized(self) {
    return [NSOrderedSet orderedSetWithArray:[_suspensions valueForKey:@"reason"]].array;
  }
}
- (void)_apxSuspend:(dispatch_block_t)change {
  NSArray *before = self.suspensionReasons;
  @synchronized(self) {
    change();
  }
  if (![before isEqual:self.suspensionReasons]) [[NSNotificationCenter defaultCenter] postNotificationName:AVPlaybackCoordinatorSuspensionReasonsDidChangeNotification object:self];
}
- (AVCoordinatedPlaybackSuspension *)beginSuspensionForReason:(AVCoordinatedPlaybackSuspensionReason)reason {
  AVCoordinatedPlaybackSuspension *one = [[AVCoordinatedPlaybackSuspension alloc] _initApxOf:self reason:reason ?: @""];
  [self _apxSuspend:^{ [self->_suspensions addObject:one]; }];
  return one;
}
- (void)_apxEnd:(AVCoordinatedPlaybackSuspension *)one at:(CMTime)time {
  @synchronized(self) {
    if (![_suspensions containsObject:one]) return;
  }
  [self _apxSuspend:^{ [self->_suspensions removeObject:one]; }];
  if (!self.suspensionReasons.count) ApxOnMainNow(^{ [self _apxGoOnAt:time]; });
}
- (void)_apxGoOnAt:(CMTime)time {}
- (CMTime)expectedItemTimeAtHostTime:(CMTime)host { return kCMTimeInvalid; }
- (void)setParticipantLimit:(NSInteger)limit forWaitingOutSuspensionsWithReason:(AVCoordinatedPlaybackSuspensionReason)reason {
  @synchronized(self) {
    if (reason) _limits[reason] = @(limit);
  }
}
- (NSInteger)participantLimitForWaitingOutSuspensionsWithReason:(AVCoordinatedPlaybackSuspensionReason)reason {  // UNDOCUMENTED: that there is none at first
  @synchronized(self) {
    NSNumber *n = reason ? _limits[reason] : nil;
    return n ? n.integerValue : NSIntegerMax;
  }
}
@end

@implementation AVPlaybackCoordinationMedium {
 @package
  NSHashTable<AVPlayerPlaybackCoordinator *> *_all;
}
- (instancetype)init {
  if ((self = [super init])) _all = [NSHashTable weakObjectsHashTable];
  return self;
}
- (NSArray *)connectedPlaybackCoordinators {
  @synchronized(self) {
    return _all.allObjects;
  }
}
@end
@implementation AVPlayerPlaybackCoordinator {
  BOOL _told;  // what happens now comes from another one
}
- (instancetype)_initApxWithPlayer:(AVPlayer *)player {
  if ((self = [super _initApx])) _player = player;
  return self;
}
- (NSString *)_apxItem {  // players are together only as long as they play the same
  AVPlayer *player = _player;
  AVPlayerItem *item = player.currentItem;
  id<AVPlayerPlaybackCoordinatorDelegate> d = _delegate;
  if (!item) return nil;
  if ([d respondsToSelector:@selector(playbackCoordinator:identifierForPlayerItem:)]) return [d playbackCoordinator:self identifierForPlayerItem:item];
  return [item.asset isKindOfClass:AVURLAsset.class] ? ((AVURLAsset *)item.asset).URL.absoluteString : nil;
}
- (NSArray<AVPlayerPlaybackCoordinator *> *)_apxOthers {
  NSString *item = self._apxItem;
  NSMutableArray *all = [NSMutableArray array];
  if (item && !self.suspensionReasons.count)
    for (AVPlayerPlaybackCoordinator *c in _playbackCoordinationMedium.connectedPlaybackCoordinators) if (c != self && !c.suspensionReasons.count && [c._apxItem isEqual:item]) [all addObject:c];
  return all;
}
- (void)_apxTake:(float)rate at:(CMTime)time jump:(BOOL)jump {
  AVPlayer *player = _player;
  _told = YES;
  if (jump) [player.currentItem seekToTime:time toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:nil];
  if (player.rate != rate) player.rate = rate;
  _told = NO;
}
- (void)_apxTell:(BOOL)jump {
  AVPlayer *player = _player;
  if (_told || !_playbackCoordinationMedium || !player) return;
  CMTime time = player.currentTime;
  for (AVPlayerPlaybackCoordinator *c in self._apxOthers) {
    BOOL far = fabs(CMTimeGetSeconds(c.player.currentTime) - CMTimeGetSeconds(time)) > 0.05;
    [c _apxTake:player.rate at:time jump:far && (jump || player.rate || self.pauseSnapsToMediaTimeOfOriginator)];
  }
}
- (void)_apxGoOnAt:(CMTime)time {
  AVPlayer *player = _player;
  if (CMTIME_IS_NUMERIC(time)) {
    [player seekToTime:time toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    [self _apxTell:YES];
    return;
  }
  AVPlayerPlaybackCoordinator *other = self._apxOthers.firstObject;
  if (other) [self _apxTake:other.player.rate at:other.player.currentTime jump:YES];
}
- (BOOL)coordinateUsingCoordinationMedium:(AVPlaybackCoordinationMedium *)medium error:(NSError **)error {
  if (error) *error = nil;
  AVPlaybackCoordinationMedium *old = _playbackCoordinationMedium;
  if (old == medium) return YES;
  if (old) @synchronized(old) { [old->_all removeObject:self]; }
  if (medium) @synchronized(medium) { [medium->_all addObject:self]; }
  _playbackCoordinationMedium = medium;
  ApxOnMainNow(^{ if (medium && !self.suspensionReasons.count) [self _apxGoOnAt:kCMTimeInvalid]; });
  return YES;
}
- (CMTime)expectedItemTimeAtHostTime:(CMTime)host {  // UNDOCUMENTED: that a player which is alone is where it should be
  AVPlayerItem *item = _player.currentItem;
  if (!item || !CMTIME_IS_NUMERIC(host)) return kCMTimeInvalid;
  AVPlayerPlaybackCoordinator *other = self.suspensionReasons.count ? nil : self._apxOthers.firstObject;
  return [other ? other.player.currentItem : item _apxTimeAt:CMTimeGetSeconds(host)];
}
@end
@implementation AVPlayer (ApxTogether)
- (AVPlayerPlaybackCoordinator *)playbackCoordinator {
  @synchronized(self) {
    return _coordinator ?: (_coordinator = [[AVPlayerPlaybackCoordinator alloc] _initApxWithPlayer:self]);
  }
}
@end

// ---- What is chosen by itself ----
@implementation AVPlayerMediaSelectionCriteria
- (instancetype)initWithPreferredLanguages:(NSArray *)languages preferredMediaCharacteristics:(NSArray *)characteristics {
  return [self initWithPrincipalMediaCharacteristics:nil preferredLanguages:languages preferredMediaCharacteristics:characteristics];
}
- (instancetype)initWithPrincipalMediaCharacteristics:(NSArray *)principal preferredLanguages:(NSArray *)languages preferredMediaCharacteristics:(NSArray *)characteristics {
  if ((self = [super init])) _principalMediaCharacteristics = [principal copy], _preferredLanguages = [languages copy], _preferredMediaCharacteristics = [characteristics copy];
  return self;
}
@end
@implementation AVPlayer (ApxCriteria)
- (void)setMediaSelectionCriteria:(AVPlayerMediaSelectionCriteria *)criteria forMediaCharacteristic:(AVMediaCharacteristic)c {
  if (!c) return;
  @synchronized(self) {
    NSMutableDictionary *all = [objc_getAssociatedObject(self, @selector(mediaSelectionCriteriaForMediaCharacteristic:)) mutableCopy] ?: [NSMutableDictionary dictionary];
    all[c] = criteria;
    objc_setAssociatedObject(self, @selector(mediaSelectionCriteriaForMediaCharacteristic:), all, OBJC_ASSOCIATION_COPY);
  }
  ApxOnMainNow(^{ [self.currentItem _apxCriteria]; });
}
- (AVPlayerMediaSelectionCriteria *)mediaSelectionCriteriaForMediaCharacteristic:(AVMediaCharacteristic)c {
  NSDictionary *all = objc_getAssociatedObject(self, @selector(mediaSelectionCriteriaForMediaCharacteristic:));
  return c ? all[c] : nil;
}
@end
static char gHandles, gTemplate;
@implementation AVPlayerItem (ApxInterstitials)
- (BOOL)automaticallyHandlesInterstitialEvents {
  NSNumber *n = objc_getAssociatedObject(self, &gHandles);
  return n ? n.boolValue : YES;
}
- (void)setAutomaticallyHandlesInterstitialEvents:(BOOL)yes { objc_setAssociatedObject(self, &gHandles, @(yes), OBJC_ASSOCIATION_RETAIN); }
- (AVPlayerItem *)templatePlayerItem { return objc_getAssociatedObject(self, &gTemplate); }
@end
@implementation AVPlayerItem (ApxTemplate)
- (void)_apxSetTemplate:(AVPlayerItem *)item { objc_setAssociatedObject(self, &gTemplate, item, OBJC_ASSOCIATION_RETAIN); }
@end
@implementation AVRouteDetector
- (BOOL)multipleRoutesDetected { return NO; }
@end
