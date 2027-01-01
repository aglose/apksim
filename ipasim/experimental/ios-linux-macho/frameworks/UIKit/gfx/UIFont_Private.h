#import <UIKit/UIFont.h>
#import <UIKit/UITraitCollection.h>
#import "CoreGraphics/ApxFonts.h"
@interface UIFont (Apx)
+ (UIFont *)_apxFontWithFace:(ApxFontFace *)face size:(CGFloat)size;
@property(nonatomic, readonly) ApxFontFace *_apxFace;
@property(nonatomic, readonly) CGAffineTransform _apxMatrix;
- (UIFont *)_apxWithMatrix:(CGAffineTransform)matrix;
@end
// Text that follows the size category (adjustsFontForContentSizeCategory): fonts of a text style or of UIFontMetrics
// get the size that the traits ask for, others stay.
UIFont *apx_font_for_traits(UIFont *font, UITraitCollection *traits);
NSAttributedString *apx_text_for_traits(NSAttributedString *text, UITraitCollection *traits);
BOOL apx_text_size_differs(UITraitCollection *a, UITraitCollection *b);
