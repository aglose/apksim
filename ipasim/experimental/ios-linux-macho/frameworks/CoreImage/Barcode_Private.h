// Between Core Image's files and Vision's.
#import <CoreImage/CoreImage.h>
#import <UIKit/UIGeometry.h>
#include "Scan.h"
#import "Foundation/Foundation_Private.h"

// Bytes from dark to light, row by row from the top, on white. nil when there is nothing or it has no end.
NSData *apx_gray_of_image(CIImage *image, long *w, long *h);
NSData *apx_gray_of_cgimage(CGImageRef image, long *w, long *h);
NSData *apx_gray_of_pixels(CVPixelBufferRef buffer, long *w, long *h);
CGImageRef apx_image_of_pixels(CVPixelBufferRef buffer) CF_RETURNS_RETAINED;  // NULL for formats that are not known

NSString *apx_code_text(const ApxCode *c);  // nil when the bytes are no text
CIBarcodeDescriptor *apx_code_descriptor(const ApxCode *c);  // nil for codes of bars
