// The sound of a track, decoded: packet by packet, and as one line without holes in the format that somebody wants.
#ifndef APX_SOUND_READER_H
#define APX_SOUND_READER_H
#import "Film.h"
#include "Mix.h"

static inline NSError *ApxNoDecoder(void) { return ApxMediaError(AVErrorDecoderNotFound, @"Cannot Decode", @"The decoder required for this media cannot be found."); }
static inline NSError *ApxUndecodable(void) { return ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The media data could not be decoded. It may be damaged."); }
BOOL ApxSoundCanDecode(const ApxMediaTrack *t);  // or it is PCM; NO leaves a gap

// ---- Sound as floats, channel by channel for each frame ----
@interface ApxSoundReader : NSObject {
 @package
  NSError *_error;
  double _rate;       // of what `next` gave last
  int _channels;
  double _time;       // when it begins, in seconds of the film
}
- (instancetype)initWithSamples:(ApxTrackSamples *)file from:(double)start;  // opened
- (NSData *)next;  // nil: the end, or _error
@end
@interface ApxComposedSound : ApxSoundReader  // of a composition's track, part by part; holes are left out. What initWithSamples:from: gives for one
@end

// ---- The same as one line: its first frame is what is heard at `start`, holes and damaged packets are silence, and it ends where the track does ----
@interface ApxSoundLine : NSObject {
 @package
  NSError *_error;
  ApxMix _mix;  // from the first sound on
  BOOL _mean;   // set it before the first `give`: the channels are mixed, not left out
}
- (instancetype)initWithSamples:(ApxTrackSamples *)file from:(double)start until:(double)end format:(const AudioStreamBasicDescription *)a;  // opened; ApxPCMKnown
- (UInt32)give:(UInt32)most to:(AudioBufferList *)list at:(UInt32)frame;  // how many there were; less: the end, or _error
@end
#endif
