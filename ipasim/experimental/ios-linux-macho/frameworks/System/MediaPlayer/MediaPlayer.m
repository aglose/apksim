#import <MediaPlayer/MediaPlayer.h>
#include "apx.h"

// Public constant values from a small Xcode program.
NSString *const MPMediaItemPropertyTitle = @"title";
NSString *const MPMediaItemPropertyAlbumTitle = @"albumTitle";
NSString *const MPMediaItemPropertyArtwork = @"artwork";
NSString *const MPMediaItemPropertyPlaybackDuration = @"playbackDuration";
NSString *const MPNowPlayingInfoPropertyElapsedPlaybackTime = @"MPNowPlayingInfoPropertyElapsedPlaybackTime";
NSString *const MPNowPlayingInfoPropertyPlaybackRate = @"MPNowPlayingInfoPropertyPlaybackRate";
NSString *const MPMediaItemPropertyArtist = @"artist";
NSString *const MPNowPlayingInfoPropertyIsLiveStream = @"MPNowPlayingInfoPropertyIsLiveStream";
NSString *const MPNowPlayingInfoPropertyMediaType = @"MPNowPlayingInfoPropertyMediaType";
NSString *const MPMediaItemPropertyAlbumTrackNumber = @"albumTrackNumber";
NSString *const MPMediaItemPropertyAssetURL = @"assetURL";
NSString *const MPNowPlayingInfoPropertyDefaultPlaybackRate = @"MPNowPlayingInfoPropertyDefaultPlaybackRate";
NSString *const MPNowPlayingInfoPropertyExternalContentIdentifier = @"MPNowPlayingInfoPropertyExternalContentIdentifier";
NSString *const MPNowPlayingInfoPropertyPlaybackProgress = @"MPNowPlayingInfoPropertyPlaybackProgress";
NSString *const MPNowPlayingInfoPropertyPlaybackQueueCount = @"MPNowPlayingInfoPropertyPlaybackQueueCount";
NSString *const MPNowPlayingInfoPropertyPlaybackQueueIndex = @"MPNowPlayingInfoPropertyPlaybackQueueIndex";

@implementation MPMediaItemArtwork {
  UIImage *(^_request)(CGSize);
}
- (instancetype)initWithImage:(UIImage *)image {
  return [self initWithBoundsSize:image.size requestHandler:^UIImage *(CGSize size) { return image; }];
}
- (instancetype)initWithBoundsSize:(CGSize)size requestHandler:(UIImage *(^)(CGSize))handler {
  if ((self = [super init])) {
    _bounds = (CGRect){CGPointZero, size};
    _request = [handler copy];
  }
  return self;
}
- (UIImage *)imageWithSize:(CGSize)size { return _request ? _request(size) : nil; }
@end

@implementation MPNowPlayingInfoCenter
+ (instancetype)defaultCenter {
  static MPNowPlayingInfoCenter *center;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    apx_gap("MediaPlayer: now playing information stays in the app");
    center = [MPNowPlayingInfoCenter new];
  });
  return center;
}
@end

@implementation MPRemoteCommandEvent
@end
@implementation MPChangePlaybackPositionCommandEvent
@end
@implementation MPSkipIntervalCommandEvent
@end
@implementation MPChangePlaybackRateCommandEvent
@end
@implementation MPRatingCommandEvent
@end
@implementation MPFeedbackCommandEvent
@end
@implementation MPChangeRepeatModeCommandEvent
@end
@implementation MPChangeShuffleModeCommandEvent
@end

// Commands keep the registered blocks until the corresponding token (or all targets) is removed.
// No external media controls exist, so a selector target never has to be looked up or retained.
@implementation MPRemoteCommand {
  NSMutableArray *_tokens;
}
- (instancetype)init {
  if ((self = [super init])) {
    _enabled = YES;
    _tokens = [NSMutableArray array];
  }
  return self;
}
- (id)addTargetWithHandler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *))handler {
  NSArray *token = @[[handler copy]];
  @synchronized(self) { [_tokens addObject:token]; }
  return token;
}
- (void)addTarget:(id)target action:(SEL)action { apx_gap("MediaPlayer: remote controls unavailable"); }
- (void)removeTarget:(id)target { [self removeTarget:target action:NULL]; }
- (void)removeTarget:(id)target action:(SEL)action {
  if (action) return;
  @synchronized(self) {
    if (target) [_tokens removeObjectIdenticalTo:target];
    else [_tokens removeAllObjects];
  }
}
@end
@implementation MPSkipIntervalCommand
- (instancetype)init {
  if ((self = [super init])) _preferredIntervals = @[];
  return self;
}
@end
@implementation MPChangePlaybackRateCommand
- (instancetype)init {
  if ((self = [super init])) _supportedPlaybackRates = @[];
  return self;
}
@end
@implementation MPChangePlaybackPositionCommand
@end
@implementation MPFeedbackCommand
- (instancetype)init {
  if ((self = [super init])) _localizedTitle = _localizedShortTitle = @"";
  return self;
}
@end
@implementation MPRatingCommand
@end
@implementation MPChangeRepeatModeCommand
@end
@implementation MPChangeShuffleModeCommand
@end
@implementation MPRemoteCommandCenter
+ (instancetype)sharedCommandCenter {
  static MPRemoteCommandCenter *center;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    apx_gap("MediaPlayer: remote controls unavailable");
    center = [MPRemoteCommandCenter new];
  });
  return center;
}
- (instancetype)init {
  if ((self = [super init])) {
    _playCommand = [MPRemoteCommand new];
    _pauseCommand = [MPRemoteCommand new];
    _stopCommand = [MPRemoteCommand new];
    _togglePlayPauseCommand = [MPRemoteCommand new];
    _nextTrackCommand = [MPRemoteCommand new];
    _previousTrackCommand = [MPRemoteCommand new];
    _changePlaybackPositionCommand = [MPChangePlaybackPositionCommand new];
    _seekBackwardCommand = [MPRemoteCommand new];
    _seekForwardCommand = [MPRemoteCommand new];
    _likeCommand = [MPFeedbackCommand new];
    _dislikeCommand = [MPFeedbackCommand new];
    _bookmarkCommand = [MPFeedbackCommand new];
    _ratingCommand = [MPRatingCommand new];
    _changeRepeatModeCommand = [MPChangeRepeatModeCommand new];
    _changeShuffleModeCommand = [MPChangeShuffleModeCommand new];
    _enableLanguageOptionCommand = [MPRemoteCommand new];
    _disableLanguageOptionCommand = [MPRemoteCommand new];
    _skipForwardCommand = [MPSkipIntervalCommand new];
    _skipBackwardCommand = [MPSkipIntervalCommand new];
    _changePlaybackRateCommand = [MPChangePlaybackRateCommand new];
  }
  return self;
}
@end

@implementation MPMediaPickerController
- (instancetype)initWithMediaTypes:(MPMediaType)types {
  if ((self = [super initWithNibName:nil bundle:nil])) _mediaTypes = types;
  return self;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  apx_gap("MediaPlayer: media library unavailable");
  dispatch_async(dispatch_get_main_queue(), ^{
    id<MPMediaPickerControllerDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(mediaPickerDidCancel:)]) [delegate mediaPickerDidCancel:self];
    else [self dismissViewControllerAnimated:NO completion:nil];
  });
}
@end

@implementation MPVolumeView
- (instancetype)initWithFrame:(CGRect)frame {
  apx_gap("MediaPlayer: system volume controls unavailable");
  if ((self = [super initWithFrame:frame])) _showsRouteButton = _showsVolumeSlider = YES;
  return self;
}
- (BOOL)areWirelessRoutesAvailable { return NO; }
- (BOOL)isWirelessRouteActive { return NO; }
@end
