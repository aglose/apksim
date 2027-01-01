#import <UIKit/UIKit.h>

#import "CHMessage.h"

NS_ASSUME_NONNULL_BEGIN

/// A speech bubble with its tail at the lower corner on the speaker's side.
@interface CHBubbleView : UIView
@property(nonatomic) BOOL pointsRight;
@property(nonatomic, strong) UIColor *fillColor;
@end

@interface CHMessageCell : UITableViewCell
- (void)showMessage:(CHMessage *)message image:(nullable UIImage *)image showsStatus:(BOOL)showsStatus showsSender:(BOOL)showsSender;
@end

@interface UIColor (Chat)
@property(class, nonatomic, readonly) UIColor *ch_outgoingBubbleColor, *ch_incomingBubbleColor;
@end

NS_ASSUME_NONNULL_END
