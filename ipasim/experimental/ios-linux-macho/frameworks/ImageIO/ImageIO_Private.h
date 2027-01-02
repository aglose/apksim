#include <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#ifdef __cplusplus
extern "C" {
#endif
// The first picture of a PNG, JPEG, GIF, TIFF, BMP or PDF file, retained; NULL for anything else. orientation: EXIF's, 1...8.
CGImageRef ApxImageDecode(NSData *data, int *orientation) CF_RETURNS_RETAINED;
// The first page of a PDF file with `scale` pixels for each point; NULL for anything else.
CGImageRef ApxImagePage(NSData *data, CGFloat scale) CF_RETURNS_RETAINED;
// An image as a PNG or JPEG file. orientation != 1 is written into the JPEG's EXIF data. quality 0...1.
NSData *ApxImageEncode(CGImageRef image, BOOL jpeg, CGFloat quality, int orientation);
#ifdef __cplusplus
}
#endif
