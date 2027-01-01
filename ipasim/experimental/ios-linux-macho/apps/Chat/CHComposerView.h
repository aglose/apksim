#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class CHComposerView;

@protocol CHComposerViewDelegate <NSObject>
- (void)composer:(CHComposerView *)composer didSubmitText:(NSString *)text;
- (void)composerDidTapAttach:(CHComposerView *)composer;
@end

/// The bar above the keyboard: grows with its text up to five lines, then scrolls.
@interface CHComposerView : UIView
@property(nonatomic, weak) id<CHComposerViewDelegate> delegate;
@property(nonatomic, copy) NSString *text;
@property(nonatomic, readonly) UIButton *attachButton;
@end

NS_ASSUME_NONNULL_END
