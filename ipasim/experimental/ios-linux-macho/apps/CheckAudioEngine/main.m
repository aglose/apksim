#import <AVFAudio/AVFAudio.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <math.h>
#import <stdio.h>
#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failure at %d: %s\n", __LINE__, #expr); return 1; } } while (0)

int main(void) {
  @autoreleasepool {
    AVAudioFormat *planar = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
    AVAudioFormat *packed = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16 sampleRate:48000
                                                               channels:2 interleaved:YES];
    CHECK(planar.standard && !planar.interleaved && packed.interleaved && !packed.standard);
    CHECK(packed.streamDescription->mBytesPerFrame == 4 && packed.streamDescription->mBitsPerChannel == 16);
    CHECK([packed isEqual:[[AVAudioFormat alloc] initWithStreamDescription:packed.streamDescription]]);
    CHECK([planar isEqual:[[AVAudioFormat alloc] initWithSettings:planar.settings]]);
    CHECK(![[AVAudioFormat alloc] initStandardFormatWithSampleRate:0 channels:2]);
    NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:packed requiringSecureCoding:YES error:nil];
    CHECK([packed isEqual:[NSKeyedUnarchiver unarchivedObjectOfClass:AVAudioFormat.class fromData:kept error:nil]]);
    for (id<AVAudioMixing> node in @[ [AVAudioPlayerNode new], [AVAudioMixerNode new] ]) CHECK(node.volume == 1 && node.pan == 0);
    CHECK(![[AVAudioPCMBuffer alloc] initWithPCMFormat:packed frameCapacity:UINT32_MAX]);
    AVAudioPCMBuffer *input = [[AVAudioPCMBuffer alloc] initWithPCMFormat:planar frameCapacity:32];
    AVAudioPCMBuffer *output = [[AVAudioPCMBuffer alloc] initWithPCMFormat:packed frameCapacity:32];
    CHECK(input.stride == 1 && output.stride == 2);
    CHECK(!input.int16ChannelData && !output.floatChannelData && !output.int32ChannelData);
    CHECK(output.int16ChannelData[1] == output.int16ChannelData[0] + 1);
    CHECK(output.audioBufferList->mNumberBuffers == 1 && input.audioBufferList->mNumberBuffers == 2);
    input.frameLength = 7;
    CHECK(input.audioBufferList->mBuffers[1].mDataByteSize == 28 && input.mutableAudioBufferList->mBuffers[1].mDataByteSize == 128);
    input.floatChannelData[0][2] = -0.25f;
    input.floatChannelData[1][2] = 0.5f;
    AVAudioPCMBuffer *copy = [input copy];
    CHECK(copy.frameCapacity == 32 && copy.frameLength == 7);
    CHECK(copy.floatChannelData[1] != input.floatChannelData[1] && copy.floatChannelData[1][2] == 0.5f);
    AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:planar toFormat:packed];
    CHECK([converter convertToBuffer:output fromBuffer:copy error:NULL]);
    CHECK(output.frameLength == 7 && output.int16ChannelData[0][4] == -8192 && output.int16ChannelData[1][4] == 16384);
    CHECK(output.audioBufferList->mBuffers[0].mDataByteSize == 28);
    BOOL rejected = NO;
    @try { input.frameLength = 33; } @catch (NSException *e) { rejected = [e.name isEqual:NSInvalidArgumentException]; }
    CHECK(rejected && input.frameLength == 7);

    AVAudioApplication *app = AVAudioApplication.sharedInstance;
    CHECK(app == AVAudioApplication.sharedInstance && (NSInteger)app.recordPermission == (NSInteger)AVAudioSession.sharedInstance.recordPermission);
    CHECK([app setInputMuted:YES error:NULL] && app.inputMuted);
    CHECK([app setInputMuted:NO error:NULL] && !app.inputMuted);
    NSError *error = nil;
    // Write PCM sound files (WAV, AIFF, CAF), read them back, seek, and verify samples.
    for (NSString *ext in @[@"wav", @"aiff", @"caf"]) {
      NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"roundtrip." stringByAppendingString:ext]]];
      [NSFileManager.defaultManager removeItemAtURL:file error:nil];
      NSDictionary *settings = @{AVFormatIDKey:@(kAudioFormatLinearPCM), AVSampleRateKey:@(48000), AVNumberOfChannelsKey:@(2), AVLinearPCMBitDepthKey:@(16),
                                 AVLinearPCMIsFloatKey:@NO, AVLinearPCMIsBigEndianKey:@([ext isEqual:@"aiff"]), AVLinearPCMIsNonInterleaved:@NO};
      AVAudioFile *writer = [[AVAudioFile alloc] initForWriting:file settings:settings error:&error];
      CHECK(writer && !error && writer.isOpen);
      CHECK([writer writeFromBuffer:input error:&error] && !error);
      CHECK(writer.length == 7 && writer.framePosition == 7);
      [writer close];
      CHECK(!writer.isOpen && [NSFileManager.defaultManager fileExistsAtPath:file.path]);
      AVAudioFile *reader = [[AVAudioFile alloc] initForReading:file error:&error];
      CHECK(reader && !error && reader.length == 7 && reader.framePosition == 0);
      AVAudioPCMBuffer *got = [[AVAudioPCMBuffer alloc] initWithPCMFormat:reader.processingFormat frameCapacity:16];
      CHECK([reader readIntoBuffer:got error:&error] && !error && got.frameLength == 7 && reader.framePosition == 7);
      CHECK(fabsf(got.floatChannelData[0][2] - (-0.25f)) < 1e-3f && fabsf(got.floatChannelData[1][2] - 0.5f) < 1e-3f);
      reader.framePosition = 2;
      CHECK(reader.framePosition == 2);
      CHECK([reader readIntoBuffer:got frameCount:3 error:&error] && !error && got.frameLength == 3 && reader.framePosition == 5);
      CHECK(fabsf(got.floatChannelData[0][0] - (-0.25f)) < 1e-3f && fabsf(got.floatChannelData[1][0] - 0.5f) < 1e-3f);
      [reader close];
    }
    // AVAudioConverter resampling (48 kHz -> 24 kHz) via input block.
    AVAudioFormat *halfRate = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:24000 channels:1];
    AVAudioConverter *resampler = [[AVAudioConverter alloc] initFromFormat:planar toFormat:halfRate];
    CHECK(resampler);
    AVAudioPCMBuffer *tone = [[AVAudioPCMBuffer alloc] initWithPCMFormat:planar frameCapacity:256];
    tone.frameLength = 256;
    for (AVAudioFrameCount i = 0; i < 256; i++) tone.floatChannelData[0][i] = tone.floatChannelData[1][i] = 0.5f;
    AVAudioPCMBuffer *resampled = [[AVAudioPCMBuffer alloc] initWithPCMFormat:halfRate frameCapacity:256];
    __block BOOL fed = NO;
    AVAudioConverterOutputStatus st = [resampler convertToBuffer:resampled error:&error withInputFromBlock:^AVAudioBuffer *(AVAudioPacketCount n, AVAudioConverterInputStatus *outStatus) {
      if (fed) { *outStatus = AVAudioConverterInputStatus_EndOfStream; return nil; }
      fed = YES;
      *outStatus = AVAudioConverterInputStatus_HaveData;
      return tone;
    }];
    CHECK(!error && (st == AVAudioConverterOutputStatus_HaveData || st == AVAudioConverterOutputStatus_EndOfStream));
    CHECK(resampled.frameLength >= 100 && resampled.frameLength <= 140 && fabsf(resampled.floatChannelData[0][50] - 0.5f) < 0.05f);
    // AVAssetReaderAudioMixOutput with volume 0.5 on a written WAV file.
    NSURL *mixURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"mix-in.wav"]];
    [NSFileManager.defaultManager removeItemAtURL:mixURL error:nil];
    AVAudioFile *mixWriter = [[AVAudioFile alloc] initForWriting:mixURL settings:@{AVFormatIDKey:@(kAudioFormatLinearPCM), AVSampleRateKey:@(48000), AVNumberOfChannelsKey:@(2), AVLinearPCMBitDepthKey:@(16)} error:&error];
    CHECK(mixWriter && [mixWriter writeFromBuffer:tone error:&error]);
    [mixWriter close];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:mixURL options:nil];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    CHECK(track);
    AVAssetReader *assetReader = [AVAssetReader assetReaderWithAsset:asset error:&error];
    CHECK(assetReader && !error);
    AVAssetReaderAudioMixOutput *mixOut = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:@[track]
        audioSettings:@{AVFormatIDKey:@(kAudioFormatLinearPCM), AVSampleRateKey:@(48000), AVNumberOfChannelsKey:@(1), AVLinearPCMBitDepthKey:@(32), AVLinearPCMIsFloatKey:@YES}];
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    AVMutableAudioMixInputParameters *params = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
    [params setVolume:0.5f atTime:kCMTimeZero];
    mix.inputParameters = @[params];
    mixOut.audioMix = mix;
    CHECK([assetReader canAddOutput:mixOut]);
    [assetReader addOutput:mixOut];
    CHECK([assetReader startReading]);
    CMSampleBufferRef sb = [mixOut copyNextSampleBuffer];
    CHECK(sb && CMSampleBufferGetNumSamples(sb) == 256);
    float mixed[256] = {0};
    AudioBufferList mixList = {.mNumberBuffers = 1, .mBuffers = {{1, sizeof mixed, mixed}}};
    CHECK(!CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, 0, 256, &mixList));
    CHECK(fabsf(mixed[128] - 0.25f) < 0.02f);
    CFRelease(sb);
    CHECK(![mixOut copyNextSampleBuffer] && assetReader.status == AVAssetReaderStatusCompleted);
    NSURL *missing = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"missing-does-not-exist.wav"]];
    CHECK(![[AVAudioFile alloc] initForReading:missing error:&error]);
    AVAudioEngine *engine = [AVAudioEngine new];
    AVAudioPlayerNode *player = [AVAudioPlayerNode new];
    [engine attachNode:player];
    [engine connect:player to:engine.mainMixerNode format:planar];
    CHECK(player.engine == engine && [engine.attachedNodes containsObject:player]);
    CHECK([player outputFormatForBus:0] == planar && [engine.mainMixerNode inputFormatForBus:0] == planar);
    CHECK(engine.mainMixerNode.nextAvailableInputBus == 1 && !player.playing);
    AVAudioUnitEQ *eq = [[AVAudioUnitEQ alloc] initWithNumberOfBands:2];
    eq.bands[0].filterType = AVAudioUnitEQFilterTypeHighPass;
    eq.bands[0].bypass = NO;
    eq.bands[0].frequency = 250;
    eq.bands[0].gain = 4;
    eq.globalGain = -6;
    CHECK(eq.bands.count == 2 && eq.bands[0].frequency == 250 && eq.bands[1].gain == 0 && eq.globalGain == -6);
    AVAudioUnitTimePitch *pitch = [AVAudioUnitTimePitch new];
    CHECK(pitch.rate == 1 && pitch.pitch == 0 && pitch.overlap == 8);
    pitch.pitch = 50;
    pitch.rate = 0.5;
    CHECK(pitch.rate == 0.5 && pitch.pitch == 50);
    __block BOOL rendered = NO;
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc] initWithFormat:packed
        renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *time, AVAudioFrameCount frames, AudioBufferList *data) {
      rendered = YES;
      return 0;
    }];
    CHECK(source.numberOfInputs == 0 && [source outputFormatForBus:0] == packed);
    [engine attachNode:source];
    [engine attachNode:eq];
    [engine attachNode:pitch];
    [engine connect:source to:eq format:packed];
    [engine connect:eq to:pitch format:packed];
    [engine connect:pitch to:engine.mainMixerNode format:packed];
    CHECK([eq inputFormatForBus:0] == packed && engine.mainMixerNode.nextAvailableInputBus == 2);
    dispatch_semaphore_t signaled = dispatch_semaphore_create(0);
    [player scheduleBuffer:input completionHandler:^{ dispatch_semaphore_signal(signaled); }];
    [player play];
    CHECK(dispatch_semaphore_wait(signaled, DISPATCH_TIME_NOW) != 0);
    [engine prepare];
    CHECK([engine startAndReturnError:NULL] && engine.running);
    CHECK(player.lastRenderTime.sampleTimeValid && player.lastRenderTime.hostTimeValid);
    CHECK(!dispatch_semaphore_wait(signaled, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)));
    [player pause];
    CHECK(!player.playing);
    [engine stop];
    CHECK(!engine.running && rendered);
    [engine detachNode:player];
    CHECK(!player.engine && engine.mainMixerNode.nextAvailableInputBus == 0);
    return 0;
  }
}
