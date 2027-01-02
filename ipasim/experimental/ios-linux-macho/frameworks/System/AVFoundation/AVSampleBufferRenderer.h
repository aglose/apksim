// What the renderers of sample buffers have in common: time, and asking the app for more.
#ifndef APX_SAMPLEBUFFERRENDERER_H
#define APX_SAMPLEBUFFERRENDERER_H
#import "AVPlayer_Private.h"

// The timebase that something goes by, and one alarm on it. The blocks run on a queue of its own.
@interface ApxSampleClock : NSObject
- (instancetype)initWithAlarm:(dispatch_block_t)alarm changed:(dispatch_block_t)changed;  // changed: the time jumped, or the rate is another one
- (CMTimebaseRef)timebase;               // alive as long as it is the one that is used
- (void)use:(CMTimebaseRef)timebase;
- (double)now;                           // seconds; NAN when the clock is invalid
- (double)rate;                          // against the host's time
- (void)aim:(double)seconds;             // of the timebase; NAN: no alarm
@end

// -requestMediaDataWhenReadyOnQueue:usingBlock:
@interface ApxSampleRequest : NSObject
- (instancetype)initWithReady:(BOOL (^)(void))ready;
- (void)on:(dispatch_queue_t)queue call:(dispatch_block_t)block;
- (void)stop;
- (void)kick;  // something has changed: it may be ready
@end

@protocol ApxSampleRenderer <AVQueuedSampleBufferRendering>
- (ApxSampleClock *)_apxClock;
- (AVSampleBufferRenderSynchronizer *)_apxSynchronizer;
- (void)_apxGoesTo:(AVSampleBufferRenderSynchronizer *)synchronizer;  // nil: it goes by a timebase of its own again
@end
@interface AVSampleBufferVideoRenderer () <ApxSampleRenderer>
- (void)_apxLayer:(AVSampleBufferDisplayLayer *)layer;
- (void)_apxControl:(CMTimebaseRef)timebase;
@end
@interface AVSampleBufferAudioRenderer () <ApxSampleRenderer>
@end
void ApxSampleMoreSufficient(AVSampleBufferRenderSynchronizer *s);  // one of its renderers may have enough now

// What the clock of the screen asks, as in AVPlayerLayer.m.
int ApxSampleLayersState(unsigned render);
BOOL ApxSampleLayersLate(void);
BOOL ApxSampleLayersWork(void);
CGRect ApxVideoRect(CGSize film, CGRect bounds, AVLayerVideoGravity gravity);
#endif
