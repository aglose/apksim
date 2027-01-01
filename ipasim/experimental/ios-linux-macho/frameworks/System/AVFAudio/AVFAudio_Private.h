#ifndef APX_AVFAUDIO_PRIVATE_H
#define APX_AVFAUDIO_PRIVATE_H
#import <AVFAudio/AVFAudio.h>
#import "ApxSystem_Private.h"
#include "Mix.h"
#include "Signal.h"
@interface AVAudioPCMBuffer ()
- (void)_apxFull;  // the mutable list tells of all the room again, after somebody wrote into it how much is there
@end

// ---- How the engine renders ----
// Sound is asked for from behind: the output asks what is connected to it, and so on to the players. Between the nodes it is floats, a plane for
// each channel. A node counts the frames that it gave, in the rate of its output. Everything that changes a graph, a player's list or what a node
// holds takes ApxAudioLock; blocks of the app's are called without it, but for those that render.
typedef struct {
  double rate;
  UInt32 channels;  // 0: there is no such sound
} ApxShape;
enum { APX_AUDIO_MOST = 4096 };  // frames in one go
typedef void (^ApxAudioGive)(UInt32 frames, float *const *to);  // always as many as were asked for

void ApxAudioLock(void);  // may be taken again by the thread that has it
void ApxAudioUnlock(void);
void ApxAudioCall(void (^block)(void));  // later, one after the other, on a thread that is not the one that renders
ApxShape ApxShapeOf(AVAudioFormat *format);
float **ApxPlanesNew(UInt32 channels, UInt32 frames);  // silent; free() frees all
BOOL ApxPlanesLoad(float *const *to, UInt32 at, const AudioBufferList *from, UInt32 first, UInt32 frames, const AudioStreamBasicDescription *a);  // NO: it does not fit
BOOL ApxPlanesStore(const AudioBufferList *to, const AudioStreamBasicDescription *a, float *const *from, UInt32 first, UInt32 frames);

// From one rate and number of channels to another, and faster or slower on the way.
@interface ApxAudioFeed : NSObject
- (void)give:(UInt32)frames to:(float *const *)to shape:(ApxShape)shape from:(ApxShape)from speed:(double)speed source:(ApxAudioGive)source;
- (void)reset;
@end

// What AVAudio3DMixing says about a source.
typedef struct {
  AVAudio3DPoint position;
  float rate, reverbBlend, obstruction, occlusion;
  AVAudio3DMixingRenderingAlgorithm renderingAlgorithm;
  AVAudio3DMixingSourceMode sourceMode;
  AVAudio3DMixingPointSourceInHeadMode pointSourceInHeadMode;
} Apx3D;
@interface ApxAudioEdge : NSObject {
 @package
  float _gains[2];  // of the last frame that an environment made of it
  BOOL _heard;
  __weak AVAudioNode *_source, *_destination;  // the engine holds them
  AVAudioNodeBus _from, _to;
  AVAudioMixingDestination *_mixing;  // when the app asked for it
}
- (void)give:(UInt32)frames to:(float *const *)to shape:(ApxShape)shape;
- (void)give:(UInt32)frames to:(float *const *)to shape:(ApxShape)shape speed:(double)speed;
- (void)reset;
@end

@interface AVAudioNode () {
 @package
  NSMutableDictionary<NSNumber *, AVAudioFormat *> *_formats;  // of its outputs, as connections and taps have set them
  NSMutableArray<ApxAudioEdge *> *_in, *_out;
  int64_t _at;          // the frame that is rendered next
  int64_t _lastFrame;   // of the last cycle's beginning, and when that was
  uint64_t _lastHost, _cycle;
  double _volume, _pan;
  Apx3D _place;
}
@property (readwrite, weak) AVAudioEngine *engine;
- (ApxShape)_apxShape;                                      // of its output
- (void)_apxRender:(UInt32)frames to:(float *const *)to;    // what a kind of node does; `to` is silent before
- (void)_apxGive:(UInt32)frames to:(float *const *)to;      // the same with its time and its tap
- (void)_apxInput:(UInt32)frames to:(float *const *)to;     // what comes in on bus 0, in the shape of its output
- (void)_apxStopped;                                        // the engine
- (ApxAudioEdge *)_apxEdgeInto:(AVAudioNodeBus)bus;
- (double)_apxHostFrames:(uint64_t)host;                    // from the frame that is rendered next until that time
@end
@interface AVAudioMixingDestination () {
 @package
  Apx3D _place;
}
- (instancetype)_initApxWithEdge:(ApxAudioEdge *)edge source:(AVAudioNode *)source __attribute__((objc_method_family(init)));
@end
@class AVAudioSequencer;
@interface AVAudioEngine () {
 @package
  NSHashTable<AVAudioSequencer *> *_sequencers;  // weak; they send their events when it renders
  uint64_t _cycle;    // counts what was rendered in one go
  uint64_t _host;     // when it is heard
  BOOL _dry;          // the input node had less than was asked for
}
- (ApxShape)_apxHardware;  // of the output, also when that is rendered by hand
@end

// ---- Music ----
typedef struct { uint8_t status, a, b; } ApxMidiMessage;
@interface AVAudioUnitMIDIInstrument (ApxMusic)
- (void)_apxSend:(ApxMidiMessage)m after:(double)seconds;  // from the beginning of what is rendered next, or is being rendered; under the lock
- (void)_apxQuiet;                                         // everything that sounds, and what waits
- (BOOL)_apxBank:(NSURL *)url error:(NSError **)error;     // programs come from this file from now on
@end
@interface AVAudioSequencer (ApxMusic)
- (void)_apxAdvance:(double)seconds host:(uint64_t)host;   // the engine renders so much; under the lock
@end

double ApxReverbSeconds(AVAudioUnitReverbPreset preset);
ApxBiquad ApxFilterOf(AVAudioUnitEQFilterParameters *band, double rate);  // whatever its bypass says

#define APX_PLACED(type, name, Name, value, after) \
  - (type)name { return _place.name; } \
  - (void)set##Name:(type)v { _place.name = value; after; }
#define APX_LIMITED(low, high) (isfinite(v) ? MAX(low, MIN(high, v)) : 0)
#define APX_PLACE(after) \
  APX_PLACED(AVAudio3DPoint, position, Position, v, after) \
  APX_PLACED(float, rate, Rate, v > 0 ? MAX(0.5f, MIN(2, v)) : 1, after) \
  APX_PLACED(float, reverbBlend, ReverbBlend, APX_LIMITED(0, 1), after) \
  APX_PLACED(float, obstruction, Obstruction, APX_LIMITED(-100, 0), after) \
  APX_PLACED(float, occlusion, Occlusion, APX_LIMITED(-100, 0), after) \
  APX_PLACED(AVAudio3DMixingRenderingAlgorithm, renderingAlgorithm, RenderingAlgorithm, v, after) \
  APX_PLACED(AVAudio3DMixingSourceMode, sourceMode, SourceMode, v, after) \
  APX_PLACED(AVAudio3DMixingPointSourceInHeadMode, pointSourceInHeadMode, PointSourceInHeadMode, v, after)
// Volume and pan of what is connected to a mixer.
#define APX_MIXING \
  APX_PLACE([self _apxPlaced]) \
  - (float)volume { return (float)_volume; } \
  - (void)setVolume:(float)v { [self _apxVolume:v pan:_pan]; } \
  - (float)pan { return (float)_pan; } \
  - (void)setPan:(float)v { [self _apxVolume:_volume pan:MAX(-1, MIN(1, v))]; } \
  - (AVAudioMixingDestination *)destinationForMixer:(AVAudioNode *)mixer bus:(AVAudioNodeBus)bus { return [self _apxDestination:mixer bus:bus]; }
@interface AVAudioNode (ApxMixing)
- (void)_apxVolume:(double)volume pan:(double)pan;
- (void)_apxPlaced;  // the edges take the place over
- (AVAudioMixingDestination *)_apxDestination:(AVAudioNode *)mixer bus:(AVAudioNodeBus)bus;
@end
#endif
