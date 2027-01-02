#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>

extern NSString * const BRSoundEnabledKey;

typedef enum {
  BRSoundBrick = 0,
  BRSoundPaddle,
  BRSoundLost,
  BRSoundCount
} BRSoundName;

/* Short effects: a few players for the bricks, which overlap, and system sounds for the rest. */
@interface BRSound : NSObject <AVAudioPlayerDelegate>
{
  NSMutableArray *brickPlayers;
  NSUInteger nextPlayer;
  SystemSoundID systemSounds[BRSoundCount];
  BOOL enabled;
}

@property (nonatomic, assign, getter=isEnabled) BOOL enabled;

+ (BRSound *)sharedSound;
- (void)play:(BRSoundName)name;
- (void)unload;

@end
