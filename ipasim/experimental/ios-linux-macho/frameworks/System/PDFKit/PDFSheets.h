// The scroll view of a PDFView: rows of pages in the units of the pages, zoomed by the view's scale.
#import "PDFKit_Private.h"

@interface ApxPDFPageView : UIView  // one page. Its coordinates are the page's units, from the upper left corner of the box on, as it is turned.
@property(nonatomic, readonly) PDFPage *page;
@property(nonatomic, strong) UIView *overlay;  // of the app's
- (void)redraw;  // the page
- (void)remark;  // what is above it: what is selected and marked
@end

@interface ApxPDFScroller : UIScrollView <UIScrollViewDelegate>
- (instancetype)initWithView:(PDFView *)view;
@property(nonatomic, readonly) UIView *sheet;
@property(nonatomic, readonly) NSArray<PDFPage *> *pages;
@property(nonatomic) NSUInteger row;  // of a view that shows one row at a time, or NSNotFound for all of them
- (void)arrange;                      // the document or how it is shown has changed
- (CGRect)frameOf:(PDFPage *)page;    // in the sheet; null if it is not there
- (NSArray<PDFPage *> *)seen;
- (PDFPage *)middle;
- (ApxPDFPageView *)viewOf:(PDFPage *)page;  // nil if it is far away
- (NSArray<ApxPDFPageView *> *)views;
- (CGFloat)fit;
- (void)takeScale:(CGFloat)scale;
- (void)show:(CGRect)rect corner:(BOOL)corner;  // of the sheet; `corner`: its upper left is to be that of the view
@end

@interface PDFView (Apx)
- (NSArray<NSArray<PDFPage *> *> *)_apxRows;
- (NSUInteger)_apxRowOf:(PDFPage *)page;
- (void)_apxMoved:(ApxPDFScroller *)sheets;
- (void)_apxScaled:(ApxPDFScroller *)sheets byHand:(BOOL)byHand;
- (void)_apxAppears:(ApxPDFPageView *)view;
- (void)_apxGoes:(ApxPDFPageView *)view;
- (void)_apxDrawMarks:(PDFPage *)page context:(CGContextRef)c;
- (void)_apxPress:(PDFAnnotation *)annotation;
- (UIEdgeInsets)_apxMargins;
@end
