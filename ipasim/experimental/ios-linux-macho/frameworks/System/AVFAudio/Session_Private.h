#ifndef APX_AUDIO_SESSION_PRIVATE_H
#define APX_AUDIO_SESSION_PRIVATE_H
#import <AVFoundation/AVFoundation.h>
NSUInteger ApxAudioPlayersPause(void);  // stops every AVAudioPlayer that plays; how many those were (AVFoundation/AVAudio.m)
BOOL ApxAudioSessionMuted(void);        // the app muted its output: nothing reaches the device
#endif
