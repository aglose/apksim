// What players and downloads tell of their work: requests, events, and the logs of an item.
#ifndef APX_METRICS_H
#define APX_METRICS_H
#import <AVFoundation/AVMetrics.h>
#import "MediaSource.h"
@class ApxStream;

@interface ApxTeller : NSObject {  // whoever an app may listen to has one
 @package
  __weak id<AVMetricEventStreamPublisher> _whose;
  NSString *_session;
  // Of all requests.
  int _requests, _mended;  // _mended: failed ones, after which it went on
  int64_t _bytes;
}
- (instancetype)initFor:(id<AVMetricEventStreamPublisher>)whose;
- (BOOL)listen:(AVMetricEventStream *)stream;
- (AVMetricEvent *)tell:(Class)kind at:(NSDate *)date says:(NSDictionary *)says;  // nil for the date: now
- (AVMetricEvent *)error:(NSError *)error recovered:(BOOL)fine;                  // told as well
- (AVMetricEvent *)request:(ApxRequest *)r fatal:(BOOL)fatal;                    // the same; what it returns is the event that goes with its kind
@end
@interface AVPlayerItem (ApxTeller)
- (ApxTeller *)_apxTeller;
@end
@interface NSURLSessionTask (ApxTeller)
- (ApxTeller *)_apxTeller;
@end

@interface ApxItemLog : ApxTeller  // any thread
- (void)take;                   // what was asked for since the last time
- (void)begins;                 // it is loading
- (void)ready;                  // and can be played
- (void)failed:(NSError *)error;
- (void)plays;                  // the clock starts
- (void)stops:(double)seconds;  // it ran for so long
- (void)rate:(double)rate;      // it is another one now
- (void)stalled:(double)rate;
- (void)goesOn;                 // behind that
- (void)seeks:(double)rate;
- (void)sought:(double)rate inside:(BOOL)inside;
- (void)variant:(AVAssetVariant *)before since:(NSDate *)date;
- (void)leaves;                 // its player
- (AVPlayerItemAccessLog *)accessLog;
- (AVPlayerItemErrorLog *)errorLog;
@end
#endif
