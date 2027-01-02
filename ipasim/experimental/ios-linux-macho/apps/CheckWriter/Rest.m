// What an item tells an app while it plays, layers in its time, and what a phone without a camera, a recognizer and a classifier answers.
#import "Check.h"
#import <AVKit/AVKit.h>
#import <SoundAnalysis/SoundAnalysis.h>
#import <Speech/Speech.h>

static NSString *raised(void (^block)(void)) {
  @try { block(); } @catch (NSException *e) { return e.name; }
  return nil;
}

// ---- Playing ----
@interface Reader : NSObject <AVPlayerItemLegibleOutputPushDelegate> {
 @package
  NSMutableArray<NSArray<NSAttributedString *> *> *_all;
  NSMutableArray<NSNumber *> *_times;
  int _flushed;
}
@end
@implementation Reader
- (void)legibleOutput:(AVPlayerItemLegibleOutput *)o didOutputAttributedStrings:(NSArray *)strings nativeSampleBuffers:(NSArray *)samples forItemTime:(CMTime)time {
  CHECK(NSThread.isMainThread);
  [_all addObject:strings];
  [_times addObject:@(CMTimeGetSeconds(time))];
}
- (void)outputSequenceWasFlushed:(AVPlayerItemOutput *)o { _flushed++; }
@end
static void go(AVPlayer *p, double seconds) {
  __block BOOL there = NO;
  [p seekToTime:at(seconds) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) { there = YES; }];
  WAIT(there);
}
static void texts(void) {
  AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:film(@"texts.mp4")]];
  AVPlayerItem *item = p.currentItem;
  Reader *reader = [Reader new];
  reader->_all = [NSMutableArray array];
  reader->_times = [NSMutableArray array];
  AVPlayerItemLegibleOutput *o = [AVPlayerItemLegibleOutput new];
  CHECK([o.textStylingResolution isEqual:AVPlayerItemLegibleOutputTextStylingResolutionDefault] && !o.suppressesPlayerRendering);
  [o setDelegate:reader queue:dispatch_get_main_queue()];
  CHECK(o.delegate == reader && o.delegateQueue == dispatch_get_main_queue());
  [item addOutput:o];
  CHECK([item.outputs isEqual:@[ o ]]);
  WAIT(item.status == AVPlayerItemStatusReadyToPlay);
  AVMediaSelectionGroup *group = [item.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible];
  if (!group.options.count) return CHECK(!"a track of texts");
  [item selectMediaOption:group.options[0] inMediaSelectionGroup:group];
  go(p, 1);
  WAIT(reader->_all.lastObject.count);
  NSString *text = reader->_all.lastObject.firstObject.string;
  CHECK(text.length > 0);
  CHECK(reader->_times.lastObject.doubleValue <= 1);
  go(p, 1.8);
  WAIT(reader->_all.count > 1 && !reader->_all.lastObject.count);
  CHECK(reader->_flushed == 2);
  NSUInteger told = reader->_all.count;
  [item removeOutput:o];
  go(p, 1);
  CHECK(reader->_all.count == told && !item.outputs.count);

  AVPlayerItemMetadataOutput *m = [[AVPlayerItemMetadataOutput alloc] initWithIdentifiers:nil];
  [item addOutput:m];
  CHECK(!m.delegate && item.outputs.count == 1);
  AVPlayerItemMetadataCollector *c = [[AVPlayerItemMetadataCollector alloc] initWithIdentifiers:nil classifyingLabels:nil];
  [item addMediaDataCollector:c];
  [item addMediaDataCollector:c];
  CHECK([item.mediaDataCollectors isEqual:@[ c ]]);
  [item removeMediaDataCollector:c];
  CHECK(!item.mediaDataCollectors.count);
}
static void layers(void) {
  AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:film(@"numbers.mp4")]];
  WAIT(p.currentItem.status == AVPlayerItemStatusReadyToPlay);
  CALayer *root = UIApplication.sharedApplication.delegate.window.layer;
  AVSynchronizedLayer *l = [AVSynchronizedLayer synchronizedLayerWithPlayerItem:p.currentItem];
  CHECK(l.playerItem == p.currentItem);
  [root addSublayer:l];
  double (^time)(void) = ^{ return [l convertTime:CACurrentMediaTime() fromLayer:nil]; };
  go(p, 0.5);
  WAIT(fabs(time() - 0.5) < 0.02);
  CHECK(l.speed == 0);
  [p play];
  WAIT(l.speed == 1);
  WAIT(CMTimeGetSeconds(p.currentTime) > 0.7);
  NEAR(time(), CMTimeGetSeconds(p.currentTime), 0.05);
  [p pause];
  WAIT(l.speed == 0);
  NEAR(time(), CMTimeGetSeconds(p.currentTime), 0.05);
  [l removeFromSuperlayer];
}
void check_item(void) {
  @autoreleasepool { texts(); }
  @autoreleasepool { layers(); }
}

// ---- Sound around a listener ----
static AVAudioPCMBuffer *flat(AVAudioChannelCount channels, float v) {
  AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:[[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:channels] frameCapacity:4800];
  b.frameLength = 4800;
  for (UInt32 c = 0; c < channels; c++) for (int i = 0; i < 4800; i++) b.floatChannelData[c][i] = v;
  return b;
}
static void heard_at(AVAudioEngine *e, float *left, float *right) {
  AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:e.manualRenderingFormat frameCapacity:1024];
  NSError *error;
  for (int i = 0; i < 2; i++) CHECK([e renderOffline:1024 toBuffer:b error:&error] == AVAudioEngineManualRenderingStatusSuccess);  // the first one goes to the new place
  *left = b.floatChannelData[0][1000], *right = b.floatChannelData[1][1000];
}
void check_space(void) {
  AVAudioEngine *e = [AVAudioEngine new];
  CHECK([e enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:[[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2] maximumFrameCount:4096 error:nil]);
  AVAudioEnvironmentNode *space = [AVAudioEnvironmentNode new];
  AVAudioPlayerNode *one = [AVAudioPlayerNode new], *two = [AVAudioPlayerNode new];
  for (AVAudioNode *n in @[ space, one, two ]) [e attachNode:n];
  CHECK(one.rate == 1 && one.reverbBlend == 0 && one.renderingAlgorithm == AVAudio3DMixingRenderingAlgorithmEqualPowerPanning && one.sourceMode == AVAudio3DMixingSourceModeSpatializeIfMono);
  AVAudioEnvironmentDistanceAttenuationParameters *d = space.distanceAttenuationParameters;
  CHECK(d.distanceAttenuationModel == AVAudioEnvironmentDistanceAttenuationModelInverse && d.referenceDistance == 1 && d.maximumDistance == 100000 && d.rolloffFactor == 1);
  CHECK(!space.reverbParameters.enable && space.reverbParameters.level == 0 && space.nextAvailableInputBus == 0);
  [e connect:one to:space format:flat(1, 0).format];
  [e connect:two to:space format:flat(2, 0).format];
  CHECK(space.nextAvailableInputBus == 2);
  [e connect:space to:e.mainMixerNode format:nil];
  CHECK([e startAndReturnError:nil]);
  [one scheduleBuffer:flat(1, 0.5f) atTime:nil options:AVAudioPlayerNodeBufferLoops completionHandler:nil];
  [one play];
  float l, r;
  double half = 0.5 * M_SQRT1_2;
#define PLACE(x, y, z) one.position = AVAudioMake3DPoint(x, y, z), heard_at(e, &l, &r)
  PLACE(0, 0, -1);
  NEAR(l, half, 0.002);
  NEAR(r, half, 0.002);
  PLACE(1, 0, 0);
  NEAR(l, 0, 0.002);
  NEAR(r, 0.5, 0.002);
  PLACE(-4, 0, 0);  // reference / (reference + 1 * (4 - reference))
  NEAR(l, 0.125, 0.002);
  NEAR(r, 0, 0.002);
  d.distanceAttenuationModel = AVAudioEnvironmentDistanceAttenuationModelExponential;
  d.rolloffFactor = 2;
  heard_at(e, &l, &r);
  NEAR(l, 0.5 / 16, 0.002);
  d.distanceAttenuationModel = AVAudioEnvironmentDistanceAttenuationModelLinear;
  d.rolloffFactor = 1;
  d.maximumDistance = 7;
  heard_at(e, &l, &r);
  NEAR(l, 0.25, 0.002);
  space.listenerPosition = AVAudioMake3DPoint(-5, 0, 0);
  heard_at(e, &l, &r);
  NEAR(r, 0.5, 0.002);
  space.listenerAngularOrientation = AVAudioMake3DAngularOrientation(90, 0, 0);  // to the right, so that it lies ahead
  AVAudio3DVectorOrientation v = space.listenerVectorOrientation;
  NEAR(v.forward.x, 1, 1e-5);
  NEAR(v.up.y, 1, 1e-5);
  heard_at(e, &l, &r);
  NEAR(l, half, 0.002);
  NEAR(r, half, 0.002);
  space.listenerAngularOrientation = AVAudioMake3DAngularOrientation(-30, 20, 40);
  AVAudio3DAngularOrientation a = space.listenerAngularOrientation;
  NEAR(a.yaw, -30, 0.01);
  NEAR(a.pitch, 20, 0.01);
  NEAR(a.roll, 40, 0.01);
  space.listenerVectorOrientation = AVAudioMake3DVectorOrientation(AVAudioMake3DVector(0, 0, -2), AVAudioMake3DVector(0, 3, 0));
  a = space.listenerAngularOrientation;
  NEAR(fabs(a.yaw) + fabs(a.pitch) + fabs(a.roll), 0, 0.01);
  one.obstruction = -20;
  heard_at(e, &l, &r);
  NEAR(r, 0.05, 0.002);
  one.obstruction = 0;
  // A node that goes to several places has a position in each.
  AVAudioMixingDestination *there = [one destinationForMixer:space bus:0];
  CHECK(there && there.position.x == -4);
  there.position = AVAudioMake3DPoint(-6, 0, 0);
  CHECK(one.position.x == -4);
  heard_at(e, &l, &r);
  NEAR(l, 0.5, 0.002);
  // Two channels are not placed.
  [one stop];
  [two scheduleBuffer:flat(2, 0.25f) atTime:nil options:AVAudioPlayerNodeBufferLoops completionHandler:nil];
  two.position = AVAudioMake3DPoint(100, 0, 0);
  [two play];
  heard_at(e, &l, &r);
  NEAR(l, 0.25, 0.002);
  NEAR(r, 0.25, 0.002);
  [two stop];
  // The room goes on when the source is silent.
  heard_at(e, &l, &r);
  NEAR(l, 0, 1e-6);
  space.reverbParameters.enable = YES;
  [space.reverbParameters loadFactoryReverbPreset:AVAudioUnitReverbPresetCathedral];
  there.reverbBlend = 1;
  [one scheduleBuffer:flat(1, 0.5f) completionHandler:nil];
  [one play];
  for (int i = 0; i < 5; i++) heard_at(e, &l, &r);
  CHECK(fabsf(l) > 1e-4 || fabsf(r) > 1e-4);
  [e stop];
}

// ---- What is not there ----
@interface Listener : NSObject <SFSpeechRecognitionTaskDelegate, SNResultsObserving> {
 @package
  int _failed;
}
@end
@implementation Listener
- (void)speechRecognitionTask:(SFSpeechRecognitionTask *)task didFinishSuccessfully:(BOOL)successfully { _failed += !successfully; }
- (void)request:(id<SNRequest>)request didProduceResult:(id<SNResult>)result { CHECK(!"a result"); }
@end
void check_absent(void) {
  AVCaptureSession *s = [AVCaptureSession new];
  AVCaptureAudioDataOutput *sound = [AVCaptureAudioDataOutput new];
  AVCaptureMovieFileOutput *movie = [AVCaptureMovieFileOutput new];
  CHECK([s canAddOutput:sound] && [s canAddOutput:movie]);
  [s addOutput:sound];
  [s addOutput:movie];
  CHECK(!s.connections.count && ![sound connectionWithMediaType:AVMediaTypeAudio]);
  CHECK(raised(^{ [movie startRecordingToOutputFileURL:fresh(@"never.mov") recordingDelegate:(id<AVCaptureFileOutputRecordingDelegate>)[NSObject new]]; }));
  CHECK(!movie.recording && CMTimeGetSeconds(movie.recordedDuration) == 0 && !movie.availableVideoCodecTypes.count);
  CHECK(!AVCaptureMultiCamSession.multiCamSupported && [AVCaptureMultiCamSession new].hardwareCost == 0);
  AVCaptureConnection *c = [AVCaptureConnection connectionWithInputPorts:@[] output:sound];
  CHECK(c.output == sound && !c.inputPorts.count && !c.videoMirrored && ![s canAddConnection:c]);
  CHECK(raised(^{ [s addConnection:c]; }));

  CHECK(!AVPictureInPictureController.pictureInPictureSupported);
  AVPlayerLayer *layer = [AVPlayerLayer layer];
  AVPictureInPictureControllerContentSource *source = [[AVPictureInPictureControllerContentSource alloc] initWithPlayerLayer:layer];
  CHECK(source.playerLayer == layer && ![[AVPictureInPictureController alloc] initWithContentSource:source]);
  AVPlayerViewController *vc = [AVPlayerViewController new];
  vc.player = [AVPlayer new];
  CHECK(vc.speeds.count == AVPlaybackSpeed.systemDefaultSpeeds.count && vc.selectedSpeed.rate == 1);
  [vc selectSpeed:vc.speeds.lastObject];
  CHECK(vc.player.defaultRate == 2 && vc.selectedSpeed == vc.speeds.lastObject && vc.player.rate == 0);
  AVPlaybackSpeed *other = [[AVPlaybackSpeed alloc] initWithRate:3 localizedName:@"Fast"];
  [vc selectSpeed:other];
  CHECK(vc.player.defaultRate == 2 && [other.localizedName isEqual:@"Fast"]);

  __block NSInteger answer = -1;
  [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) { answer = status; }];
  WAIT(answer >= 0);
  CHECK(answer == SFSpeechRecognizerAuthorizationStatusAuthorized && SFSpeechRecognizer.authorizationStatus == answer);
  SFSpeechRecognizer *speech = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
  CHECK(speech && !speech.available && [speech.locale.localeIdentifier hasPrefix:@"en"] && speech.queue == NSOperationQueue.mainQueue);
  SFSpeechAudioBufferRecognitionRequest *request = [SFSpeechAudioBufferRecognitionRequest new];
  CHECK(request.shouldReportPartialResults);
  __block NSError *why = nil;
  SFSpeechRecognitionTask *task = [speech recognitionTaskWithRequest:request resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) { why = error; }];
  CHECK(task.state == SFSpeechRecognitionTaskStateStarting && !why);
  [request appendAudioPCMBuffer:flat(1, 0)];
  WAIT(why);
  CHECK([why.domain isEqual:SFSpeechErrorDomain] && task.state == SFSpeechRecognitionTaskStateCompleted && [task.error isEqual:why]);
  Listener *listener = [Listener new];
  task = [speech recognitionTaskWithRequest:[[SFSpeechURLRecognitionRequest alloc] initWithURL:film(@"tone.wav").URL] delegate:listener];
  [task cancel];
  CHECK(task.cancelled);
  WAIT(listener->_failed == 1);

  NSError *error = nil;
  CHECK(![[SNClassifySoundRequest alloc] initWithClassifierIdentifier:SNClassifierIdentifierVersion1 error:&error] && [error.domain isEqual:SNErrorDomain]);
  error = nil;
  CHECK(![[SNAudioFileAnalyzer alloc] initWithURL:fresh(@"none.wav") error:&error] && error.code == SNErrorCodeInvalidFile);
  SNAudioFileAnalyzer *analyzer = [[SNAudioFileAnalyzer alloc] initWithURL:film(@"tone.wav").URL error:&error];
  CHECK(analyzer);
  __block int end = -1;
  [analyzer analyzeWithCompletionHandler:^(BOOL reached) { end = reached; }];
  WAIT(end >= 0);
  CHECK(end == 1);
}
