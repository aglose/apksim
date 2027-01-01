// The texts of an item for the app itself, and layers that keep an item's time. AVPlayerItemMetadata.m has the metadata.
#import "AVPlayer_Private.h"
#import "Subtitles.h"
#import <objc/runtime.h>
#include "apx.h"

AVPlayerItemLegibleOutputTextStylingResolution const AVPlayerItemLegibleOutputTextStylingResolutionDefault = @"AVPlayerItemLegibleOutputTextStylingResolutionDefault",
                                                     AVPlayerItemLegibleOutputTextStylingResolutionSourceAndRulesOnly = @"AVPlayerItemLegibleOutputTextStylingResolutionSourceAndRulesOnly";

// ---- Texts ----
static const double LOOKS = 0.03;  // seconds between two looks for the next text
@implementation AVPlayerItemLegibleOutput {
  dispatch_source_t _timer;
  NSArray<ApxCue *> *_given;
}
- (instancetype)init { return [self initWithMediaSubtypesForNativeRepresentation:@[]]; }
- (instancetype)initWithMediaSubtypesForNativeRepresentation:(NSArray *)subtypes {  // UNDOCUMENTED: that no sample buffers come, only strings
  if ((self = [super init])) {
    _textStylingResolution = AVPlayerItemLegibleOutputTextStylingResolutionDefault;
    if (subtypes.count) apx_gap("AVFoundation: the sample buffers of subtitles (AVPlayerItemLegibleOutput gives strings)");
  }
  return self;
}
- (void)dealloc {
  if (_timer) dispatch_source_cancel(_timer);
}
- (void)setDelegate:(id<AVPlayerItemLegibleOutputPushDelegate>)delegate queue:(dispatch_queue_t)queue {
  @synchronized(self) {
    _delegate = delegate;
    _delegateQueue = delegate ? queue ?: dispatch_get_main_queue() : nil;
  }
  [self _apxWatch];
}
- (id<AVPlayerItemLegibleOutputPushDelegate>)_apxDelegate:(dispatch_queue_t *)queue {  // both of one call
  @synchronized(self) {
    *queue = _delegateQueue;
    return _delegate;
  }
}
- (void)_apxGoesTo:(AVPlayerItem *)item {
  [super _apxGoesTo:item];
  [self _apxWatch];
}
- (void)_apxWatch {
  @synchronized(self) {
    if (_timer) dispatch_source_cancel(_timer);
    _timer = nil;
    if (!self._apxItem || !_delegate) return;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    __weak AVPlayerItemLegibleOutput *weak = self;
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, (uint64_t)(LOOKS * NSEC_PER_SEC), NSEC_PER_MSEC);
    dispatch_source_set_event_handler(_timer, ^{ [weak _apxLook]; });
    dispatch_resume(_timer);
  }
}
- (void)_apxFlushed {
  dispatch_queue_t queue = nil;
  id<AVPlayerItemLegibleOutputPushDelegate> d = [self _apxDelegate:&queue];
  if (queue && [d respondsToSelector:@selector(outputSequenceWasFlushed:)]) dispatch_async(queue, ^{ [d outputSequenceWasFlushed:self]; });
}
- (void)_apxLook {
  AVPlayerItem *item = self._apxItem;
  dispatch_queue_t queue = nil;
  id<AVPlayerItemLegibleOutputPushDelegate> d = [self _apxDelegate:&queue];
  if (!item._apxReady || !d || !queue) return;
  double ahead = item._apxRuns ? MAX(0, MIN(60, _advanceIntervalForDelegateInvocation)) : 0, at = item._apxPlace + ahead;
  NSArray<ApxCue *> *cues = [item _apxTextsAt:at];
  if (cues == _given || (!cues && item._apxTextsWork) || (!cues.count && !_given.count)) return;
  _given = cues;
  NSMutableArray *strings = [NSMutableArray array];
  double from = at;
  for (ApxCue *c in cues) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:c->_text ?: @""];
    for (NSArray *one in c->_styles) {
      NSRange r = NSIntersectionRange([one[0] rangeValue], NSMakeRange(0, s.length));
      int flags = [one[1] intValue];
      if (flags & APX_CUE_BOLD) [s addAttribute:(__bridge id)kCMTextMarkupAttribute_BoldStyle value:@YES range:r];
      if (flags & APX_CUE_ITALIC) [s addAttribute:(__bridge id)kCMTextMarkupAttribute_ItalicStyle value:@YES range:r];
      if (flags & APX_CUE_UNDERLINE) [s addAttribute:(__bridge id)kCMTextMarkupAttribute_UnderlineStyle value:@YES range:r];
    }
    [strings addObject:s];
    from = c == cues.firstObject ? c->_from : MAX(from, c->_from);
  }
  CMTime time = CMTimeMakeWithSeconds(from, 1000);
  if ([d respondsToSelector:@selector(legibleOutput:didOutputAttributedStrings:nativeSampleBuffers:forItemTime:)])
    dispatch_async(queue, ^{ [d legibleOutput:self didOutputAttributedStrings:strings nativeSampleBuffers:@[] forItemTime:time]; });
}
@end

// ---- Layers in an item's time ----
static NSHashTable<AVSynchronizedLayer *> *gSynced;  // the main thread's
@implementation AVSynchronizedLayer {
  AVPlayerItem *_playerItem;
}
+ (AVSynchronizedLayer *)synchronizedLayerWithPlayerItem:(AVPlayerItem *)item {
  AVSynchronizedLayer *l = [self layer];
  l.playerItem = item;
  return l;
}
- (AVPlayerItem *)playerItem { return _playerItem; }
- (void)setPlayerItem:(AVPlayerItem *)item {
  _playerItem = item;
  if (!gSynced) gSynced = [NSHashTable weakObjectsHashTable];
  [gSynced addObject:self];
  [self _apxFollow];
}
- (void)_apxFollow {
  double place = 0, speed = 0;
  [_playerItem _apxClock:&place speed:&speed];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.speed = (float)speed;
  self.timeOffset = place;
  CFTimeInterval now = CACurrentMediaTime();
  self.beginTime = self.superlayer ? [self.superlayer convertTime:now fromLayer:nil] : now;
  [CATransaction commit];
}
@end
void ApxLayersFollow(AVPlayerItem *item) {
  ApxOnMain(^{ for (AVSynchronizedLayer *l in gSynced.allObjects) if (l.playerItem == item) [l _apxFollow]; });
}
