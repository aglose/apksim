// Sound, film and pictures: what is beside the plain playing of a file. TONE=1 plays a tone through the audio engine instead.
#import <AVFoundation/AVFoundation.h>
#include <math.h>
#include <stdlib.h>
#import "Check.h"
int failures;
static void tone(void) {
  AVAudioEngine *e = [AVAudioEngine new];
  AVAudioFormat *f = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:1];
  AVAudioSourceNode *s = [[AVAudioSourceNode alloc] initWithRenderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *t, AVAudioFrameCount n, AudioBufferList *data) {
    for (AVAudioFrameCount i = 0; i < n; i++) ((float *)data->mBuffers[0].mData)[i] = (float)sin((t->mSampleTime + i) * 2 * M_PI * 441 / 44100) / 2;
    return 0;
  }];
  [e attachNode:s];
  [e connect:s to:e.mainMixerNode format:f];
  s.pan = 1;
  CHECK([e startAndReturnError:nil]);
  [NSThread sleepForTimeInterval:1];
  [e stop];
}
int main(int argc, char **argv) {
  @autoreleasepool {
    if (getenv("SCREEN")) return checkScreen(argc, argv);
    if (getenv("TONE")) return tone(), failures ? 1 : 0;
    if (getenv("HEAR")) return hearFilm(), failures ? 1 : 0;
    checkSound();
    NSLog(@"Sound: %d failures", failures);
    checkToolbox();
    NSLog(@"Toolbox: %d failures", failures);
    checkBuffers();
    NSLog(@"Buffers: %d failures", failures);
    checkPictures();
    NSLog(@"Pictures: %d failures", failures);
    checkFilm();
    NSLog(@"Film: %d failures", failures);
  }
  return failures ? 1 : 0;
}
