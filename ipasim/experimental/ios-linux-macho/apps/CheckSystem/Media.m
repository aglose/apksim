#import "Check.h"
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <AudioToolbox/AudioToolbox.h>

static void le(NSMutableData *d, uint32_t v, int n) { [d appendBytes:&v length:n]; }
static void be(NSMutableData *d, uint64_t v, int n) {
  while (n--) {
    uint8_t b = v >> 8 * n;
    [d appendBytes:&b length:1];
  }
}
static NSData *wav(int rate, int frames) {  // mono, 16 bits
  NSMutableData *d = [NSMutableData dataWithBytes:"RIFF" length:4];
  le(d, 36 + frames * 2, 4);
  [d appendBytes:"WAVEfmt " length:8];
  le(d, 16, 4);
  le(d, 1, 2);
  le(d, 1, 2);
  le(d, rate, 4);
  le(d, rate * 2, 4);
  le(d, 2, 2);
  le(d, 16, 2);
  [d appendBytes:"data" length:4];
  le(d, frames * 2, 4);
  [d increaseLengthBy:frames * 2];
  return d;
}
static NSData *aiff(void) {  // 22050 Hz, stereo, 11025 frames
  NSMutableData *d = [NSMutableData dataWithBytes:"FORM\0\0\0\0AIFFCOMM" length:16];
  be(d, 18, 4);
  be(d, 2, 2);
  be(d, 11025, 4);
  be(d, 16, 2);
  be(d, 0x400D, 2);
  be(d, 0xAC44000000000000, 8);
  [d appendBytes:"SSND\0\0\0\0" length:8];
  return d;
}
static NSData *caf(void) {  // 44100 Hz, 88200 frames of 4 bytes
  NSMutableData *d = [NSMutableData dataWithBytes:"caff\0\1\0\0desc" length:12];
  be(d, 32, 8);
  be(d, 0x40E5888000000000, 8);
  be(d, 'lpcm', 4);
  uint32_t rest[] = {2, 4, 1, 2, 16};
  for (int i = 0; i < 5; i++) be(d, rest[i], 4);
  [d appendBytes:"data" length:4];
  be(d, ~0ull, 8);
  be(d, 0, 4);
  [d increaseLengthBy:88200 * 4];
  return d;
}
static NSData *mp3(void) {  // 100 frames of 128 kbit/s at 44100 Hz
  NSMutableData *d = [NSMutableData dataWithBytes:"ID3\3\0\0\0\0\1\0" length:10];
  [d increaseLengthBy:128];
  for (int i = 0; i < 100; i++) {
    be(d, 0xfffb9000, 4);
    [d increaseLengthBy:413];
  }
  return d;
}
static AVAudioPlayer *player(NSData *d) { return [[AVAudioPlayer alloc] initWithData:d error:NULL]; }

@interface Listener : NSObject <AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate>
@property(nonatomic) NSMutableArray *heard;
@end
@implementation Listener
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)p successfully:(BOOL)flag {
  [_heard addObject:flag ? @"finished" : @"failed"];
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s didStartSpeechUtterance:(AVSpeechUtterance *)u {
  [_heard addObject:@"start"];
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s didFinishSpeechUtterance:(AVSpeechUtterance *)u {
  [_heard addObject:@"end"];
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s didCancelSpeechUtterance:(AVSpeechUtterance *)u {
  [_heard addObject:@"cancel"];
}
- (void)speechSynthesizer:(AVSpeechSynthesizer *)s
    willSpeakRangeOfSpeechString:(NSRange)r
                       utterance:(AVSpeechUtterance *)u {
  [_heard addObject:[u.speechString substringWithRange:r]];
}
@end

static BOOL gCompleted;
static void completed(SystemSoundID sound, void *info) { gCompleted = info == &gCompleted; }

void check_audio(void) {
  AVAudioSession *session = [AVAudioSession sharedInstance];
  SAME(session.category, @"AVAudioSessionCategorySoloAmbient");
  NSError *error = nil;
  CHECK([session setCategory:AVAudioSessionCategoryPlayback error:&error] && !error &&
        [session setActive:YES error:NULL]);
  CHECK(![session setCategory:@"Loud" error:&error]);
  INT(error.code, -50);
  SAME(session.category, AVAudioSessionCategoryPlayback);

  NEAR(player(wav(8000, 1600)).duration, 0.2, 1e-9);
  AVAudioPlayer *p = player(aiff());
  NEAR(p.duration, 0.5, 1e-9);
  INT(p.numberOfChannels, 2);
  SAME(p.settings[AVSampleRateKey], @22050);
  p = player(caf());
  NEAR(p.duration, 2, 1e-9);
  SAME(p.settings[AVFormatIDKey], @(kAudioFormatLinearPCM));
  SAME(p.settings[AVLinearPCMIsBigEndianKey], @NO);
  p = player(mp3());
  NEAR(p.duration, 100 * 1152 / 44100.0, 1e-9);
  INT([p.settings[AVFormatIDKey] unsignedIntValue], kAudioFormatMPEGLayer3);
  CHECK(![[AVAudioPlayer alloc] initWithData:[@"this is no sound at all" dataUsingEncoding:NSUTF8StringEncoding]
                                       error:&error]);
  INT(error.code, kAudioFileUnsupportedFileTypeError);
  SAME(error.domain, NSOSStatusErrorDomain);

  // Two times 0.2 s, and the player is back at the start.
  Listener *l = [Listener new];
  l.heard = [NSMutableArray array];
  NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"beep.wav"]];
  [wav(8000, 1600) writeToURL:file atomically:YES];
  p = [[AVAudioPlayer alloc] initWithContentsOfURL:file error:&error];
  SAME(p.url, file);
  p.delegate = l;
  p.numberOfLoops = 1;
  CFTimeInterval start = CACurrentMediaTime();
  CHECK([p prepareToPlay] && [p play] && p.playing);
  WAIT(l.heard.count);
  double took = CACurrentMediaTime() - start;
  check_result(took > 0.39 && took < 1.5, __FILE__, __LINE__, F(@"0.4 s took %.3f", took));
  SAME(l.heard, @[ @"finished" ]);
  CHECK(!p.playing);
  NEAR(p.currentTime, 0, 0);
  // Five times 0.2 s, with many pauses: those do not forget the loops already played.
  [l.heard removeAllObjects];
  p.numberOfLoops = 4;
  [p play];
  for (int i = 0; i < 40 && !l.heard.count; i++) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    if (l.heard.count) break;
    [p pause];
    [p play];
  }
  SAME(l.heard, @[ @"finished" ]);
  p.numberOfLoops = -1;
  [p play];
  p.currentTime = 0.1;
  [p pause];
  double at = p.currentTime;
  check_result(at >= 0.1 && at < 0.2, __FILE__, __LINE__, F(@"paused at %.3f", at));

  SystemSoundID sound = 0;
  INT(AudioServicesCreateSystemSoundID((__bridge CFURLRef)file, &sound), kAudioServicesNoError);
  CHECK(sound != 0);
  INT(AudioServicesAddSystemSoundCompletion(sound, NULL, NULL, completed, &gCompleted), 0);
  AudioServicesPlaySystemSound(sound);
  WAIT(gCompleted);
  INT(AudioServicesDisposeSystemSoundID(sound), 0);

  AVSpeechSynthesizer *speech = [AVSpeechSynthesizer new];
  speech.delegate = l;
  [l.heard removeAllObjects];
  AVSpeechUtterance *u = [AVSpeechUtterance speechUtteranceWithString:@"Hello, big world"];
  u.voice = [AVSpeechSynthesisVoice voiceWithLanguage:@"en-GB"];
  u.rate = AVSpeechUtteranceMaximumSpeechRate;
  SAME(u.voice.language, @"en-GB");
  [speech speakUtterance:u];
  CHECK(speech.speaking);
  WAIT(!speech.speaking);
  SAME(l.heard, (@[ @"start", @"Hello", @"big", @"world", @"end" ]));
  [l.heard removeAllObjects];
  [speech speakUtterance:[AVSpeechUtterance speechUtteranceWithString:@"never"]];
  CHECK([speech stopSpeakingAtBoundary:AVSpeechBoundaryImmediate] && !speech.speaking);
  WAIT(l.heard.count);
  SAME(l.heard, @[ @"cancel" ]);
}

@interface Watcher : NSObject
@end
@implementation Watcher
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)item change:(NSDictionary *)change context:(void *)context {
  AVPlayerItem *i = item;
  status(F(@"video %ld %@ %ld", (long)i.status, i.error.domain, (long)i.error.code));
}
@end
void check_media(void) {
  CMTime half = CMTimeMake(1, 2), third = CMTimeMake(1, 3);
  CMTime sum = CMTimeAdd(half, third);
  INT(sum.value, 5);
  INT(sum.timescale, 6);
  INT(CMTimeCompare(half, third), 1);
  INT(CMTimeCompare(CMTimeMake(2, 4), half), 0);
  INT(CMTimeCompare(kCMTimePositiveInfinity, half), 1);
  NEAR(CMTimeGetSeconds(CMTimeSubtract(third, half)), -1 / 6.0, 1e-12);
  CHECK(isnan(CMTimeGetSeconds(kCMTimeInvalid)) && CMTIME_IS_INVALID(CMTimeMake(1, 0)));
  INT(CMTimeConvertScale(CMTimeMake(5, 2), 1, kCMTimeRoundingMethod_Default).value, 3);
  INT(CMTimeMakeWithSeconds(1.5, 600).value, 900);
  INT([NSValue valueWithCMTime:sum].CMTimeValue.value, 5);
  INT(sizeof(CMTime), 24);
  CGRect r = AVMakeRectWithAspectRatioInsideRect(CGSizeMake(16, 9), CGRectMake(0, 0, 320, 320));
  NEAR(r.origin.y, 70, 1e-9);
  NEAR(r.size.height, 180, 1e-9);

  CHECK(![AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo]);
  NSError *error = nil;
  CHECK(![AVCaptureDeviceInput deviceInputWithDevice:nil error:&error]);
  AVCapturePhotoSettings *photo = [AVCapturePhotoSettings photoSettings], *same = [photo copy];
  CHECK(same != photo && same.uniqueID == photo.uniqueID && [AVCapturePhotoSettings photoSettings].uniqueID != photo.uniqueID);
  SAME(error.domain, AVFoundationErrorDomain);
  AVCaptureSession *session = [AVCaptureSession new];
  CHECK([session canAddOutput:[AVCapturePhotoOutput new]] && ![session canAddInput:nil]);
  [session startRunning];
  CHECK(session.running);
  button(@"Camera", ^{
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
      status(F(@"camera %d %ld", granted, (long)[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo]));
    }];
  });
  button(@"Video", ^{
    static Watcher *watcher;
    watcher = [Watcher new];
    AVPlayerViewController *vc = [AVPlayerViewController new];
    vc.player = [AVPlayer playerWithURL:[NSURL URLWithString:@"http://127.0.0.1:1/film.mp4"]];
    [vc.player.currentItem addObserver:watcher forKeyPath:@"status" options:0 context:NULL];
    [root() presentViewController:vc animated:YES completion:^{ [vc.player play]; }];
  });
}
