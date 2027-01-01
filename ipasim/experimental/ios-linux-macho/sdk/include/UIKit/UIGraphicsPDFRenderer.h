#ifndef UIGRAPHICSPDFRENDERER_H
#define UIGRAPHICSPDFRENDERER_H
#import <UIKit/UIGraphicsRenderer.h>
NS_ASSUME_NONNULL_BEGIN
@interface UIGraphicsPDFRendererFormat : UIGraphicsRendererFormat
@property(nonatomic, copy) NSDictionary<NSString *, id> *documentInfo;
@end

@interface UIGraphicsPDFRendererContext : UIGraphicsRendererContext
@property(nonatomic, readonly) CGRect pdfContextBounds;
- (void)beginPage;
- (void)beginPageWithBounds:(CGRect)bounds pageInfo:(NSDictionary<NSString *, id> *)pageInfo;
- (void)setURL:(NSURL *)url forRect:(CGRect)rect;
- (void)addDestinationWithName:(NSString *)name atPoint:(CGPoint)point;
- (void)setDestinationWithName:(NSString *)name forRect:(CGRect)rect;
@end

typedef void (^UIGraphicsPDFDrawingActions)(UIGraphicsPDFRendererContext *rendererContext);
@interface UIGraphicsPDFRenderer : UIGraphicsRenderer
- (instancetype)initWithBounds:(CGRect)bounds format:(UIGraphicsPDFRendererFormat *)format;
- (BOOL)writePDFToURL:(NSURL *)url withActions:(NS_NOESCAPE UIGraphicsPDFDrawingActions)actions error:(NSError **)error;
- (NSData *)PDFDataWithActions:(NS_NOESCAPE UIGraphicsPDFDrawingActions)actions;
@end
NS_ASSUME_NONNULL_END
#endif
