#import "TimeObserver.h"

@implementation ApxTimeObserver
- (void)tell:(CMTime)time {
  @synchronized(self) {
    _time = time;
    if (_removed || _pending) return;  // it has not finished with the last one, or not begun: then it gets this time
    _pending = 1;
  }
  dispatch_async(_queue, ^{
    BOOL removed;
    CMTime now;
    @synchronized(self) {
      removed = self->_removed;
      now = self->_time;
    }
    if (!removed && self->_periodic) self->_periodic(now);
    else if (!removed) self->_boundary();
    @synchronized(self) {
      self->_pending = 0;
    }
  });
}
- (void)aimFrom:(double)place speed:(double)speed {
  double n = place / _interval;
  _next = (speed < 0 ? ceil(n - APX_NEAR) - 1 : floor(n + APX_NEAR) + 1) * _interval;
}
- (void)remove {
  @synchronized(self) {
    _removed = 1;
  }
}
+ (instancetype)every:(CMTime)interval call:(void (^)(CMTime))block {
  ApxTimeObserver *o = [self new];
  o->_periodic = [block copy];
  double seconds = CMTIME_IS_NUMERIC(interval) ? CMTimeGetSeconds(interval) : INFINITY;
  o->_interval = isfinite(seconds) ? MAX(seconds, APX_BETWEEN) : 1e12;
  return o;
}
+ (instancetype)at:(NSArray<NSValue *> *)times call:(void (^)(void))block {
  ApxTimeObserver *o = [self new];
  o->_boundary = [block copy];
  NSMutableArray *all = [NSMutableArray array];
  for (NSValue *v in times) if (CMTIME_IS_NUMERIC(v.CMTimeValue)) [all addObject:@(CMTimeGetSeconds(v.CMTimeValue))];
  o->_times = all;
  return o;
}
@end
