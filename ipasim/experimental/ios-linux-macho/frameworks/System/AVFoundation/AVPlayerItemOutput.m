// The pictures of a playing item for the app itself, which draws them with Metal or Core Image.
#import "Film.h"
#include <mach/mach_time.h>

@implementation AVPlayerItemOutput {
 @package
  __weak AVPlayerItem *_item;  // guarded by self
}
- (void)_apxGoesTo:(AVPlayerItem *)item {
  @synchronized(self) {
    _item = item;
  }
}
- (void)setSuppressesPlayerRendering:(BOOL)suppresses {
  if (_suppressesPlayerRendering == suppresses) return;
  _suppressesPlayerRendering = suppresses;
  [self._apxItem _apxCoverChanged];
}
- (AVPlayerItem *)_apxItem {
  @synchronized(self) {
    return _item;
  }
}
- (CMTime)itemTimeForHostTime:(CFTimeInterval)host {
  AVPlayerItem *item = self._apxItem;
  return item ? [item _apxTimeAt:host] : kCMTimeInvalid;
}
- (CMTime)itemTimeForMachAbsoluteTime:(int64_t)ticks {
  mach_timebase_info_data_t base;
  mach_timebase_info(&base);
  return [self itemTimeForHostTime:(double)ticks * base.numer / base.denom / 1e9];
}
@end

@implementation AVPlayerItemVideoOutput {
  NSDictionary *_attributes;
  ApxFilmPicture *_given;
  BOOL _asked;  // the delegate waits for the next picture
}
- (instancetype)init { return [self initWithPixelBufferAttributes:nil]; }
- (instancetype)initWithPixelBufferAttributes:(NSDictionary *)attributes {
  if ((self = [super init])) _attributes = [attributes copy];
  return self;
}
- (instancetype)initWithOutputSettings:(NSDictionary *)settings { return [self initWithPixelBufferAttributes:settings]; }
- (void)setDelegate:(id<AVPlayerItemOutputPullDelegate>)delegate queue:(dispatch_queue_t)queue {
  _delegate = delegate;
  _delegateQueue = delegate ? queue ?: dispatch_get_main_queue() : nil;
}
// The newest picture there is, but none from before a seek; the one of that time is on its way.
- (ApxFilmPicture *)_apxNew:(CMTime)time {
  AVPlayerItem *item = self._apxItem;
  if (!item || !CMTIME_IS_NUMERIC(time) || !item._apxReady) return nil;
  // Asked before the picture is taken, as the right one may come between the two; then the next question gets it.
  BOOL stale = [item._apxScreen stale:CMTimeGetSeconds(time)];
  ApxFilmPicture *p = [item._apxScreen pictureAt:CMTimeGetSeconds(time) patience:0];
  if (stale) return nil;
  @synchronized(self) {
    return p == _given ? nil : p;
  }
}
- (BOOL)hasNewPixelBufferForItemTime:(CMTime)time { return [self _apxNew:time] != nil; }
- (CVPixelBufferRef)copyPixelBufferForItemTime:(CMTime)time itemTimeForDisplay:(CMTime *)shown {
  ApxFilmPicture *p = [self _apxNew:time];
  if (!p) return NULL;
  CVPixelBufferRef b = [p copyBuffer:_attributes];
  @synchronized(self) {
    _given = p;
  }
  if (b && shown) *shown = p->_time;
  return b;
}
- (void)requestNotificationOfMediaDataChangeWithAdvanceInterval:(NSTimeInterval)seconds {
  @synchronized(self) {
    _asked = YES;
  }
  [self _apxLook];
}
- (void)_apxGoesTo:(AVPlayerItem *)item {
  [super _apxGoesTo:item];
  [self _apxLook];
}
- (void)_apxLook {  // brings the first picture on its way, once the item is ready and the delegate waits for one
  BOOL asked;
  @synchronized(self) {
    asked = _asked;
  }
  AVPlayerItem *item = asked ? self._apxItem : nil;
  if (item._apxReady && [item._apxScreen pictureAt:item._apxPlace patience:0]) [self _apxCame];
}
- (void)_apxCame {
  AVPlayerItem *item = self._apxItem;
  if ([item._apxScreen stale:item._apxPlace]) return;  // that one was only on the way
  @synchronized(self) {
    if (!_asked) return;
    _asked = NO;
  }
  id<AVPlayerItemOutputPullDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(outputMediaDataWillChange:)]) dispatch_async(_delegateQueue, ^{ [d outputMediaDataWillChange:self]; });
}
- (void)_apxFlushed {
  @synchronized(self) {
    _given = nil;
  }
  AVPlayerItem *item = self._apxItem;
  [item._apxScreen pictureAt:item._apxPlace patience:0];  // an app may ask only once
  id<AVPlayerItemOutputPullDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(outputSequenceWasFlushed:)]) dispatch_async(_delegateQueue, ^{ [d outputSequenceWasFlushed:self]; });
}
@end
