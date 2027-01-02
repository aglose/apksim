#import <UIKit/UIKit.h>

/// The text of a file, or its first bytes when it is not text, above its size and checksum.
@interface FTPreviewViewController : UIViewController
- (instancetype)initWithFile:(NSURL *)file;
@end
