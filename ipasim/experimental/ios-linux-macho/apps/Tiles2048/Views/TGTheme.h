#import <UIKit/UIKit.h>

@interface UIColor (TGTheme)

+ (UIColor *)tg_colorWithHex:(uint32_t)hex;

@property (class, nonatomic, readonly) UIColor *tg_background;
@property (class, nonatomic, readonly) UIColor *tg_text;
@property (class, nonatomic, readonly) UIColor *tg_board;
@property (class, nonatomic, readonly) UIColor *tg_emptyCell;
@property (class, nonatomic, readonly) UIColor *tg_button;

+ (UIColor *)tg_tileColorForValue:(NSInteger)value;
+ (UIColor *)tg_tileTextColorForValue:(NSInteger)value;

@end

@interface UIFont (TGTheme)

/// The system font in its rounded design where there is one.
+ (UIFont *)tg_roundedFontOfSize:(CGFloat)size weight:(UIFontWeight)weight;

@end
