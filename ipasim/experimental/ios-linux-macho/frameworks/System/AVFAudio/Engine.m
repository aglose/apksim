// The graph of an engine and what makes it sound: a thread that asks the output for the next frames in time with the clock, and sends them to the
// device under --audio on (without it nobody hears them, but they are made all the same: for taps, for the app's own blocks and for what they
// tell about time), or an app that renders by hand, as fast as it likes.
#import "AVFAudio_Private.h"
#import "SoundOutput.h"
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>

@implementation AVAudioTime
+ (instancetype)timeWithHostTime:(uint64_t)t { return [[self alloc] initWithHostTime:t]; }
+ (instancetype)timeWithSampleTime:(AVAudioFramePosition)t atRate:(double)rate {
  return [[self alloc] initWithSampleTime:t atRate:rate];
}
+ (instancetype)timeWithHostTime:(uint64_t)t sampleTime:(AVAudioFramePosition)frame atRate:(double)rate {
  return [[self alloc] initWithHostTime:t sampleTime:frame atRate:rate];
}
- (instancetype)initWithHostTime:(uint64_t)t sampleTime:(AVAudioFramePosition)frame atRate:(double)rate {
  if ((self = [super init])) {
    _hostTime = t;
    _sampleTime = frame;
    _sampleRate = rate;
    _hostTimeValid = _sampleTimeValid = YES;
  }
  return self;
}
- (instancetype)initWithHostTime:(uint64_t)t {
  if ((self = [self initWithHostTime:t sampleTime:0 atRate:0])) _sampleTimeValid = NO;
  return self;
}
- (instancetype)initWithSampleTime:(AVAudioFramePosition)t atRate:(double)rate {
  if ((self = [self initWithHostTime:0 sampleTime:t atRate:rate])) _hostTimeValid = NO;
  return self;
}
- (AudioTimeStamp)audioTimeStamp {
  return (AudioTimeStamp){.mHostTime = _hostTime, .mSampleTime = _sampleTime,
                          .mFlags = (_hostTimeValid ? kAudioTimeStampHostTimeValid : 0) |
                                    (_sampleTimeValid ? kAudioTimeStampSampleTimeValid : 0)};
}
// The runner uses nanoseconds as host ticks (runtime/libc.c).
+ (uint64_t)hostTimeForSeconds:(NSTimeInterval)seconds { return seconds > 0 && seconds < (double)UINT64_MAX / 1e9 ? seconds * 1e9 : 0; }
+ (NSTimeInterval)secondsForHostTime:(uint64_t)t { return t * 1e-9; }
@end

// ---- What all share ----
static pthread_mutex_t lock;
static dispatch_queue_t calls;
static void begin(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    pthread_mutexattr_t a;
    pthread_mutexattr_init(&a);
    pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&lock, &a);
    calls = dispatch_queue_create("apksim.audio.calls", NULL);
  });
}
void ApxAudioLock(void) { begin(); pthread_mutex_lock(&lock); }
void ApxAudioUnlock(void) { pthread_mutex_unlock(&lock); }
void ApxAudioCall(void (^block)(void)) { begin(); dispatch_async(calls, block); }
#define LOCKED ApxAudioLock(); @try
#define UNLOCK @finally { ApxAudioUnlock(); }

ApxShape ApxShapeOf(AVAudioFormat *f) { return (ApxShape){f.sampleRate, MIN(f.channelCount, APX_MOST_CHANNELS)}; }
float **ApxPlanesNew(UInt32 channels, UInt32 frames) {
  size_t head = (channels * sizeof(float *) + 15) / 16 * 16;
  float **p = calloc(1, head + (size_t)channels * frames * sizeof(float) + 1);
  if (!p) [NSException raise:NSMallocException format:@"There is no memory for sound."];
  for (UInt32 c = 0; c < channels; c++) p[c] = (float *)((char *)p + head) + (size_t)c * frames;
  return p;
}
static uint8_t *sample(const AudioBufferList *list, const AudioStreamBasicDescription *a, UInt32 c, UInt32 frame) {
  BOOL apart = (a->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
  return (uint8_t *)list->mBuffers[apart ? c : 0].mData + (size_t)frame * a->mBytesPerFrame + (apart ? 0 : c * (a->mBytesPerFrame / a->mChannelsPerFrame));
}
BOOL ApxPlanesLoad(float *const *to, UInt32 at, const AudioBufferList *from, UInt32 first, UInt32 frames, const AudioStreamBasicDescription *a) {
  if (!ApxPCMKnown(a) || a->mChannelsPerFrame > APX_MOST_CHANNELS || (uint64_t)first + frames > ApxPCMFrames(a, from)) return NO;
  for (UInt32 c = 0; c < a->mChannelsPerFrame; c++) {
    const uint8_t *p = sample(from, a, c, first);
    if (a->mFormatFlags == (kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved) && a->mBitsPerChannel == 32) memcpy(to[c] + at, p, frames * sizeof(float));
    else for (UInt32 i = 0; i < frames; i++) to[c][at + i] = (float)ApxPCMLoad(p + (size_t)i * a->mBytesPerFrame, a);
  }
  return YES;
}
BOOL ApxPlanesStore(const AudioBufferList *to, const AudioStreamBasicDescription *a, float *const *from, UInt32 first, UInt32 frames) {
  if (!ApxPCMKnown(a) || a->mChannelsPerFrame > APX_MOST_CHANNELS || (uint64_t)first + frames > ApxPCMFrames(a, to)) return NO;
  for (UInt32 c = 0; c < a->mChannelsPerFrame; c++) {
    uint8_t *p = sample(to, a, c, first);
    for (UInt32 i = 0; i < frames; i++) ApxPCMStore(p + (size_t)i * a->mBytesPerFrame, a, from[c][i]);
  }
  return YES;
}

// ---- Between two nodes ----
@implementation ApxAudioFeed {
  ApxMix _mix;
}
- (void)dealloc { ApxMixEnd(&_mix); }
- (void)reset { ApxMixEnd(&_mix); }
- (void)give:(UInt32)frames to:(float *const *)to shape:(ApxShape)shape from:(ApxShape)from speed:(double)speed source:(ApxAudioGive)source {
  if (!shape.channels || !from.channels || !(from.rate >= 1) || !(shape.rate >= 1)) return;
  double rate = from.rate * speed;
  if (!_mix.in && rate == shape.rate && from.channels == shape.channels) return source(frames, to);  // nothing is between them
  if (_mix.in && (_mix.in != (int)from.channels || _mix.out != (int)shape.channels || _mix.to != shape.rate)) ApxMixEnd(&_mix), _mix.in = 0;
  if (!_mix.in) {
    if (!ApxMixBegin(&_mix, (int)from.channels, rate, (int)shape.channels, shape.rate, 16, APX_MIX_NORMAL)) return;
    _mix.mean = shape.channels == 1 && from.channels > 1;  // UNDOCUMENTED: how several channels become one; how one becomes several: Mix.c
  } else if (_mix.from != rate && !ApxMixTurn(&_mix, rate)) {
    return;
  }
  AudioStreamBasicDescription a = {.mSampleRate = shape.rate, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                   .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = shape.channels, .mBitsPerChannel = 32};
  struct { UInt32 count; AudioBuffer all[APX_MOST_CHANNELS]; } list = {shape.channels, {{0}}};
  for (UInt32 c = 0; c < shape.channels; c++) list.all[c] = (AudioBuffer){1, frames * 4, to[c]};
  for (UInt32 done = 0; done < frames;) {
    done += ApxMixGive(&_mix, &a, (AudioBufferList *)&list, done, frames - done);
    if (done == frames) break;
    UInt32 n = (UInt32)MIN(ApxMixNeeds(&_mix, frames - done), APX_AUDIO_MOST);
    float **some = ApxPlanesNew(from.channels, n);
    source(n, some);
    double *in = ApxMixRoom(&_mix, n);
    for (UInt32 c = 0; in && c < from.channels; c++) for (UInt32 i = 0; i < n; i++) in[(size_t)i * from.channels + c] = some[c][i];
    free(some);
    if (!in) return;
    ApxMixAdd(&_mix, n);
  }
}
@end

@implementation ApxAudioEdge {
  ApxAudioFeed *_feed;
  NSMutableData *_waits;  // what the source made for another edge of the same output, frame by frame
  UInt32 _channels;
}
- (instancetype)init { if ((self = [super init])) _feed = [ApxAudioFeed new]; return self; }
- (void)reset {
  [_feed reset];
  _heard = NO;
  _waits = nil;
}
- (void)keep:(float *const *)from frames:(UInt32)n shape:(ApxShape)shape {
  size_t each = shape.channels * sizeof(float), most = (size_t)shape.rate * each;
  if (_channels != shape.channels) _waits = nil;
  _channels = shape.channels;
  if (!_waits) _waits = [NSMutableData data];
  NSUInteger at = _waits.length;
  [_waits increaseLengthBy:n * each];
  float *to = (float *)((char *)_waits.mutableBytes + at);
  for (UInt32 i = 0; i < n; i++) for (UInt32 c = 0; c < shape.channels; c++) *to++ = from[c][i];
  if (_waits.length > most) [_waits replaceBytesInRange:NSMakeRange(0, _waits.length - most) withBytes:NULL length:0];  // of an edge that leads nowhere, or that is slower than the others: a second is kept
}
- (void)give:(UInt32)frames to:(float *const *)to shape:(ApxShape)shape { [self give:frames to:to shape:shape speed:1]; }
- (void)give:(UInt32)frames to:(float *const *)to shape:(ApxShape)shape speed:(double)speed {
  AVAudioNode *source = _source;
  ApxShape from = source._apxShape;
  [_feed give:frames to:to shape:shape from:from speed:speed source:^(UInt32 n, float *const *planes) {
    UInt32 had = 0;
    if (self->_waits && self->_channels == from.channels) {
      had = (UInt32)MIN(n, self->_waits.length / sizeof(float) / from.channels);
      const float *p = self->_waits.bytes;
      for (UInt32 i = 0; i < had; i++) for (UInt32 c = 0; c < from.channels; c++) planes[c][i] = *p++;
      [self->_waits replaceBytesInRange:NSMakeRange(0, had * from.channels * sizeof(float)) withBytes:NULL length:0];
    }
    if (had == n) return;
    float *rest[APX_MOST_CHANNELS];
    for (UInt32 c = 0; c < from.channels; c++) rest[c] = planes[c] + had;
    [source _apxGive:n - had to:rest];
    for (ApxAudioEdge *e in source->_out) if (e != self && e->_from == self->_from) [e keep:rest frames:n - had shape:from];
  }];
}
@end

@implementation AVAudioConnectionPoint
- (instancetype)initWithNode:(AVAudioNode *)node bus:(AVAudioNodeBus)bus {
  if (!node || !(self = [super init])) return nil;
  _node = node;
  _bus = bus;
  return self;
}
@end
@implementation AVAudioMixingDestination {
  __weak ApxAudioEdge *_edge;
}
- (instancetype)_initApxWithEdge:(ApxAudioEdge *)edge source:(AVAudioNode *)source {
  if ((self = [super init])) {
    _edge = edge;
    _volume = (float)source->_volume;
    _pan = (float)source->_pan;
    _place = source->_place;
  }
  return self;
}
APX_PLACE()
- (AVAudioConnectionPoint *)connectionPoint {
  ApxAudioEdge *e = _edge;
  return e ? [[AVAudioConnectionPoint alloc] initWithNode:e->_destination bus:e->_to] : nil;
}
- (AVAudioMixingDestination *)destinationForMixer:(AVAudioNode *)mixer bus:(AVAudioNodeBus)bus {
  ApxAudioEdge *e = _edge;
  return e && e->_destination == mixer && e->_to == bus ? self : nil;
}
@end

// ---- Nodes ----
@interface ApxAudioTap : NSObject {
 @package
  AVAudioNodeTapBlock _block;
  AVAudioPCMBuffer *_buffer;  // that is being filled
  AVAudioFrameCount _size;
  AVAudioTime *_when;
}
@end
@implementation ApxAudioTap
@end
@implementation AVAudioNode {
  ApxAudioTap *_tap;
}
- (instancetype)init {
  if ((self = [super init])) {
    _formats = [NSMutableDictionary dictionary];
    _in = [NSMutableArray array];
    _out = [NSMutableArray array];
    _volume = 1;
    _place.rate = 1;
  }
  return self;
}
- (void)reset { LOCKED { for (ApxAudioEdge *e in _in) [e reset]; } UNLOCK }
- (void)_apxStopped {}
- (NSUInteger)numberOfInputs { return 1; }
- (NSUInteger)numberOfOutputs { return 1; }
- (NSString *)nameForInputBus:(AVAudioNodeBus)bus { return [NSString stringWithFormat:@"Input %lu", (unsigned long)bus]; }  // UNDOCUMENTED, as the next
- (NSString *)nameForOutputBus:(AVAudioNodeBus)bus { return [NSString stringWithFormat:@"Output %lu", (unsigned long)bus]; }
- (NSTimeInterval)latency { return 0; }
- (NSTimeInterval)outputPresentationLatency { return self.engine && !self.engine.isInManualRenderingMode ? AVAudioSession.sharedInstance.outputLatency : 0; }
- (AVAudioFormat *)_apxDefault {
  AVAudioEngine *engine = self.engine;
  if (engine.isInManualRenderingMode) return engine.manualRenderingFormat;
  AVAudioSession *session = AVAudioSession.sharedInstance;
  return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:session.sampleRate channels:(AVAudioChannelCount)session.outputNumberOfChannels];
}
- (ApxAudioEdge *)_apxEdgeInto:(AVAudioNodeBus)bus {
  for (ApxAudioEdge *e in _in) if (e->_to == bus) return e;
  return nil;
}
- (AVAudioFormat *)inputFormatForBus:(AVAudioNodeBus)bus {
  AVAudioFormat *f = nil;
  LOCKED {
    ApxAudioEdge *e = [self _apxEdgeInto:bus];
    if (e) f = [e->_source outputFormatForBus:e->_from];
  } UNLOCK
  return f ?: self._apxDefault;
}
- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus {
  AVAudioFormat *f;
  LOCKED { f = _formats[@(bus)]; } UNLOCK
  return f ?: self._apxDefault;
}
- (ApxShape)_apxShape { return ApxShapeOf([self outputFormatForBus:0]); }
static BOOL leads(AVAudioNode *node, NSMutableSet *seen, BOOL (^there)(AVAudioNode *)) {
  if (there(node)) return YES;
  if ([seen containsObject:node]) return NO;
  [seen addObject:node];
  for (ApxAudioEdge *e in node->_out) if (e->_destination && leads(e->_destination, seen, there)) return YES;
  return NO;
}
- (AVAudioTime *)lastRenderTime {
  AVAudioTime *t = nil;
  LOCKED {
    AVAudioEngine *engine = self.engine;
    if (engine.running && (leads(self, [NSMutableSet set], ^BOOL(AVAudioNode *n) { return n->_tap || !n.numberOfOutputs || [n isKindOfClass:AVAudioIONode.class]; }))) {
      // Before anything was rendered it is the time of what comes first.
      t = [AVAudioTime timeWithHostTime:_lastHost ?: mach_absolute_time() sampleTime:_lastHost ? _lastFrame : _at atRate:self._apxShape.rate];
    }
  } UNLOCK
  return t;
}
- (double)_apxHostFrames:(uint64_t)host {
  AVAudioEngine *engine = self.engine;
  double rate = self._apxShape.rate;
  return ((double)(int64_t)(host - (engine->_host ?: mach_absolute_time()))) * 1e-9 * rate - (double)(_lastHost == engine->_host ? _at - _lastFrame : 0);
}
- (void)_apxRender:(UInt32)frames to:(float *const *)to {}
- (void)_apxInput:(UInt32)frames to:(float *const *)to { [[self _apxEdgeInto:0] give:frames to:to shape:self._apxShape]; }
- (void)_apxGive:(UInt32)frames to:(float *const *)to {
  AVAudioEngine *engine = self.engine;
  if (!engine) return;
  if (_cycle != engine->_cycle) {
    _cycle = engine->_cycle;
    _lastFrame = _at;
    _lastHost = engine->_host;
  }
  [self _apxRender:frames to:to];
  if (_tap) [self _apxTap:to frames:frames];
  _at += frames;
}
- (void)_apxTap:(float *const *)from frames:(UInt32)frames {
  AVAudioFormat *format = [self outputFormatForBus:0];
  ApxShape shape = ApxShapeOf(format);
  for (UInt32 done = 0; done < frames;) {
    if (_tap->_buffer && ![_tap->_buffer.format isEqual:format]) _tap->_buffer = nil;
    if (!_tap->_buffer) {
      // UNDOCUMENTED: what becomes of a size outside of the 100 to 400 ms that the documentation gives. It is the nearest one in them.
      _tap->_buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:(UInt32)MAX(shape.rate * 0.1, MIN(shape.rate * 0.4, _tap->_size))];
      if (!_tap->_buffer) return;
      _tap->_when = [AVAudioTime timeWithHostTime:_lastHost + (uint64_t)((double)(_at + done - _lastFrame) / shape.rate * 1e9) sampleTime:_at + done atRate:shape.rate];
    }
    AVAudioPCMBuffer *b = _tap->_buffer;
    UInt32 at = b.frameLength, n = MIN(frames - done, b.frameCapacity - at);
    float *part[APX_MOST_CHANNELS];
    for (UInt32 c = 0; c < shape.channels; c++) part[c] = from[c] + done;
    if (!ApxPlanesStore(b.mutableAudioBufferList, format.streamDescription, part, at, n)) return;
    b.frameLength = at + n;
    done += n;
    if (at + n < b.frameCapacity) break;
    AVAudioNodeTapBlock block = _tap->_block;
    AVAudioTime *when = _tap->_when;
    _tap->_buffer = nil;
    ApxAudioCall(^{ block(b, when); });
  }
}
- (void)installTapOnBus:(AVAudioNodeBus)bus bufferSize:(AVAudioFrameCount)size format:(AVAudioFormat *)format block:(AVAudioNodeTapBlock)block {
  if (bus >= self.numberOfOutputs || !block) [NSException raise:NSInvalidArgumentException format:@"A tap needs an output bus of the node, and a block."];
  LOCKED {
    if (_tap) [NSException raise:NSInternalInconsistencyException format:@"There is a tap on this bus already."];  // UNDOCUMENTED: that it raises
    if (format && ![self isKindOfClass:AVAudioIONode.class]) _formats[@(bus)] = format;
    _tap = [ApxAudioTap new];
    _tap->_block = [block copy];
    _tap->_size = size;
  } UNLOCK
}
- (void)removeTapOnBus:(AVAudioNodeBus)bus { LOCKED { _tap = nil; } UNLOCK }
- (BOOL)_apxEnds { return _tap || !self.numberOfOutputs; }  // something listens here, whatever comes behind it
@end
@implementation AVAudioNode (ApxMixing)
- (void)_apxVolume:(double)volume pan:(double)pan {
  LOCKED {
    _volume = isfinite(volume) ? volume : 0;
    _pan = isfinite(pan) ? pan : 0;
    for (ApxAudioEdge *e in _out) {
      e->_mixing.volume = (float)_volume;
      e->_mixing.pan = (float)_pan;
    }
  } UNLOCK
}
- (void)_apxPlaced {
  LOCKED { for (ApxAudioEdge *e in _out) if (e->_mixing) e->_mixing->_place = _place; } UNLOCK
}
- (AVAudioMixingDestination *)_apxDestination:(AVAudioNode *)mixer bus:(AVAudioNodeBus)bus {
  AVAudioMixingDestination *d = nil;
  LOCKED {
    for (ApxAudioEdge *e in _out) {
      if (e->_destination != mixer || e->_to != bus) continue;
      if (!e->_mixing) e->_mixing = [[AVAudioMixingDestination alloc] _initApxWithEdge:e source:self];
      d = e->_mixing;
    }
  } UNLOCK
  return d;
}
@end

@implementation AVAudioMixerNode
APX_MIXING
- (instancetype)init { if ((self = [super init])) _outputVolume = 1; return self; }
- (AVAudioNodeBus)nextAvailableInputBus {
  AVAudioNodeBus bus = 0;
  LOCKED { while ([self _apxEdgeInto:bus]) ++bus; } UNLOCK
  return bus;
}
- (NSUInteger)numberOfInputs { LOCKED { return _in.count + 1; } UNLOCK }
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  ApxShape shape = self._apxShape;
  float all = MAX(0, _outputVolume);
  for (ApxAudioEdge *e in _in) {
    float **some = ApxPlanesNew(shape.channels, frames);
    [e give:frames to:some shape:shape];
    BOOL mixes = [e->_source conformsToProtocol:@protocol(AVAudioMixing)];  // an effect cannot say how loud it is
    double volume = !mixes ? 1 : e->_mixing ? e->_mixing.volume : e->_source->_volume, pan = !mixes ? 0 : e->_mixing ? e->_mixing.pan : e->_source->_pan;
    for (UInt32 c = 0; c < shape.channels; c++) {
      // UNDOCUMENTED: what pan does to the loudness. Here one side stays as it is and the other one goes down.
      double side = shape.channels < 2 || c > 1 ? 1 : c ? MIN(1, 1 + pan) : MIN(1, 1 - pan);
      float gain = (float)(volume * side) * all;
      for (UInt32 i = 0; i < frames; i++) to[c][i] += some[c][i] * gain;
    }
    free(some);
  }
}
@end
@implementation AVAudioIONode
- (NSTimeInterval)presentationLatency { return self.outputPresentationLatency; }
- (BOOL)setVoiceProcessingEnabled:(BOOL)enabled error:(NSError **)error {
  if (enabled) apx_gap("AVAudioIONode: voice processing (there is no microphone)");
  _voiceProcessingEnabled = enabled;
  return YES;
}
@end
@implementation AVAudioOutputNode
- (NSUInteger)numberOfOutputs { return 1; }
- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus { return self._apxDefault; }
- (void)_apxRender:(UInt32)frames to:(float *const *)to { [self _apxInput:frames to:to]; }
@end
@implementation AVAudioInputNode {
  AVAudioFormat *_given;
  AVAudioIONodeInputBlock _block;
  ApxAudioFeed *_feed;
}
APX_MIXING
- (NSUInteger)numberOfInputs { return 1; }
- (AVAudioFormat *)_apxDefault {
  if (self.engine.isInManualRenderingMode) return _given ?: [AVAudioFormat new];
  // The session has no input channels. Do not offer a working microphone.
  apx_gap("AVAudioEngine: no audio input");
  return [AVAudioFormat new];
}
- (AVAudioFormat *)inputFormatForBus:(AVAudioNodeBus)bus { return self._apxDefault; }
- (BOOL)setManualRenderingInputPCMFormat:(AVAudioFormat *)format inputBlock:(AVAudioIONodeInputBlock)block {
  if (!format || !block || !ApxPCMKnown(format.streamDescription) || !self.engine.isInManualRenderingMode || self.engine.running) return NO;
  LOCKED {
    _given = format;
    _block = [block copy];
    _feed = [ApxAudioFeed new];
  } UNLOCK
  return YES;
}
- (void)_apxDevice {  // the engine no longer renders by hand
  _given = nil;
  _block = nil;
}
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  AVAudioIONodeInputBlock block = _block;
  AVAudioEngine *engine = self.engine;
  const AudioStreamBasicDescription *a = _given.streamDescription;
  if (!block || !engine.isInManualRenderingMode) return;
  [_feed give:frames to:to shape:self._apxShape from:ApxShapeOf(_given) speed:1 source:^(UInt32 n, float *const *planes) {
    const AudioBufferList *list = block(n);
    UInt32 there = list ? MIN(n, ApxPCMFrames(a, list)) : 0;
    if (there < n) engine->_dry = YES;
    if (there) ApxPlanesLoad(planes, 0, list, 0, there, a);
  }];
}
@end

// ---- The engine ----
static BOOL mixes(AVAudioNode *node) { return [node isKindOfClass:AVAudioMixerNode.class] || [node isKindOfClass:AVAudioEnvironmentNode.class]; }
@interface ApxAudioRun : NSObject {
 @package
  _Atomic int _stopped;
}
@end
@implementation ApxAudioRun
@end
static NSError *failure(OSStatus status, NSString *why) {
  return [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:@{NSLocalizedDescriptionKey: why}];  // UNDOCUMENTED: the domain
}
@implementation AVAudioEngine {
  NSMutableSet<AVAudioNode *> *_nodes;
  ApxAudioRun *_run;
  AVAudioEngineManualRenderingBlock _block;
  ApxShape _device;  // while it runs
  AVAudioFormat *_byHand;
}
@synthesize outputNode = _outputNode, inputNode = _inputNode, mainMixerNode = _mainMixerNode;
- (instancetype)init {
  if ((self = [super init])) _nodes = [NSMutableSet set];
  return self;
}
- (void)dealloc {
  if (_run) _run->_stopped = 1;
  ApxAudioLock();
  for (AVAudioNode *n in _nodes) {
    [n->_in removeAllObjects];
    [n->_out removeAllObjects];
  }
  ApxAudioUnlock();
}
- (AVAudioOutputNode *)outputNode {
  LOCKED { if (!_outputNode) [self attachNode:(_outputNode = [AVAudioOutputNode new])]; } UNLOCK
  return _outputNode;
}
- (AVAudioInputNode *)inputNode {
  LOCKED { if (!_inputNode) [self attachNode:(_inputNode = [AVAudioInputNode new])]; } UNLOCK
  return _inputNode;
}
- (AVAudioMixerNode *)mainMixerNode {
  LOCKED {
    if (!_mainMixerNode) {
      [self attachNode:(_mainMixerNode = [AVAudioMixerNode new])];
      if (![self.outputNode _apxEdgeInto:0]) [self connect:_mainMixerNode to:_outputNode format:nil];
    }
  } UNLOCK
  return _mainMixerNode;
}
- (NSSet *)attachedNodes { LOCKED { return [_nodes copy]; } UNLOCK }
- (void)attachNode:(AVAudioNode *)node {
  if (!node || (node.engine && node.engine != self))
    [NSException raise:NSInvalidArgumentException format:@"Audio node belongs to another engine."];
  LOCKED {
    node.engine = self;
    [_nodes addObject:node];
  } UNLOCK
}
- (void)detachNode:(AVAudioNode *)node {
  if (node.engine != self) return;
  LOCKED {
    [self disconnectNodeInput:node];
    [self disconnectNodeOutput:node];
    [node reset];
    [node _apxStopped];
    [_nodes removeObject:node];
    node.engine = nil;
  } UNLOCK
}
- (void)_apxDisconnect:(ApxAudioEdge *)edge {
  [edge->_source->_out removeObject:edge];
  AVAudioNode *to = edge->_destination;
  if (to) [to->_in removeObject:edge];
}
- (void)disconnectNodeInput:(AVAudioNode *)node { LOCKED { for (ApxAudioEdge *e in node ? [node->_in copy] : nil) [self _apxDisconnect:e]; } UNLOCK }
- (void)disconnectNodeOutput:(AVAudioNode *)node { LOCKED { for (ApxAudioEdge *e in node ? [node->_out copy] : nil) [self _apxDisconnect:e]; } UNLOCK }
- (void)disconnectNodeInput:(AVAudioNode *)node bus:(AVAudioNodeBus)bus { LOCKED { for (ApxAudioEdge *e in node ? [node->_in copy] : nil) if (e->_to == bus) [self _apxDisconnect:e]; } UNLOCK }
- (void)disconnectNodeOutput:(AVAudioNode *)node bus:(AVAudioNodeBus)bus { LOCKED { for (ApxAudioEdge *e in node ? [node->_out copy] : nil) if (e->_from == bus) [self _apxDisconnect:e]; } UNLOCK }
- (void)connect:(AVAudioNode *)src to:(AVAudioNode *)dst format:(AVAudioFormat *)format {
  AVAudioNodeBus bus = mixes(dst) ? [(AVAudioMixerNode *)dst nextAvailableInputBus] : 0;
  [self connect:src to:dst fromBus:0 toBus:bus format:format];
}
- (void)connect:(AVAudioNode *)src to:(AVAudioNode *)dst fromBus:(AVAudioNodeBus)a toBus:(AVAudioNodeBus)b format:(AVAudioFormat *)format {
  AVAudioConnectionPoint *point = [[AVAudioConnectionPoint alloc] initWithNode:dst bus:b];
  if (!point) [NSException raise:NSInvalidArgumentException format:@"Audio connections require two attached nodes."];
  [self connect:src toConnectionPoints:@[point] fromBus:a format:format];
}
- (void)connect:(AVAudioNode *)src toConnectionPoints:(NSArray<AVAudioConnectionPoint *> *)points fromBus:(AVAudioNodeBus)a format:(AVAudioFormat *)format {
  if (!src) [NSException raise:NSInvalidArgumentException format:@"Audio connections require two attached nodes."];
  LOCKED {
    for (AVAudioConnectionPoint *p in points) {
      AVAudioNode *dst = p.node;
      if (src.engine != self || dst.engine != self || src == dst) [NSException raise:NSInvalidArgumentException format:@"Audio connections require two attached nodes."];
      if (a >= src.numberOfOutputs || !dst.numberOfInputs || (p.bus && !mixes(dst)))
        [NSException raise:NSInvalidArgumentException format:@"There is no such bus."];
      if (leads(dst, [NSMutableSet set], ^BOOL(AVAudioNode *n) { return n == src; })) [NSException raise:NSInvalidArgumentException format:@"The sound of an audio node cannot go back into it."];
    }
    for (ApxAudioEdge *e in [src->_out copy]) if (e->_from == a) [self _apxDisconnect:e];
    if (format) src->_formats[@(a)] = format;
    for (AVAudioConnectionPoint *p in points) {
      AVAudioNode *dst = p.node;
      [self disconnectNodeInput:dst bus:p.bus];
      ApxAudioEdge *edge = [ApxAudioEdge new];
      edge->_source = src;
      edge->_destination = dst;
      edge->_from = a;
      edge->_to = p.bus;
      [src->_out addObject:edge];
      [dst->_in addObject:edge];
    }
  } UNLOCK
}
#define TRIED(what) @try { what; return YES; } @catch (NSException *e) { if (error) *error = failure(kAudio_ParamError, e.reason); return NO; }
- (BOOL)connect:(AVAudioNode *)src to:(AVAudioNode *)dst format:(AVAudioFormat *)format error:(NSError **)error { TRIED([self connect:src to:dst format:format]) }
- (BOOL)connect:(AVAudioNode *)src to:(AVAudioNode *)dst fromBus:(AVAudioNodeBus)a toBus:(AVAudioNodeBus)b format:(AVAudioFormat *)format error:(NSError **)error {
  TRIED([self connect:src to:dst fromBus:a toBus:b format:format])
}
- (BOOL)connect:(AVAudioNode *)src toConnectionPoints:(NSArray *)points fromBus:(AVAudioNodeBus)bus format:(AVAudioFormat *)format error:(NSError **)error {
  TRIED([self connect:src toConnectionPoints:points fromBus:bus format:format])
}
- (AVAudioConnectionPoint *)inputConnectionPointForNode:(AVAudioNode *)node inputBus:(AVAudioNodeBus)bus {
  LOCKED {
    ApxAudioEdge *e = [node _apxEdgeInto:bus];
    return e ? [[AVAudioConnectionPoint alloc] initWithNode:e->_source bus:e->_from] : nil;
  } UNLOCK
}
- (NSArray *)outputConnectionPointsForNode:(AVAudioNode *)node outputBus:(AVAudioNodeBus)bus {
  NSMutableArray *all = [NSMutableArray array];
  LOCKED {
    for (ApxAudioEdge *e in node ? node->_out : nil) if (e->_from == bus && e->_destination) [all addObject:[[AVAudioConnectionPoint alloc] initWithNode:e->_destination bus:e->_to]];
  } UNLOCK
  return all;
}

// ---- Rendering ----
- (ApxShape)_apxHardware { return ApxShapeOf(_isInManualRenderingMode ? _byHand : self.outputNode._apxDefault); }
- (void)_apxCycle:(UInt32)frames host:(uint64_t)host to:(float *const *)to shape:(ApxShape)shape {  // under the lock
  _cycle++;
  _host = host;
  for (AVAudioSequencer *s in _sequencers.allObjects) [s _apxAdvance:frames / shape.rate host:host];
  [_outputNode _apxGive:frames to:to];
  // What does not reach the output is still wanted where somebody listens: at a tap and at a sink.
  NSMutableArray<AVAudioNode *> *left = [NSMutableArray array];
  for (AVAudioNode *n in _nodes) if (n._apxEnds && n->_cycle != _cycle && (n != _inputNode || _isInManualRenderingMode)) [left addObject:n];
  while (left.count) {
    // One that leads to none of the others: these ask for what is before them, which is rendered once in a cycle.
    NSUInteger at = left.count == 1 ? 0 : [left indexOfObjectPassingTest:^BOOL(AVAudioNode *one, NSUInteger i, BOOL *stop) {
      return !leads(one, [NSMutableSet set], ^BOOL(AVAudioNode *n) { return n != one && [left containsObject:n]; });
    }];
    if (at == NSNotFound) at = 0;
    AVAudioNode *n = left[at];
    [left removeObjectAtIndex:at];
    if (n->_cycle == _cycle) continue;
    ApxShape own = n._apxShape;
    if (!own.channels) continue;
    for (UInt32 rest = (UInt32)llround(frames * own.rate / shape.rate); rest;) {  // UNDOCUMENTED: that such an end may lose a fraction of a frame each time
      UInt32 some = MIN(rest, APX_AUDIO_MOST);
      float **planes = ApxPlanesNew(own.channels, some);
      [n _apxGive:some to:planes];
      free(planes);
      rest -= some;
    }
  }
}
- (UInt32)_apxNext:(int16_t *)samples most:(UInt32)most run:(ApxAudioRun *)run host:(uint64_t)host feed:(ApxAudioFeed *)feed {  // stereo of 48 kHz for the device; without `samples` nobody hears it
  LOCKED {
    if (run->_stopped) return 0;
    ApxShape shape = _device;
    if (!samples) {
      float **planes = ApxPlanesNew(shape.channels, most);
      [self _apxCycle:most host:host to:planes shape:shape];
      free(planes);
      return most;
    }
    float **planes = ApxPlanesNew(2, most);
    [feed give:most to:planes shape:(ApxShape){48000, 2} from:shape speed:1 source:^(UInt32 n, float *const *to) { [self _apxCycle:n host:host to:to shape:shape]; }];
    for (UInt32 i = 0; i < most; i++) for (int c = 0; c < 2; c++) samples[2 * i + c] = (int16_t)lrintf(fmaxf(-1, fminf(1, planes[c][i])) * 32767);
    free(planes);
    return most;
  } UNLOCK
}
static void sound(__weak AVAudioEngine *weak, ApxAudioRun *run, double rate, double quantum) {
  __block double due = apx_now() + 0.02;
  uint64_t (^host)(void) = ^uint64_t { return mach_absolute_time() + (uint64_t)(MAX(0, due - apx_now()) * 1e9); };
  if (ApxSoundWanted()) {
    ApxAudioFeed *feed = [ApxAudioFeed new];
    ApxSoundPlay(due, &run->_stopped, ^UInt32(int16_t *samples, UInt32 most, BOOL *failed) {
      UInt32 n = [weak _apxNext:samples most:most run:run host:host() feed:feed];
      due += n / 48000.0;
      return n;
    }, ^float { return 1; });
  }
  // Nobody hears it, or the device is gone: time goes on.
  UInt32 frames = (UInt32)MAX(64, MIN(APX_AUDIO_MOST, rate * quantum));
  for (due = MAX(due, apx_now()); !run->_stopped;) @autoreleasepool {
    double wait = due - 0.02 - apx_now();
    if (wait > 0) [NSThread sleepForTimeInterval:MIN(wait, 0.1)];
    if (wait > 0.1) continue;
    if (wait < -0.25) due = apx_now();  // the machine had no time for it: what was late is not made up for
    if (![weak _apxNext:NULL most:frames run:run host:host() feed:nil]) return;
    due += frames / rate;
  }
}
- (void)prepare {}  // there is nothing that takes time
- (BOOL)startAndReturnError:(NSError **)error {
  LOCKED {
    if (_running) return YES;
    if (!_isInManualRenderingMode && _inputNode && (_inputNode->_out.count || _inputNode._apxEnds)) {
      apx_gap("AVAudioEngine: no audio input");
      if (error) *error = failure(kAudio_ParamError, @"There is no audio input.");
      return NO;
    }
    (void)self.outputNode;
    _device = self._apxHardware;
    _running = YES;
    if (_isInManualRenderingMode) return YES;
    ApxAudioRun *run = _run = [ApxAudioRun new];
    __weak AVAudioEngine *weak = self;
    double rate = _device.rate, quantum = AVAudioSession.sharedInstance.IOBufferDuration;
    NSThread *thread = [[NSThread alloc] initWithBlock:^{ sound(weak, run, rate, quantum); }];
    thread.name = @"apksim.audio.engine";
    [thread start];
  } UNLOCK
  return YES;
}
- (void)pause {
  LOCKED {
    _running = NO;
    if (_run) _run->_stopped = 1;
    _run = nil;
    _host = 0;
    for (AVAudioNode *n in _nodes) n->_lastHost = 0;
  } UNLOCK
}
- (void)reset { LOCKED { for (AVAudioNode *n in _nodes) [n reset]; } UNLOCK }
- (void)stop {
  LOCKED {
    [self pause];
    [self reset];
    for (AVAudioNode *n in _nodes) [n _apxStopped];
  } UNLOCK
}

// ---- By hand ----
- (BOOL)enableManualRenderingMode:(AVAudioEngineManualRenderingMode)mode format:(AVAudioFormat *)format maximumFrameCount:(AVAudioFrameCount)most error:(NSError **)error {
  LOCKED {
    OSStatus status = _running ? AVAudioEngineManualRenderingErrorInitialized : !format || !most || !ApxPCMKnown(format.streamDescription) ? kAudio_ParamError : 0;
    if (status) {
      if (error) *error = failure(status, status == kAudio_ParamError ? @"This format cannot be rendered." : @"The engine runs.");
      return NO;
    }
    _isInManualRenderingMode = YES;
    _manualRenderingMode = mode;
    _byHand = format;
    _manualRenderingMaximumFrameCount = most;
    _manualRenderingSampleTime = 0;
    __weak AVAudioEngine *weak = self;
    _block = ^AVAudioEngineManualRenderingStatus(AVAudioFrameCount frames, AudioBufferList *list, OSStatus *status) {
      OSStatus code = kAudio_ParamError;
      AVAudioEngineManualRenderingStatus s = [weak _apxRender:frames to:list code:&code];
      if (status) *status = code;
      return s;
    };
  } UNLOCK
  return YES;
}
- (void)disableManualRenderingMode {
  [self stop];
  LOCKED {
    _isInManualRenderingMode = NO;
    _byHand = nil;
    _manualRenderingMaximumFrameCount = 0;
    _manualRenderingSampleTime = 0;
    _block = nil;
    [_inputNode _apxDevice];
  } UNLOCK
}
- (AVAudioFormat *)manualRenderingFormat { return _byHand ?: [AVAudioFormat new]; }
- (AVAudioEngineManualRenderingBlock)manualRenderingBlock {
  return _block ?: ^AVAudioEngineManualRenderingStatus(AVAudioFrameCount frames, AudioBufferList *list, OSStatus *status) {
    if (status) *status = AVAudioEngineManualRenderingErrorInvalidMode;
    return AVAudioEngineManualRenderingStatusError;
  };
}
- (AVAudioEngineManualRenderingStatus)_apxRender:(AVAudioFrameCount)frames to:(const AudioBufferList *)list code:(OSStatus *)code {
  LOCKED {
    *code = !_isInManualRenderingMode ? AVAudioEngineManualRenderingErrorInvalidMode : !_running ? AVAudioEngineManualRenderingErrorNotRunning
        : frames > _manualRenderingMaximumFrameCount || frames > ApxPCMFrames(_byHand.streamDescription, list) ? kAudio_ParamError : 0;
    if (*code) return AVAudioEngineManualRenderingStatusError;
    ApxShape shape = self._apxHardware;
    _dry = NO;
    for (UInt32 done = 0; done < frames;) @autoreleasepool {
      UInt32 n = MIN(frames - done, APX_AUDIO_MOST);
      float **planes = ApxPlanesNew(shape.channels, n);
      [self _apxCycle:n host:mach_absolute_time() to:planes shape:shape];
      ApxPlanesStore(list, _byHand.streamDescription, planes, done, n);
      free(planes);
      done += n;
      _manualRenderingSampleTime += n;
    }
    return _dry ? AVAudioEngineManualRenderingStatusInsufficientDataFromInputNode : AVAudioEngineManualRenderingStatusSuccess;
  } UNLOCK
}
- (AVAudioEngineManualRenderingStatus)renderOffline:(AVAudioFrameCount)frames toBuffer:(AVAudioPCMBuffer *)buffer error:(NSError **)error {
  OSStatus code = 0;
  AVAudioEngineManualRenderingStatus status = AVAudioEngineManualRenderingStatusError;
  if (!_isInManualRenderingMode || _manualRenderingMode != AVAudioEngineManualRenderingModeOffline) code = AVAudioEngineManualRenderingErrorInvalidMode;
  else if (![buffer.format isEqual:_byHand]) code = kAudio_ParamError;
  else status = [self _apxRender:frames to:buffer.mutableAudioBufferList code:&code];
  if (buffer) buffer.frameLength = code ? 0 : frames;
  if (code && error) *error = failure(code, code == AVAudioEngineManualRenderingErrorNotRunning ? @"The engine does not run." : code == AVAudioEngineManualRenderingErrorInvalidMode ? @"The engine does not render by hand, or not offline." : @"The buffer or the number of frames does not fit.");
  return status;
}
@end
