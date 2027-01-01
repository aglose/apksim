#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// The pens' colours and the width slider. Sends UIControlEventValueChanged for both.
@interface SKTPaletteView : UIControl

@property (nonatomic, readonly) UIColor *color;
@property (nonatomic) CGFloat width;

@end

NS_ASSUME_NONNULL_END
