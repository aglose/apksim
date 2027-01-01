// What a music track holds, and the track itself.
#import "Sequencer.h"
#include <math.h>

@implementation AVMusicEvent
- (id)_apxCopy { return self; }
@end
#define COPY(cls, fields) \
  - (id)_apxCopy { \
    cls *c = [cls new]; \
    fields; \
    return c; \
  }
@implementation AVMIDINoteEvent
- (instancetype)initWithChannel:(UInt32)channel key:(UInt32)key velocity:(UInt32)velocity duration:(AVMusicTimeStamp)duration {
  if ((self = [super init])) {
    _channel = channel;
    _key = key;
    _velocity = velocity;
    _duration = duration;
  }
  return self;
}
COPY(AVMIDINoteEvent, c->_channel = _channel; c->_key = _key; c->_velocity = _velocity; c->_duration = _duration)
@end
@implementation AVMIDIChannelEvent
@end
@implementation AVMIDIControlChangeEvent
- (instancetype)initWithChannel:(UInt32)channel messageType:(AVMIDIControlChangeMessageType)type value:(UInt32)value {
  if ((self = [super init])) {
    self.channel = channel;
    _messageType = type;
    _value = value;
  }
  return self;
}
COPY(AVMIDIControlChangeEvent, c.channel = self.channel; c->_messageType = _messageType; c->_value = _value)
@end
@implementation AVMIDIPolyPressureEvent
- (instancetype)initWithChannel:(UInt32)channel key:(UInt32)key pressure:(UInt32)pressure {
  if ((self = [super init])) {
    self.channel = channel;
    _key = key;
    _pressure = pressure;
  }
  return self;
}
COPY(AVMIDIPolyPressureEvent, c.channel = self.channel; c->_key = _key; c->_pressure = _pressure)
@end
@implementation AVMIDIProgramChangeEvent
- (instancetype)initWithChannel:(UInt32)channel programNumber:(UInt32)number {
  if ((self = [super init])) {
    self.channel = channel;
    _programNumber = number;
  }
  return self;
}
COPY(AVMIDIProgramChangeEvent, c.channel = self.channel; c->_programNumber = _programNumber)
@end
@implementation AVMIDIChannelPressureEvent
- (instancetype)initWithChannel:(UInt32)channel pressure:(UInt32)pressure {
  if ((self = [super init])) {
    self.channel = channel;
    _pressure = pressure;
  }
  return self;
}
COPY(AVMIDIChannelPressureEvent, c.channel = self.channel; c->_pressure = _pressure)
@end
@implementation AVMIDIPitchBendEvent
- (instancetype)initWithChannel:(UInt32)channel value:(UInt32)value {
  if ((self = [super init])) {
    self.channel = channel;
    _value = value;
  }
  return self;
}
COPY(AVMIDIPitchBendEvent, c.channel = self.channel; c->_value = _value)
@end
@implementation AVMIDISysexEvent
- (instancetype)initWithData:(NSData *)data {
  if ((self = [super init])) _data = [data copy];
  return self;
}
- (UInt32)sizeInBytes { return (UInt32)_data.length; }
@end
@implementation AVMIDIMetaEvent
- (instancetype)initWithType:(AVMIDIMetaEventType)type data:(NSData *)data {
  if ((self = [super init])) {
    _type = type;
    _data = [data copy];
  }
  return self;
}
@end
@implementation AVMusicUserEvent
- (instancetype)initWithData:(NSData *)data {
  if ((self = [super init])) _data = [data copy];
  return self;
}
- (UInt32)sizeInBytes { return (UInt32)_data.length; }
@end
const UInt32 AVExtendedNoteOnEventDefaultInstrument = 0xffffffff;  // UNDOCUMENTED
@implementation AVExtendedNoteOnEvent
- (instancetype)initWithMIDINote:(float)note velocity:(float)velocity groupID:(UInt32)group duration:(AVMusicTimeStamp)duration {
  return [self initWithMIDINote:note velocity:velocity instrumentID:AVExtendedNoteOnEventDefaultInstrument groupID:group duration:duration];
}
- (instancetype)initWithMIDINote:(float)note velocity:(float)velocity instrumentID:(UInt32)instrument groupID:(UInt32)group duration:(AVMusicTimeStamp)duration {
  if ((self = [super init])) {
    _midiNote = note;
    _velocity = velocity;
    _instrumentID = instrument;
    _groupID = group;
    _duration = duration;
  }
  return self;
}
COPY(AVExtendedNoteOnEvent, c->_midiNote = _midiNote; c->_velocity = _velocity; c->_instrumentID = _instrumentID; c->_groupID = _groupID; c->_duration = _duration)
@end
@implementation AVParameterEvent
- (instancetype)initWithParameterID:(UInt32)parameter scope:(UInt32)scope element:(UInt32)element value:(float)value {
  if ((self = [super init])) {
    _parameterID = parameter;
    _scope = scope;
    _element = element;
    _value = value;
  }
  return self;
}
COPY(AVParameterEvent, c->_parameterID = _parameterID; c->_scope = _scope; c->_element = _element; c->_value = _value)
@end
@implementation AVAUPresetEvent
- (instancetype)initWithScope:(UInt32)scope element:(UInt32)element dictionary:(NSDictionary *)preset {
  if ((self = [super init])) {
    _scope = scope;
    _element = element;
    _presetDictionary = [preset copy];
  }
  return self;
}
COPY(AVAUPresetEvent, c->_scope = _scope; c->_element = _element; c->_presetDictionary = _presetDictionary)
@end
@implementation AVExtendedTempoEvent
- (instancetype)initWithTempo:(double)tempo {
  if ((self = [super init])) _tempo = tempo;
  return self;
}
COPY(AVExtendedTempoEvent, c->_tempo = _tempo)
@end

@implementation ApxMusicEntry
@end

// ---- Tracks. ApxAudioLock guards them, as the engine reads them when it renders ----
#define LOCKED ApxAudioLock(); @try
#define UNLOCK @finally { ApxAudioUnlock(); }
static double endOf(AVBeatRange r) { return r.length >= DBL_MAX - r.start ? DBL_MAX : r.start + r.length; }
static double durationOf(AVMusicEvent *e) {
  double d = [e isKindOfClass:AVMIDINoteEvent.class] ? ((AVMIDINoteEvent *)e).duration : [e isKindOfClass:AVExtendedNoteOnEvent.class] ? ((AVExtendedNoteOnEvent *)e).duration : 0;
  return isfinite(d) ? MAX(0, d) : 0;
}
@implementation AVMusicTrack
- (instancetype)_initApxOf:(AVAudioSequencer *)sequencer tempo:(BOOL)tempo {
  if ((self = [super init])) {
    _sequencer = sequencer;
    _isTempo = tempo;
    _entries = [NSMutableArray array];
    _resolution = 480;
    _loops = 1;
    _loop = (AVBeatRange){0, -1};
  }
  return self;
}
- (NSUInteger)_apxFirstFrom:(double)beat {  // the index of the first one that is not before it
  NSUInteger low = 0, high = _entries.count;
  while (low < high) {
    NSUInteger mid = (low + high) / 2;
    if (_entries[mid]->_beat < beat) low = mid + 1;
    else high = mid;
  }
  return low;
}
- (void)_apxPut:(AVMusicEvent *)event at:(double)beat {  // behind the others of its time
  ApxMusicEntry *e = [ApxMusicEntry new];
  e->_beat = beat;
  e->_event = event;
  if (!_entries.count || _entries.lastObject->_beat <= beat) return [_entries addObject:e];
  [_entries insertObject:e atIndex:[self _apxFirstFrom:nextafter(beat, INFINITY)]];
}
- (void)_apxSort {
  [_entries sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(ApxMusicEntry *a, ApxMusicEntry *b) {
    return a->_beat < b->_beat ? NSOrderedAscending : a->_beat > b->_beat ? NSOrderedDescending : NSOrderedSame;
  }];
}
- (NSRange)_apxRange:(AVBeatRange)range {
  NSUInteger from = [self _apxFirstFrom:range.start], to = MAX(from, [self _apxFirstFrom:endOf(range)]);
  return NSMakeRange(from, to - from);
}
static BOOL isTempo(AVMusicEvent *e) { return [e isKindOfClass:AVExtendedTempoEvent.class]; }
static BOOL ofTempoTrack(AVMusicEvent *e) {
  if (isTempo(e)) return YES;
  if (![e isKindOfClass:AVMIDIMetaEvent.class]) return NO;
  AVMIDIMetaEventType t = ((AVMIDIMetaEvent *)e).type;
  return t == AVMIDIMetaEventTypeSmpteOffset || t == AVMIDIMetaEventTypeTimeSignature || t == AVMIDIMetaEventTypeKeySignature || t == AVMIDIMetaEventTypeTempo;
}
- (BOOL)_apxTakes:(AVMusicEvent *)e { return _isTempo ? ofTempoTrack(e) : _usesAutomatedParameters ? [e isKindOfClass:AVParameterEvent.class] : !isTempo(e) && ![e isKindOfClass:AVParameterEvent.class]; }
- (void)addEvent:(AVMusicEvent *)event atBeat:(AVMusicTimeStamp)beat {
  if (!event || !(beat >= 0) || !isfinite(beat)) [NSException raise:NSInvalidArgumentException format:@"An event needs a beat from 0 on."];
  LOCKED {
    if (![self _apxTakes:event]) [NSException raise:NSInvalidArgumentException format:@"A %@ does not go into this track.", event.class];  // UNDOCUMENTED: that it raises
    [self _apxPut:[event _apxCopy] at:beat];
  } UNLOCK
}
- (void)moveEventsInRange:(AVBeatRange)range byAmount:(AVMusicTimeStamp)amount {
  if (!isfinite(amount)) return;
  LOCKED {
    for (ApxMusicEntry *e in [_entries subarrayWithRange:[self _apxRange:range]]) e->_beat = MAX(0, e->_beat + amount);
    [self _apxSort];
  } UNLOCK
}
- (void)clearEventsInRange:(AVBeatRange)range { LOCKED { [_entries removeObjectsInRange:[self _apxRange:range]]; } UNLOCK }
- (void)cutEventsInRange:(AVBeatRange)range {
  LOCKED {
    NSRange cut = [self _apxRange:range];
    [_entries removeObjectsInRange:cut];
    for (NSUInteger i = cut.location; i < _entries.count; i++) _entries[i]->_beat -= range.length;
  } UNLOCK
}
- (void)_apxTake:(AVBeatRange)range from:(AVMusicTrack *)source at:(double)beat shift:(BOOL)shift {
  if (!source || !(beat >= 0) || !isfinite(beat)) return;
  LOCKED {
    NSArray<ApxMusicEntry *> *all = [source->_entries subarrayWithRange:[source _apxRange:range]];
    double length = range.length < DBL_MAX ? range.length : all.count ? all.lastObject->_beat + durationOf(all.lastObject->_event) - range.start : 0;
    NSMutableArray *copies = [NSMutableArray array];
    for (ApxMusicEntry *e in all) {
      ApxMusicEntry *c = [ApxMusicEntry new];
      c->_beat = e->_beat - range.start + beat;
      c->_event = [e->_event _apxCopy];
      [copies addObject:c];
    }
    if (shift) for (NSUInteger i = [self _apxFirstFrom:beat]; i < _entries.count; i++) _entries[i]->_beat += length;
    [_entries addObjectsFromArray:copies];
    [self _apxSort];
  } UNLOCK
}
- (void)copyEventsInRange:(AVBeatRange)range fromTrack:(AVMusicTrack *)source insertAtBeat:(AVMusicTimeStamp)beat { [self _apxTake:range from:source at:beat shift:YES]; }
- (void)copyAndMergeEventsInRange:(AVBeatRange)range fromTrack:(AVMusicTrack *)source mergeAtBeat:(AVMusicTimeStamp)beat { [self _apxTake:range from:source at:beat shift:NO]; }
- (void)enumerateEventsInRange:(AVBeatRange)range usingBlock:(NS_NOESCAPE AVMusicEventEnumerationBlock)block {
  NSArray<ApxMusicEntry *> *all;
  LOCKED { all = [_entries subarrayWithRange:[self _apxRange:range]]; } UNLOCK
  NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
  for (NSUInteger i = 0; i < all.count; i++) {
    double beat = all[i]->_beat;
    BOOL remove = NO;
    block(all[i]->_event, &beat, &remove);
    if (remove) [gone addIndex:i];
    LOCKED { if (beat != all[i]->_beat && beat >= 0 && isfinite(beat)) all[i]->_beat = beat; } UNLOCK
  }
  LOCKED {
    if (gone.count) {
      NSSet *set = [NSSet setWithArray:[all objectsAtIndexes:gone]];
      [_entries filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id e, id names) { return ![set containsObject:e]; }]];
    }
    [self _apxSort];
  } UNLOCK
}
- (double)_apxLength {
  double end = 0;
  for (ApxMusicEntry *e in _entries) end = MAX(end, e->_beat + durationOf(e->_event));
  return MAX(end, _wish);
}
- (AVMusicTimeStamp)lengthInBeats { LOCKED { return self._apxLength; } UNLOCK }
- (void)setLengthInBeats:(AVMusicTimeStamp)v { LOCKED { _wish = isfinite(v) ? MAX(0, v) : 0; } UNLOCK }
- (NSTimeInterval)lengthInSeconds { return [_sequencer secondsForBeats:self.lengthInBeats]; }
- (void)setLengthInSeconds:(NSTimeInterval)v { self.lengthInBeats = [_sequencer beatsForSeconds:v]; }
- (NSUInteger)timeResolution { return _resolution; }
- (AVBeatRange)loopRange { LOCKED { return _loop.length < 0 ? (AVBeatRange){0, self._apxLength} : _loop; } UNLOCK }  // UNDOCUMENTED: that it is all of the track at first
- (void)setLoopRange:(AVBeatRange)r {
  if (!(r.start >= 0) || !(r.length > 0)) return;
  LOCKED { _loop = r; } UNLOCK
}
- (BOOL)isLoopingEnabled { return _loopingEnabled; }
- (void)setLoopingEnabled:(BOOL)yes { LOCKED { _loopingEnabled = yes; } UNLOCK }
- (NSInteger)numberOfLoops { return _loops; }
- (void)setNumberOfLoops:(NSInteger)n { if (n == AVMusicTrackLoopCountForever || n > 0) _loops = n; }
- (void)setDestinationAudioUnit:(AVAudioUnit *)unit {
  if (_sequencer.playing) [NSException raise:NSInternalInconsistencyException format:@"The destination cannot change while the sequence plays."];  // UNDOCUMENTED: that it raises
  _destinationAudioUnit = unit;
}
- (void)setOffsetTime:(double)v { if (isfinite(v)) _offsetTime = v; }
@end
