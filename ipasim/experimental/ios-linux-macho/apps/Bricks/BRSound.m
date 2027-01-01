#import "BRSound.h"

NSString * const BRSoundEnabledKey = @"SoundEnabled";

#define BRICK_PLAYERS 3

static NSString * const fileNames[BRSoundCount] = { @"brick", @"paddle", @"lost" };

@implementation BRSound

@synthesize enabled;

+ (BRSound *)sharedSound
{
  static BRSound *shared = nil;
  if (shared == nil)
    shared = [[BRSound alloc] init];
  return shared;
}

- (id)init
{
  self = [super init];
  if (self) {
    enabled = [[NSUserDefaults standardUserDefaults] boolForKey:BRSoundEnabledKey];
    NSError *error = nil;
    /* Mixes with the player's own music and respects the mute switch. */
    if (![[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryAmbient error:&error])
      NSLog(@"Audio session: %@", error);
  }
  return self;
}

- (void)dealloc
{
  [self unload];
  [super dealloc];
}

- (NSURL *)urlForSound:(BRSoundName)name
{
  return [[NSBundle mainBundle] URLForResource:fileNames[name] withExtension:@"wav"];
}

- (void)loadBrickPlayers
{
  if (brickPlayers)
    return;
  brickPlayers = [[NSMutableArray alloc] initWithCapacity:BRICK_PLAYERS];
  for (int i = 0; i < BRICK_PLAYERS; i++) {
    NSError *error = nil;
    AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithContentsOfURL:[self urlForSound:BRSoundBrick] error:&error];
    if (player == nil) {
      NSLog(@"brick.wav: %@", error);
      return;
    }
    player.volume = 0.6f;
    player.delegate = self;
    [player prepareToPlay];
    [brickPlayers addObject:player];
    [player release];
  }
}

- (void)setEnabled:(BOOL)on
{
  enabled = on;
  [[NSUserDefaults standardUserDefaults] setBool:on forKey:BRSoundEnabledKey];
}

- (void)play:(BRSoundName)name
{
  if (!enabled)
    return;
  if (name == BRSoundBrick) {
    [self loadBrickPlayers];
    if ([brickPlayers count] == 0)
      return;
    AVAudioPlayer *player = [brickPlayers objectAtIndex:nextPlayer++ % [brickPlayers count]];
    player.currentTime = 0;
    [player play];
    return;
  }
  if (systemSounds[name] == 0) {
    OSStatus status = AudioServicesCreateSystemSoundID((CFURLRef)[self urlForSound:name], &systemSounds[name]);
    if (status != kAudioServicesNoError) {
      NSLog(@"%@.wav: error %d", fileNames[name], (int)status);
      systemSounds[name] = 0;
      return;
    }
  }
  AudioServicesPlaySystemSound(systemSounds[name]);
}

- (void)unload
{
  [brickPlayers makeObjectsPerformSelector:@selector(stop)];
  [brickPlayers release];
  brickPlayers = nil;
  for (int i = 0; i < BRSoundCount; i++) {
    if (systemSounds[i])
      AudioServicesDisposeSystemSoundID(systemSounds[i]);
    systemSounds[i] = 0;
  }
}

- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error
{
  NSLog(@"brick.wav cannot be decoded: %@", error);
  [self unload];
}

@end
