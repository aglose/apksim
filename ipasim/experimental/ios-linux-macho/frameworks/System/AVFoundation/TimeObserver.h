// What -addPeriodicTimeObserver... and -addBoundaryTimeObserver... give out, for a player and for a synchronizer.
#ifndef APX_TIMEOBSERVER_H
#define APX_TIMEOBSERVER_H
#import <AVFoundation/AVFoundation.h>

static const double APX_NEAR = 1e-6;     // seconds: a timer that comes this much too early is on time
static const double APX_BETWEEN = 0.01;  // the least time between two events, whatever an app asks for

@interface ApxTimeObserver : NSObject {
 @package
  __weak id _owner;
  dispatch_queue_t _queue;
  void (^_periodic)(CMTime);
  void (^_boundary)(void);
  double _interval, _next;     // _next: the multiple of the interval that comes next; NAN when nobody has looked
  NSArray<NSNumber *> *_times;
  double _since;               // boundaries before that are none for it: a synchronizer's
  CMTime _time;                // what it is told next
  int _pending, _removed;
}
+ (instancetype)every:(CMTime)interval call:(void (^)(CMTime))block;
+ (instancetype)at:(NSArray<NSValue *> *)times call:(void (^)(void))block;
- (void)tell:(CMTime)time;
- (void)aimFrom:(double)place speed:(double)speed;
- (void)remove;
@end
#endif
