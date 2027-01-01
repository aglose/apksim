#import <CoreImage/CoreImage.h>
#import "Foundation/Foundation_Private.h"

typedef float F4 __attribute__((ext_vector_type(4)));  // r g b a, premultiplied, linear sRGB (the working space)
typedef struct { long x, y, w, h; } Tile;              // rows go up from y
typedef void (^Fill)(F4 *out, Tile t);

@interface CIImage ()
// Something that fills any tile; it need not care for what is outside the extent.
+ (instancetype)_apxWithExtent:(CGRect)extent fill:(Fill)fill;
- (CIImage *)_apxSharp;  // itself; when a transform makes it larger, the pixels stay squares
// Transparent outside the extent.
- (void)_apxFill:(F4 *)out tile:(Tile)t;
@end

float apx_ci_linear(float v);   // from sRGB
float apx_ci_encoded(float v);  // to it
const uint8_t *apx_ci_bytes(void);  // the same for 65536 steps, in bytes
Tile apx_ci_tile(CGRect r);
BOOL apx_has_planes(OSType format);  // YCbCr with 8 bits that can be read and written here
// Puts opaque pixels, red green blue x, into such a buffer that is locked, with the first at x, y from the upper left.
void apx_fill_planes(CVPixelBufferRef b, const uint8_t *pixels, long x, long y, long w, long h);
F4 apx_ci_color(CIColor *c);    // premultiplied, linear
CIImage *apx_ci_blur(CIImage *image, double sigma, BOOL box);
// c = f(color), on colors that are not premultiplied.
CIImage *apx_ci_map(CIImage *image, F4 (^f)(F4 color));
CIImage *apx_ci_combine(CIImage *front, CIImage *back, F4 (^f)(F4 front, F4 back));
CIImage *apx_ci_blend(NSString *mode, CIImage *front, CIImage *back);  // the filter of that name
// Pixels of memory, the uppermost row first, as an image whose lower left corner is at zero; NO for a format that is not known.
BOOL apx_ci_read(const void *data, ptrdiff_t rowBytes, CIFormat format, CGColorSpaceRef space, F4 *out, long w, long h);
int apx_ci_size(CIFormat format);  // bytes of a pixel, 0 for one that is not known
