#import <UIKit/UIGeometry.h>
#import <Vision/Vision.h>
#import "CoreImage/Barcode_Private.h"
#import "Foundation/Foundation_Private.h"

NSError *apx_vision_error(VNErrorCode code, NSString *what);
// An answer for what is not there: a named gap, and the error that Vision has for a request it does not know.
NSError *apx_vision_missing(NSString *what);

// A picture from any source, as one looks at it: turned upright.
@interface ApxVisionPicture : NSObject
+ (instancetype)pictureOf:(id)source orientation:(int)orientation;  // CGImage, CIImage, CVPixelBuffer, CMSampleBuffer, NSData or NSURL; 0: what the file says
- (NSData *)gray:(CGRect)region width:(long *)w height:(long *)h error:(NSError **)error;  // region: from 0 to 1, from the lower left
@end

@interface VNRequest ()
// Does the work and returns the results; nil with an error. The superclass's knows nothing.
- (NSArray *)_apxResultsOf:(ApxVisionPicture *)picture error:(NSError **)error;
- (void)_apxPerformOn:(ApxVisionPicture *)picture error:(NSError **)error;
@end
