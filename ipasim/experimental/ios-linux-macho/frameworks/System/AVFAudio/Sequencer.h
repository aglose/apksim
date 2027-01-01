#ifndef APX_SEQUENCER_H
#define APX_SEQUENCER_H
#import "AVFAudio_Private.h"
@interface AVMusicEvent ()
- (id)_apxCopy;
@end
@interface AVMIDISysexEvent () {
 @package
  NSData *_data;
  BOOL _escape;  // F7 in the file: the next part of a message, or bytes as they are
}
@end
@interface AVMIDIMetaEvent () {
 @package
  NSData *_data;
}
@end
@interface AVMusicUserEvent () {
 @package
  NSData *_data;
}
@end
@interface ApxMusicEntry : NSObject {
 @package
  double _beat;
  AVMusicEvent *_event;
}
@end
@interface AVMusicTrack () {
 @package
  __weak AVAudioSequencer *_sequencer;
  BOOL _isTempo, _loopingEnabled;
  NSMutableArray<ApxMusicEntry *> *_entries;  // in the order of their beats
  NSUInteger _resolution;
  NSInteger _loops;
  AVBeatRange _loop;  // length < 0: all of it
  double _wish;       // the length that somebody has set
}
- (instancetype)_initApxOf:(AVAudioSequencer *)sequencer tempo:(BOOL)tempo __attribute__((objc_method_family(init)));
- (void)_apxPut:(AVMusicEvent *)event at:(double)beat;  // without a copy
- (NSUInteger)_apxFirstFrom:(double)beat;
- (void)_apxSort;
- (double)_apxLength;
@end
#endif
