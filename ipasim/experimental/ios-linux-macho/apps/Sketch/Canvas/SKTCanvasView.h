#import <UIKit/UIKit.h>

@class SKTDocument, SKTStroke, SKTCanvasView;

NS_ASSUME_NONNULL_BEGIN

@protocol SKTCanvasViewDelegate <NSObject>
- (void)canvasView:(SKTCanvasView *)canvas didFinishStroke:(SKTStroke *)stroke;
@end

/// Shows a document's layers and draws new strokes with a finger. The stickers are views of their own above it.
@interface SKTCanvasView : UIView

@property (nonatomic, weak, nullable) id<SKTCanvasViewDelegate> delegate;
@property (nonatomic) UIColor *strokeColor;
@property (nonatomic) CGFloat strokeWidth;

- (instancetype)initWithDocument:(SKTDocument *)document NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(CGRect)frame NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
