#import <UIKit/UIKit.h>
@interface UIPrintPaper ()
- (instancetype)_initApx:(CGSize)size margin:(CGFloat)margin name:(NSString *)name;
@property (nonatomic, readonly) NSString *_apxName;
- (UIPrintPaper *)_apxTurned;  // on its side
@end
@interface UIPrintPageRenderer ()
- (void)_apxSetPaper:(UIPrintPaper *)paper;
- (CGRect)_apxContentRect;  // without the header and the footer
@end
@interface UIPrintFormatter ()
- (void)_apxSetRenderer:(UIPrintPageRenderer *)renderer;
@end
// PDF pages of what the renderer draws; nil for none.
NSData *ApxPrintedPages(UIPrintPageRenderer *renderer, UIPrintPaper *paper, NSString *title, NSInteger *pages);
