// Sequences: Standard MIDI Files in and out, and playing them. An engine that renders tells its sequencers how far time goes, and they give their instruments
// what falls into it, each event with its place: so it is exact, whoever renders and however fast.
#import "Sequencer.h"
#import <AudioToolbox/AudioToolbox.h>
#include <mach/mach_time.h>
#include <math.h>
#include "MidiFile.h"

AVAudioSequencerInfoDictionaryKey const AVAudioSequencerInfoDictionaryKeyTitle = @"title", AVAudioSequencerInfoDictionaryKeyCopyright = @"copyright",
                                        AVAudioSequencerInfoDictionaryKeyTempo = @"tempo",  // UNDOCUMENTED: what they are made of
                                        AVAudioSequencerInfoDictionaryKeyApproximateDurationInSeconds = @"approximate duration in seconds";
#define LOCKED ApxAudioLock(); @try
#define UNLOCK @finally { ApxAudioUnlock(); }
static NSError *wrong(OSStatus status, NSString *why) {  // UNDOCUMENTED: the domain and the numbers
  return [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:@{NSLocalizedDescriptionKey : why}];
}

@interface ApxWritten : NSObject {
 @package
  uint32_t _tick, _rank;  // what ends goes before what begins
  NSData *_bytes;
}
@end
@implementation ApxWritten
@end
@interface ApxHeldNote : NSObject {
 @package
  double _start, _end;  // in beats of the sequence
  AVAudioUnitMIDIInstrument *_unit;
  uint8_t _channel, _key;
}
@end
@implementation ApxHeldNote
@end

@implementation AVAudioSequencer {
  __weak AVAudioEngine *_engine;
  NSMutableArray<AVMusicTrack *> *_all;
  AVMusicTrack *_tempo;
  double _seconds, _beats;    // where it is
  uint64_t _host;             // when it was at _hostSeconds; 0: it has not begun
  double _hostSeconds;
  double _startBeats;
  BOOL _playing, _chase;
  NSMutableArray<ApxHeldNote *> *_held;
  AVAudioSequencerUserCallback _callback;
  NSString *_title, *_copyright;
}
@synthesize rate = _rate;
- (instancetype)init { return [self initWithAudioEngine:(AVAudioEngine *_Nonnull)nil]; }
- (instancetype)initWithAudioEngine:(AVAudioEngine *)engine {
  if ((self = [super init])) {
    _engine = engine;
    _rate = 1;
    _held = [NSMutableArray array];
    [self _apxEmpty];
    LOCKED {
      if (engine && !engine->_sequencers) engine->_sequencers = [NSHashTable weakObjectsHashTable];
      if (engine) [engine->_sequencers addObject:self];
    } UNLOCK
  }
  return self;
}
- (void)_apxEmpty {
  _all = [NSMutableArray array];
  _tempo = [[AVMusicTrack alloc] _initApxOf:self tempo:YES];
  _title = _copyright = nil;
}
- (NSArray *)tracks { LOCKED { return [_all copy]; } UNLOCK }
- (AVMusicTrack *)tempoTrack { return _tempo; }
- (AVMusicTrack *)createAndAppendTrack {
  AVMusicTrack *t = [[AVMusicTrack alloc] _initApxOf:self tempo:NO];
  LOCKED { [_all addObject:t]; } UNLOCK
  return t;
}
- (BOOL)removeTrack:(AVMusicTrack *)track {
  LOCKED {
    if (!track || ![_all containsObject:track]) return NO;
    [_all removeObject:track];
    return YES;
  } UNLOCK
}
- (void)setUserCallback:(AVAudioSequencerUserCallback)callback { LOCKED { _callback = [callback copy]; } UNLOCK }

// ---- Beats and seconds ----
// Walks along the tempo track: until `beats`, or until `seconds` when that is what is known.
static double walk(AVMusicTrack *tempo, double *beats, double seconds) {
  double at = 0, time = 0, bpm = 120;  // UNDOCUMENTED here, but what a MIDI file without a tempo means
  double until = beats ? *beats : INFINITY;
  for (ApxMusicEntry *e in tempo->_entries) {
    if (![e->_event isKindOfClass:AVExtendedTempoEvent.class]) continue;
    double next = MIN(until, e->_beat), more = (next - at) * 60 / bpm;
    if (!beats && time + more >= seconds) break;
    time += more;
    at = next;
    if (at >= until) return time;
    double t = ((AVExtendedTempoEvent *)e->_event).tempo;
    if (t > 0 && isfinite(t)) bpm = MAX(1e-3, MIN(1e6, t));
  }
  return beats ? time + (until - at) * 60 / bpm : at + (seconds - time) * bpm / 60;
}
// The same for many questions at once: where each tempo begins.
typedef struct { double beat, time, bpm; } Tempo;
static NSData *tempiOf(AVMusicTrack *tempo) {
  NSMutableData *all = [NSMutableData dataWithBytes:&(Tempo){0, 0, 120} length:sizeof(Tempo)];
  for (ApxMusicEntry *e in tempo->_entries) {
    if (![e->_event isKindOfClass:AVExtendedTempoEvent.class]) continue;
    double t = ((AVExtendedTempoEvent *)e->_event).tempo;
    if (!(t > 0) || !isfinite(t)) continue;
    Tempo b = ((const Tempo *)((const uint8_t *)all.bytes + all.length))[-1];
    Tempo next = {e->_beat, b.time + (e->_beat - b.beat) * 60 / b.bpm, MAX(1e-3, MIN(1e6, t))};
    [all appendBytes:&next length:sizeof next];
  }
  return all;
}
static const Tempo *tempoAt(NSData *all, double value, BOOL isTime) {
  const Tempo *t = all.bytes;
  size_t from = 0, to = all.length / sizeof *t;
  while (to - from > 1) {
    size_t i = (from + to) / 2;
    if ((isTime ? t[i].time : t[i].beat) <= value) from = i;
    else to = i;
  }
  return t + from;
}
static double secondsAt(NSData *all, double beat) { const Tempo *t = tempoAt(all, beat, NO); return t->time + (beat - t->beat) * 60 / t->bpm; }
static double beatAt(NSData *all, double seconds) { const Tempo *t = tempoAt(all, seconds, YES); return t->beat + (seconds - t->time) * t->bpm / 60; }
- (NSTimeInterval)secondsForBeats:(AVMusicTimeStamp)beats {
  if (!(beats > 0)) return 0;
  LOCKED { return walk(_tempo, &beats, 0); } UNLOCK
}
- (AVMusicTimeStamp)beatsForSeconds:(NSTimeInterval)seconds {
  if (!(seconds > 0)) return 0;
  LOCKED { return walk(_tempo, NULL, seconds); } UNLOCK
}
- (void)reverseEvents {
  LOCKED {
    double end = 0;
    for (AVMusicTrack *t in _all) end = MAX(end, t._apxLength);
    // UNDOCUMENTED: around which place each one turns. Here all do around the middle of the longest track, and a note ends where it began.
    for (AVMusicTrack *t in [_all arrayByAddingObject:_tempo]) {
      for (ApxMusicEntry *e in t->_entries) e->_beat = MAX(0, end - e->_beat - ([e->_event isKindOfClass:AVMIDINoteEvent.class] ? ((AVMIDINoteEvent *)e->_event).duration : 0));
      [t _apxSort];
    }
  } UNLOCK
}

// ---- Files ----
- (BOOL)loadFromURL:(NSURL *)url options:(AVMusicSequenceLoadOptions)options error:(NSError **)error {
  NSData *data = url ? [NSData dataWithContentsOfURL:url options:0 error:error] : nil;
  return data && [self loadFromData:data options:options error:error];
}
- (BOOL)loadFromData:(NSData *)data options:(AVMusicSequenceLoadOptions)options error:(NSError **)error {
  ApxMidiFile f;
  int bad = data ? ApxMidiRead(data.bytes, data.length, &f) : 1;
  if (bad) {
    if (error) *error = wrong(bad == 2 ? kAudio_MemFullError : kAudioFileInvalidFileError, @"This is no Standard MIDI File.");
    return NO;
  }
  LOCKED {
    [self stop];
    [self _apxEmpty];
    _seconds = _beats = 0;
    double scale = f.division ? 1.0 / f.division : 2 / f.ticks;  // a file by the clock is read as 120 beats a minute
    if (f.division) _tempo->_resolution = (NSUInteger)f.division;
    NSMutableDictionary<NSNumber *, AVMusicTrack *> *tracks = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, ApxMusicEntry *> *on = [NSMutableDictionary dictionary];  // the notes that have no end so far, by track, channel and key
    double shift = 0;
    uint32_t last = 0;
    double end = 0;
    for (size_t i = 0; i < f.count; i++) @autoreleasepool {
      const ApxMidiEvent *e = f.events + i;
      if (e->track != last) {
        if (f.format == 2) shift = end;  // songs of their own: one after the other
        last = e->track;
      }
      double beat = e->tick * scale + shift;
      end = MAX(end, beat);
      int channel = e->status & 15;
      NSNumber *name = @((uint64_t)e->track << 5 | (options & AVMusicSequenceLoadSMF_ChannelsToTracks && e->status < 0xf0 ? 16 + channel : 0));
      AVMusicTrack *(^track)(void) = ^{
        AVMusicTrack *t = tracks[name];
        if (!t) {
          tracks[name] = t = [[AVMusicTrack alloc] _initApxOf:self tempo:NO];
          t->_resolution = self->_tempo->_resolution;
          [self->_all addObject:t];
        }
        return t;
      };
      NSNumber *key = @((uint64_t)e->track << 16 | (uint64_t)channel << 8 | e->a);
      switch (e->status < 0xf0 ? e->status & 0xf0 : e->status) {
        case 0x80: case 0x90: {
          ApxMusicEntry *open = on[key];
          if (open) ((AVMIDINoteEvent *)open->_event).duration = beat - open->_beat;
          [on removeObjectForKey:key];
          if ((e->status & 0xf0) == 0x80 || !e->b) break;
          AVMusicTrack *t = track();
          [t _apxPut:[[AVMIDINoteEvent alloc] initWithChannel:(UInt32)channel key:e->a velocity:e->b duration:0] at:beat];
          on[key] = t->_entries.lastObject;
          break;
        }
        case 0xa0: [track() _apxPut:[[AVMIDIPolyPressureEvent alloc] initWithChannel:(UInt32)channel key:e->a pressure:e->b] at:beat]; break;
        case 0xb0: [track() _apxPut:[[AVMIDIControlChangeEvent alloc] initWithChannel:(UInt32)channel messageType:e->a value:e->b] at:beat]; break;
        case 0xc0: [track() _apxPut:[[AVMIDIProgramChangeEvent alloc] initWithChannel:(UInt32)channel programNumber:e->a] at:beat]; break;
        case 0xd0: [track() _apxPut:[[AVMIDIChannelPressureEvent alloc] initWithChannel:(UInt32)channel pressure:e->a] at:beat]; break;
        case 0xe0: [track() _apxPut:[[AVMIDIPitchBendEvent alloc] initWithChannel:(UInt32)channel value:(UInt32)(e->b << 7 | e->a)] at:beat]; break;
        case 0xf0: case 0xf7: {
          AVMIDISysexEvent *x = [[AVMIDISysexEvent alloc] initWithData:[NSData dataWithBytes:e->data length:e->size]];
          x->_escape = e->status == 0xf7;
          [track() _apxPut:x at:beat];
          break;
        }
        default: {
          NSData *d = [NSData dataWithBytes:e->data length:e->size];
          if (e->a == AVMIDIMetaEventTypeEndOfTrack) {
            AVMusicTrack *t = tracks[name];
            if (t) t->_wish = MAX(t->_wish, beat);
          } else if (e->a == AVMIDIMetaEventTypeTempo) {
            uint32_t us = e->size >= 3 ? (uint32_t)e->data[0] << 16 | (uint32_t)e->data[1] << 8 | e->data[2] : 0;
            if (us && f.division) [_tempo _apxPut:[[AVExtendedTempoEvent alloc] initWithTempo:6e7 / us] at:beat];
          } else if (e->a == AVMIDIMetaEventTypeSmpteOffset || e->a == AVMIDIMetaEventTypeTimeSignature || e->a == AVMIDIMetaEventTypeKeySignature) {
            [_tempo _apxPut:[[AVMIDIMetaEvent alloc] initWithType:e->a data:d] at:beat];
          } else {
            NSString *text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
            if (e->a == AVMIDIMetaEventTypeTrackName && !_title) _title = text;
            if (e->a == AVMIDIMetaEventTypeCopyright && !_copyright) _copyright = text;
            // UNDOCUMENTED: where the texts of a first track without notes go. It is a track like any other here.
            [track() _apxPut:[[AVMIDIMetaEvent alloc] initWithType:e->a data:d] at:beat];
          }
        }
      }
    }
    // A note that nothing ends lasts as long as its track.
    for (ApxMusicEntry *open in on.allValues) ((AVMIDINoteEvent *)open->_event).duration = MAX(0, end - open->_beat);
  } @finally {
    ApxMidiEnd(&f);
    ApxAudioUnlock();
  }
  return YES;
}
- (NSDictionary *)userInfo {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  all[AVAudioSequencerInfoDictionaryKeyTitle] = _title;
  all[AVAudioSequencerInfoDictionaryKeyCopyright] = _copyright;
  LOCKED {
    double end = 0;
    for (AVMusicTrack *t in _all) end = MAX(end, t._apxLength);
    for (ApxMusicEntry *e in _tempo->_entries)
      if ([e->_event isKindOfClass:AVExtendedTempoEvent.class]) {
        all[AVAudioSequencerInfoDictionaryKeyTempo] = @(((AVExtendedTempoEvent *)e->_event).tempo);
        break;
      }
    all[AVAudioSequencerInfoDictionaryKeyApproximateDurationInSeconds] = @(walk(_tempo, &end, 0));
  } UNLOCK
  return all;
}
static void number(NSMutableData *to, uint32_t v, int bytes) {
  while (bytes--) {
    uint8_t c = (uint8_t)(v >> 8 * bytes);
    [to appendBytes:&c length:1];
  }
}
static void variable(NSMutableData *to, uint32_t v) {
  for (int s = 21; s > 0; s -= 7) if (v >> s) number(to, (v >> s & 0x7f) | 0x80, 1);
  number(to, v & 0x7f, 1);
}
static NSData *chunk(AVMusicTrack *track, NSUInteger resolution) {
  NSMutableArray<ApxWritten *> *all = [NSMutableArray array];
  void (^put)(double, uint32_t, NSData *) = ^(double beat, uint32_t rank, NSData *bytes) {
    ApxWritten *w = [ApxWritten new];
    w->_tick = (uint32_t)MIN(0x0fffffff, llround(MIN(1e9, beat) * (double)resolution));
    w->_rank = rank;
    w->_bytes = bytes;
    [all addObject:w];
  };
  NSData *(^three)(uint32_t, uint32_t, uint32_t, int) = ^NSData *(uint32_t status, uint32_t a, uint32_t b, int n) {
    uint8_t m[3] = {(uint8_t)status, a & 0x7f, b & 0x7f};
    return [NSData dataWithBytes:m length:(NSUInteger)n];
  };
  NSData *(^meta)(uint32_t, NSData *) = ^NSData *(uint32_t type, NSData *data) {
    NSMutableData *d = [NSMutableData data];
    number(d, 0xff00 | (type & 0x7f), 2);
    variable(d, (uint32_t)MIN(data.length, 0x0fffffff));
    [d appendData:data];
    return d;
  };
  for (ApxMusicEntry *e in track->_entries) {
    AVMusicEvent *v = e->_event;
    UInt32 c = [v respondsToSelector:@selector(channel)] ? ((AVMIDIChannelEvent *)v).channel & 15 : 0;
    if ([v isKindOfClass:AVMIDINoteEvent.class]) {
      AVMIDINoteEvent *n = (AVMIDINoteEvent *)v;
      put(e->_beat, 2, three(0x90 | c, n.key, MAX(1u, n.velocity), 3));
      put(e->_beat + MAX(1.0 / resolution, n.duration), 0, three(0x80 | c, n.key, 0, 3));
    } else if ([v isKindOfClass:AVMIDIControlChangeEvent.class]) {
      put(e->_beat, 1, three(0xb0 | c, (UInt32)((AVMIDIControlChangeEvent *)v).messageType, ((AVMIDIControlChangeEvent *)v).value, 3));
    } else if ([v isKindOfClass:AVMIDIPolyPressureEvent.class]) {
      put(e->_beat, 2, three(0xa0 | c, ((AVMIDIPolyPressureEvent *)v).key, ((AVMIDIPolyPressureEvent *)v).pressure, 3));
    } else if ([v isKindOfClass:AVMIDIProgramChangeEvent.class]) {
      put(e->_beat, 1, three(0xc0 | c, ((AVMIDIProgramChangeEvent *)v).programNumber, 0, 2));
    } else if ([v isKindOfClass:AVMIDIChannelPressureEvent.class]) {
      put(e->_beat, 2, three(0xd0 | c, ((AVMIDIChannelPressureEvent *)v).pressure, 0, 2));
    } else if ([v isKindOfClass:AVMIDIPitchBendEvent.class]) {
      put(e->_beat, 1, three(0xe0 | c, ((AVMIDIPitchBendEvent *)v).value, ((AVMIDIPitchBendEvent *)v).value >> 7, 3));
    } else if ([v isKindOfClass:AVMIDISysexEvent.class]) {
      NSMutableData *d = [NSMutableData data];
      NSData *own = ((AVMIDISysexEvent *)v)->_data;
      number(d, ((AVMIDISysexEvent *)v)->_escape ? 0xf7 : 0xf0, 1);
      variable(d, (uint32_t)MIN(own.length, 0x0fffffff));
      [d appendData:own];
      put(e->_beat, 1, d);
    } else if ([v isKindOfClass:AVMIDIMetaEvent.class]) {
      if (((AVMIDIMetaEvent *)v).type != AVMIDIMetaEventTypeEndOfTrack) put(e->_beat, 1, meta((uint32_t)((AVMIDIMetaEvent *)v).type, ((AVMIDIMetaEvent *)v)->_data));
    } else if ([v isKindOfClass:AVExtendedTempoEvent.class]) {
      NSMutableData *d = [NSMutableData data];
      number(d, (uint32_t)MAX(1, MIN(0xffffff, 6e7 / ((AVExtendedTempoEvent *)v).tempo)), 3);
      put(e->_beat, 1, meta(AVMIDIMetaEventTypeTempo, d));
    }  // the others are no MIDI
  }
  put(track._apxLength, 3, meta(AVMIDIMetaEventTypeEndOfTrack, [NSData data]));
  [all sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(ApxWritten *a, ApxWritten *b) {
    uint64_t x = (uint64_t)a->_tick << 2 | a->_rank, y = (uint64_t)b->_tick << 2 | b->_rank;
    return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
  }];
  NSMutableData *body = [NSMutableData data];
  uint32_t at = 0;
  for (ApxWritten *w in all) {
    if (w->_rank == 3 && w != all.lastObject) continue;
    variable(body, w->_tick - at);
    at = w->_tick;
    [body appendData:w->_bytes];
  }
  if (all.lastObject->_rank != 3) {
    variable(body, 0);
    [body appendData:meta(AVMIDIMetaEventTypeEndOfTrack, [NSData data])];
  }
  NSMutableData *out = [NSMutableData dataWithBytes:"MTrk" length:4];
  number(out, (uint32_t)body.length, 4);
  [out appendData:body];
  return out;
}
- (NSData *)dataWithSMPTEResolution:(NSInteger)resolution error:(NSError **)error {
  if (resolution < 0 || resolution > 0x7fff) {
    apx_gap("AVAudioSequencer: a file whose time is by the clock and not by the beat");
    if (error) *error = wrong(kAudio_ParamError, @"Only files that count beats can be written.");
    return nil;
  }
  LOCKED {
    NSUInteger ticks = resolution ? (NSUInteger)resolution : MIN(0x7fff, _tempo->_resolution);
    NSMutableData *out = [NSMutableData dataWithBytes:"MThd" length:4];
    number(out, 6, 4);
    number(out, 1, 2);
    number(out, (uint32_t)MIN(0xffff, _all.count + 1), 2);
    number(out, (uint32_t)ticks, 2);
    [out appendData:chunk(_tempo, ticks)];
    for (NSUInteger i = 0; i < _all.count && i < 0xfffe; i++) [out appendData:chunk(_all[i], ticks)];
    return out;
  } UNLOCK
}
- (BOOL)writeToURL:(NSURL *)url SMPTEResolution:(NSInteger)resolution replaceExisting:(BOOL)replace error:(NSError **)error {
  NSData *data = [self dataWithSMPTEResolution:resolution error:error];
  return data && [data writeToURL:url options:NSDataWritingAtomic | (replace ? 0 : NSDataWritingWithoutOverwriting) error:error];
}

// ---- Playing ----
- (AVAudioUnitMIDIInstrument *)_apxUnitOf:(AVMusicTrack *)t {
  AVAudioEngine *engine = _engine;
  AVAudioUnit *own = t.destinationAudioUnit;
  if (own) return own.engine == engine && [own isKindOfClass:AVAudioUnitMIDIInstrument.class] ? (AVAudioUnitMIDIInstrument *)own : nil;
  for (AVAudioNode *n in engine.attachedNodes) if ([n isKindOfClass:AVAudioUnitMIDIInstrument.class]) return (AVAudioUnitMIDIInstrument *)n;  // UNDOCUMENTED: who plays what has no destination
  return nil;
}
- (void)_apxSend:(AVMusicEvent *)v of:(AVMusicTrack *)t beat:(double)beat own:(double)own after:(double)seconds tempi:(NSData *)tempi {
  AVAudioUnitMIDIInstrument *unit = [self _apxUnitOf:t];
  UInt32 c = [v respondsToSelector:@selector(channel)] ? ((AVMIDIChannelEvent *)v).channel & 15 : 0;
#define SEND(...) [unit _apxSend:(ApxMidiMessage){__VA_ARGS__} after:seconds]
  if ([v isKindOfClass:AVMIDIControlChangeEvent.class]) return SEND(0xb0 | c, (uint8_t)((AVMIDIControlChangeEvent *)v).messageType, (uint8_t)((AVMIDIControlChangeEvent *)v).value);
  if ([v isKindOfClass:AVMIDIProgramChangeEvent.class]) return SEND(0xc0 | c, (uint8_t)((AVMIDIProgramChangeEvent *)v).programNumber, 0);
  if ([v isKindOfClass:AVMIDIPitchBendEvent.class]) return SEND(0xe0 | c, ((AVMIDIPitchBendEvent *)v).value & 0x7f, ((AVMIDIPitchBendEvent *)v).value >> 7 & 0x7f);
  if ([v isKindOfClass:AVMusicUserEvent.class]) {
    AVAudioSequencerUserCallback callback = _callback;
    NSData *data = ((AVMusicUserEvent *)v)->_data;
    if (callback) ApxAudioCall(^{ callback(t, data, own); });
    return;
  }
  if ([v isKindOfClass:AVParameterEvent.class] || [v isKindOfClass:AVAUPresetEvent.class]) return apx_gap("AVAudioSequencer: events that set an audio unit's parameters or presets");
  double key = 0, velocity = 0, duration = 0;
  if ([v isKindOfClass:AVMIDINoteEvent.class]) {
    AVMIDINoteEvent *n = (AVMIDINoteEvent *)v;
    key = n.key, velocity = n.velocity, duration = n.duration;
  } else if ([v isKindOfClass:AVExtendedNoteOnEvent.class]) {
    AVExtendedNoteOnEvent *n = (AVExtendedNoteOnEvent *)v;  // its fraction of a key is not played
    key = roundf(n.midiNote), velocity = roundf(n.velocity), duration = n.duration;
    c = n.groupID & 15;
  } else {
    return;
  }
  if (!unit || !(velocity >= 1) || !(key >= 0 && key <= 127)) return;
  SEND(0x90 | c, (uint8_t)key, (uint8_t)MIN(127, velocity));
  ApxHeldNote *h = [ApxHeldNote new];
  h->_start = beat;
  h->_end = beat + (duration > 0 && isfinite(duration) ? duration : 0);
  if (h->_end == beat) h->_end = beatAt(tempi, secondsAt(tempi, beat) + 0.01);  // a hit without a length would end before it is heard
  h->_unit = unit;
  h->_channel = (uint8_t)c;
  h->_key = (uint8_t)key;
  [_held addObject:h];
}
// What was set before the place where it begins: only the last of each kind counts, however many there were.
- (void)_apxChase:(AVMusicTrack *)t until:(NSUInteger)n {
  AVAudioUnitMIDIInstrument *unit = [self _apxUnitOf:t];
  if (!unit || !n) return;
  enum { NONE = -1, PARAMETERS = 3, SELECT = 0x3fff };  // the registered parameters that an instrument knows: bend range and tunings
  typedef struct { int controls[128], program, bend, parameter, values[PARAMETERS][2]; BOOL cleared; } State;
  NSMutableData *room = [NSMutableData dataWithLength:16 * sizeof(State)];
  State *all = room.mutableBytes;
  memset(all, 0xff, room.length);
  for (int c = 0; c < 16; c++) all[c].cleared = NO;
  for (NSUInteger i = 0; i < n; i++) {
    AVMusicEvent *v = t->_entries[i]->_event;
    if (![v isKindOfClass:AVMIDIChannelEvent.class]) continue;
    State *s = all + (((AVMIDIChannelEvent *)v).channel & 15);
    if ([v isKindOfClass:AVMIDIProgramChangeEvent.class]) s->program = ((AVMIDIProgramChangeEvent *)v).programNumber & 0x7f;
    if ([v isKindOfClass:AVMIDIPitchBendEvent.class]) s->bend = ((AVMIDIPitchBendEvent *)v).value & 0x3fff;
    if (![v isKindOfClass:AVMIDIControlChangeEvent.class]) continue;
    int k = (int)((AVMIDIControlChangeEvent *)v).messageType & 0x7f, value = ((AVMIDIControlChangeEvent *)v).value & 0x7f;
    if (k == 121) {  // back to how they were, but for what names a sound and a place
      for (int j = 1; j < 120; j++) if (j != 7 && j != 10 && j != 32) s->controls[j] = NONE;
      s->bend = s->parameter = NONE;
      s->cleared = YES;
    } else if (k == 98 || k == 99) {
      s->parameter = NONE;
    } else if (k == 100 || k == 101) {
      int before = s->parameter < 0 ? SELECT : s->parameter;
      s->parameter = k == 100 ? (before & 0x3f80) | value : (before & 0x7f) | value << 7;
    } else if (k == 6 || k == 38) {
      if (s->parameter >= 0 && s->parameter < PARAMETERS) s->values[s->parameter][k == 38] = value;
    } else if (k < 120) {
      s->controls[k] = value;
    }
  }
  for (int c = 0; c < 16; c++) {
    const State *s = all + c;
    void (^send)(int, int, int) = ^(int status, int a, int b) { [unit _apxSend:(ApxMidiMessage){(uint8_t)(status | c), (uint8_t)a, (uint8_t)b} after:0]; };
    if (s->cleared) send(0xb0, 121, 0);
    for (int k = 0; k < 120; k++) if (s->controls[k] >= 0) send(0xb0, k, s->controls[k]);
    if (s->program >= 0) send(0xc0, s->program, 0);
    if (s->bend >= 0) send(0xe0, s->bend & 0x7f, s->bend >> 7);
    for (int p = 0; p < PARAMETERS; p++) {
      if (s->values[p][0] < 0 && s->values[p][1] < 0) continue;
      send(0xb0, 101, 0), send(0xb0, 100, p);
      for (int k = 0; k < 2; k++) if (s->values[p][k] >= 0) send(0xb0, k ? 38 : 6, s->values[p][k]);
    }
    if (s->parameter >= 0) send(0xb0, 101, s->parameter >> 7), send(0xb0, 100, s->parameter & 0x7f);
  }
}
// What of the track is played from one beat of the sequence until another, with its loop.
- (void)_apxPlay:(AVMusicTrack *)t from:(double)from until:(double)until after:(double (^)(double))after tempi:(NSData *)tempi {
  AVBeatRange loop = t.loopRange;
  BOOL loops = t->_loopingEnabled && loop.length > 1e-3;
  double times = t->_loops == AVMusicTrackLoopCountForever ? INFINITY : (double)t->_loops, u = from - t.offsetTime, stop = until - t.offsetTime;
  for (int turns = 0; u < stop && turns < 10000; turns++) {
    double place = u, next = stop;  // in the track, and until where it goes on without a jump
    if (loops) {
      double first = loop.start + loop.length, more = (times - 1) * loop.length;
      if (u < first) {
        if (times > 1) next = MIN(stop, first);
      } else if (u < first + more) {
        double k = floor((u - loop.start) / loop.length + 1e-9);
        place = MAX(loop.start, u - k * loop.length);
        next = MIN(stop, loop.start + (k + 1) * loop.length);
      } else {
        place = u - more;
      }
      if (!(next > u)) next = nextafter(u + 1e-9, INFINITY);
    }
    for (NSUInteger i = [t _apxFirstFrom:place - 1e-9]; i < t->_entries.count; i++) {
      ApxMusicEntry *e = t->_entries[i];
      if (e->_beat >= place + (next - u) - 1e-9) break;
      double beat = u + (e->_beat - place) + t.offsetTime;
      [self _apxSend:e->_event of:t beat:beat own:e->_beat after:after(beat) tempi:tempi];
    }
    u = next;
  }
}
- (void)_apxAdvance:(double)seconds host:(uint64_t)host {
  if (!_playing) return;
  double begin = _seconds, end = begin + seconds * _rate, from = _beats;
  NSData *tempi = tempiOf(_tempo);
  double until = beatAt(tempi, end);
  double rate = _rate;
  double (^after)(double) = ^(double beat) { return MAX(0, (secondsAt(tempi, beat) - begin) / rate); };
  if (_chase) {  // the programs and controllers that were set before the place where it begins
    _chase = NO;
    for (AVMusicTrack *t in _all) {
      [self _apxChase:t until:[t _apxFirstFrom:from - t.offsetTime]];
    }
  }
  BOOL solo = NO;
  for (AVMusicTrack *t in _all) solo |= t.soloed;
  for (AVMusicTrack *t in _all) if (!t.muted && (!solo || t.soloed)) [self _apxPlay:t from:from until:until after:after tempi:tempi];
  NSMutableArray *rest = [NSMutableArray array];
  for (ApxHeldNote *h in _held) {
    if (h->_end >= until) [rest addObject:h];
    else {  // one that ends where the next one of its key begins ends first, but never before it began
      double ends = after(h->_end);
      [h->_unit _apxSend:(ApxMidiMessage){0x80 | h->_channel, h->_key, 0} after:MAX(MIN(after(h->_start), ends), ends - 1e-7)];
    }
  }
  _held = rest;
  _host = host;
  _hostSeconds = begin;
  _seconds = end;
  _beats = until;
}
- (void)_apxLetGo {
  for (ApxHeldNote *h in _held) [h->_unit _apxSend:(ApxMidiMessage){0x80 | h->_channel, h->_key, 0} after:0];
  [_held removeAllObjects];
}
- (void)prepareToPlay {}  // there is nothing that takes time
- (BOOL)startAndReturnError:(NSError **)error {
  LOCKED {
    AVAudioEngine *engine = _engine;
    if (!engine) {
      if (error) *error = wrong(kAudio_ParamError, @"A sequencer without an engine cannot play.");
      return NO;
    }
    if (_playing) return YES;
    _playing = _chase = YES;  // UNDOCUMENTED: what happens when the engine does not run. Here the sequence begins with it.
    _startBeats = _beats;
    _host = 0;
  } UNLOCK
  return YES;
}
- (void)stop {
  LOCKED {
    _playing = NO;
    _host = 0;
    [self _apxLetGo];
  } UNLOCK
}
- (BOOL)isPlaying { LOCKED { return _playing; } UNLOCK }
- (float)rate { return _rate; }
- (void)setRate:(float)rate {
  if (!(rate > 0) || !isfinite(rate)) return;
  LOCKED { _rate = rate; } UNLOCK
}
- (NSTimeInterval)currentPositionInSeconds { LOCKED { return _seconds; } UNLOCK }
- (NSTimeInterval)currentPositionInBeats { LOCKED { return _beats; } UNLOCK }
- (void)setCurrentPositionInBeats:(NSTimeInterval)beats {
  if (!(beats >= 0) || !isfinite(beats)) return;
  LOCKED {
    [self _apxLetGo];
    _beats = _startBeats = beats;
    _seconds = beats > 0 ? walk(_tempo, &beats, 0) : 0;
    _chase = YES;
    _host = 0;
  } UNLOCK
}
- (void)setCurrentPositionInSeconds:(NSTimeInterval)seconds { if (seconds >= 0 && isfinite(seconds)) self.currentPositionInBeats = [self beatsForSeconds:seconds]; }
- (UInt64)hostTimeForBeats:(AVMusicTimeStamp)beats error:(NSError **)error {
  LOCKED {
    if (!_playing || !_host || beats < _startBeats) {
      if (error) *error = wrong(kAudio_ParamError, @"The sequence does not play, or began behind this beat.");
      return 0;
    }
    double at = beats > 0 ? walk(_tempo, &beats, 0) : 0;
    return (UInt64)((int64_t)_host + llround((at - _hostSeconds) / _rate * 1e9));
  } UNLOCK
}
- (AVMusicTimeStamp)beatsForHostTime:(UInt64)host error:(NSError **)error {
  LOCKED {
    double at = _playing && _host ? _hostSeconds + (double)(int64_t)(host - _host) * 1e-9 * _rate : -1;
    if (at >= 0) at = at > 0 ? walk(_tempo, NULL, at) : 0;
    if (at < _startBeats) {
      if (error) *error = wrong(kAudio_ParamError, @"The sequence does not play, or did not at this time.");
      return 0;
    }
    return at;
  } UNLOCK
}
@end

// ---- A player that has its engine and its instrument ----
@implementation AVMIDIPlayer {
  AVAudioEngine *_engine;
  AVAudioSequencer *_sequencer;
  AVAudioUnitMIDIInstrument *_unit;
  AVMIDIPlayerCompletionHandler _handler;
  NSTimer *_timer;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url soundBankURL:(NSURL *)bank error:(NSError **)error {
  NSData *data = url ? [NSData dataWithContentsOfURL:url options:0 error:error] : nil;
  return data ? [self initWithData:data soundBankURL:bank error:error] : nil;
}
- (instancetype)initWithData:(NSData *)data soundBankURL:(NSURL *)bank error:(NSError **)error {
  if (!(self = [super init])) return nil;
  _engine = [AVAudioEngine new];
  _unit = [AVAudioUnitMIDIInstrument new];
  if (bank && ![_unit _apxBank:bank error:error]) return nil;
  [_engine attachNode:_unit];
  [_engine connect:_unit to:_engine.mainMixerNode format:nil];
  _sequencer = [[AVAudioSequencer alloc] initWithAudioEngine:_engine];
  if (![_sequencer loadFromData:data options:0 error:error]) return nil;
  for (AVMusicTrack *t in _sequencer.tracks) _duration = MAX(_duration, t.lengthInSeconds);
  return self;
}
- (void)dealloc {
  [_timer invalidate];
  [_engine stop];
}
- (void)prepareToPlay {}
- (BOOL)isPlaying { @synchronized(self) { return _timer != nil; } }
- (void)play:(AVMIDIPlayerCompletionHandler)handler {
  @synchronized(self) {
    if (_timer) return;
    if (_sequencer.currentPositionInSeconds >= _duration) _sequencer.currentPositionInSeconds = 0;
    if (![_engine startAndReturnError:NULL]) return;
    [_sequencer startAndReturnError:NULL];
    _handler = [handler copy];
    __weak AVMIDIPlayer *weak = self;
    _timer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *t) { [weak _apxLook]; }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
  }
}
- (void)_apxLook { if (_sequencer.currentPositionInSeconds >= _duration) [self _apxEnd]; }
// UNDOCUMENTED: on which thread the handler runs, and that `stop` calls it as well.
- (void)_apxEnd {
  AVMIDIPlayerCompletionHandler handler;
  @synchronized(self) {
    if (!_timer) return;
    [_timer invalidate];
    _timer = nil;
    handler = _handler;
    _handler = nil;
    [_sequencer stop];
    [_engine pause];
  }
  if (handler) ApxAudioCall(handler);
}
- (void)stop { [self _apxEnd]; }
- (float)rate { return _sequencer.rate; }
- (void)setRate:(float)rate { _sequencer.rate = rate; }
- (NSTimeInterval)currentPosition { return MIN(_duration, _sequencer.currentPositionInSeconds); }
- (void)setCurrentPosition:(NSTimeInterval)v { _sequencer.currentPositionInSeconds = v; }
@end
