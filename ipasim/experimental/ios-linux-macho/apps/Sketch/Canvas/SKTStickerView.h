#import <UIKit/UIKit.h>

@class SKTSticker, SKTStickerView;

NS_ASSUME_NONNULL_BEGIN

@protocol SKTStickerViewDelegate <NSObject>
/// The fingers are up: `state` is where the sticker was left.
- (void)stickerView:(SKTStickerView *)view didMoveTo:(SKTSticker *)state;
- (UIMenu *)menuForStickerView:(SKTStickerView *)view;
@end

/// A star that follows one or two fingers: moved, scaled and turned at the same time.
@interface SKTStickerView : UIView

@property (class, nonatomic, readonly) UIBezierPath *starPath;  // in a square of 100 points

@property (nonatomic, readonly) SKTSticker *sticker;
@property (nonatomic, weak, nullable) id<SKTStickerViewDelegate> delegate;

- (instancetype)initWithSticker:(SKTSticker *)sticker;
/// Takes the position from the sticker again.
- (void)update;

@end

NS_ASSUME_NONNULL_END
