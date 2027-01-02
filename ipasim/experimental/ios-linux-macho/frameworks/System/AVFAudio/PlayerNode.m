// What a player has to play, one after the other or at times of its own timeline, which stands still while it does not play.
#import "AVFAudio_Private.h"
#include <math.h>
#include <stdlib.h>

@interface ApxAudioEvent : NSObject {
 @package
  AVAudioPCMBuffer *_buffer;
  AVAudioFile *_file;  // or a part of one, which is read on the way
  int64_t _frames, _done;  // of the player's; a file's are counted when it begins
  int64_t _next, _end;     // of the file's
  AVAudioTime *_when;  // on the player's timeline; nil: right behind the one before it
  AVAudioPlayerNodeBufferOptions _options;
  AVAudioPlayerNodeCompletionCallbackType _type;
  AVAudioPlayerNodeCompletionHandler _completion;
  ApxAudioFeed *_feed;   // from the file's rate and channels
  AVAudioPCMBuffer *_read;
}
@end
@implementation ApxAudioEvent
@end

@implementation AVAudioPlayerNode {
  NSMutableArray<ApxAudioEvent *> *_events;
  int64_t _played;       // the player's next frame
  int64_t _began;        // the node's frame that was the player's first one, were it not for the pauses
  AVAudioTime *_start;   // it plays from then on; nil: it does already
}
APX_MIXING
- (instancetype)init {
  if ((self = [super init])) _events = [NSMutableArray array];
  return self;
}
- (NSUInteger)numberOfInputs { return 0; }
- (void)prepareWithFrameCount:(AVAudioFrameCount)frames {}

// ---- Playing ----
- (void)play { [self playAtTime:nil]; }
- (void)playAtTime:(AVAudioTime *)when {
  ApxAudioLock();
  if (!_playing || when) {
    _playing = YES;
    _start = when.sampleTimeValid || when.hostTimeValid ? when : nil;
    _began = _at - _played;
  }
  ApxAudioUnlock();
}
- (BOOL)playAndReturnError:(NSError **)error { return [self playAtTime:nil error:error]; }
- (BOOL)playAtTime:(AVAudioTime *)when error:(NSError **)error {
  if (!self.engine.running) {
    if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:kAudio_ParamError userInfo:@{NSLocalizedDescriptionKey:@"The engine does not run."}];
    return NO;
  }
  [self playAtTime:when];
  return YES;
}
- (void)pause { ApxAudioLock(); _playing = NO; _start = nil; ApxAudioUnlock(); }
- (void)stop {
  ApxAudioLock();
  _playing = NO;
  _start = nil;
  _played = 0;
  for (ApxAudioEvent *e in _events) [self _apxOver:e];
  [_events removeAllObjects];
  ApxAudioUnlock();
}
- (void)reset {
  [super reset];
  [self stop];
}
- (void)_apxOver:(ApxAudioEvent *)e {
  AVAudioPlayerNodeCompletionHandler done = e->_completion;
  AVAudioPlayerNodeCompletionCallbackType type = e->_type;
  e->_completion = nil;
  if (!done) return;
  // What is rendered now is heard later.
  double wait = type == AVAudioPlayerNodeCompletionDataPlayedBack && _playing ? self.outputPresentationLatency : 0;
  if (wait > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_global_queue(0, 0), ^{ ApxAudioCall(^{ done(type); }); });
  else ApxAudioCall(^{ done(type); });
}
static double frameOf(AVAudioTime *t, double rate) { return t.sampleRate > 0 ? (double)t.sampleTime * rate / t.sampleRate : (double)t.sampleTime; }
- (int64_t)_apxDue:(ApxAudioEvent *)e {  // frames until it begins
  AVAudioTime *t = e->_when;
  if (!t || e->_done) return 0;
  double n = t.sampleTimeValid ? frameOf(t, self._apxShape.rate) - (double)_played : self.engine.isInManualRenderingMode ? 0 : [self _apxHostFrames:t.hostTime];
  if (!t.sampleTimeValid && n > 0 && n < 1) n = 0;
  return (int64_t)MAX(0, MIN(9e15, llround(n)));  // UNDOCUMENTED: what is late begins at once
}
- (void)_apxDrop:(NSUInteger)n {
  for (NSUInteger i = 0; i < n; i++) [self _apxOver:_events[i]];
  [_events removeObjectsInRange:NSMakeRange(0, n)];
}
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  ApxShape shape = self._apxShape;
  UInt32 done = 0;
  if (!_playing) return;
  if (_start) {
    AVAudioTime *t = _start;
    double wait = t.sampleTimeValid ? frameOf(t, shape.rate) - (double)_at : self.engine.isInManualRenderingMode ? 0 : [self _apxHostFrames:t.hostTime];
    if (wait >= frames) return;
    done = wait > 0 ? (UInt32)wait : 0;
    _start = nil;
    _began = _at + done - _played;
  }
  int64_t base = _at;
  while (done < frames) {
    UInt32 n = frames - done;
    // The latest one that interrupts what is before it, and that is due. One that is not yet due ends this stretch.
    for (NSUInteger i = _events.count; i-- > 1;) {
      if (!(_events[i]->_options & AVAudioPlayerNodeBufferInterrupts)) continue;
      int64_t due = [self _apxDue:_events[i]];
      if (!due) {
        [self _apxDrop:i];
        break;
      }
      n = (UInt32)MIN(n, due);
    }
    ApxAudioEvent *e = _events.firstObject;
    int64_t due = e ? [self _apxDue:e] : INT64_MAX;
    if (e && e->_file && !e->_done) e->_frames = (int64_t)ceil((double)(e->_end - e->_next) * shape.rate / e->_file.processingFormat.sampleRate - 1e-6);
    if (due) {
      n = (UInt32)MIN(n, due);
    } else if (e->_frames) {
      n = (UInt32)MIN(n, e->_frames - e->_done);
      float *part[APX_MOST_CHANNELS];
      for (UInt32 c = 0; c < shape.channels; c++) part[c] = to[c] + done;
      [self _apxLoad:e frames:n to:part shape:shape];
      e->_done += n;
    } else {
      n = 0;
    }
    done += n;
    _played += n;
    _at = base + done;  // for the times above
    if (!e || due || e->_done < e->_frames) continue;
    // The first one that waits for the end of a loop. UNDOCUMENTED: what it does to buffers that do not loop. Here they are played to their end, one after the other.
    BOOL loops = e->_options & AVAudioPlayerNodeBufferLoops && e->_frames;
    NSUInteger next = 0;
    for (NSUInteger i = 1; loops && i < _events.count && !next; i++) if (_events[i]->_options & AVAudioPlayerNodeBufferInterruptsAtLoop && ![self _apxDue:_events[i]]) next = i;
    if (next) [self _apxDrop:next];
    else if (loops) e->_done = 0, e->_when = nil;
    else [self _apxDrop:1];
  }
  _at = base;
}
- (void)_apxLoad:(ApxAudioEvent *)e frames:(UInt32)n to:(float *const *)to shape:(ApxShape)shape {
  if (e->_buffer) {
    // The player may have been connected in another way since it got the buffer. UNDOCUMENTED: what is heard then. Here one channel goes to all, many
    // are mixed for one, and otherwise those are left out that have no place.
    UInt32 has = MIN(e->_buffer.format.channelCount, APX_MOST_CHANNELS);
    if (has == shape.channels) {
      ApxPlanesLoad(to, 0, e->_buffer.audioBufferList, (UInt32)e->_done, n, e->_buffer.format.streamDescription);
      return;
    }
    float **own = ApxPlanesNew(has, n);
    ApxPlanesLoad(own, 0, e->_buffer.audioBufferList, (UInt32)e->_done, n, e->_buffer.format.streamDescription);
    for (UInt32 c = 0; c < shape.channels; c++) {
      if (has == 1 || c < has) memcpy(to[c], own[has == 1 ? 0 : c], n * sizeof(float));
      for (UInt32 k = 1; shape.channels == 1 && k < has; k++) for (UInt32 i = 0; i < n; i++) to[c][i] += own[k][i];
      for (UInt32 i = 0; shape.channels == 1 && i < n; i++) to[c][i] /= has;
    }
    free(own);
    return;
  }
  AVAudioFile *file = e->_file;
  AVAudioFormat *format = file.processingFormat;
  if (!e->_feed) e->_feed = [ApxAudioFeed new];
  [e->_feed give:n to:to shape:shape from:ApxShapeOf(format) speed:1 source:^(UInt32 want, float *const *planes) {
    UInt32 some = (UInt32)MIN(want, e->_end - e->_next);
    if (!some) return;  // the filter looks behind the end
    if (e->_read.frameCapacity < some) e->_read = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:some];
    if (file.framePosition != e->_next) file.framePosition = e->_next;
    if ([file readIntoBuffer:e->_read frameCount:some error:nil]) ApxPlanesLoad(planes, 0, e->_read.audioBufferList, 0, e->_read.frameLength, format.streamDescription);
    e->_next += some;  // what cannot be read is silent
  }];
}

// ---- What is to be played ----
- (void)_apxAdd:(ApxAudioEvent *)e {
  if (e->_when && !e->_when.sampleTimeValid && !e->_when.hostTimeValid) [NSException raise:NSInvalidArgumentException format:@"This time has neither a sample time nor a host time."];
  ApxAudioLock();
  [_events addObject:e];
  ApxAudioUnlock();
}
- (void)scheduleBuffer:(AVAudioPCMBuffer *)buffer atTime:(AVAudioTime *)when options:(AVAudioPlayerNodeBufferOptions)options
completionCallbackType:(AVAudioPlayerNodeCompletionCallbackType)type completionHandler:(AVAudioPlayerNodeCompletionHandler)done {
  if (!buffer) [NSException raise:NSInvalidArgumentException format:@"There is no buffer to play."];
  if (_out.count && buffer.format.channelCount != self._apxShape.channels) [NSException raise:NSInvalidArgumentException format:@"The buffer has not as many channels as the output of the player."];
  ApxAudioEvent *e = [ApxAudioEvent new];
  e->_buffer = buffer;
  e->_frames = buffer.frameLength;
  e->_when = when;
  e->_options = options;
  e->_type = type;
  e->_completion = [done copy];
  [self _apxAdd:e];
}
- (void)scheduleBuffer:(AVAudioPCMBuffer *)buffer completionCallbackType:(AVAudioPlayerNodeCompletionCallbackType)type completionHandler:(AVAudioPlayerNodeCompletionHandler)done {
  [self scheduleBuffer:buffer atTime:nil options:0 completionCallbackType:type completionHandler:done];
}
static AVAudioPlayerNodeCompletionHandler plain(AVAudioNodeCompletionHandler done) { return done ? ^(AVAudioPlayerNodeCompletionCallbackType type) { done(); } : nil; }
- (void)scheduleBuffer:(AVAudioPCMBuffer *)buffer atTime:(AVAudioTime *)when options:(AVAudioPlayerNodeBufferOptions)options completionHandler:(AVAudioNodeCompletionHandler)done {
  [self scheduleBuffer:buffer atTime:when options:options completionCallbackType:AVAudioPlayerNodeCompletionDataConsumed completionHandler:plain(done)];
}
- (void)scheduleBuffer:(AVAudioPCMBuffer *)buffer completionHandler:(AVAudioNodeCompletionHandler)done { [self scheduleBuffer:buffer atTime:nil options:0 completionHandler:done]; }
- (void)scheduleSegment:(AVAudioFile *)file startingFrame:(AVAudioFramePosition)start frameCount:(AVAudioFrameCount)frames atTime:(AVAudioTime *)when
 completionCallbackType:(AVAudioPlayerNodeCompletionCallbackType)type completionHandler:(AVAudioPlayerNodeCompletionHandler)done {
  if (!file || start < 0) [NSException raise:NSInvalidArgumentException format:@"A segment needs a file and a frame in it."];
  ApxAudioEvent *e = [ApxAudioEvent new];
  e->_file = file;
  e->_next = start;
  e->_end = MAX(start, MIN(start + (int64_t)frames, file.length));
  e->_when = when;
  e->_type = type;
  e->_completion = [done copy];
  [self _apxAdd:e];
}
- (void)scheduleSegment:(AVAudioFile *)file startingFrame:(AVAudioFramePosition)start frameCount:(AVAudioFrameCount)frames atTime:(AVAudioTime *)when
      completionHandler:(AVAudioNodeCompletionHandler)done {
  [self scheduleSegment:file startingFrame:start frameCount:frames atTime:when completionCallbackType:AVAudioPlayerNodeCompletionDataConsumed completionHandler:plain(done)];
}
- (void)scheduleFile:(AVAudioFile *)file atTime:(AVAudioTime *)when completionCallbackType:(AVAudioPlayerNodeCompletionCallbackType)type completionHandler:(AVAudioPlayerNodeCompletionHandler)done {
  [self scheduleSegment:file startingFrame:0 frameCount:(AVAudioFrameCount)MIN(file.length, UINT32_MAX) atTime:when completionCallbackType:type completionHandler:done];
}
- (void)scheduleFile:(AVAudioFile *)file atTime:(AVAudioTime *)when completionHandler:(AVAudioNodeCompletionHandler)done {
  [self scheduleFile:file atTime:when completionCallbackType:AVAudioPlayerNodeCompletionDataConsumed completionHandler:plain(done)];
}

// ---- The two timelines ----
- (AVAudioTime *)_apxTime:(AVAudioTime *)t by:(int64_t)frames {
  double rate = t.sampleRate > 0 ? t.sampleRate : self._apxShape.rate;
  if (!t.sampleTimeValid) return nil;  // UNDOCUMENTED: what becomes of a host time alone
  AVAudioFramePosition at = t.sampleTime + llround((double)frames * rate / self._apxShape.rate);
  return t.hostTimeValid ? [AVAudioTime timeWithHostTime:t.hostTime sampleTime:at atRate:rate] : [AVAudioTime timeWithSampleTime:at atRate:rate];
}
- (AVAudioTime *)nodeTimeForPlayerTime:(AVAudioTime *)t {
  ApxAudioLock();
  AVAudioTime *out = t && _playing && self.engine.running ? [self _apxTime:t by:_began] : nil;
  ApxAudioUnlock();
  return out;
}
- (AVAudioTime *)playerTimeForNodeTime:(AVAudioTime *)t {
  ApxAudioLock();
  AVAudioTime *out = t && _playing && self.engine.running ? [self _apxTime:t by:-_began] : nil;
  ApxAudioUnlock();
  return out;
}
@end
