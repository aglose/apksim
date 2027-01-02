#ifndef APX_AVFAUDIOMUSIC_H
#define APX_AVFAUDIOMUSIC_H
#import <AVFoundation/AVFAudio.h>
NS_ASSUME_NONNULL_BEGIN
// ---- Instruments ----
// A MIDI instrument plays tones that are made here; a sampler, the sounds that an app loads into it: SoundFont 2 files and sounds. DLS, EXS24 and aupreset
// files are not read. What other components of the system do (chosen by an AudioComponentDescription) is not here.
@interface AVAudioUnitMIDIInstrument : AVAudioUnit <AVAudioMixing>
- (instancetype)initWithAudioComponentDescription:(AudioComponentDescription)description;
@property float volume, pan;
- (void)startNote:(uint8_t)note withVelocity:(uint8_t)velocity onChannel:(uint8_t)channel;
- (void)stopNote:(uint8_t)note onChannel:(uint8_t)channel;
- (void)sendController:(uint8_t)controller withValue:(uint8_t)value onChannel:(uint8_t)channel;
- (void)sendPitchBend:(uint16_t)pitchbend onChannel:(uint8_t)channel;
- (void)sendPressure:(uint8_t)pressure onChannel:(uint8_t)channel;
- (void)sendPressureForKey:(uint8_t)key withValue:(uint8_t)value onChannel:(uint8_t)channel;
- (void)sendProgramChange:(uint8_t)program onChannel:(uint8_t)channel;
- (void)sendProgramChange:(uint8_t)program bankMSB:(uint8_t)bankMSB bankLSB:(uint8_t)bankLSB onChannel:(uint8_t)channel;
- (void)sendMIDIEvent:(uint8_t)midiStatus data1:(uint8_t)data1 data2:(uint8_t)data2;
- (void)sendMIDIEvent:(uint8_t)midiStatus data1:(uint8_t)data1;
- (void)sendMIDISysExEvent:(NSData *)midiData;
@end
@interface AVAudioUnitSampler : AVAudioUnitMIDIInstrument
- (BOOL)loadSoundBankInstrumentAtURL:(NSURL *)bankURL program:(uint8_t)program bankMSB:(uint8_t)bankMSB bankLSB:(uint8_t)bankLSB error:(NSError **)outError;
- (BOOL)loadInstrumentAtURL:(NSURL *)instrumentURL error:(NSError **)outError;
- (BOOL)loadAudioFilesAtURLs:(NSArray<NSURL *> *)audioFiles error:(NSError **)outError;
@property (nonatomic) float stereoPan;    // -100 to 100
@property (nonatomic) float overallGain;  // decibels, -90 to 12
@property (nonatomic) float masterGain;
@property (nonatomic) float globalTuning; // cents, -2400 to 2400
@end
@interface AVAudioUnitGenerator : AVAudioUnit <AVAudioMixing>  // there is none of the system's here: it is silent
- (instancetype)initWithAudioComponentDescription:(AudioComponentDescription)audioComponentDescription;
@property float volume, pan;
@property (nonatomic) BOOL bypass;
@end
#define kAUSampler_DefaultPercussionBankMSB 0x78
#define kAUSampler_DefaultMelodicBankMSB 0x79
#define kAUSampler_DefaultBankLSB 0x00

// The audio units that are installed: there are none.
FOUNDATION_EXPORT NSNotificationName const AVAudioUnitComponentManagerRegistrationsChangedNotification;
@interface AVAudioUnitComponent : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, readonly) NSString *name, *typeName, *localizedTypeName, *manufacturerName, *versionString;
@property (nonatomic, readonly) NSUInteger version;
@property (nonatomic, readonly) AudioComponentDescription audioComponentDescription;
@property (nonatomic, readonly) NSArray<NSString *> *allTagNames;
@property (nonatomic, readonly, getter=isSandboxSafe) BOOL sandboxSafe;
@property (nonatomic, readonly) BOOL hasMIDIInput, hasMIDIOutput;
@end
@interface AVAudioUnitComponentManager : NSObject
+ (instancetype)sharedAudioUnitComponentManager;
@property (nonatomic, readonly) NSArray<NSString *> *tagNames, *standardLocalizedTagNames;
- (NSArray<AVAudioUnitComponent *> *)componentsMatchingPredicate:(NSPredicate *)predicate;
- (NSArray<AVAudioUnitComponent *> *)componentsPassingTest:(BOOL (^)(AVAudioUnitComponent *comp, BOOL *stop))testHandler;
- (NSArray<AVAudioUnitComponent *> *)componentsMatchingDescription:(AudioComponentDescription)desc;
@end

// ---- Events ----
typedef Float64 AVMusicTimeStamp;
#define AVMusicTimeStampEndOfTrack DBL_MAX
typedef struct _AVBeatRange { AVMusicTimeStamp start, length; } AVBeatRange;
NS_INLINE AVBeatRange AVMakeBeatRange(AVMusicTimeStamp startBeat, AVMusicTimeStamp lengthInBeats) { return (AVBeatRange){startBeat, lengthInBeats}; }
typedef NS_ENUM(NSInteger, AVMusicTrackLoopCount) { AVMusicTrackLoopCountForever = -1 };
typedef NS_OPTIONS(NSUInteger, AVMusicSequenceLoadOptions) {
  AVMusicSequenceLoadSMF_PreserveTracks = 0,
  AVMusicSequenceLoadSMF_ChannelsToTracks = 1 << 0,
};
@interface AVMusicEvent : NSObject
@end
@interface AVMIDINoteEvent : AVMusicEvent
- (instancetype)initWithChannel:(UInt32)channel key:(UInt32)keyNum velocity:(UInt32)velocity duration:(AVMusicTimeStamp)duration;
@property UInt32 channel, key, velocity;
@property AVMusicTimeStamp duration;
@end
@interface AVMIDIChannelEvent : AVMusicEvent
@property UInt32 channel;
@end
typedef NS_ENUM(NSInteger, AVMIDIControlChangeMessageType) {  // the numbers of the controllers
  AVMIDIControlChangeMessageTypeBankSelect = 0, AVMIDIControlChangeMessageTypeModWheel = 1, AVMIDIControlChangeMessageTypeBreath = 2,
  AVMIDIControlChangeMessageTypeFoot = 4, AVMIDIControlChangeMessageTypePortamentoTime = 5, AVMIDIControlChangeMessageTypeDataEntry = 6,
  AVMIDIControlChangeMessageTypeVolume = 7, AVMIDIControlChangeMessageTypeBalance = 8, AVMIDIControlChangeMessageTypePan = 10,
  AVMIDIControlChangeMessageTypeExpression = 11, AVMIDIControlChangeMessageTypeSustain = 64, AVMIDIControlChangeMessageTypePortamento = 65,
  AVMIDIControlChangeMessageTypeSostenuto = 66, AVMIDIControlChangeMessageTypeSoft = 67, AVMIDIControlChangeMessageTypeLegatoPedal = 68,
  AVMIDIControlChangeMessageTypeHold2Pedal = 69, AVMIDIControlChangeMessageTypeFilterResonance = 71, AVMIDIControlChangeMessageTypeReleaseTime = 72,
  AVMIDIControlChangeMessageTypeAttackTime = 73, AVMIDIControlChangeMessageTypeBrightness = 74, AVMIDIControlChangeMessageTypeDecayTime = 75,
  AVMIDIControlChangeMessageTypeVibratoRate = 76, AVMIDIControlChangeMessageTypeVibratoDepth = 77, AVMIDIControlChangeMessageTypeVibratoDelay = 78,
  AVMIDIControlChangeMessageTypeReverbLevel = 91, AVMIDIControlChangeMessageTypeChorusLevel = 93, AVMIDIControlChangeMessageTypeRPN_LSB = 100,
  AVMIDIControlChangeMessageTypeRPN_MSB = 101, AVMIDIControlChangeMessageTypeAllSoundOff = 120, AVMIDIControlChangeMessageTypeResetAllControllers = 121,
  AVMIDIControlChangeMessageTypeAllNotesOff = 123, AVMIDIControlChangeMessageTypeOmniModeOff = 124, AVMIDIControlChangeMessageTypeOmniModeOn = 125,
  AVMIDIControlChangeMessageTypeMonoModeOn = 126, AVMIDIControlChangeMessageTypeMonoModeOff = 127,
} NS_SWIFT_NAME(AVMIDIControlChangeEvent.MessageType);
@interface AVMIDIControlChangeEvent : AVMIDIChannelEvent
- (instancetype)initWithChannel:(UInt32)channel messageType:(AVMIDIControlChangeMessageType)messageType value:(UInt32)value;
@property (readonly) AVMIDIControlChangeMessageType messageType;
@property (readonly) UInt32 value;
@end
@interface AVMIDIPolyPressureEvent : AVMIDIChannelEvent
- (instancetype)initWithChannel:(UInt32)channel key:(UInt32)key pressure:(UInt32)pressure;
@property UInt32 key, pressure;
@end
@interface AVMIDIProgramChangeEvent : AVMIDIChannelEvent
- (instancetype)initWithChannel:(UInt32)channel programNumber:(UInt32)programNumber;
@property UInt32 programNumber;
@end
@interface AVMIDIChannelPressureEvent : AVMIDIChannelEvent
- (instancetype)initWithChannel:(UInt32)channel pressure:(UInt32)pressure;
@property UInt32 pressure;
@end
@interface AVMIDIPitchBendEvent : AVMIDIChannelEvent
- (instancetype)initWithChannel:(UInt32)channel value:(UInt32)value;
@property UInt32 value;
@end
@interface AVMIDISysexEvent : AVMusicEvent
- (instancetype)initWithData:(NSData *)data;
@property (readonly) UInt32 sizeInBytes;
@end
typedef NS_ENUM(NSInteger, AVMIDIMetaEventType) {  // as files have them
  AVMIDIMetaEventTypeSequenceNumber = 0x00, AVMIDIMetaEventTypeText = 0x01, AVMIDIMetaEventTypeCopyright = 0x02, AVMIDIMetaEventTypeTrackName = 0x03,
  AVMIDIMetaEventTypeInstrument = 0x04, AVMIDIMetaEventTypeLyric = 0x05, AVMIDIMetaEventTypeMarker = 0x06, AVMIDIMetaEventTypeCuePoint = 0x07,
  AVMIDIMetaEventTypeMidiChannel = 0x20, AVMIDIMetaEventTypeMidiPort = 0x21, AVMIDIMetaEventTypeEndOfTrack = 0x2f, AVMIDIMetaEventTypeTempo = 0x51,
  AVMIDIMetaEventTypeSmpteOffset = 0x54, AVMIDIMetaEventTypeTimeSignature = 0x58, AVMIDIMetaEventTypeKeySignature = 0x59,
  AVMIDIMetaEventTypeProprietaryEvent = 0x7f,
} NS_SWIFT_NAME(AVMIDIMetaEvent.EventType);
@interface AVMIDIMetaEvent : AVMusicEvent
- (instancetype)initWithType:(AVMIDIMetaEventType)type data:(NSData *)data;
@property (readonly) AVMIDIMetaEventType type;
@end
@interface AVMusicUserEvent : AVMusicEvent
- (instancetype)initWithData:(NSData *)data;
@property (readonly) UInt32 sizeInBytes;
@end
FOUNDATION_EXPORT const UInt32 AVExtendedNoteOnEventDefaultInstrument;
@interface AVExtendedNoteOnEvent : AVMusicEvent
- (instancetype)initWithMIDINote:(float)midiNote velocity:(float)velocity groupID:(UInt32)groupID duration:(AVMusicTimeStamp)duration
    NS_SWIFT_NAME(init(midiNote:velocity:groupID:duration:));
- (instancetype)initWithMIDINote:(float)midiNote velocity:(float)velocity instrumentID:(UInt32)instrumentID groupID:(UInt32)groupID duration:(AVMusicTimeStamp)duration
    NS_SWIFT_NAME(init(midiNote:velocity:instrumentID:groupID:duration:));
@property float midiNote, velocity;
@property UInt32 instrumentID, groupID;
@property AVMusicTimeStamp duration;
@end
@interface AVParameterEvent : AVMusicEvent
- (instancetype)initWithParameterID:(UInt32)parameterID scope:(UInt32)scope element:(UInt32)element value:(float)value;
@property UInt32 parameterID, scope, element;
@property float value;
@end
@interface AVAUPresetEvent : AVMusicEvent
- (instancetype)initWithScope:(UInt32)scope element:(UInt32)element dictionary:(NSDictionary *)presetDictionary;
@property UInt32 scope, element;
@property (copy, readonly) NSDictionary *presetDictionary;
@end
@interface AVExtendedTempoEvent : AVMusicEvent
- (instancetype)initWithTempo:(double)tempo;
@property double tempo;
@end

// ---- Sequences ----
typedef void (^AVMusicEventEnumerationBlock)(AVMusicEvent *event, AVMusicTimeStamp *timeStamp, BOOL *removeEvent);
@interface AVMusicTrack : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, retain, nullable) AVAudioUnit *destinationAudioUnit;
@property (nonatomic) AVBeatRange loopRange;
@property (nonatomic, getter=isLoopingEnabled) BOOL loopingEnabled;
@property (nonatomic) NSInteger numberOfLoops;
@property (nonatomic) AVMusicTimeStamp offsetTime;
@property (nonatomic, getter=isMuted) BOOL muted;
@property (nonatomic, getter=isSoloed) BOOL soloed;
@property (nonatomic) AVMusicTimeStamp lengthInBeats;
@property (nonatomic) NSTimeInterval lengthInSeconds;
@property (nonatomic, readonly) NSUInteger timeResolution;
@property (readwrite) BOOL usesAutomatedParameters;
- (void)addEvent:(AVMusicEvent *)event atBeat:(AVMusicTimeStamp)beat NS_SWIFT_NAME(addEvent(_:at:));
- (void)moveEventsInRange:(AVBeatRange)range byAmount:(AVMusicTimeStamp)beatAmount NS_SWIFT_NAME(moveEvents(in:by:));
- (void)clearEventsInRange:(AVBeatRange)range NS_SWIFT_NAME(clearEvents(in:));
- (void)cutEventsInRange:(AVBeatRange)range NS_SWIFT_NAME(cutEvents(in:));
- (void)copyEventsInRange:(AVBeatRange)range fromTrack:(AVMusicTrack *)sourceTrack insertAtBeat:(AVMusicTimeStamp)insertStartBeat
    NS_SWIFT_NAME(copyEvents(in:from:insertAt:));
- (void)copyAndMergeEventsInRange:(AVBeatRange)range fromTrack:(AVMusicTrack *)sourceTrack mergeAtBeat:(AVMusicTimeStamp)mergeStartBeat
    NS_SWIFT_NAME(copyAndMergeEvents(in:from:mergeAt:));
- (void)enumerateEventsInRange:(AVBeatRange)range usingBlock:(NS_NOESCAPE AVMusicEventEnumerationBlock)block NS_SWIFT_NAME(enumerateEvents(in:using:));
@end
typedef NSString *AVAudioSequencerInfoDictionaryKey NS_TYPED_ENUM;
FOUNDATION_EXPORT AVAudioSequencerInfoDictionaryKey const AVAudioSequencerInfoDictionaryKeyTitle, AVAudioSequencerInfoDictionaryKeyCopyright,
    AVAudioSequencerInfoDictionaryKeyTempo, AVAudioSequencerInfoDictionaryKeyApproximateDurationInSeconds;
typedef void (^AVAudioSequencerUserCallback)(AVMusicTrack *track, NSData *userData, AVMusicTimeStamp timeStamp);
@interface AVAudioSequencer : NSObject
- (instancetype)init;  // it cannot play
- (instancetype)initWithAudioEngine:(AVAudioEngine *)engine;
- (BOOL)loadFromURL:(NSURL *)fileURL options:(AVMusicSequenceLoadOptions)options error:(NSError **)outError;
- (BOOL)loadFromData:(NSData *)data options:(AVMusicSequenceLoadOptions)options error:(NSError **)outError;
- (BOOL)writeToURL:(NSURL *)fileURL SMPTEResolution:(NSInteger)resolution replaceExisting:(BOOL)replace error:(NSError **)outError;
- (nullable NSData *)dataWithSMPTEResolution:(NSInteger)SMPTEResolution error:(NSError **)outError;
- (NSTimeInterval)secondsForBeats:(AVMusicTimeStamp)beats;
- (AVMusicTimeStamp)beatsForSeconds:(NSTimeInterval)seconds;
- (void)reverseEvents;
- (AVMusicTrack *)createAndAppendTrack;
- (BOOL)removeTrack:(AVMusicTrack *)track;
- (void)setUserCallback:(nullable AVAudioSequencerUserCallback)userCallback;
@property (nonatomic, readonly) NSArray<AVMusicTrack *> *tracks;
@property (nonatomic, readonly) AVMusicTrack *tempoTrack;
@property (nonatomic, readonly) NSDictionary<NSString *, id> *userInfo;
@property (nonatomic) NSTimeInterval currentPositionInSeconds;
@property (nonatomic) NSTimeInterval currentPositionInBeats;
@property (nonatomic, readonly, getter=isPlaying) BOOL playing;
@property (nonatomic) float rate;
- (UInt64)hostTimeForBeats:(AVMusicTimeStamp)inBeats error:(NSError **)outError;
- (AVMusicTimeStamp)beatsForHostTime:(UInt64)inHostTime error:(NSError **)outError;
- (void)prepareToPlay;
- (BOOL)startAndReturnError:(NSError **)outError;
- (void)stop;
@end
typedef void (^AVMIDIPlayerCompletionHandler)(void);
@interface AVMIDIPlayer : NSObject  // without a sound bank it plays tones that are made here
- (nullable instancetype)initWithContentsOfURL:(NSURL *)inURL soundBankURL:(nullable NSURL *)bankURL error:(NSError **)outError;
- (nullable instancetype)initWithData:(NSData *)data soundBankURL:(nullable NSURL *)bankURL error:(NSError **)outError;
- (void)prepareToPlay;
- (void)play:(nullable AVMIDIPlayerCompletionHandler)completionHandler;
- (void)stop;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, readonly, getter=isPlaying) BOOL playing;
@property (nonatomic) float rate;
@property (nonatomic) NSTimeInterval currentPosition;
@end
NS_ASSUME_NONNULL_END
#endif
