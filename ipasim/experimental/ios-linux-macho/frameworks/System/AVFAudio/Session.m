// The audio session. The phone has a speaker and a receiver; the control command `audio` plugs in accessories and a
// microphone, interrupts, and plays the other app. Where sound goes is worked out from that and from what the app set.
// Nothing here records: a microphone is only something to choose.
#import <AudioToolbox/AudioToolbox.h>
#import "ApxSystem_Private.h"
#import "Session_Private.h"
#include <stdatomic.h>

#define K(type, name) type const name = @ #name;
K(AVAudioSessionMode, AVAudioSessionModeDualRoute) K(AVAudioSessionMode, AVAudioSessionModeShortFormVideo)
K(NSNotificationName, AVAudioSessionDidBecomeActiveNotification)
K(NSNotificationName, AVAudioSessionDidBecomeInactiveNotification)
K(NSNotificationName, AVAudioSessionResumptionRecommendationNotification)
K(NSNotificationName, AVAudioSessionAvailableInputsChangeNotification)
K(NSNotificationName, AVAudioSessionOutputMuteStateChangeNotification)
K(NSNotificationName, AVAudioSessionUserIntentToUnmuteOutputNotification)
K(NSNotificationName, AVAudioSessionMicrophoneInjectionCapabilitiesChangeNotification)
K(NSString *, AVAudioSessionDeactivationContextKey) K(NSString *, AVAudioSessionResumptionContextKey)
K(NSString *, AVAudioSessionMuteStateKey)

static BOOL done(BOOL fine, NSInteger code, NSError **error) {
  if (error) *error = fine ? nil : [NSError errorWithDomain:NSOSStatusErrorDomain code:code userInfo:nil];
  return fine;
}
static BOOL among(NSString *one, NSArray *all) { return one && [all containsObject:one]; }
static BOOL records(NSString *category) {
  return among(category, @[ AVAudioSessionCategoryRecord, AVAudioSessionCategoryPlayAndRecord, AVAudioSessionCategoryMultiRoute ]);
}

// ---- Small objects that say something ----
@implementation AVAudioSessionInterruptionContext
- (instancetype)initApxReason:(AVAudioSessionInterruptionReason)reason {
  if ((self = [super init])) _reason = reason;
  return self;
}
@end
@implementation AVAudioSessionDeactivationContext
- (instancetype)initApxSource:(AVAudioSessionDeactivationSource)source context:(AVAudioSessionInterruptionContext *)context {
  if ((self = [super init])) {
    _source = source;
    _interruptionContext = context;
  }
  return self;
}
@end
@implementation AVAudioSessionResumptionContext
- (instancetype)initApxRecommendation:(AVAudioSessionResumptionRecommendation)r {
  if ((self = [super init])) _recommendation = r;
  return self;
}
@end
@implementation AVAudioSessionCapability
- (instancetype)initApxSupported:(BOOL)supported enabled:(BOOL)enabled {
  if ((self = [super init])) {
    _supported = supported;
    _enabled = enabled;
  }
  return self;
}
@end
@implementation AVAudioSessionPortExtensionBluetoothMicrophone
- (instancetype)initApxOptions:(AVAudioSessionCategoryOptions)options {
  if ((self = [super init])) {
    _highQualityRecording = [[AVAudioSessionCapability alloc]
        initApxSupported:YES enabled:(options & AVAudioSessionCategoryOptionBluetoothHighQualityRecording) != 0];
    _farFieldCapture = [[AVAudioSessionCapability alloc] initApxSupported:NO enabled:NO];
  }
  return self;
}
@end
@implementation AVAudioSessionChannelDescription
- (instancetype)initApxName:(NSString *)name number:(NSUInteger)number port:(NSString *)uid label:(AudioChannelLabel)label {
  if ((self = [super init])) {
    _channelName = name;
    _channelNumber = number;
    _owningPortUID = uid;
    _channelLabel = label;
  }
  return self;
}
@end

// ---- Ports ----
@interface AVAudioSession ()
- (void)_apxPort:(AVAudioSessionPortDescription *)port change:(void (^)(void))change;
- (AVAudioSessionCategoryOptions)_apxOptions;
@end
@interface AVAudioSessionDataSourceDescription () {
 @package
  __weak AVAudioSessionPortDescription *_port;
}
@end
@implementation AVAudioSessionDataSourceDescription
@synthesize preferredPolarPattern = _preferred;
- (instancetype)initApxID:(int)number name:(NSString *)name location:(NSString *)location
              orientation:(NSString *)orientation patterns:(NSArray *)patterns port:(AVAudioSessionPortDescription *)port {
  if ((self = [super init])) {
    _dataSourceID = @(number);
    _dataSourceName = name;
    _location = location;
    _orientation = orientation;
    _supportedPolarPatterns = patterns;
    _port = port;
  }
  return self;
}
- (NSString *)preferredPolarPattern { @synchronized(self) { return _preferred; } }
- (NSString *)selectedPolarPattern { return self.preferredPolarPattern ?: _supportedPolarPatterns.firstObject; }
- (BOOL)setPreferredPolarPattern:(NSString *)pattern error:(NSError **)error {
  if (!done(!pattern || among(pattern, _supportedPolarPatterns), AVAudioSessionErrorCodeBadParam, error)) return NO;
  [AVAudioSession.sharedInstance _apxPort:_port change:^{ @synchronized(self) { self->_preferred = [pattern copy]; } }];
  return YES;
}
@end

@implementation AVAudioSessionPortDescription {
  NSArray *_channels, *_sources;
  AVAudioSessionDataSourceDescription *_preferred;
}
- (instancetype)initApxType:(NSString *)type name:(NSString *)name input:(BOOL)input channels:(int)count {
  if (!(self = [super init])) return nil;
  _portType = type;
  _portName = name;
  _UID = [NSString stringWithFormat:@"%@ %@", name, input ? @"input" : @"output"];
  NSMutableArray *channels = [NSMutableArray array];
  for (int i = 0; i < count; i++)
    [channels addObject:[[AVAudioSessionChannelDescription alloc]
                            initApxName:count == 1 ? name : [NSString stringWithFormat:@"%@ %@", name, i ? @"Right" : @"Left"]
                                 number:(NSUInteger)i + 1 port:_UID
                                  label:count == 1 ? kAudioChannelLabel_Mono : i ? kAudioChannelLabel_Right : kAudioChannelLabel_Left]];
  _channels = channels;
  // UNDOCUMENTED: which microphones a phone has, and what each can do.
  if ([type isEqual:AVAudioSessionPortBuiltInMic]) {
    NSString *all = AVAudioSessionPolarPatternOmnidirectional, *stereo = AVAudioSessionPolarPatternStereo;
#define SOURCE(n, called, where, faces, ...) \
  [[AVAudioSessionDataSourceDescription alloc] initApxID:n name:called location:where orientation:faces patterns:@[ __VA_ARGS__ ] port:self]
    _sources = @[
      SOURCE(1, @"Bottom", AVAudioSessionLocationLower, AVAudioSessionOrientationBottom, all),
      SOURCE(2, @"Front", AVAudioSessionLocationUpper, AVAudioSessionOrientationFront, all, AVAudioSessionPolarPatternCardioid, stereo),
      SOURCE(3, @"Back", AVAudioSessionLocationUpper, AVAudioSessionOrientationBack, all, AVAudioSessionPolarPatternSubcardioid, stereo)
    ];
  }
  return self;
}
- (NSArray *)channels {  // a microphone hears in stereo only with that polar pattern, which is of two of them
  if (!_sources || [self.selectedDataSource.selectedPolarPattern isEqual:AVAudioSessionPolarPatternStereo]) return _channels;
  return @[ [[AVAudioSessionChannelDescription alloc] initApxName:_portName number:1 port:_UID label:kAudioChannelLabel_Mono] ];
}
- (BOOL)hasHardwareVoiceCallProcessing { return NO; }
- (BOOL)isSpatialAudioEnabled { return NO; }
- (NSArray *)dataSources { return _sources; }
- (AVAudioSessionDataSourceDescription *)preferredDataSource { @synchronized(self) { return _preferred; } }
- (AVAudioSessionDataSourceDescription *)selectedDataSource { return self.preferredDataSource ?: _sources.firstObject; }
- (BOOL)setPreferredDataSource:(AVAudioSessionDataSourceDescription *)source error:(NSError **)error {
  if (!done(!source || [_sources containsObject:source], AVAudioSessionErrorCodeBadParam, error)) return NO;
  [AVAudioSession.sharedInstance _apxPort:self change:^{ @synchronized(self) { self->_preferred = source; } }];
  return YES;
}
- (AVAudioSessionPortExtensionBluetoothMicrophone *)bluetoothMicrophoneExtension {
  if (![_portType isEqual:AVAudioSessionPortBluetoothHFP]) return nil;
  return [[AVAudioSessionPortExtensionBluetoothMicrophone alloc] initApxOptions:AVAudioSession.sharedInstance._apxOptions];
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, type = %@; name = %@; UID = %@>", self.class, self, _portType, _portName, _UID]; }
@end
@implementation AVAudioSessionRouteDescription
- (instancetype)initApxInputs:(NSArray *)inputs outputs:(NSArray *)outputs {
  if ((self = [super init])) {
    _inputs = inputs;
    _outputs = outputs;
  }
  return self;
}
- (BOOL)_apxSame:(AVAudioSessionRouteDescription *)other {
  return other && [_inputs isEqual:other->_inputs] && [_outputs isEqual:other->_outputs];
}
@end

// One object for each side of each thing, however often it is plugged in, so that what was preferred stays.
static AVAudioSessionPortDescription *portOf(NSString *thing, BOOL input) {
  static NSDictionary *inputs, *outputs;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
#define PORT(type, called, in, n) [[AVAudioSessionPortDescription alloc] initApxType:type name:called input:in channels:n]
    inputs = @{
      @"microphone" : PORT(AVAudioSessionPortBuiltInMic, @"iPhone Microphone", YES, 2),
      @"headset" : PORT(AVAudioSessionPortHeadsetMic, @"Headset Microphone", YES, 1),
      @"usb" : PORT(AVAudioSessionPortUSBAudio, @"USB Audio", YES, 2),
      @"car" : PORT(AVAudioSessionPortCarAudio, @"Car", YES, 1),
      @"bluetooth-call" : PORT(AVAudioSessionPortBluetoothHFP, @"Bluetooth Headset", YES, 1),
    };
    outputs = @{
      @"speaker" : PORT(AVAudioSessionPortBuiltInSpeaker, @"Speaker", NO, 2),
      @"receiver" : PORT(AVAudioSessionPortBuiltInReceiver, @"Receiver", NO, 1),
      @"headphones" : PORT(AVAudioSessionPortHeadphones, @"Headphones", NO, 2),
      @"headset" : PORT(AVAudioSessionPortHeadphones, @"Headset", NO, 2),
      @"usb" : PORT(AVAudioSessionPortUSBAudio, @"USB Audio", NO, 2),
      @"car" : PORT(AVAudioSessionPortCarAudio, @"Car", NO, 2),
      @"hdmi" : PORT(AVAudioSessionPortHDMI, @"HDMI", NO, 2),
      @"airplay" : PORT(AVAudioSessionPortAirPlay, @"AirPlay", NO, 2),
      @"bluetooth" : PORT(AVAudioSessionPortBluetoothA2DP, @"Bluetooth Headset", NO, 2),
      @"bluetooth-call" : PORT(AVAudioSessionPortBluetoothHFP, @"Bluetooth Headset", NO, 1),
    };
  });
  return input ? inputs[thing] : outputs[thing];
}
#define KINDS @[ @"headphones", @"headset", @"usb", @"car", @"hdmi", @"airplay", @"bluetooth" ]

// ---- What the session's properties follow from ----
@interface ApxSound : NSObject <NSCopying> {
 @public
  NSString *category, *mode;
  AVAudioSessionCategoryOptions options;
  AVAudioSessionRouteSharingPolicy policy;
  BOOL speaker, microphone, other, otherMixes;  // speaker: the app's override
  AVAudioSessionPortDescription *input;         // which the app prefers
  NSInteger inputs, outputs;                    // how many channels it prefers; 0: it did not say
  NSArray<NSString *> *attached;                // of KINDS, the newest at the end
  float volume;
}
- (BOOL)both;   // plays and records
- (BOOL)mixes;  // the others go on playing
- (BOOL)calls;  // a Bluetooth headset's microphone may be used
- (NSArray<AVAudioSessionPortDescription *> *)hears;
- (AVAudioSessionRouteDescription *)route;
- (id)valueForShown:(NSString *)key;
@end
@implementation ApxSound
- (id)copyWithZone:(NSZone *)zone {
  ApxSound *s = [ApxSound new];
  s->category = category;
  s->mode = mode;
  s->options = options;
  s->policy = policy;
  s->speaker = speaker;
  s->microphone = microphone;
  s->other = other;
  s->otherMixes = otherMixes;
  s->input = input;
  s->inputs = inputs;
  s->outputs = outputs;
  s->attached = attached;
  s->volume = volume;
  return s;
}
- (BOOL)both { return [category isEqual:AVAudioSessionCategoryPlayAndRecord]; }
- (BOOL)mixes {
  return [category isEqual:AVAudioSessionCategoryAmbient] ||
         (options & (AVAudioSessionCategoryOptionMixWithOthers | AVAudioSessionCategoryOptionDuckOthers));
}
- (BOOL)calls {  // the modes for calls bring the option with them
  return records(category) && ((options & AVAudioSessionCategoryOptionAllowBluetoothHFP) ||
                               (self.both && among(mode, @[ AVAudioSessionModeVoiceChat, AVAudioSessionModeVideoChat ])));
}
- (NSArray *)hears {
  if (!records(category)) return @[];
  NSMutableArray *all = [NSMutableArray array];
  if (microphone) [all addObject:portOf(@"microphone", YES)];
  for (NSString *kind in attached) {
    BOOL bluetooth = [kind isEqual:@"bluetooth"];
    if (bluetooth && !self.calls) continue;
    id port = portOf(bluetooth ? @"bluetooth-call" : kind, YES);
    if (port) [all addObject:port];
  }
  return all;
}
- (AVAudioSessionRouteDescription *)route {
  NSArray *hears = self.hears;
  // UNDOCUMENTED: of several accessories the newest is used.
  AVAudioSessionPortDescription *in = input && [hears containsObject:input] ? input : hears.lastObject, *out = nil;
  if (speaker && microphone && self.both) in = portOf(@"microphone", YES);
  BOOL call = in && in == portOf(@"bluetooth-call", YES);
  if ([category isEqual:AVAudioSessionCategoryMultiRoute]) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *kind in attached)
      [all addObject:portOf(call && [kind isEqual:@"bluetooth"] ? @"bluetooth-call" : kind, NO)];
    if (!all.count) [all addObject:portOf(@"speaker", NO)];
    return [[AVAudioSessionRouteDescription alloc] initApxInputs:in ? @[ in ] : @[] outputs:all];
  }
  if ([category isEqual:AVAudioSessionCategoryRecord])  // it silences what would be played
    return [[AVAudioSessionRouteDescription alloc] initApxInputs:in ? @[ in ] : @[] outputs:@[]];
  if (!(self.both && (speaker || (options & AVAudioSessionCategoryOptionDefaultToSpeaker)))) {
    if (call) out = portOf(@"bluetooth-call", NO);
    for (NSString *kind in attached.reverseObjectEnumerator) {
      if (out) break;
      if ([kind isEqual:@"bluetooth"]) {  // the way for calls comes before the one for music
        if (self.calls) out = portOf(@"bluetooth-call", NO);
        else if (!self.both || (options & AVAudioSessionCategoryOptionAllowBluetoothA2DP)) out = portOf(kind, NO);
      } else if (![kind isEqual:@"airplay"] || !self.both || (options & AVAudioSessionCategoryOptionAllowAirPlay)) {
        out = portOf(kind, NO);
      }
    }
    // Both sides of a headset for calls go together, unless the app wants another microphone.
    if (out == portOf(@"bluetooth-call", NO) && !input) in = portOf(@"bluetooth-call", YES);
    if (!out && self.both && ![mode isEqual:AVAudioSessionModeVideoChat]) out = portOf(@"receiver", NO);
  }
  return [[AVAudioSessionRouteDescription alloc] initApxInputs:in ? @[ in ] : @[] outputs:@[ out ?: portOf(@"speaker", NO) ]];
}
static NSInteger channelsOf(NSArray<AVAudioSessionPortDescription *> *ports) {
  NSInteger n = 0;
  for (AVAudioSessionPortDescription *p in ports) n += (NSInteger)p.channels.count;
  return n;
}
- (id)valueForShown:(NSString *)key {
  AVAudioSessionRouteDescription *route = self.route;
  NSInteger in = channelsOf(route.inputs), out = channelsOf(route.outputs);
  if ([key isEqual:@"category"]) return category;
  if ([key isEqual:@"mode"]) return mode;
  if ([key isEqual:@"categoryOptions"]) return @(options);
  if ([key isEqual:@"outputVolume"]) return @(volume);
  if ([key isEqual:@"otherAudioPlaying"]) return @(other);
  if ([key isEqual:@"availableInputs"]) return self.hears;
  if ([key isEqual:@"inputAvailable"]) return @(microphone || [attached firstObjectCommonWithArray:@[ @"headset", @"usb", @"car", @"bluetooth" ]]);
  if ([key isEqual:@"inputDataSources"]) return route.inputs.firstObject.dataSources;
  if ([key isEqual:@"outputDataSources"]) return route.outputs.firstObject.dataSources;
  if ([key isEqual:@"inputNumberOfChannels"]) return @(MIN(in, inputs ?: in));
  if ([key isEqual:@"outputNumberOfChannels"]) return @(MIN(out, outputs ?: MIN(2, out)));
  return nil;
}
@end
#define SHOWN \
  @[ @"category", @"mode", @"categoryOptions", @"outputVolume", @"otherAudioPlaying", @"availableInputs", @"inputAvailable", \
     @"inputDataSources", @"outputDataSources", @"inputNumberOfChannels", @"outputNumberOfChannels" ]

// ---- The session ----
static _Atomic BOOL gMuted;
BOOL ApxAudioSessionMuted(void) { return gMuted; }

@implementation AVAudioSession {
  ApxSound *_sound;  // never changed, only replaced
  BOOL _active, _interrupted, _candidate, _multichannel, _endsWithRoute, _noAlerts, _haptics, _echo;
  AVAudioStereoOrientation _orientation;
  AVAudioSessionMicrophoneInjectionMode _injection;
}
@dynamic category, mode, categoryOptions;
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key { return ![SHOWN containsObject:key]; }
+ (AVAudioSession *)sharedInstance {
  static AVAudioSession *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [AVAudioSession new]; });
  return shared;
}
- (instancetype)init {
  if ((self = [super init])) {
    _sound = [ApxSound new];
    _sound->category = AVAudioSessionCategorySoloAmbient;
    _sound->mode = AVAudioSessionModeDefault;
    _sound->attached = @[];
    _sound->volume = 0.5f;
    _candidate = _endsWithRoute = YES;  // UNDOCUMENTED for the first: there is only this session
  }
  return self;
}
- (ApxSound *)_apxSound { @synchronized(self) { return _sound; } }
- (AVAudioSessionCategoryOptions)_apxOptions { return self._apxSound->options; }
- (AVAudioSessionCategory)category { return self._apxSound->category; }
- (AVAudioSessionMode)mode { return self._apxSound->mode; }
- (AVAudioSessionCategoryOptions)categoryOptions { return self._apxSound->options; }
- (AVAudioSessionRouteSharingPolicy)routeSharingPolicy { return self._apxSound->policy; }
- (AVAudioSessionRouteDescription *)currentRoute { return self._apxSound.route; }

- (void)_apxTell:(NSNotificationName)name with:(NSDictionary *)info {  // in the order of what happened
  dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:name object:self userInfo:info]; });
}
static dispatch_queue_t routeQueue(void) {  // routes are told of on a thread that is not the main one
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ queue = dispatch_queue_create("apksim.audio.route", DISPATCH_QUEUE_SERIAL); });
  return queue;
}
- (void)_apxRoute:(AVAudioSessionRouteDescription *)before reason:(AVAudioSessionRouteChangeReason)reason {
  dispatch_async(routeQueue(), ^{
    [NSNotificationCenter.defaultCenter postNotificationName:AVAudioSessionRouteChangeNotification object:self
        userInfo:@{AVAudioSessionRouteChangeReasonKey : @(reason), AVAudioSessionRouteChangePreviousRouteKey : before}];
  });
}
// Makes one change. Observers hear of the properties that are different after it, everybody of the route if that is.
// `change` runs twice, on two copies, and must do nothing else.
- (AVAudioSessionRouteDescription *)_apxReason:(AVAudioSessionRouteChangeReason)reason change:(void (^)(ApxSound *sound))change {
  ApxSound *old = self._apxSound, *new = [old copy];
  change(new);
  AVAudioSessionRouteDescription *before = old.route, *after = new.route;
  ApxSound *was = [old copy], *is = [new copy];
  was->speaker = is->speaker = NO;  // while it is overridden the route itself does not show what the accessory changes
  if (old->speaker && new->speaker && old->attached != new->attached && ![was.route _apxSame:is.route]) {
    void (^first)(ApxSound *) = change;  // an override lasts until the route changes
    change = ^(ApxSound *s) { first(s); s->speaker = NO; };
    new = [old copy];
    change(new);
    after = new.route;
  }
  NSMutableArray *keys = [NSMutableArray array];
  for (NSString *key in SHOWN) {
    id a = [old valueForShown:key], b = [new valueForShown:key];
    if (a != b && ![a isEqual:b]) [keys addObject:key];
  }
  for (NSString *key in keys) [self willChangeValueForKey:key];
  @synchronized(self) {
    new = [_sound copy];
    change(new);
    _sound = new;
  }
  for (NSString *key in keys) [self didChangeValueForKey:key];
  BOOL moved = ![before _apxSame:after];
  if (moved || (reason == AVAudioSessionRouteChangeReasonCategoryChange && [keys containsObject:@"category"] && _active))
    [self _apxRoute:before reason:reason];
  if ([keys containsObject:@"availableInputs"]) [self _apxTell:AVAudioSessionAvailableInputsChangeNotification with:nil];
  return moved ? before : nil;
}
- (void)_apxPort:(AVAudioSessionPortDescription *)port change:(void (^)(void))change {
  AVAudioSessionRouteDescription *route = self.currentRoute;
  BOOL used = port && [route.inputs containsObject:port];
  NSArray *keys = used ? @[ @"inputDataSource", @"inputNumberOfChannels" ] : @[];
  for (NSString *key in keys) [self willChangeValueForKey:key];
  change();
  for (NSString *key in keys) [self didChangeValueForKey:key];
  if (used) [self _apxRoute:route reason:AVAudioSessionRouteChangeReasonRouteConfigurationChange];
}

// ---- What the app says ----
- (NSArray *)availableCategories {
  return @[ AVAudioSessionCategoryAmbient, AVAudioSessionCategorySoloAmbient, AVAudioSessionCategoryPlayback,
            AVAudioSessionCategoryRecord, AVAudioSessionCategoryPlayAndRecord, AVAudioSessionCategoryMultiRoute ];
}
- (NSArray *)availableModes {
  return @[
    AVAudioSessionModeDefault, AVAudioSessionModeVoiceChat, AVAudioSessionModeGameChat,
    AVAudioSessionModeVideoRecording, AVAudioSessionModeMeasurement, AVAudioSessionModeMoviePlayback,
    AVAudioSessionModeVideoChat, AVAudioSessionModeSpokenAudio, AVAudioSessionModeVoicePrompt,
    AVAudioSessionModeShortFormVideo
  ];
}
- (BOOL)setCategory:(AVAudioSessionCategory)c error:(NSError **)error {
  return [self setCategory:c mode:self.mode options:0 error:error];
}
- (BOOL)setCategory:(AVAudioSessionCategory)c withOptions:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
  return [self setCategory:c mode:self.mode options:options error:error];
}
- (BOOL)setCategory:(AVAudioSessionCategory)c mode:(AVAudioSessionMode)mode options:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
  return [self setCategory:c mode:mode routeSharingPolicy:AVAudioSessionRouteSharingPolicyDefault options:options error:error];
}
- (BOOL)setCategory:(AVAudioSessionCategory)category
                  mode:(AVAudioSessionMode)mode
    routeSharingPolicy:(AVAudioSessionRouteSharingPolicy)policy
               options:(AVAudioSessionCategoryOptions)options
                 error:(NSError **)error {
  // Sharing with other apps is for categories that would silence them; the speaker, for one that uses the receiver.
  NSArray *mixing = @[ AVAudioSessionCategoryPlayback, AVAudioSessionCategoryPlayAndRecord, AVAudioSessionCategoryMultiRoute ];
  BOOL both = [category isEqual:AVAudioSessionCategoryPlayAndRecord];
  BOOL fine = among(category, self.availableCategories) && among(mode, self.availableModes) &&
              policy <= AVAudioSessionRouteSharingPolicyIndependent;
  if ((options & AVAudioSessionCategoryOptionDefaultToSpeaker) && !both) fine = NO;
  if ((options & AVAudioSessionCategoryOptionInterruptSpokenAudioAndMixWithOthers) && !among(category, mixing) &&
      ![category isEqual:AVAudioSessionCategoryAmbient])
    fine = NO;
  if (policy != AVAudioSessionRouteSharingPolicyDefault && options) fine = NO;
  if ((policy == AVAudioSessionRouteSharingPolicyLongFormAudio || policy == AVAudioSessionRouteSharingPolicyLongFormVideo) &&
      !([category isEqual:AVAudioSessionCategoryPlayback] &&
        among(mode, @[ AVAudioSessionModeDefault, AVAudioSessionModeMoviePlayback, AVAudioSessionModeSpokenAudio ])))
    fine = NO;
  if (!done(fine, AVAudioSessionErrorCodeBadParam, error)) return NO;
  [self _apxReason:AVAudioSessionRouteChangeReasonCategoryChange change:^(ApxSound *s) {
    if (![s->category isEqual:category]) s->speaker = NO;
    s->category = [category copy];
    s->mode = [mode copy];
    s->options = options;
    s->policy = policy;
  }];
  [self _apxUnmuteForMode];
  return YES;
}
- (BOOL)setMode:(AVAudioSessionMode)mode error:(NSError **)error {
  if (!done(among(mode, self.availableModes), AVAudioSessionErrorCodeBadParam, error)) return NO;
  [self _apxReason:AVAudioSessionRouteChangeReasonCategoryChange change:^(ApxSound *s) { s->mode = [mode copy]; }];
  [self _apxUnmuteForMode];
  return YES;
}
- (BOOL)overrideOutputAudioPort:(AVAudioSessionPortOverride)port error:(NSError **)error {
  BOOL speaker = port == AVAudioSessionPortOverrideSpeaker;
  BOOL fine = port == AVAudioSessionPortOverrideNone || (speaker && self._apxSound.both);
  if (!done(fine, AVAudioSessionErrorCodeBadParam, error)) return NO;
  [self _apxReason:AVAudioSessionRouteChangeReasonOverride change:^(ApxSound *s) { s->speaker = speaker; }];
  return YES;
}
- (BOOL)setPreferredSampleRate:(double)rate error:(NSError **)error {
  _preferredSampleRate = rate;
  return done(YES, 0, error);
}
- (BOOL)setPreferredIOBufferDuration:(NSTimeInterval)duration error:(NSError **)error {
  _preferredIOBufferDuration = duration;
  return done(YES, 0, error);
}

// ---- Active or not ----
- (void)_apxActive:(BOOL)active context:(AVAudioSessionInterruptionContext *)context system:(BOOL)system {
  @synchronized(self) {
    if (_active == active) return;
    _active = active;
    // The order is that of the changes, whoever makes them. They are told outside the lock, on the main queue.
    [self _apxTell:active ? @"apksim.AVAudioSession.active" : @"apksim.AVAudioSession.inactive" with:nil];
    if (active) {
      [self _apxTell:AVAudioSessionDidBecomeActiveNotification with:nil];
    } else {
      id why = [[AVAudioSessionDeactivationContext alloc]
          initApxSource:system ? AVAudioSessionDeactivationSourceSystem : AVAudioSessionDeactivationSourceApp context:context];
      [self _apxTell:AVAudioSessionDidBecomeInactiveNotification with:@{AVAudioSessionDeactivationContextKey : why}];
    }
  }
}
- (BOOL)setActive:(BOOL)active error:(NSError **)error { return [self setActive:active withOptions:0 error:error]; }
- (BOOL)setActive:(BOOL)active withOptions:(AVAudioSessionSetActiveOptions)options error:(NSError **)error {
  if (active) {
    ApxSound *sound = self._apxSound;
    @synchronized(self) {
      if (_interrupted && !sound.mixes) return done(NO, AVAudioSessionErrorCodeInsufficientPriority, error);
      _interrupted = NO;  // one that shares goes on beside what interrupted it
    }
    [self _apxActive:YES context:nil system:NO];
    if (sound->other && !sound.mixes)  // the other app is the one that is interrupted now
      [self _apxReason:AVAudioSessionRouteChangeReasonUnknown change:^(ApxSound *s) { s->other = NO; }];
    return done(YES, 0, error);
  }
  BOOL was;
  @synchronized(self) { was = _active; }
  NSUInteger stopped = was ? ApxAudioPlayersPause() : 0;
  [self _apxActive:NO context:nil system:NO];
  return done(!stopped, AVAudioSessionErrorCodeIsBusy, error);  // it is inactive all the same
}
- (void)activateWithOptions:(AVAudioSessionActivationOptions)options completionHandler:(void (^)(BOOL, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSError *error = nil;
    BOOL fine = [self setActive:YES withOptions:0 error:&error];
    if (handler) handler(fine, error);
  });
}
- (void)deactivateWithOptions:(AVAudioSessionDeactivationOptions)options completionHandler:(void (^)(BOOL, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSError *error = nil;
    BOOL fine = [self setActive:NO withOptions:(AVAudioSessionSetActiveOptions)options error:&error];
    if (handler) handler(fine, error);
  });
}
- (BOOL)_apxInterrupt:(AVAudioSessionInterruptionReason)reason {
  BOOL was;
  @synchronized(self) {
    if (_interrupted) return NO;
    was = _active;
  }
  NSUInteger stopped = ApxAudioPlayersPause();
  if (!was && !stopped) return NO;  // nothing that could be interrupted
  @synchronized(self) { _interrupted = reason != AVAudioSessionInterruptionReasonRouteDisconnected; }
  NSMutableDictionary *info = [@{AVAudioSessionInterruptionTypeKey : @(AVAudioSessionInterruptionTypeBegan),
                                 AVAudioSessionInterruptionReasonKey : @(reason)} mutableCopy];
  if (reason == AVAudioSessionInterruptionReasonAppWasSuspended) info[AVAudioSessionInterruptionWasSuspendedKey] = @YES;
  [self _apxActive:NO context:[[AVAudioSessionInterruptionContext alloc] initApxReason:reason] system:YES];
  [self _apxTell:AVAudioSessionInterruptionNotification with:info];
  return YES;
}
- (BOOL)_apxResume:(BOOL)should {
  @synchronized(self) {
    if (!_interrupted) return NO;
    _interrupted = NO;
  }
  [self _apxTell:AVAudioSessionInterruptionNotification
            with:@{AVAudioSessionInterruptionTypeKey : @(AVAudioSessionInterruptionTypeEnded),
                   AVAudioSessionInterruptionOptionKey : @(should ? AVAudioSessionInterruptionOptionShouldResume : 0)}];
  id context = [[AVAudioSessionResumptionContext alloc]
      initApxRecommendation:should ? AVAudioSessionResumptionRecommendationShouldResume : AVAudioSessionResumptionRecommendationShouldNotResume];
  [self _apxTell:AVAudioSessionResumptionRecommendationNotification with:@{AVAudioSessionResumptionContextKey : context}];
  return YES;
}

// ---- Inputs and outputs ----
- (AVAudioSessionRecordPermission)recordPermission {
  NSInteger a = ApxPermission(@"microphone");
  return !a ? AVAudioSessionRecordPermissionUndetermined : a > 0 ? AVAudioSessionRecordPermissionGranted
                                                                 : AVAudioSessionRecordPermissionDenied;
}
- (void)requestRecordPermission:(void (^)(BOOL))response {
  ApxPermissionAskSimple(@"microphone", @"NSMicrophoneUsageDescription", @"Access the Microphone", ^(NSInteger answer) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ response(answer > 0); });
  });
}
- (NSArray *)availableInputs { return self._apxSound.hears; }
- (BOOL)isInputAvailable { return [[self._apxSound valueForShown:@"inputAvailable"] boolValue]; }
- (AVAudioSessionPortDescription *)preferredInput { return self._apxSound->input; }
- (BOOL)setPreferredInput:(AVAudioSessionPortDescription *)port error:(NSError **)error {
  if (!done(!port || [self.availableInputs containsObject:port], AVAudioSessionErrorCodeBadParam, error)) return NO;
  // UNDOCUMENTED: the reason that is given for the other route.
  [self _apxReason:AVAudioSessionRouteChangeReasonRouteConfigurationChange change:^(ApxSound *s) { s->input = port; }];
  return YES;
}
static NSArray *choice(NSArray *all) { return all.count > 1 ? all : nil; }
- (NSArray *)inputDataSources { return choice(self.currentRoute.inputs.firstObject.dataSources); }
- (AVAudioSessionDataSourceDescription *)inputDataSource { return self.currentRoute.inputs.firstObject.selectedDataSource; }
- (BOOL)setInputDataSource:(AVAudioSessionDataSourceDescription *)source error:(NSError **)error {
  AVAudioSessionPortDescription *port = self.currentRoute.inputs.firstObject;
  return port ? [port setPreferredDataSource:source error:error] : done(!source, AVAudioSessionErrorCodeBadParam, error);
}
- (NSArray *)outputDataSources { return choice(self.currentRoute.outputs.firstObject.dataSources); }
- (AVAudioSessionDataSourceDescription *)outputDataSource { return self.currentRoute.outputs.firstObject.selectedDataSource; }
- (BOOL)setOutputDataSource:(AVAudioSessionDataSourceDescription *)source error:(NSError **)error {
  return done(!source, AVAudioSessionErrorCodeBadParam, error);  // no output has several
}
- (NSInteger)maximumInputNumberOfChannels { return channelsOf(self.currentRoute.inputs); }
- (NSInteger)maximumOutputNumberOfChannels { return channelsOf(self.currentRoute.outputs); }
- (NSInteger)inputNumberOfChannels { return [[self._apxSound valueForShown:@"inputNumberOfChannels"] integerValue]; }
- (NSInteger)outputNumberOfChannels { return [[self._apxSound valueForShown:@"outputNumberOfChannels"] integerValue]; }
- (NSInteger)preferredInputNumberOfChannels { return self._apxSound->inputs; }
- (NSInteger)preferredOutputNumberOfChannels { return self._apxSound->outputs; }
- (BOOL)setPreferredInputNumberOfChannels:(NSInteger)n error:(NSError **)error {
  if (!done(n >= 1 && n <= self.maximumInputNumberOfChannels, AVAudioSessionErrorCodeBadParam, error)) return NO;
  [self _apxReason:AVAudioSessionRouteChangeReasonRouteConfigurationChange change:^(ApxSound *s) { s->inputs = n; }];
  return YES;
}
- (BOOL)setPreferredOutputNumberOfChannels:(NSInteger)n error:(NSError **)error {
  if (!done(n >= 1 && n <= self.maximumOutputNumberOfChannels, AVAudioSessionErrorCodeBadParam, error)) return NO;
  [self _apxReason:AVAudioSessionRouteChangeReasonRouteConfigurationChange change:^(ApxSound *s) { s->outputs = n; }];
  return YES;
}
- (float)outputVolume { return self._apxSound->volume; }
- (double)sampleRate { return _preferredSampleRate ?: 48000; }
- (NSTimeInterval)outputLatency { return 0.01; }
- (NSTimeInterval)inputLatency { return self.currentRoute.inputs.count ? 0.01 : 0; }
- (NSTimeInterval)IOBufferDuration { return _preferredIOBufferDuration ?: 0.0213; }
- (BOOL)isInputGainSettable { return NO; }
- (float)inputGain { return 1; }
- (BOOL)setInputGain:(float)gain error:(NSError **)error { return done(NO, AVAudioSessionErrorCodeResourceNotAvailable, error); }
- (AVAudioStereoOrientation)preferredInputOrientation { @synchronized(self) { return _orientation; } }
- (AVAudioStereoOrientation)inputOrientation {  // means something only for a microphone that hears in stereo
  BOOL stereo = [self.inputDataSource.selectedPolarPattern isEqual:AVAudioSessionPolarPatternStereo];
  return stereo ? self.preferredInputOrientation : AVAudioStereoOrientationNone;
}
- (BOOL)setPreferredInputOrientation:(AVAudioStereoOrientation)orientation error:(NSError **)error {
  if (!done(orientation >= AVAudioStereoOrientationNone && orientation <= AVAudioStereoOrientationLandscapeLeft,
            AVAudioSessionErrorCodeBadParam, error))
    return NO;
  @synchronized(self) { _orientation = orientation; }
  return YES;
}
- (void)prepareRouteSelectionForPlaybackWithCompletionHandler:(void (^)(BOOL, AVAudioSessionRouteSelection))handler {
  BOOL away = [self.currentRoute.outputs.firstObject.portType isEqual:AVAudioSessionPortAirPlay];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (handler) handler(YES, away ? AVAudioSessionRouteSelectionExternal : AVAudioSessionRouteSelectionLocal);
  });
}

// ---- Who plays ----
- (BOOL)isOtherAudioPlaying { return self._apxSound->other; }
- (BOOL)secondaryAudioShouldBeSilencedHint {
  ApxSound *s = self._apxSound;
  return s->other && !s->otherMixes;
}
- (AVAudioSessionRenderingMode)renderingMode { return AVAudioSessionRenderingModeNotApplicable; }  // no car plays its films
- (NSArray *)supportedOutputChannelLayouts {
  BOOL fits = among(self.currentRoute.outputs.firstObject.portType, @[ AVAudioSessionPortCarAudio, AVAudioSessionPortAirPlay ]);
  @synchronized(self) { fits = fits && _active && _candidate; }
  return fits ? @[ [[AVAudioChannelLayout alloc] initWithLayoutTag:kAudioChannelLayoutTag_Stereo] ] : @[];
}
- (BOOL)isOutputMuted { return gMuted; }
- (void)_apxMute:(BOOL)muted {
  if (atomic_exchange(&gMuted, muted) == muted) return;
  [self _apxTell:AVAudioSessionOutputMuteStateChangeNotification with:@{AVAudioSessionMuteStateKey : @(muted)}];
}
- (void)_apxUnmuteForMode {
  ApxSound *s = self._apxSound;
  if (s.both && ![s->mode isEqual:AVAudioSessionModeDefault]) [self _apxMute:NO];
}
- (BOOL)setOutputMuted:(BOOL)muted error:(NSError **)error {
  ApxSound *s = self._apxSound;
  if (!done(!s.both || [s->mode isEqual:AVAudioSessionModeDefault], AVAudioSessionErrorCodeIncompatibleCategory, error)) return NO;
  [self _apxMute:muted];
  return YES;
}
- (AVAudioSessionPromptStyle)promptStyle {  // UNDOCUMENTED: what is best beside which other sound
  return self._apxSound->other ? AVAudioSessionPromptStyleShort : AVAudioSessionPromptStyleNormal;
}

// ---- Wishes: kept, and heeded where there is something to heed ----
#define WISH(getter, setter, ivar) \
  -(BOOL)getter { @synchronized(self) { return ivar; } } \
  -(BOOL)setter : (BOOL)wish error : (NSError **)error { \
    @synchronized(self) { ivar = wish; } \
    return done(YES, 0, error); \
  }
WISH(prefersInterruptionOnRouteDisconnect, setPrefersInterruptionOnRouteDisconnect, _endsWithRoute)
WISH(isNowPlayingCandidate, setIsNowPlayingCandidate, _candidate)
WISH(supportsMultichannelContent, setSupportsMultichannelContent, _multichannel)
WISH(prefersNoInterruptionsFromSystemAlerts, setPrefersNoInterruptionsFromSystemAlerts, _noAlerts)
WISH(allowHapticsAndSystemSoundsDuringRecording, setAllowHapticsAndSystemSoundsDuringRecording, _haptics)
WISH(prefersEchoCancelledInput, setPrefersEchoCancelledInput, _echo)
- (BOOL)isEchoCancelledInputAvailable { return NO; }
- (BOOL)isEchoCancelledInputEnabled { return NO; }
- (BOOL)setAggregatedIOPreference:(AVAudioSessionIOType)type error:(NSError **)error {
  return done(type <= AVAudioSessionIOTypeAggregated, AVAudioSessionErrorCodeBadParam, error);
}
- (BOOL)isMicrophoneInjectionAvailable { return NO; }
- (AVAudioSessionMicrophoneInjectionMode)preferredMicrophoneInjectionMode { @synchronized(self) { return _injection; } }
- (BOOL)setPreferredMicrophoneInjectionMode:(AVAudioSessionMicrophoneInjectionMode)mode error:(NSError **)error {
  if (!done(mode == AVAudioSessionMicrophoneInjectionModeNone || mode == AVAudioSessionMicrophoneInjectionModeSpokenAudio,
            AVAudioSessionErrorCodeBadParam, error))
    return NO;
  @synchronized(self) { _injection = mode; }
  return YES;
}

// ---- The control command ----
- (void)_apxUnplug:(NSString *)kind {
  BOOL ends;
  ApxSound *s = self._apxSound;
  @synchronized(self) { ends = _active && _candidate && _endsWithRoute && !s.mixes; }
  AVAudioSessionRouteDescription *before = [self _apxReason:AVAudioSessionRouteChangeReasonOldDeviceUnavailable change:^(ApxSound *n) {
    NSMutableArray *left = [n->attached mutableCopy];
    [left removeObject:kind];
    n->attached = left;
    if (n->input && ![n.hears containsObject:n->input]) n->input = nil;
  }];
  if (before && ends) [self _apxInterrupt:AVAudioSessionInterruptionReasonRouteDisconnected];
}
static NSString *names(NSArray<AVAudioSessionPortDescription *> *ports) {
  return ports.count ? [[ports valueForKey:@"portType"] componentsJoinedByString:@"+"] : @"-";
}
- (NSString *)_apxState {
  ApxSound *s = self._apxSound;
  AVAudioSessionRouteDescription *r = s.route;
  BOOL active, interrupted;
  @synchronized(self) {
    active = _active;
    interrupted = _interrupted;
  }
  return [NSString stringWithFormat:@"%@ %@ %@ in %@ out %@ volume %.2f%@%@",
                                    [s->category stringByReplacingOccurrencesOfString:@"AVAudioSessionCategory" withString:@""],
                                    [s->mode stringByReplacingOccurrencesOfString:@"AVAudioSessionMode" withString:@""],
                                    interrupted ? @"interrupted" : active ? @"active" : @"inactive", names(r.inputs), names(r.outputs), s->volume,
                                    gMuted ? @" muted" : @"", !s->other ? @"" : s->otherMixes ? @" other mix" : @" other on"];
}
- (NSString *)_apxCommand:(NSString *)what with:(NSString *)word {
  if ([what isEqual:@"connect"] || [what isEqual:@"disconnect"]) {
    if (!among(word, KINDS)) return [@"error: audio connect|disconnect " stringByAppendingString:[KINDS componentsJoinedByString:@"|"]];
    BOOL there = [self._apxSound->attached containsObject:word], on = [what isEqual:@"connect"];
    if (there == on) return on ? @"error: it is connected already" : @"error: it is not connected";
    if (on)
      [self _apxReason:AVAudioSessionRouteChangeReasonNewDeviceAvailable change:^(ApxSound *s) {
        s->attached = [s->attached arrayByAddingObject:word];
      }];
    else [self _apxUnplug:word];
  } else if ([what isEqual:@"microphone"]) {
    if (!among(word, @[ @"on", @"off" ])) return @"error: audio microphone on|off";
    BOOL on = [word isEqual:@"on"];
    AVAudioSessionPortDescription *port = portOf(@"microphone", YES);
    [self _apxReason:on ? AVAudioSessionRouteChangeReasonNewDeviceAvailable : AVAudioSessionRouteChangeReasonOldDeviceUnavailable
              change:^(ApxSound *s) {
                s->microphone = on;
                if (!on && s->input == port) s->input = nil;
              }];
  } else if ([what isEqual:@"interrupt"]) {
    NSArray *reasons = @[ @"other", @"mic-muted", @"route", @"background", @"suspended" ];
    NSUInteger at = word ? [reasons indexOfObject:word] : 0;
    if (at == NSNotFound) return [@"error: audio interrupt " stringByAppendingString:[reasons componentsJoinedByString:@"|"]];
    if (![self _apxInterrupt:(AVAudioSessionInterruptionReason)at]) return @"error: nothing plays that could be interrupted";
  } else if ([what isEqual:@"resume"]) {
    if (word && ![word isEqual:@"no"]) return @"error: audio resume [no]";
    if (![self _apxResume:!word]) return @"error: it is not interrupted";
  } else if ([what isEqual:@"volume"]) {
    double level = 0;
    if (!word || !ApxNumber(word, &level) || level < 0 || level > 1) return @"error: audio volume 0..1";
    [self _apxReason:AVAudioSessionRouteChangeReasonUnknown change:^(ApxSound *s) { s->volume = (float)level; }];
    if (gMuted) [self _apxTell:AVAudioSessionUserIntentToUnmuteOutputNotification with:nil];
  } else if ([what isEqual:@"other"]) {
    if (!among(word, @[ @"on", @"mix", @"off" ])) return @"error: audio other on|mix|off";
    BOOL on = ![word isEqual:@"off"], mix = [word isEqual:@"mix"], before = self.secondaryAudioShouldBeSilencedHint, active;
    @synchronized(self) { active = _active; }
    if (on && !mix && active && !self._apxSound.mixes) return @"error: the app does not share: audio interrupt";
    [self _apxReason:AVAudioSessionRouteChangeReasonUnknown change:^(ApxSound *s) {
      s->other = on;
      s->otherMixes = mix;
    }];
    BOOL now = self.secondaryAudioShouldBeSilencedHint;
    if (now != before && active && UIApplication.sharedApplication.applicationState != UIApplicationStateBackground)
      [self _apxTell:AVAudioSessionSilenceSecondaryAudioHintNotification
                with:@{AVAudioSessionSilenceSecondaryAudioHintTypeKey : @(now ? AVAudioSessionSilenceSecondaryAudioHintTypeBegin
                                                                             : AVAudioSessionSilenceSecondaryAudioHintTypeEnd)}];
  } else if (![what isEqual:@"state"]) {
    return @"error: audio state|connect KIND|disconnect KIND|microphone on|off|interrupt [REASON]|resume [no]|volume 0..1|other on|mix|off";
  }
  return self._apxState;
}
@end
char *ApxAudioCommand(int argc, char **argv) {
  NSString *what = argc > 1 ? @(argv[1]) : @"state", *word = argc > 2 ? @(argv[2]) : nil;
  if (argc > 3 || !what || (argc > 2 && !word)) return strdup("error: too many words");
  return strdup([AVAudioSession.sharedInstance _apxCommand:what with:word].UTF8String);
}

// Their methods are in the classes above; an @implementation of the category is what lets class_getProperty find the properties.
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
@implementation AVAudioSession (ApxDetails)
@end
@implementation AVAudioSessionPortDescription (ApxDetails)
@end
