#import <UIKit/UIGraphics.h>
#import <UIKit/UIImage.h>
#import <UIKit/UIImageAsset.h>
@interface UIImage (Apx)
@property(nonatomic, readonly) CGImageRef _apxPixels;  // CGImage, or the CIImage drawn
// What UIImageView, buttons and bars show: the pixels to put in a layer. Template images (and symbols) come in the tint
// colour; the result for the last tint is kept, so this is cheap to call again. Not turned by imageOrientation.
- (CGImageRef)_apxCGImageWithTint:(UIColor *)tint;
- (UIImage *)_apxTinted:(UIColor *)color;  // as a view shows it: parts with colours of their own keep them
@property(nonatomic, readonly) BOOL _apxIsTemplate;  // drawn in the tint colour: by its rendering mode, or a symbol
@end
@interface UIImage (ApxAsset)
- (UIImageAsset *)_apxAsset;  // one that is there already
- (void)_apxSetAsset:(UIImageAsset *)asset;
- (NSString *)_apxSymbolName;  // nil for a picture that is not a symbol
- (UIImage *)_apxTwin;
@property(nonatomic) BOOL _apxShared;  // everybody who asks for its name gets this one
@end
@interface UIImageAsset (Apx)
- (instancetype)_apxInitWithCatalogImage:(UIImage *)image __attribute__((objc_method_family(init)));
- (UIImage *)_apxImageFor:(UITraitCollection *)traits;  // nil: it has none registered
@end
BOOL apx_image_has_variants(UIImage *image);  // it is from a catalog (UIKit/resources/Catalog.m)
UIImage *apx_catalog_copy(UIImage *image);  // that also follows the traits
#ifdef __cplusplus
extern "C" {
#endif
CGFloat ApxScreenScale(void);
// A bitmap context in UIKit's coordinates (points, y down), not made current. NULL for an empty or huge size.
CGContextRef ApxCreateImageContext(CGSize size, BOOL opaque, CGFloat scale);
// drawInRect:, with template images in tint (nil = black), in the current context.
void ApxDrawImage(UIImage *image, CGRect rect, UIColor *tint);
// The drawing for an SF Symbol, in black, into an empty bitmap context; a box with the start of the name when there is
// none. weight 100...900.
void ApxDrawSymbol(CGContextRef c, NSString *name, CGRect rect, int weight);
// What is beyond the value: faint, or not there; only the last layer that the value reaches is lit; a circle or an arc goes as far as the value.
enum { ApxLitHides = 1, ApxLitOne = 2, ApxLitTrims = 4 };
// With `value` from 0 to 1 only so many of a symbol's layers are lit; below 0 it is all of it.
void ApxDrawSymbolAt(CGContextRef c, NSString *name, CGRect rect, int weight, double value, int how);
int ApxSymbolLayers(NSString *name);  // that a value lights one by one; 0: it has none
// The parts of a drawing that may have colours of their own, at most ApxMostParts, from the front to the back: the sign of a badge, a slash, what
// stands in a circle or a square, that shape, and the layers that a value lights. 0: there is no drawing.
enum { ApxMostParts = 3 };
int ApxSymbolParts(NSString *name);
// One of them alone, as ApxDrawSymbolAt draws the whole. What is in front of it has left its gaps.
void ApxDrawSymbolPart(CGContextRef c, NSString *name, CGRect rect, int weight, double value, int how, int part);
// Width over height of the drawing; 0 when there is none for the name.
CGFloat ApxSymbolAspect(NSString *name);
// Measured Apple SF Symbol layout (size, baselineOffsetFromBottom, alignmentRectInsets) for a configuration.
// symbolWeight is UIImageSymbolWeight (1..9, 0 = regular); symbolScale is UIImageSymbolScale (1..3, 0 = medium).
BOOL ApxSymbolMetrics(NSString *name, CGFloat pointSize, int symbolWeight, int symbolScale, CGFloat screenScale,
                      CGSize *outSize, CGFloat *outBaseline, UIEdgeInsets *outInsets);
#ifdef __cplusplus
}
#endif
