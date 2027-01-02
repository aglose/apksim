// Sound without a loudspeaker: players and speech take the time they would take, and tell their delegates so.
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import "ApxSystem_Private.h"
#import "AudioFile_Private.h"
#import "../AVFAudio/Session_Private.h"
#include <objc/message.h>

#define K(type, name) type const name = @ #name;
K(NSString *, AVFormatIDKey)
K(NSString *, AVSampleRateKey) K(NSString *, AVLinearPCMBitDepthKey) K(NSString *, AVLinearPCMIsBigEndianKey)
    K(NSString *, AVLinearPCMIsFloatKey) K(NSString *, AVLinearPCMIsNonInterleaved)
        K(NSString *, AVEncoderAudioQualityKey) K(NSString *, AVEncoderBitRateKey) K(NSString *, AVNumberOfChannelsKey)
            K(AVAudioSessionCategory, AVAudioSessionCategoryAmbient)
                K(AVAudioSessionCategory, AVAudioSessionCategorySoloAmbient)
                    K(AVAudioSessionCategory, AVAudioSessionCategoryPlayback)
                        K(AVAudioSessionCategory, AVAudioSessionCategoryRecord)
                            K(AVAudioSessionCategory, AVAudioSessionCategoryPlayAndRecord)
                                K(AVAudioSessionCategory, AVAudioSessionCategoryMultiRoute)
                                    K(AVAudioSessionMode, AVAudioSessionModeDefault)
                                        K(AVAudioSessionMode, AVAudioSessionModeVoiceChat)
                                            K(AVAudioSessionMode, AVAudioSessionModeGameChat)
                                                K(AVAudioSessionMode, AVAudioSessionModeVideoRecording)
                                                    K(AVAudioSessionMode, AVAudioSessionModeMeasurement)
                                                        K(AVAudioSessionMode, AVAudioSessionModeMoviePlayback)
                                                            K(AVAudioSessionMode, AVAudioSessionModeVideoChat)
                                                                K(AVAudioSessionMode, AVAudioSessionModeSpokenAudio)
                                                                    K(AVAudioSessionMode,
                                                                      AVAudioSessionModeVoicePrompt) AVAudioSessionPort
    const AVAudioSessionPortBuiltInMic = @"MicrophoneBuiltIn",
          AVAudioSessionPortHeadsetMic = @"MicrophoneWired", AVAudioSessionPortLineOut = @"LineOut",
          AVAudioSessionPortHeadphones = @"Headphones", AVAudioSessionPortBluetoothA2DP = @"BluetoothA2DPOutput",
          AVAudioSessionPortBuiltInReceiver = @"Receiver", AVAudioSessionPortBuiltInSpeaker = @"Speaker",
          AVAudioSessionPortHDMI = @"HDMIOutput", AVAudioSessionPortAirPlay = @"AirPlay",
          AVAudioSessionPortBluetoothLE = @"BluetoothLE", AVAudioSessionPortBluetoothHFP = @"BluetoothHFP";
K(NSNotificationName, AVAudioSessionInterruptionNotification)
K(NSNotificationName, AVAudioSessionRouteChangeNotification)
    K(NSNotificationName, AVAudioSessionMediaServicesWereLostNotification)
        K(NSNotificationName, AVAudioSessionMediaServicesWereResetNotification)
            K(NSNotificationName, AVAudioSessionSilenceSecondaryAudioHintNotification)
                K(NSString *, AVAudioSessionInterruptionTypeKey) K(NSString *, AVAudioSessionInterruptionOptionKey)
                    K(NSString *, AVAudioSessionRouteChangeReasonKey)
                        K(NSString *, AVAudioSessionRouteChangePreviousRouteKey)

                            static NSError *failure(OSStatus code) {
  return [NSError errorWithDomain:NSOSStatusErrorDomain code:code userInfo:nil];
}

// ---- AVAudioPlayer ----
static NSDictionary *settingsOf(const ApxAudioInfo *i) {
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:@{
    AVFormatIDKey : @(i->format), AVSampleRateKey : @(i->rate), AVNumberOfChannelsKey : @(i->channels)
  }];
  if (i->bitRate) d[AVEncoderBitRateKey] = @(i->bitRate);
  if (i->format == kAudioFormatLinearPCM) {
    d[AVLinearPCMBitDepthKey] = @(i->bits);
    d[AVLinearPCMIsBigEndianKey] = @(i->bigEndian);
    d[AVLinearPCMIsFloatKey] = @(i->isFloat);
    d[AVLinearPCMIsNonInterleaved] = @NO;
  }
  return d;
}
static NSHashTable<AVAudioPlayer *> *started(void) {  // under @synchronized on itself
  static NSHashTable *players;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ players = [NSHashTable weakObjectsHashTable]; });
  return players;
}
NSUInteger ApxAudioPlayersPause(void) {
  NSHashTable *table = started();
  NSArray *all;
  @synchronized(table) {
    all = table.allObjects;
    [table removeAllObjects];
  }
  NSUInteger n = 0;
  for (AVAudioPlayer *p in all) {
    if (!p.playing) continue;
    [p pause];
    n++;
  }
  return n;
}
@implementation AVAudioPlayer {
  ApxAudioInfo _info;
  double _at, _started;  // the place in the sound at _started, on apx_now()'s clock
  id _end;
}
@synthesize rate = _rate, enableRate = _enableRate, numberOfLoops = _numberOfLoops;
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
  NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
  if (!data) {
    if (error) *error = failure(url ? kAudio_FileNotFoundError : kAudio_ParamError);
    return nil;
  }
  if ((self = [self initWithData:data error:error])) {
    _url = [url copy];
    _data = nil;
  }
  return self;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
  if (error) *error = nil;
  if (!(self = [super init])) return nil;
  OSStatus status = ApxAudioRead(data, &_info);
  if (status) {
    if (error) *error = failure(status);
    return nil;
  }
  _data = [data copy];
  _volume = _rate = 1;
  return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url fileTypeHint:(NSString *)hint error:(NSError **)error {
  return [self initWithContentsOfURL:url error:error];
}
- (instancetype)initWithData:(NSData *)data fileTypeHint:(NSString *)hint error:(NSError **)error {
  return [self initWithData:data error:error];
}
- (void)dealloc { ApxCancel(_end); }
- (NSTimeInterval)duration { return _info.seconds; }
- (NSUInteger)numberOfChannels { return _info.channels; }
- (NSDictionary *)settings { return settingsOf(&_info); }
- (NSTimeInterval)deviceCurrentTime { return apx_now(); }
- (double)speed { return _enableRate ? MIN(2, MAX(0.5, _rate)) : 1; }
- (double)_apxPlace {  // counts on through the loops
  return _playing ? _at + MAX(0, apx_now() - _started) * self.speed : _at;
}
- (NSTimeInterval)currentTime {
  @synchronized(self) {
    double t = self._apxPlace;
    return _info.seconds > 0 && t >= _info.seconds ? fmod(t, _info.seconds) : t;
  }
}
- (void)_apxSchedule {
  ApxCancel(_end);
  _end = nil;
  if (!_playing || _numberOfLoops < 0) return;
  double left = (_info.seconds * (_numberOfLoops + 1) - _at) / self.speed + _started - apx_now();
  __weak AVAudioPlayer *weak = self;
  _end = ApxAfter(left, ^{ [weak _apxFinish]; });
}
- (void)_apxChange:(void (^)(void))change {  // something that moves the end
  @synchronized(self) {
    double here = self._apxPlace, now = apx_now();
    change();
    if (!_playing) return;
    if (_started < now) {
      _at = here;
      _started = now;
    }
    [self _apxSchedule];
  }
}
- (void)_apxFinish {
  @synchronized(self) {
    if (!_playing) return;
    _playing = NO;
    _at = 0;
    _end = nil;
  }
  id<AVAudioPlayerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(audioPlayerDidFinishPlaying:successfully:)])
    [d audioPlayerDidFinishPlaying:self successfully:YES];
}
- (BOOL)prepareToPlay { return YES; }
- (BOOL)play { return [self playAtTime:apx_now()]; }
- (BOOL)playAtTime:(NSTimeInterval)time {
  @synchronized(self) {
    if (_playing) return YES;
    _playing = YES;
    _started = MAX(time, apx_now());
    [self _apxSchedule];
  }
  NSHashTable *table = started();
  @synchronized(table) { [table addObject:self]; }
  return YES;
}
- (void)pause {
  @synchronized(self) {
    _at = self._apxPlace;  // with the loops already played
    _playing = NO;
    ApxCancel(_end);
    _end = nil;
  }
}
- (void)stop { [self pause]; }
- (void)setCurrentTime:(NSTimeInterval)time {
  @synchronized(self) {
    _at = MIN(MAX(0, time), _info.seconds);
    _started = apx_now();
    [self _apxSchedule];
  }
}
- (NSInteger)numberOfLoops { return _numberOfLoops; }
- (void)setNumberOfLoops:(NSInteger)n { [self _apxChange:^{ self->_numberOfLoops = n; }]; }
- (float)rate { return _rate; }
- (void)setRate:(float)rate { [self _apxChange:^{ self->_rate = rate; }]; }
- (BOOL)enableRate { return _enableRate; }
- (void)setEnableRate:(BOOL)enable { [self _apxChange:^{ self->_enableRate = enable; }]; }
- (void)setVolume:(float)volume fadeDuration:(NSTimeInterval)duration { self.volume = volume; }
- (void)updateMeters {}  // there is only silence to measure
- (float)peakPowerForChannel:(NSUInteger)channel { return -160; }
- (float)averagePowerForChannel:(NSUInteger)channel { return -160; }
@end

// ---- AVAudioRecorder ----
@implementation AVAudioRecorder
- (instancetype)initWithURL:(NSURL *)url settings:(NSDictionary *)settings error:(NSError **)error {
  if (error) *error = nil;
  if ((self = [super init])) {
    apx_gap("AVAudioRecorder (this phone has no microphone: record answers NO)");
    _url = [url copy];
    _settings = [settings copy];
  }
  return self;
}
- (BOOL)prepareToRecord { return NO; }
- (BOOL)record { return NO; }
- (BOOL)recordForDuration:(NSTimeInterval)duration { return NO; }
- (void)pause {}
- (void)stop {}
- (BOOL)deleteRecording { return NO; }
- (void)updateMeters {}
- (float)peakPowerForChannel:(NSUInteger)channel { return -160; }
- (float)averagePowerForChannel:(NSUInteger)channel { return -160; }
@end

// ---- Speech ----
const float AVSpeechUtteranceMinimumSpeechRate = 0, AVSpeechUtteranceMaximumSpeechRate = 1,
            AVSpeechUtteranceDefaultSpeechRate = 0.5;
NSString *const AVSpeechSynthesisVoiceIdentifierAlex = @"com.apple.speech.voice.Alex";
@implementation AVSpeechSynthesisVoice
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_identifier forKey:@"identifier"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return (id)
      [AVSpeechSynthesisVoice voiceWithIdentifier:[c decodeObjectOfClass:[NSString class] forKey:@"identifier"] ?: @""];
}
- (instancetype)initApxLanguage:(NSString *)language name:(NSString *)name {
  if ((self = [super init])) {
    _language = language;
    _name = name;
    _identifier = [NSString stringWithFormat:@"com.apple.voice.compact.%@.%@", language, name];
    _quality = AVSpeechSynthesisVoiceQualityDefault;
  }
  return self;
}
+ (NSArray<AVSpeechSynthesisVoice *> *)speechVoices {
  static NSArray *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSArray *names = @[
      @"ar-001 Maged",  @"cs-CZ Zuzana",    @"da-DK Sara",   @"de-DE Anna",     @"el-GR Melina", @"en-AU Karen",
      @"en-GB Daniel",  @"en-IE Moira",     @"en-IN Rishi",  @"en-US Samantha", @"en-ZA Tessa",  @"es-ES Mónica",
      @"es-MX Paulina", @"fi-FI Satu",      @"fr-CA Amélie", @"fr-FR Thomas",   @"he-IL Carmit", @"hi-IN Lekha",
      @"hu-HU Mariska", @"id-ID Damayanti", @"it-IT Alice",  @"ja-JP Kyoko",    @"ko-KR Yuna",   @"nb-NO Nora",
      @"nl-BE Ellen",   @"nl-NL Xander",    @"pl-PL Zosia",  @"pt-BR Luciana",  @"pt-PT Joana",  @"ro-RO Ioana",
      @"ru-RU Milena",  @"sk-SK Laura",     @"sv-SE Alva",   @"th-TH Kanya",    @"tr-TR Yelda",  @"zh-CN Tingting",
      @"zh-HK Sinji",   @"zh-TW Meijia"
    ];
    NSMutableArray *voices = [NSMutableArray array];
    for (NSString *one in names) {
      NSArray *pair = [one componentsSeparatedByString:@" "];
      [voices addObject:[[AVSpeechSynthesisVoice alloc] initApxLanguage:pair[0] name:pair[1]]];
    }
    all = voices;
  });
  return all;
}
+ (NSString *)currentLanguageCode {
  NSString *language = [NSLocale preferredLanguages].firstObject ?: @"en-US";
  AVSpeechSynthesisVoice *v = [self voiceWithLanguage:language];
  return v ? v.language : language;
}
+ (AVSpeechSynthesisVoice *)voiceWithLanguage:(NSString *)code {
  if (!code) code = [self currentLanguageCode];
  NSDictionary *usual =
      @{@"en" : @"en-US", @"es" : @"es-ES", @"fr" : @"fr-FR", @"nl" : @"nl-NL", @"pt" : @"pt-BR", @"zh" : @"zh-CN"};
  code = [usual[code] ?: code stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
  for (AVSpeechSynthesisVoice *v in [self speechVoices]) if ([v.language isEqualToString:code]) return v;
  if (code.length == 2)
    for (AVSpeechSynthesisVoice *v in [self speechVoices])
      if ([v.language hasPrefix:[code stringByAppendingString:@"-"]]) return v;
  return nil;
}
+ (AVSpeechSynthesisVoice *)voiceWithIdentifier:(NSString *)identifier {
  for (AVSpeechSynthesisVoice *v in [self speechVoices]) if ([v.identifier isEqualToString:identifier]) return v;
  return nil;
}
@end
@implementation AVSpeechUtterance
+ (instancetype)speechUtteranceWithString:(NSString *)s { return [[self alloc] initWithString:s]; }
+ (instancetype)speechUtteranceWithAttributedString:(NSAttributedString *)s {
  return [[self alloc] initWithAttributedString:s];
}
- (instancetype)initWithAttributedString:(NSAttributedString *)s {
  if ((self = [self initWithString:s.string])) _attributedSpeechString = [s copy];
  return self;
}
- (instancetype)initWithString:(NSString *)s {
  if ((self = [super init])) {
    _speechString = [s copy] ?: @"";
    _rate = AVSpeechUtteranceDefaultSpeechRate;
    _pitchMultiplier = _volume = 1;
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_speechString forKey:@"string"];
  [c encodeObject:_voice forKey:@"voice"];
  [c encodeFloat:_rate forKey:@"rate"];
  [c encodeFloat:_pitchMultiplier forKey:@"pitch"];
  [c encodeFloat:_volume forKey:@"volume"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self initWithString:[c decodeObjectOfClass:[NSString class] forKey:@"string"] ?: @""])) {
    _voice = [c decodeObjectOfClass:[AVSpeechSynthesisVoice class] forKey:@"voice"];
    _rate = [c decodeFloatForKey:@"rate"];
    _pitchMultiplier = [c decodeFloatForKey:@"pitch"];
    _volume = [c decodeFloatForKey:@"volume"];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  AVSpeechUtterance *u = [[[self class] alloc] initWithString:_speechString];
  u.voice = _voice;
  u.rate = _rate;
  u.pitchMultiplier = _pitchMultiplier;
  u.volume = _volume;
  u.preUtteranceDelay = _preUtteranceDelay;
  u.postUtteranceDelay = _postUtteranceDelay;
  return u;
}
@end
#define TELL(name, call) \
  do { \
    if ([self->_delegate respondsToSelector:@selector(name)]) [self->_delegate call]; \
  } while (0)
@implementation AVSpeechSynthesizer {  // used on the main thread, where its steps run as well
  NSMutableArray<AVSpeechUtterance *> *_queue;  // the first is being spoken
  NSArray<NSValue *> *_words;
  NSUInteger _word;
  BOOL _pausing;
  id _next;
}
- (instancetype)init {
  if ((self = [super init])) {
    _queue = [NSMutableArray array];
    _usesApplicationAudioSession = YES;
  }
  return self;
}
- (void)dealloc { ApxCancel(_next); }
- (void)_apxAfter:(double)seconds perform:(SEL)step {
  __weak AVSpeechSynthesizer *weak = self;
  _next = ApxAfter(seconds, ^{
    AVSpeechSynthesizer *s = weak;
    if (s) ((void (*)(id, SEL))objc_msgSend)(s, step);
  });
}
- (BOOL)isSpeaking { return _queue.count > 0; }
- (void)speakUtterance:(AVSpeechUtterance *)utterance {
  if (!utterance) [NSException raise:NSInvalidArgumentException format:@"utterance must not be nil"];
  if ([_queue indexOfObjectIdenticalTo:utterance] != NSNotFound)
    [NSException raise:NSInvalidArgumentException format:@"An AVSpeechUtterance shall not be enqueued twice"];
  [_queue addObject:utterance];
  if (_queue.count == 1) [self _apxAfter:utterance.preUtteranceDelay perform:@selector(begin)];
}
- (void)begin {
  AVSpeechUtterance *u = _queue[0];
  NSMutableArray *words = [NSMutableArray array];
  [u.speechString enumerateSubstringsInRange:NSMakeRange(0, u.speechString.length) options:NSStringEnumerationByWords
                                  usingBlock:^(NSString *s, NSRange r, NSRange all, BOOL *stop) {
                                    [words addObject:[NSValue valueWithRange:r]];
                                  }];
  _words = words;
  _word = 0;
  TELL(speechSynthesizer:didStartSpeechUtterance:, speechSynthesizer:self didStartSpeechUtterance:u);
  if (_queue.firstObject == u) [self _apxStep];
}
- (void)_apxStep {
  if (_pausing) {
    _pausing = NO;
    [self _apxPauseNow];
    return;
  }
  AVSpeechUtterance *u = _queue[0];
  if (_word == _words.count) {
    [self _apxAfter:u.postUtteranceDelay perform:@selector(end)];
    return;
  }
  NSRange r = _words[_word++].rangeValue;
  TELL(speechSynthesizer:willSpeakRangeOfSpeechString:utterance:, speechSynthesizer
       : self willSpeakRangeOfSpeechString
       : r utterance
       : u);
  if (_queue.firstObject == u && !_paused) {  // UNDOCUMENTED: the offset is 0, as no sound is made
    AVSpeechSynthesisMarker *marker = [[AVSpeechSynthesisMarker alloc] initWithWordRange:r atByteSampleOffset:0];
    TELL(speechSynthesizer:willSpeakMarker:utterance:, speechSynthesizer : self willSpeakMarker : marker utterance : u);
  }
  if (_queue.firstObject != u || _paused) return;  // the delegate stopped it
  // At the default rate a voice says about 170 words a minute, longer ones more slowly.
  double pace = pow(4, 2 * (MIN(1, MAX(0, u.rate)) - AVSpeechUtteranceDefaultSpeechRate));
  [self _apxAfter:(0.1 + 0.05 * r.length) / pace perform:@selector(_apxStep)];
}
- (void)end {
  AVSpeechUtterance *u = _queue[0];
  [_queue removeObjectAtIndex:0];
  _next = nil;
  _words = nil;
  if (_queue.count) [self _apxAfter:_queue[0].preUtteranceDelay perform:@selector(begin)];
  TELL(speechSynthesizer:didFinishSpeechUtterance:, speechSynthesizer:self didFinishSpeechUtterance:u);
}
- (BOOL)stopSpeakingAtBoundary:(AVSpeechBoundary)boundary {
  if (!_queue.count) return NO;
  ApxCancel(_next);
  _next = nil;
  _paused = _pausing = NO;
  _words = nil;
  NSArray *all = _queue;
  _queue = [NSMutableArray array];
  ApxOnMain(^{
    for (AVSpeechUtterance *u in all)
      TELL(speechSynthesizer:didCancelSpeechUtterance:, speechSynthesizer : self didCancelSpeechUtterance : u);
  });
  return YES;
}
- (void)_apxPauseNow {
  ApxCancel(_next);
  _next = nil;
  _paused = YES;
  AVSpeechUtterance *u = _queue.firstObject;
  if (u) TELL(speechSynthesizer:didPauseSpeechUtterance:, speechSynthesizer:self didPauseSpeechUtterance:u);
}
- (BOOL)pauseSpeakingAtBoundary:(AVSpeechBoundary)boundary {
  if (!_queue.count || _paused) return NO;
  if (boundary == AVSpeechBoundaryWord && _words) _pausing = YES;
  else [self _apxPauseNow];
  return YES;
}
- (BOOL)continueSpeaking {
  if (!_paused) return NO;
  _paused = NO;
  AVSpeechUtterance *u = _queue.firstObject;
  if (!u) return YES;
  TELL(speechSynthesizer:didContinueSpeechUtterance:, speechSynthesizer:self didContinueSpeechUtterance:u);
  [self _apxAfter:0 perform:_words ? @selector(_apxStep) : @selector(begin)];
  return YES;
}
@end
