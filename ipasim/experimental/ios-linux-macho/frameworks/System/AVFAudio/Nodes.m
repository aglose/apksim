// The app's mute switch, and the nodes that are blocks of the app's.
#import <AVFAudio/AVFAudio.h>
#import <AVFoundation/AVFoundation.h>
#import "AVFAudio_Private.h"

@implementation AVAudioApplication {
  BOOL _muted;
}
+ (AVAudioApplication *)sharedInstance {
  static AVAudioApplication *app;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ app = [AVAudioApplication new]; });
  return app;
}
- (AVAudioApplicationRecordPermission)recordPermission {
  return (AVAudioApplicationRecordPermission)AVAudioSession.sharedInstance.recordPermission;
}
+ (void)requestRecordPermissionWithCompletionHandler:(void (^)(BOOL))response {
  [AVAudioSession.sharedInstance requestRecordPermission:response];
}
- (BOOL)isInputMuted { @synchronized (self) { return _muted; } }
- (BOOL)setInputMuted:(BOOL)muted error:(NSError **)error {
  @synchronized (self) {
    if (_muted == muted) return YES;
    _muted = muted;
  }
  [NSNotificationCenter.defaultCenter postNotificationName:AVAudioApplicationInputMuteStateChangeNotification
                                                     object:self userInfo:@{AVAudioApplicationMuteStateKey:@(muted)}];
  return YES;
}
@end

@implementation AVAudioSourceNode {
  AVAudioFormat *_blockFormat;
  AVAudioSourceNodeRenderBlock _render;
  ApxAudioFeed *_feed;
  double _asked;  // frames of the block's
}
APX_MIXING
- (instancetype)initWithRenderBlock:(AVAudioSourceNodeRenderBlock)block { return [self initWithFormat:nil renderBlock:block]; }
- (instancetype)initWithFormat:(AVAudioFormat *)format renderBlock:(AVAudioSourceNodeRenderBlock)block {
  if ((self = [super init])) {
    _render = [block copy];
    _blockFormat = format;
    _feed = [ApxAudioFeed new];
  }
  return self;
}
- (NSUInteger)numberOfInputs { return 0; }
- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus {
  AVAudioFormat *set = _formats[@(bus)];
  return set ?: _blockFormat ?: [super outputFormatForBus:bus];
}
- (void)reset {
  [super reset];
  ApxAudioLock();
  [_feed reset];
  ApxAudioUnlock();
}
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  AVAudioFormat *format = _blockFormat ?: [self outputFormatForBus:0];
  if (!_render || !ApxPCMKnown(format.streamDescription)) return;
  [_feed give:frames to:to shape:self._apxShape from:ApxShapeOf(format) speed:1 source:^(UInt32 n, float *const *planes) {
    AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:n];
    AudioTimeStamp when = {.mSampleTime = self->_asked, .mHostTime = self->_lastHost, .mFlags = kAudioTimeStampSampleHostTimeValid};
    BOOL silent = NO;
    self->_asked += n;
    if (!b || self->_render(&silent, &when, n, b.mutableAudioBufferList) || silent) return;
    ApxPlanesLoad(planes, 0, b.mutableAudioBufferList, 0, n, format.streamDescription);
  }];
}
@end

@implementation AVAudioSinkNode {
  AVAudioSinkNodeReceiverBlock _receive;
}
- (instancetype)initWithReceiverBlock:(AVAudioSinkNodeReceiverBlock)block {
  if ((self = [super init])) _receive = [block copy];
  return self;
}
- (NSUInteger)numberOfOutputs { return 0; }
- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus { return [self inputFormatForBus:bus]; }
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  if (!_in.count || !_receive) return;
  AVAudioFormat *format = [self inputFormatForBus:0];
  AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:frames];
  [self _apxInput:frames to:to];
  if (!b || !ApxPlanesStore(b.mutableAudioBufferList, format.streamDescription, to, 0, frames)) return;
  AudioTimeStamp when = {.mSampleTime = (double)_at, .mHostTime = _lastHost, .mFlags = kAudioTimeStampSampleHostTimeValid};
  _receive(&when, frames, b.mutableAudioBufferList);
}
@end
