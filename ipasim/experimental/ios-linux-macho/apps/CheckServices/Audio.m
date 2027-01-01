// The audio session: where sound goes as things are plugged in, interruptions, and what the user does outside of the app.
#import <AVFoundation/AVFoundation.h>
#import "Check.h"

static NSMutableArray<NSNotification *> *gTold;  // under @synchronized on itself: routes are told of on another thread
static BOOL gRouteOnMain;
static NSNotification *last(NSString *name) {
  @synchronized(gTold) {
    for (NSNotification *n in gTold.reverseObjectEnumerator) if ([n.name isEqual:name]) return n;
    return nil;
  }
}
static NSNotification *told(NSString *name) {  // waits for it, and forgets everything before
  if (!waits(^BOOL { return last(name) != nil; })) return nil;
  @synchronized(gTold) {  // both at once: what comes in between would be forgotten unseen
    NSNotification *n = last(name);
    [gTold removeAllObjects];
    return n;
  }
}
static NSString *route(AVAudioSessionRouteDescription *r) {
  return [NSString stringWithFormat:@"%@>%@", [[r.inputs valueForKey:@"portType"] componentsJoinedByString:@"+"],
                                    [[r.outputs valueForKey:@"portType"] componentsJoinedByString:@"+"]];
}
@interface AudioWatcher : NSObject <AVSpeechSynthesizerDelegate> {
 @public
  NSMutableArray *changes, *markers;
  BOOL spoken;
}
@end
@implementation AudioWatcher
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)o change:(NSDictionary *)c context:(void *)x {
  [changes addObject:[NSString stringWithFormat:@"%@ %@ %@", key, c[NSKeyValueChangeOldKey], c[NSKeyValueChangeNewKey]]];
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s willSpeakMarker:(AVSpeechSynthesisMarker *)m utterance:(AVSpeechUtterance *)u {
  [markers addObject:m];
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s didFinishSpeechUtterance:(AVSpeechUtterance *)u { spoken = YES; }
@end

static NSData *silence(void) {  // a WAV file of 20 s
  uint32_t rate = 8000, bytes = rate * 20;
  NSMutableData *d = [NSMutableData data];
  uint32_t riff = 36 + bytes, sixteen = 16;
  uint16_t format[] = {1, 1}, block[] = {1, 8};
  [d appendBytes:"RIFF" length:4];
  [d appendBytes:&riff length:4];
  [d appendBytes:"WAVEfmt " length:8];
  [d appendBytes:&sixteen length:4];
  [d appendBytes:format length:4];
  [d appendBytes:&rate length:4];
  [d appendBytes:&rate length:4];
  [d appendBytes:block length:4];
  [d appendBytes:"data" length:4];
  [d appendBytes:&bytes length:4];
  [d increaseLengthBy:bytes];
  return d;
}

static void checkRoutes(AVAudioSession *s) {
  NSError *error = nil;
  NSString *reason = AVAudioSessionRouteChangeReasonKey, *before = AVAudioSessionRouteChangePreviousRouteKey, *changed = AVAudioSessionRouteChangeNotification;
  CHECK([s setCategory:AVAudioSessionCategoryPlayback error:&error] && [s setActive:YES error:&error]);
  NEED(told(AVAudioSessionDidBecomeActiveNotification) != nil);
  SAME(route(s.currentRoute), @">Speaker");
  CHECK(s.currentRoute.outputs[0].channels.count == 2 && s.currentRoute.outputs[0].channels[1].channelLabel == kAudioChannelLabel_Right);
  SAME(s.currentRoute.outputs[0].channels[1].owningPortUID, s.currentRoute.outputs[0].UID);
  PLEASE(@"audio connect headset");
  NSNotification *n = told(changed);
  CHECK([n.userInfo[reason] intValue] == AVAudioSessionRouteChangeReasonNewDeviceAvailable && !gRouteOnMain);
  SAME(route(n.userInfo[before]), @">Speaker");
  SAME(route(s.currentRoute), @">Headphones");
  CHECK(s.availableInputs.count == 0 && s.inputAvailable);  // a category that only plays

  // Playing and recording: the headset's own microphone, then the phone's by choice.
  CHECK([s setCategory:AVAudioSessionCategoryPlayAndRecord error:NULL]);
  // The category changes both the route and the inputs, on separate queues. Wait for both before asking for another input.
  NSString *inputs = AVAudioSessionAvailableInputsChangeNotification;
  CHECK(waits(^BOOL { return last(changed) && last(inputs); }));
  CHECK([last(changed).userInfo[reason] intValue] == AVAudioSessionRouteChangeReasonCategoryChange);
  @synchronized(gTold) { [gTold removeAllObjects]; }
  SAME(route(s.currentRoute), @"MicrophoneWired>Headphones");
  CHECK(s.availableInputs.count == 1);
  PLEASE(@"audio microphone on");
  CHECK(told(inputs) != nil);
  CHECK(s.availableInputs.count == 2);
  AVAudioSessionPortDescription *phone = nil;
  for (AVAudioSessionPortDescription *p in s.availableInputs) if ([p.portType isEqual:AVAudioSessionPortBuiltInMic]) phone = p;
  NEED(phone != nil);
  CHECK(!s.inputDataSources && ![s setPreferredInputNumberOfChannels:2 error:&error] && error);
  CHECK([s setPreferredInput:phone error:&error] && !error && s.preferredInput == phone);
  SAME(route(s.currentRoute), @"MicrophoneBuiltIn>Headphones");
  CHECK(s.inputDataSources.count == 3 && s.inputNumberOfChannels == 1);
  AVAudioSessionDataSourceDescription *front = nil;
  for (AVAudioSessionDataSourceDescription *d in s.inputDataSources) if ([d.orientation isEqual:AVAudioSessionOrientationFront]) front = d;
  NEED(front != nil);
  CHECK(told(changed) != nil);
  CHECK([s setInputDataSource:front error:&error] && s.inputDataSource == front && phone.preferredDataSource == front);
  CHECK([told(changed).userInfo[reason] intValue] == AVAudioSessionRouteChangeReasonRouteConfigurationChange);
  CHECK(![front setPreferredPolarPattern:AVAudioSessionPolarPatternSubcardioid error:&error] && error);
  SAME(front.selectedPolarPattern, AVAudioSessionPolarPatternOmnidirectional);
  CHECK(s.maximumInputNumberOfChannels == 1 && s.inputOrientation == AVAudioStereoOrientationNone);
  CHECK([front setPreferredPolarPattern:AVAudioSessionPolarPatternStereo error:NULL] && [s setPreferredInputOrientation:AVAudioStereoOrientationPortrait error:NULL]);
  CHECK(s.maximumInputNumberOfChannels == 2 && [s setPreferredInputNumberOfChannels:2 error:NULL] && s.inputNumberOfChannels == 2);
  CHECK(s.inputOrientation == AVAudioStereoOrientationPortrait);
  CHECK(![s setPreferredInput:s.currentRoute.outputs[0] error:&error]);

  // The speaker, for as long as the route stays; and as the category's own choice, whatever is plugged in.
  CHECK([s overrideOutputAudioPort:AVAudioSessionPortOverrideSpeaker error:NULL]);
  SAME(route(s.currentRoute), @"MicrophoneBuiltIn>Speaker");
  CHECK([told(changed).userInfo[reason] intValue] == AVAudioSessionRouteChangeReasonOverride || waits(^BOOL {
    return [last(changed).userInfo[reason] intValue] == AVAudioSessionRouteChangeReasonOverride;
  }));
  CHECK([s overrideOutputAudioPort:AVAudioSessionPortOverrideNone error:NULL]);
  SAME(route(s.currentRoute), @"MicrophoneBuiltIn>Headphones");
  CHECK([s setPreferredInput:nil error:NULL] && [s setCategory:AVAudioSessionCategoryPlayAndRecord withOptions:AVAudioSessionCategoryOptionDefaultToSpeaker error:NULL]);
  SAME(s.currentRoute.outputs[0].portType, AVAudioSessionPortBuiltInSpeaker);
  CHECK([s setCategory:AVAudioSessionCategoryPlayAndRecord error:NULL]);

  // Bluetooth: for music without a question, for calls only with the option.
  PLEASE(@"audio disconnect headset");
  CHECK(waits(^BOOL { return [route(s.currentRoute) isEqual:@"MicrophoneBuiltIn>Receiver"]; }));
  PLEASE(@"audio connect bluetooth");
  waits(^BOOL { return s.inputAvailable && [s setCategory:AVAudioSessionCategoryPlayback error:NULL] && [route(s.currentRoute) isEqual:@">BluetoothA2DPOutput"]; });
  SAME(route(s.currentRoute), @">BluetoothA2DPOutput");
  CHECK([s setCategory:AVAudioSessionCategoryPlayAndRecord error:NULL]);
  SAME(route(s.currentRoute), @"MicrophoneBuiltIn>Receiver");
  CHECK([s setCategory:AVAudioSessionCategoryPlayAndRecord withOptions:AVAudioSessionCategoryOptionAllowBluetoothA2DP error:NULL]);
  SAME(route(s.currentRoute), @"MicrophoneBuiltIn>BluetoothA2DPOutput");
  CHECK([s setCategory:AVAudioSessionCategoryPlayAndRecord
           withOptions:AVAudioSessionCategoryOptionAllowBluetoothHFP | AVAudioSessionCategoryOptionAllowBluetoothA2DP |
                       AVAudioSessionCategoryOptionBluetoothHighQualityRecording error:NULL]);
  SAME(route(s.currentRoute), @"BluetoothHFP>BluetoothHFP");
  AVAudioSessionPortExtensionBluetoothMicrophone *more = s.currentRoute.inputs[0].bluetoothMicrophoneExtension;
  CHECK(more.highQualityRecording.supported && more.highQualityRecording.enabled && !more.farFieldCapture.supported && !phone.bluetoothMicrophoneExtension);
  CHECK([s setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeVoiceChat options:0 error:NULL]);
  SAME(route(s.currentRoute), @"BluetoothHFP>BluetoothHFP");
  PLEASE(@"audio disconnect bluetooth");
  CHECK(waits(^BOOL { return [route(s.currentRoute) isEqual:@"MicrophoneBuiltIn>Receiver"]; }));
  // An override goes with the route that it was for: not when something comes that it would not use, and with headphones.
  CHECK([s setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeDefault options:0 error:NULL] && [s overrideOutputAudioPort:AVAudioSessionPortOverrideSpeaker error:NULL]);
  PLEASE(@"audio connect bluetooth"), PLEASE(@"audio disconnect bluetooth"), PLEASE(@"audio volume 0.4");
  CHECK(waits(^BOOL { return fabsf(s.outputVolume - .4f) < .01f; }));
  SAME(route(s.currentRoute), @"MicrophoneBuiltIn>Speaker");
  @synchronized(gTold) { [gTold removeAllObjects]; }
  PLEASE(@"audio connect headphones");
  n = told(changed);
  CHECK([n.userInfo[reason] intValue] == AVAudioSessionRouteChangeReasonNewDeviceAvailable && [route(n.userInfo[before]) isEqual:@"MicrophoneBuiltIn>Speaker"]);
  SAME(route(s.currentRoute), @"MicrophoneBuiltIn>Headphones");
  PLEASE(@"audio disconnect headphones"), PLEASE(@"audio volume 0.5");
  CHECK(waits(^BOOL { return [route(s.currentRoute) isEqual:@"MicrophoneBuiltIn>Receiver"] && s.outputVolume == .5f; }));
  PLEASE(@"audio microphone off");
  CHECK(waits(^BOOL { return !s.inputAvailable; }));
  CHECK(![s setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeDefault routeSharingPolicy:AVAudioSessionRouteSharingPolicyLongFormAudio options:0 error:NULL]);
  CHECK([s setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault routeSharingPolicy:AVAudioSessionRouteSharingPolicyLongFormAudio options:0 error:NULL]);
  CHECK(s.routeSharingPolicy == AVAudioSessionRouteSharingPolicyLongFormAudio);
}

static void checkStops(AVAudioSession *s, AudioWatcher *w) {
  NSError *error = nil;
  CHECK([s setCategory:AVAudioSessionCategoryPlayback error:NULL] && [s setActive:YES error:NULL]);
  AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithData:silence() error:&error];
  NEED(player != nil);
  CHECK([player play] && player.playing);
  waits(^BOOL { return last(AVAudioSessionRouteChangeNotification) != nil; });
  @synchronized(gTold) { [gTold removeAllObjects]; }
  PLEASE(@"audio interrupt");
  NEED(waits(^BOOL { return last(AVAudioSessionInterruptionNotification) != nil; }));
  AVAudioSessionDeactivationContext *why = last(AVAudioSessionDidBecomeInactiveNotification).userInfo[AVAudioSessionDeactivationContextKey];
  CHECK(why.source == AVAudioSessionDeactivationSourceSystem && why.interruptionContext && why.interruptionContext.reason == AVAudioSessionInterruptionReasonDefault);
  NSDictionary *info = told(AVAudioSessionInterruptionNotification).userInfo;
  SAME(info[AVAudioSessionInterruptionTypeKey], @(AVAudioSessionInterruptionTypeBegan));
  CHECK(!player.playing);
  CHECK(![s setActive:YES error:&error] && error.code == AVAudioSessionErrorCodeInsufficientPriority);
  PLEASE(@"audio resume");
  NEED(waits(^BOOL { return last(AVAudioSessionResumptionRecommendationNotification) != nil; }));
  AVAudioSessionResumptionContext *then = last(AVAudioSessionResumptionRecommendationNotification).userInfo[AVAudioSessionResumptionContextKey];
  CHECK(then && then.recommendation == AVAudioSessionResumptionRecommendationShouldResume);
  info = told(AVAudioSessionInterruptionNotification).userInfo;
  SAME(info[AVAudioSessionInterruptionTypeKey], @(AVAudioSessionInterruptionTypeEnded));
  SAME(info[AVAudioSessionInterruptionOptionKey], @(AVAudioSessionInterruptionOptionShouldResume));

  // A session that shares goes on by itself, and can be interrupted again.
  CHECK([s setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:NULL] && [s setActive:YES error:NULL]);
  for (int i = 0; i < 2; i++) {
    PLEASE(@"audio interrupt");
    NEED((info = told(AVAudioSessionInterruptionNotification).userInfo) != nil);
    SAME(info[AVAudioSessionInterruptionTypeKey], @(AVAudioSessionInterruptionTypeBegan));
    CHECK([s setActive:YES error:&error] && !error);
  }
  CHECK([s setCategory:AVAudioSessionCategoryPlayback error:NULL]);

  // Headphones are pulled out while music plays: it stops, unless the app does not want that.
  __block BOOL answered = NO;
  [s activateWithOptions:0 completionHandler:^(BOOL active, NSError *e) { answered = active && !e; }];
  CHECK(waits(^BOOL { return answered; }) && [player play]);
  PLEASE(@"audio connect headphones");
  waits(^BOOL { return [route(s.currentRoute) isEqual:@">Headphones"]; });
  PLEASE(@"audio disconnect headphones");
  NEED((info = told(AVAudioSessionInterruptionNotification).userInfo) != nil);
  SAME(info[AVAudioSessionInterruptionReasonKey], @(AVAudioSessionInterruptionReasonRouteDisconnected));
  CHECK(!player.playing && [s setActive:YES error:NULL] && [player play]);
  CHECK([s setPrefersInterruptionOnRouteDisconnect:NO error:NULL]);
  PLEASE(@"audio connect headphones");
  waits(^BOOL { return [route(s.currentRoute) isEqual:@">Headphones"]; });
  PLEASE(@"audio disconnect headphones");
  CHECK(waits(^BOOL { return [route(s.currentRoute) isEqual:@">Speaker"]; }) && player.playing);
  [s setPrefersInterruptionOnRouteDisconnect:YES error:NULL];

  // What still plays when the session ends is stopped, and said to be an error; the session ends all the same.
  @synchronized(gTold) { [gTold removeAllObjects]; }
  CHECK(![s setActive:NO error:&error] && error.code == AVAudioSessionErrorCodeIsBusy && !player.playing);
  why = told(AVAudioSessionDidBecomeInactiveNotification).userInfo[AVAudioSessionDeactivationContextKey];
  CHECK(why && why.source == AVAudioSessionDeactivationSourceApp && !why.interruptionContext);
  CHECK([s setActive:NO error:&error] && !error);

  // The volume, and muting.
  [s addObserver:w forKeyPath:@"outputVolume" options:NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew context:NULL];
  CHECK([s setOutputMuted:YES error:NULL] && s.outputMuted);
  SAME(told(AVAudioSessionOutputMuteStateChangeNotification).userInfo[AVAudioSessionMuteStateKey], @YES);
  PLEASE(@"audio volume 0.75");
  CHECK(told(AVAudioSessionUserIntentToUnmuteOutputNotification) != nil);
  SAME(w->changes, @[ @"outputVolume 0.5 0.75" ]);
  [s removeObserver:w forKeyPath:@"outputVolume"];
  CHECK([s setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeVoiceChat options:0 error:NULL] && !s.outputMuted);
  CHECK(![s setOutputMuted:YES error:&error] && error);

  // Another app plays: this one hears of it only while it shares.
  CHECK([s setCategory:AVAudioSessionCategoryAmbient mode:AVAudioSessionModeDefault options:0 error:NULL] && [s setActive:YES error:NULL]);
  PLEASE(@"audio other on");
  NEED((info = told(AVAudioSessionSilenceSecondaryAudioHintNotification).userInfo) != nil);
  SAME(info[AVAudioSessionSilenceSecondaryAudioHintTypeKey], @(AVAudioSessionSilenceSecondaryAudioHintTypeBegin));
  CHECK(s.otherAudioPlaying && s.secondaryAudioShouldBeSilencedHint);
  CHECK([s setCategory:AVAudioSessionCategoryPlayback error:NULL] && [s setActive:YES error:NULL] && !s.otherAudioPlaying);
  CHECK([s setActive:NO error:NULL] && [s setCategory:AVAudioSessionCategorySoloAmbient error:NULL]);
}

void checkAudio(void) {
  AVAudioSession *s = AVAudioSession.sharedInstance;
  AudioWatcher *w = [AudioWatcher new];
  w->changes = [NSMutableArray array];
  w->markers = [NSMutableArray array];
  gTold = [NSMutableArray array];
  id token = [NSNotificationCenter.defaultCenter addObserverForName:nil object:s queue:nil usingBlock:^(NSNotification *n) {
    if ([n.name isEqual:AVAudioSessionRouteChangeNotification]) gRouteOnMain |= NSThread.isMainThread;
    @synchronized(gTold) { [gTold addObject:n]; }
  }];
  checkRoutes(s);
  checkStops(s, w);
  [NSNotificationCenter.defaultCenter removeObserver:token];

  AVSpeechSynthesizer *voice = [AVSpeechSynthesizer new];
  voice.delegate = w;
  AVSpeechUtterance *two = [AVSpeechUtterance speechUtteranceWithString:@"Good morning"];
  two.rate = AVSpeechUtteranceMaximumSpeechRate;
  [voice speakUtterance:two];
  CHECK(waits(^BOOL { return w->spoken; }));
  AVSpeechSynthesisMarker *word = [[AVSpeechSynthesisMarker alloc] initWithWordRange:NSMakeRange(5, 7) atByteSampleOffset:0];
  CHECK(w->markers.count == 2 && [w->markers.lastObject isEqual:word] && word.mark == AVSpeechSynthesisMarkerMarkWord);
  AVSpeechSynthesisMarker *book = [[AVSpeechSynthesisMarker alloc] initWithBookmarkName:@"here" atByteSampleOffset:48];
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:book requiringSecureCoding:YES error:NULL];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:AVSpeechSynthesisMarker.class fromData:kept error:NULL], book);
  CHECK([[book copy] isEqual:book] && ![book isEqual:word]);
}
