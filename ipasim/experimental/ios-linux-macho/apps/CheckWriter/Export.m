// AVAssetExportSession: copied where it can be, and drawn and mixed anew where not.
#import "Check.h"

static AVURLAsset *export(AVAssetExportSession *s, NSString *name, AVFileType type) {
  s.outputURL = fresh(name);
  s.outputFileType = type;
  __block BOOL done = NO;
  INT(s.status, AVAssetExportSessionStatusUnknown);
  [s exportAsynchronouslyWithCompletionHandler:^{ done = YES; }];
  WAIT(done);
  if (s.status != AVAssetExportSessionStatusCompleted) check_result(NO, __FILE__, __LINE__, F(@"not exported: %@", s.error));
  CHECK(s.progress == 1);
  return [AVURLAsset URLAssetWithURL:s.outputURL options:nil];
}
static uint32_t codec(AVAssetTrack *t) { return CMFormatDescriptionGetMediaSubType((__bridge CMFormatDescriptionRef)t.formatDescriptions.firstObject); }
void check_export(void) {
  AVURLAsset *numbers = film(@"numbers.mp4"), *tone = film(@"tone.m4a");
  NSArray *fit = [AVAssetExportSession exportPresetsCompatibleWithAsset:numbers];
  CHECK([fit containsObject:AVAssetExportPresetHighestQuality] && [fit containsObject:AVAssetExportPreset640x480] && ![fit containsObject:AVAssetExportPresetAppleM4A] && ![fit containsObject:AVAssetExportPresetPassthrough]);
  CHECK([[AVAssetExportSession exportPresetsCompatibleWithAsset:tone] isEqual:@[ AVAssetExportPresetAppleM4A ]]);
  CHECK(![[AVAssetExportSession alloc] initWithAsset:tone presetName:@"NoSuchPreset"]);
  __block int fits = -1;
  [AVAssetExportSession determineCompatibilityOfExportPreset:AVAssetExportPresetMediumQuality withAsset:numbers outputFileType:AVFileTypeMPEG4 completionHandler:^(BOOL yes) { fits = yes; }];
  WAIT(fits == 1);

  // A part, copied: it begins between two key pictures.
  AVAssetExportSession *s = [AVAssetExportSession exportSessionWithAsset:numbers presetName:AVAssetExportPresetPassthrough];
  CHECK([s.supportedFileTypes containsObject:AVFileTypeMPEG4] && s.estimatedOutputFileLength > 0);
  s.timeRange = range(1.2, 1);
  AVURLAsset *a = export(s, @"part.mp4", AVFileTypeMPEG4);
  NEAR(CMTimeGetSeconds(a.duration), 1, 0.002);
  INT(shown(a, nil, 0), 30);
  INT(shown(a, nil, 0.5), 42);
  INT(shown(a, nil, 0.97), 54);

  // Two films one after the other with a sound under them, drawn: the second one fades in from the left.
  AVMutableComposition *c = [AVMutableComposition composition];
  AVMutableCompositionTrack *v = [c addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:0], *t = [c addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:0];
  [v insertTimeRange:range(0.4, 0.4) ofTrack:seen(numbers) atTime:kCMTimeZero error:NULL];
  [v insertTimeRange:range(2, 0.4) ofTrack:seen(numbers) atTime:at(0.4) error:NULL];
  [t insertTimeRange:range(0.1, 0.8) ofTrack:heard(tone) atTime:kCMTimeZero error:NULL];
  AVMutableVideoComposition *how = [AVMutableVideoComposition videoCompositionWithPropertiesOfAsset:c];
  how.renderSize = CGSizeMake(320, 192);
  AVMutableVideoCompositionLayerInstruction *layer = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:v];
  [layer setTransform:CGAffineTransformMakeScale(2, 2) atTime:kCMTimeZero];
  AVMutableVideoCompositionInstruction *all = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
  all.timeRange = CMTimeRangeMake(kCMTimeZero, c.duration);
  all.layerInstructions = @[ layer ];
  how.instructions = @[ all ];
  AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:t];
  [p setVolume:0.5 atTime:kCMTimeZero];
  AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
  mix.inputParameters = @[ p ];
  s = [[AVAssetExportSession alloc] initWithAsset:c presetName:AVAssetExportPresetHighestQuality];
  s.videoComposition = how;
  s.audioMix = mix;
  s.shouldOptimizeForNetworkUse = YES;
  a = export(s, @"drawn.mov", AVFileTypeQuickTimeMovie);
  CHECK(CGSizeEqualToSize(seen(a).naturalSize, CGSizeMake(320, 192)));
  NEAR(CMTimeGetSeconds(a.duration), 0.8, 0.002);
  INT(shown(a, nil, 0.1), 12);
  INT(shown(a, nil, 0.5), 52);
  double most, hertz;
  sound_of(a, 0.1, 0.6, &most, &hertz);
  NEAR(hertz, 440, 8);
  NEAR(most, 0.19, 0.03);  // the mean of 0.5 and 0.25, half as loud

  // What fits is copied, also from a composition; a turned film stays turned.
  s = [[AVAssetExportSession alloc] initWithAsset:film(@"turned.mov") presetName:AVAssetExportPreset640x480];
  a = export(s, @"turned.mp4", AVFileTypeMPEG4);
  CHECK(CGAffineTransformEqualToTransform(seen(a).preferredTransform, seen(film(@"turned.mov")).preferredTransform));
  s = [[AVAssetExportSession alloc] initWithAsset:tone presetName:AVAssetExportPresetAppleM4A];
  AVMutableMetadataItem *title = [AVMutableMetadataItem metadataItem], *place = [AVMutableMetadataItem metadataItem];
  title.identifier = AVMetadataCommonIdentifierTitle, title.value = @"Tone";
  place.identifier = AVMetadataCommonIdentifierCreationDate, place.value = @"2020-01-01";
  s.metadata = @[ title, place ];
  s.metadataItemFilter = [AVMetadataItemFilter metadataItemFilterForSharing];
  a = export(s, @"tone.m4a", AVFileTypeAppleM4A);
  INT(codec(heard(a)), kAudioFormatMPEG4AAC);
  NEAR(CMTimeGetSeconds(a.duration), 1, 0.03);
  CHECK(a.commonMetadata.count == 1 && [a.commonMetadata[0].stringValue isEqual:@"Tone"]);

  // Copied, but for two sounds of which one has several pieces: they are mixed. One that is switched off is not heard.
  for (int off = 0; off < 2; off++) {
    AVMutableComposition *two = [AVMutableComposition composition];
    AVMutableCompositionTrack *whole = [two addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:0], *pieces = [two addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:0];
    [whole insertTimeRange:range(0.1, 0.3) ofTrack:heard(tone) atTime:kCMTimeZero error:NULL];
    [pieces insertTimeRange:range(0.1, 0.2) ofTrack:heard(tone) atTime:at(0.4) error:NULL];
    [pieces insertTimeRange:range(0.5, 0.2) ofTrack:heard(tone) atTime:at(0.7) error:NULL];
    pieces.enabled = !off;
    s = [[AVAssetExportSession alloc] initWithAsset:two presetName:AVAssetExportPresetPassthrough];
    a = export(s, F(@"two%d.mov", off), AVFileTypeQuickTimeMovie);
    INT([a tracksWithMediaType:AVMediaTypeAudio].count, 1);
    sound_of(a, 0.05, 0.2, &most, &hertz);
    CHECK(most > 0.2);
    if (off && CMTimeGetSeconds(a.duration) < 0.85) continue;  // nothing is there
    sound_of(a, 0.72, 0.1, &most, &hertz);
    CHECK(off ? most < 0.01 : most > 0.2);
  }

  // No longer than it may be, with its tables.
  s = [[AVAssetExportSession alloc] initWithAsset:numbers presetName:AVAssetExportPresetPassthrough];
  s.fileLengthLimit = 5000;
  a = export(s, @"short.mp4", AVFileTypeMPEG4);
  unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:a.URL.path error:NULL].fileSize;
  CHECK(size > 0 && size <= 5000 && CMTimeGetSeconds(a.duration) < CMTimeGetSeconds(numbers.duration));

  // A cancel at any moment: a whole file or none.
  for (int i = 0; i < 40; i++) @autoreleasepool {
    s = [[AVAssetExportSession alloc] initWithAsset:numbers presetName:AVAssetExportPresetPassthrough];
    s.outputURL = fresh(@"perhaps.mp4");
    s.outputFileType = AVFileTypeMPEG4;
    __block BOOL over = NO;
    [s exportAsynchronouslyWithCompletionHandler:^{ over = YES; }];
    usleep((useconds_t)(i * 50));
    [s cancelExport];
    WAIT(over);
    BOOL file = [NSFileManager.defaultManager fileExistsAtPath:s.outputURL.path];
    CHECK(s.status == AVAssetExportSessionStatusCompleted ? file && !s.error : s.status == AVAssetExportSessionStatusCancelled && !file && s.error.code == AVErrorOperationCancelled);
  }
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:numbers error:NULL];
  [r addOutput:[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:seen(numbers) outputSettings:nil]];
  [r cancelReading];
  CHECK(![r startReading] && r.status == AVAssetReaderStatusCancelled);

  // It says what goes wrong, and leaves nothing behind.
  s = [[AVAssetExportSession alloc] initWithAsset:numbers presetName:AVAssetExportPresetLowQuality];
  s.outputURL = a.URL;
  s.outputFileType = AVFileTypeMPEG4;
  __block int told = 0;
  [s exportAsynchronouslyWithCompletionHandler:^{ told = 1; }];
  WAIT(told);
  CHECK(s.status == AVAssetExportSessionStatusFailed && s.error.code == AVErrorFileAlreadyExists);
  s = [[AVAssetExportSession alloc] initWithAsset:c presetName:AVAssetExportPresetHighestQuality];
  s.videoComposition = how;
  s.outputURL = fresh(@"never.mp4");
  s.outputFileType = AVFileTypeMPEG4;
  [s exportAsynchronouslyWithCompletionHandler:^{ told = 2; }];
  [s cancelExport];
  WAIT(told == 2);
  CHECK(s.status == AVAssetExportSessionStatusCancelled && ![NSFileManager.defaultManager fileExistsAtPath:s.outputURL.path]);
}
