// The current context (a stack per thread), image contexts and the graphics renderers.
#import <UIKit/UIGraphics.h>
#import <UIKit/UIGraphicsImageRenderer.h>
#import <UIKit/UIGraphicsPDFRenderer.h>
#import <UIKit/UIImage.h>
#import <UIKit/UIScreen.h>
#import <UIKit/UITraitCollection.h>
#import "CoreGraphics/CGPrivate.h"
#import "UIImage_Private.h"
#include "apx.h"
#include <math.h>
#include <pthread.h>
#include <stdlib.h>

typedef struct Entry {
  struct Entry *next;
  CGContextRef context;  // retained; NULL for an image context of no size
  CGFloat scale;         // of an image context; 0 for a pushed one
} Entry;

static pthread_key_t key;
static void drop_all(void *top) {
  for (Entry *e = top; e;) {
    Entry *next = e->next;
    CGContextRelease(e->context);
    free(e);
    e = next;
  }
}
static pthread_key_t stack_key(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ pthread_key_create(&key, drop_all); });
  return key;
}
static Entry *top(void) { return pthread_getspecific(stack_key()); }
static void push(CGContextRef c, CGFloat scale) {
  Entry *e = calloc(1, sizeof *e);
  if (!e) abort();
  e->next = top();
  e->context = CGContextRetain(c);
  e->scale = scale;
  pthread_setspecific(stack_key(), e);
}
static void pop(void) {
  Entry *e = top();
  if (!e) return;
  pthread_setspecific(stack_key(), e->next);
  CGContextRelease(e->context);
  free(e);
}

CGFloat ApxScreenScale(void) {
  CGFloat s = [UIScreen mainScreen].scale;
  return s > 0 ? s : 2;
}

CGContextRef UIGraphicsGetCurrentContext(void) { return top() ? top()->context : NULL; }
void UIGraphicsPushContext(CGContextRef context) { push(context, 0); }
void UIGraphicsPopContext(void) { pop(); }

// A bitmap in UIKit's coordinates: points, y down.
CGContextRef ApxCreateImageContext(CGSize size, BOOL opaque, CGFloat scale) {
  if (!(size.width > 0) || !(size.height > 0) || !isfinite(size.width) || !isfinite(size.height)) return NULL;
  size_t w = ceil(size.width * scale - 1e-6), h = ceil(size.height * scale - 1e-6);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(
      NULL, w, h, 8, 0, space,
      (uint32_t)(opaque ? kCGImageAlphaNoneSkipFirst : kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(space);
  if (!c) return NULL;
  CGContextTranslateCTM(c, 0, h);
  CGContextScaleCTM(c, scale, -scale);
  ApxCGContextSetBase(c);
  return c;
}

void UIGraphicsBeginImageContextWithOptions(CGSize size, BOOL opaque, CGFloat scale) {
  if (scale <= 0) scale = ApxScreenScale();
  CGContextRef c = ApxCreateImageContext(size, opaque, scale);
  if (!c) apx_log("UIGraphicsBeginImageContext: no context for a size of zero or one too large");
  push(c, scale);
  CGContextRelease(c);
}
void UIGraphicsBeginImageContext(CGSize size) { UIGraphicsBeginImageContextWithOptions(size, NO, 1); }
void UIGraphicsEndImageContext(void) {
  if (top() && top()->scale > 0) pop();
}
UIImage *UIGraphicsGetImageFromCurrentImageContext(void) {
  Entry *e = top();
  if (!e || !e->context || e->scale <= 0) return nil;
  CGImageRef image = CGBitmapContextCreateImage(e->context);
  UIImage *result = [UIImage imageWithCGImage:image scale:e->scale orientation:UIImageOrientationUp];
  CGImageRelease(image);
  return result;
}

void UIRectFillUsingBlendMode(CGRect rect, CGBlendMode mode) {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  CGContextSetBlendMode(c, mode);
  CGContextFillRect(c, rect);
  CGContextRestoreGState(c);
}
void UIRectFill(CGRect rect) { UIRectFillUsingBlendMode(rect, kCGBlendModeCopy); }
void UIRectFrameUsingBlendMode(CGRect r, CGBlendMode mode) {
  // A one-point frame inside the rectangle, in the fill colour.
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  CGContextSetBlendMode(c, mode);
  CGContextAddRect(c, r);
  CGContextAddRect(c, CGRectInset(r, 1, 1));
  CGContextEOFillPath(c);
  CGContextRestoreGState(c);
}
void UIRectFrame(CGRect rect) { UIRectFrameUsingBlendMode(rect, kCGBlendModeCopy); }
void UIRectClip(CGRect rect) { CGContextClipToRect(UIGraphicsGetCurrentContext(), rect); }

// A PDF context is the current one until UIGraphicsEndPDFContext, with UIKit's coordinates on every page.
static CGRect gPage, gPageDefault;
static void begin_pdf(CGDataConsumerRef d, CGRect bounds, NSDictionary *info) {
  gPage = gPageDefault = CGRectIsEmpty(bounds) ? CGRectMake(0, 0, 612, 792) : bounds;
  CGContextRef c = CGPDFContextCreate(d, &gPageDefault, (__bridge CFDictionaryRef)info);
  push(c, 0);
  CGContextRelease(c);
}
BOOL UIGraphicsBeginPDFContextToFile(NSString *path, CGRect bounds, NSDictionary *info) {
  if (!path || ![[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil]) return NO;
  CGDataConsumerRef d = CGDataConsumerCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path]);
  begin_pdf(d, bounds, info);
  CGDataConsumerRelease(d);
  return YES;
}
void UIGraphicsBeginPDFContextToData(NSMutableData *data, CGRect bounds, NSDictionary *info) {
  CGDataConsumerRef d = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
  begin_pdf(d, bounds, info);
  CGDataConsumerRelease(d);
}
void UIGraphicsEndPDFContext(void) {
  CGPDFContextClose(UIGraphicsGetCurrentContext());
  pop();
}
void UIGraphicsBeginPDFPageWithInfo(CGRect bounds, NSDictionary *info) {
  CGContextRef c = UIGraphicsGetCurrentContext();
  gPage = CGRectIsEmpty(bounds) ? gPageDefault : bounds;
  NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:info];
  all[(__bridge id)kCGPDFContextMediaBox] = [NSData dataWithBytes:&gPage length:sizeof gPage];
  CGPDFContextBeginPage(c, (__bridge CFDictionaryRef)all);
  CGContextTranslateCTM(c, 0, CGRectGetMinY(gPage) + CGRectGetMaxY(gPage));
  CGContextScaleCTM(c, 1, -1);
  ApxCGContextSetBase(c);
}
void UIGraphicsBeginPDFPage(void) { UIGraphicsBeginPDFPageWithInfo(CGRectZero, nil); }
CGRect UIGraphicsGetPDFContextBounds(void) { return gPage; }
// Of a context that is none for a PDF these do nothing.
void UIGraphicsSetPDFContextURLForRect(NSURL *url, CGRect rect) { CGPDFContextSetURLForRect(UIGraphicsGetCurrentContext(), (__bridge CFURLRef)url, rect); }
void UIGraphicsAddPDFContextDestinationAtPoint(NSString *name, CGPoint point) { CGPDFContextAddDestinationAtPoint(UIGraphicsGetCurrentContext(), (__bridge CFStringRef)name, point); }
void UIGraphicsSetPDFContextDestinationForRect(NSString *name, CGRect rect) { CGPDFContextSetDestinationForRect(UIGraphicsGetCurrentContext(), (__bridge CFStringRef)name, rect); }

// ---- Renderers ----

@interface UIGraphicsRendererFormat ()
@property(nonatomic) CGRect _apxBounds;
@end
@implementation UIGraphicsRendererFormat
+ (instancetype)defaultFormat { return [[self alloc] init]; }
+ (instancetype)preferredFormat { return [[self alloc] init]; }
- (CGRect)bounds { return self._apxBounds; }
- (id)copyWithZone:(NSZone *)zone {
  UIGraphicsRendererFormat *f = [[[self class] alloc] init];
  f._apxBounds = self._apxBounds;
  return f;
}
@end

@implementation UIGraphicsImageRendererFormat
- (instancetype)init {
  if ((self = [super init])) {
    _scale = ApxScreenScale();
    _preferredRange = UIGraphicsImageRendererFormatRangeStandard;
  }
  return self;
}
+ (instancetype)formatForTraitCollection:(UITraitCollection *)traits {
  UIGraphicsImageRendererFormat *f = [[self alloc] init];
  if (traits.displayScale > 0) f.scale = traits.displayScale;
  return f;
}
- (BOOL)prefersExtendedRange { return _preferredRange == UIGraphicsImageRendererFormatRangeExtended; }
- (void)setPrefersExtendedRange:(BOOL)v {
  _preferredRange = v ? UIGraphicsImageRendererFormatRangeExtended : UIGraphicsImageRendererFormatRangeStandard;
}
- (id)copyWithZone:(NSZone *)zone {
  UIGraphicsImageRendererFormat *f = [super copyWithZone:zone];
  f.scale = _scale;
  f.opaque = _opaque;
  f.preferredRange = _preferredRange;
  return f;
}
@end

@interface UIGraphicsRendererContext () {
 @public
  CGContextRef _context;
  UIGraphicsRendererFormat *_format;
}
@end
@implementation UIGraphicsRendererContext
- (void)dealloc { CGContextRelease(_context); }
- (CGContextRef)CGContext { return _context; }
- (UIGraphicsRendererFormat *)format { return _format; }
- (void)fillRect:(CGRect)rect { [self fillRect:rect blendMode:kCGBlendModeNormal]; }
- (void)fillRect:(CGRect)rect blendMode:(CGBlendMode)mode {
  CGContextSaveGState(_context);
  CGContextSetBlendMode(_context, mode);
  CGContextFillRect(_context, rect);
  CGContextRestoreGState(_context);
}
- (void)strokeRect:(CGRect)rect { [self strokeRect:rect blendMode:kCGBlendModeNormal]; }
- (void)strokeRect:(CGRect)rect blendMode:(CGBlendMode)mode {
  CGContextSaveGState(_context);
  CGContextSetBlendMode(_context, mode);
  CGContextStrokeRect(_context, CGRectInset(rect, 0.5, 0.5));
  CGContextRestoreGState(_context);
}
- (void)clipToRect:(CGRect)rect { CGContextClipToRect(_context, rect); }
@end

@implementation UIGraphicsImageRendererContext
- (UIImage *)currentImage {
  CGImageRef image = CGBitmapContextCreateImage(_context);
  UIImage *result = [UIImage imageWithCGImage:image
                                        scale:((UIGraphicsImageRendererFormat *)_format).scale
                                  orientation:UIImageOrientationUp];
  CGImageRelease(image);
  return result;
}
@end

@implementation UIGraphicsRenderer {
 @protected
  CGRect _bounds;
  UIGraphicsRendererFormat *_format;
}
- (instancetype)initWithBounds:(CGRect)bounds {
  return [self initWithBounds:bounds format:[UIGraphicsRendererFormat preferredFormat]];
}
- (instancetype)initWithBounds:(CGRect)bounds format:(UIGraphicsRendererFormat *)format {
  if ((self = [super init])) {
    _bounds = bounds;
    _format = [format copy];
    _format._apxBounds = bounds;
  }
  return self;
}
- (UIGraphicsRendererFormat *)format { return _format; }
- (BOOL)allowsImageOutput { return [self isKindOfClass:[UIGraphicsImageRenderer class]]; }
@end

@implementation UIGraphicsImageRenderer
- (instancetype)initWithSize:(CGSize)size { return [self initWithBounds:CGRectMake(0, 0, size.width, size.height)]; }
- (instancetype)initWithSize:(CGSize)size format:(UIGraphicsImageRendererFormat *)format {
  return [self initWithBounds:CGRectMake(0, 0, size.width, size.height) format:format];
}
- (instancetype)initWithBounds:(CGRect)bounds {
  return [self initWithBounds:bounds format:[UIGraphicsImageRendererFormat preferredFormat]];
}
- (instancetype)initWithBounds:(CGRect)bounds format:(UIGraphicsImageRendererFormat *)format {
  return [super initWithBounds:bounds format:format ?: [UIGraphicsImageRendererFormat preferredFormat]];
}
- (UIImage *)imageWithActions:(NS_NOESCAPE UIGraphicsImageDrawingActions)actions {
  UIGraphicsImageRendererFormat *format = self.format;
  CGRect bounds = format.bounds;
  CGFloat scale = format.scale > 0 ? format.scale : ApxScreenScale();
  CGContextRef c = ApxCreateImageContext(bounds.size, format.opaque, scale);
  if (!c) return [[UIImage alloc] init];  // iOS gives an empty image for an empty size
  CGContextTranslateCTM(c, -bounds.origin.x, -bounds.origin.y);
  UIGraphicsImageRendererContext *context = [[UIGraphicsImageRendererContext alloc] init];
  context->_context = c;
  context->_format = format;
  push(c, scale);
  if (actions) actions(context);
  pop();
  CGImageRef image = CGBitmapContextCreateImage(c);
  UIImage *result = [UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp];
  CGImageRelease(image);
  return result;
}
- (NSData *)PNGDataWithActions:(NS_NOESCAPE UIGraphicsImageDrawingActions)actions {
  return UIImagePNGRepresentation([self imageWithActions:actions]);
}
- (NSData *)JPEGDataWithCompressionQuality:(CGFloat)quality actions:(NS_NOESCAPE UIGraphicsImageDrawingActions)actions {
  return UIImageJPEGRepresentation([self imageWithActions:actions], quality);
}
@end

@implementation UIGraphicsPDFRendererFormat
- (id)copyWithZone:(NSZone *)zone {
  UIGraphicsPDFRendererFormat *f = [super copyWithZone:zone];
  f.documentInfo = _documentInfo;
  return f;
}
@end
@implementation UIGraphicsPDFRendererContext
- (CGRect)pdfContextBounds { return UIGraphicsGetPDFContextBounds(); }
- (void)beginPage { UIGraphicsBeginPDFPage(); }
- (void)beginPageWithBounds:(CGRect)bounds pageInfo:(NSDictionary *)info {
  UIGraphicsBeginPDFPageWithInfo(bounds, info);
}
- (void)setURL:(NSURL *)url forRect:(CGRect)rect {
  CGPDFContextSetURLForRect(_context, (__bridge CFURLRef)url, rect);
}
- (void)addDestinationWithName:(NSString *)name atPoint:(CGPoint)point {
  CGPDFContextAddDestinationAtPoint(_context, (__bridge CFStringRef)name, point);
}
- (void)setDestinationWithName:(NSString *)name forRect:(CGRect)rect {
  CGPDFContextSetDestinationForRect(_context, (__bridge CFStringRef)name, rect);
}
@end
@implementation UIGraphicsPDFRenderer
- (instancetype)initWithBounds:(CGRect)bounds {
  return [self initWithBounds:bounds format:[UIGraphicsPDFRendererFormat preferredFormat]];
}
- (instancetype)initWithBounds:(CGRect)bounds format:(UIGraphicsPDFRendererFormat *)format {
  return [super initWithBounds:bounds format:format ?: [UIGraphicsPDFRendererFormat preferredFormat]];
}
- (NSData *)PDFDataWithActions:(NS_NOESCAPE UIGraphicsPDFDrawingActions)actions {
  NSMutableData *data = [NSMutableData data];
  UIGraphicsPDFRendererFormat *format = self.format;
  UIGraphicsBeginPDFContextToData(data, format.bounds, format.documentInfo);
  UIGraphicsPDFRendererContext *context = [[UIGraphicsPDFRendererContext alloc] init];
  context->_context = CGContextRetain(UIGraphicsGetCurrentContext());
  context->_format = format;
  if (actions) actions(context);
  UIGraphicsEndPDFContext();
  return data;
}
- (BOOL)writePDFToURL:(NSURL *)url withActions:(NS_NOESCAPE UIGraphicsPDFDrawingActions)actions error:(NSError **)error {
  return [[self PDFDataWithActions:actions] writeToURL:url options:NSDataWritingAtomic error:error];
}
@end
