#ifndef APX_MEDIAPLAYER_H
#define APX_MEDIAPLAYER_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const MPMediaItemPropertyTitle;
FOUNDATION_EXPORT NSString *const MPMediaItemPropertyAlbumTitle;
FOUNDATION_EXPORT NSString *const MPMediaItemPropertyArtwork;
FOUNDATION_EXPORT NSString *const MPMediaItemPropertyPlaybackDuration;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyElapsedPlaybackTime;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackRate;
FOUNDATION_EXPORT NSString *const MPMediaItemPropertyArtist;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyIsLiveStream;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyMediaType;
FOUNDATION_EXPORT NSString *const MPMediaItemPropertyAlbumTrackNumber;
FOUNDATION_EXPORT NSString *const MPMediaItemPropertyAssetURL;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyDefaultPlaybackRate;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyExternalContentIdentifier;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackProgress;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackQueueCount;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackQueueIndex;

typedef NS_ENUM(NSInteger, MPRemoteCommandHandlerStatus) {
  MPRemoteCommandHandlerStatusSuccess = 0, MPRemoteCommandHandlerStatusNoSuchContent = 100,
  MPRemoteCommandHandlerStatusNoActionableNowPlayingItem = 110, MPRemoteCommandHandlerStatusDeviceNotFound = 120,
  MPRemoteCommandHandlerStatusCommandFailed = 200
};
typedef NS_ENUM(NSInteger, MPNowPlayingPlaybackState) {
  MPNowPlayingPlaybackStateUnknown, MPNowPlayingPlaybackStatePlaying, MPNowPlayingPlaybackStatePaused,
  MPNowPlayingPlaybackStateStopped, MPNowPlayingPlaybackStateInterrupted
};
typedef NS_ENUM(NSInteger, MPRepeatType) { MPRepeatTypeOff, MPRepeatTypeOne, MPRepeatTypeAll };
typedef NS_ENUM(NSInteger, MPShuffleType) { MPShuffleTypeOff, MPShuffleTypeItems, MPShuffleTypeCollections };
typedef NS_OPTIONS(NSUInteger, MPMediaType) { MPMediaTypeMusic = 1, MPMediaTypeAny = 0xffffffff };

@interface MPMediaItemArtwork : NSObject
@property(nonatomic, readonly) CGRect bounds;
- (instancetype)initWithImage:(UIImage *)image;
- (instancetype)initWithBoundsSize:(CGSize)boundsSize requestHandler:(UIImage *(^)(CGSize))requestHandler;
- (nullable UIImage *)imageWithSize:(CGSize)size;
@end

@interface MPNowPlayingInfoCenter : NSObject
+ (MPNowPlayingInfoCenter *)defaultCenter;
@property(atomic, copy, nullable) NSDictionary<NSString *, id> *nowPlayingInfo;
@property(atomic) MPNowPlayingPlaybackState playbackState;
@end

@class MPRemoteCommand;
@interface MPRemoteCommandEvent : NSObject
@property(nonatomic, readonly) MPRemoteCommand *command;
@property(nonatomic, readonly) NSTimeInterval timestamp;
@end
@interface MPSkipIntervalCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) NSTimeInterval interval;
@end
@interface MPChangePlaybackRateCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) float playbackRate;
@end
@interface MPRatingCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) float rating;
@end
@interface MPFeedbackCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly, getter=isNegative) BOOL negative;
@end
@interface MPChangeRepeatModeCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) MPRepeatType repeatType;
@property(nonatomic, readonly) BOOL preservesRepeatMode;
@end
@interface MPChangeShuffleModeCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) MPShuffleType shuffleType;
@property(nonatomic, readonly) BOOL preservesShuffleMode;
@end
@interface MPChangePlaybackPositionCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) NSTimeInterval positionTime;
@end

@interface MPRemoteCommand : NSObject
@property(nonatomic, getter=isEnabled) BOOL enabled;
- (id)addTargetWithHandler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *))handler;
- (void)addTarget:(id)target action:(SEL)action;
- (void)removeTarget:(nullable id)target;
- (void)removeTarget:(nullable id)target action:(nullable SEL)action;
@end

@interface MPSkipIntervalCommand : MPRemoteCommand
@property(nonatomic, copy) NSArray<NSNumber *> *preferredIntervals;
@end

@interface MPChangePlaybackRateCommand : MPRemoteCommand
@property(nonatomic, copy) NSArray<NSNumber *> *supportedPlaybackRates;
@end

@interface MPChangePlaybackPositionCommand : MPRemoteCommand
@end
@interface MPFeedbackCommand : MPRemoteCommand
@property(nonatomic, getter=isActive) BOOL active;
@property(nonatomic, copy) NSString *localizedTitle, *localizedShortTitle;
@end
@interface MPRatingCommand : MPRemoteCommand
@property(nonatomic) float minimumRating, maximumRating;
@end
@interface MPChangeRepeatModeCommand : MPRemoteCommand
@property(nonatomic) MPRepeatType currentRepeatType;
@end
@interface MPChangeShuffleModeCommand : MPRemoteCommand
@property(nonatomic) MPShuffleType currentShuffleType;
@end

@interface MPRemoteCommandCenter : NSObject
+ (MPRemoteCommandCenter *)sharedCommandCenter;
@property(nonatomic, readonly) MPRemoteCommand *playCommand, *pauseCommand, *stopCommand, *togglePlayPauseCommand;
@property(nonatomic, readonly) MPRemoteCommand *nextTrackCommand, *previousTrackCommand;
@property(nonatomic, readonly) MPChangePlaybackPositionCommand *changePlaybackPositionCommand;
@property(nonatomic, readonly) MPRemoteCommand *seekBackwardCommand, *seekForwardCommand;
@property(nonatomic, readonly) MPFeedbackCommand *likeCommand, *dislikeCommand, *bookmarkCommand;
@property(nonatomic, readonly) MPRatingCommand *ratingCommand;
@property(nonatomic, readonly) MPChangeRepeatModeCommand *changeRepeatModeCommand;
@property(nonatomic, readonly) MPChangeShuffleModeCommand *changeShuffleModeCommand;
@property(nonatomic, readonly) MPRemoteCommand *enableLanguageOptionCommand, *disableLanguageOptionCommand;
@property(nonatomic, readonly) MPSkipIntervalCommand *skipForwardCommand, *skipBackwardCommand;
@property(nonatomic, readonly) MPChangePlaybackRateCommand *changePlaybackRateCommand;
@end

@class MPMediaPickerController;
@protocol MPMediaPickerControllerDelegate <NSObject>
@optional
- (void)mediaPickerDidCancel:(MPMediaPickerController *)mediaPicker;
@end
@interface MPMediaPickerController : UIViewController
- (instancetype)initWithMediaTypes:(MPMediaType)types;
@property(nonatomic, readonly) MPMediaType mediaTypes;
@property(nonatomic, weak, nullable) id<MPMediaPickerControllerDelegate> delegate;
@property(nonatomic, copy, nullable) NSString *prompt;
@property(nonatomic) BOOL allowsPickingMultipleItems, showsCloudItems, showsItemsWithProtectedAssets;
@end

@interface MPVolumeView : UIView
@property(nonatomic) BOOL showsRouteButton, showsVolumeSlider;
@property(nonatomic, readonly, getter=areWirelessRoutesAvailable) BOOL wirelessRoutesAvailable;
@property(nonatomic, readonly, getter=isWirelessRouteActive) BOOL wirelessRouteActive;
@end
NS_ASSUME_NONNULL_END
#endif
