#import <UIKit/NSStringDrawing.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIGraphics.h>
#import "ApxTextLayout.h"
#import "CoreGraphics/CGPrivate.h"
#include <math.h>

@interface NSStringDrawingContext ()
@property(nonatomic) CGFloat actualScaleFactor;
@property(nonatomic) CGRect totalBounds;
@end
@implementation NSStringDrawingContext
@end

static ApxTextLayout *layout(NSAttributedString *s, CGSize size) {
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:s size:size];
  l.paragraphLineBreakModes = YES;
  return l;
}
static ApxTextLayout *with_options(NSAttributedString *s, CGSize size, NSStringDrawingOptions options,
                                   NSStringDrawingContext *context) {
  ApxTextLayout *l;
  if (options & NSStringDrawingUsesLineFragmentOrigin) {
    l = layout(s, size);
    if (options & NSStringDrawingTruncatesLastVisibleLine) {
      l.limitsToHeight = YES;
      l.truncation = NSLineBreakByTruncatingTail;
    }
  } else {
    l = layout(s, CGSizeZero);  // one line, whatever the width
    l.maximumNumberOfLines = 1;
  }
  if (context.minimumScaleFactor > 0) l.minimumScaleFactor = context.minimumScaleFactor;
  return l;
}
static void report(NSStringDrawingContext *context, ApxTextLayout *l, CGPoint origin) {
  if (!context) return;
  context.actualScaleFactor = l.actualScaleFactor;
  CGSize used = l.usedSize;
  context.totalBounds = CGRectMake(origin.x, origin.y, used.width, used.height);
}

@implementation NSAttributedString (NSStringDrawing)
- (CGSize)size {
  if (!self.length) return CGSizeZero;
  return layout(self, CGSizeZero).usedSize;
}
- (void)drawAtPoint:(CGPoint)point {
  if (self.length) [layout(self, CGSizeZero) drawAtPoint:point];
}
- (void)drawInRect:(CGRect)rect { [self drawWithRect:rect options:NSStringDrawingUsesLineFragmentOrigin context:nil]; }
@end

@implementation NSAttributedString (NSExtendedStringDrawing)
- (void)drawWithRect:(CGRect)rect options:(NSStringDrawingOptions)options context:(NSStringDrawingContext *)context {
  if (!self.length) return;
  ApxTextLayout *l = with_options(self, rect.size, options, context);
  CGPoint origin = rect.origin;
  if (options & NSStringDrawingUsesLineFragmentOrigin) l.limitsToHeight = YES;  // whole lines only
  else origin.y -= l.firstBaseline;
  [l drawAtPoint:origin];
  report(context, l, origin);
}
- (CGRect)boundingRectWithSize:(CGSize)size
                       options:(NSStringDrawingOptions)options
                       context:(NSStringDrawingContext *)context {
  if (!self.length) return CGRectZero;
  ApxTextLayout *l = with_options(self, size, options, context);
  CGSize used = l.usedSize;
  report(context, l, CGPointZero);
  // Without a line fragment origin the rectangle is about the baseline, y up.
  CGFloat y = options & NSStringDrawingUsesLineFragmentOrigin ? 0 : l.firstBaseline - used.height;
  return CGRectMake(0, y, used.width, used.height);
}
@end

static NSAttributedString *attributed(NSString *s, NSDictionary *attributes) {
  return [[NSAttributedString alloc] initWithString:s attributes:attributes];
}

@implementation NSString (NSStringDrawing)
- (CGSize)sizeWithAttributes:(NSDictionary *)attributes {
  if (!self.length) {
    // Measured in the font's height, unlike an empty attributed string.
    ApxTextLayout *l = layout(attributed(@"", nil), CGSizeZero);
    l.defaultFont = attributes[NSFontAttributeName];
    return CGSizeMake(0, l.usedSize.height);
  }
  return [attributed(self, attributes) size];
}
- (void)drawAtPoint:(CGPoint)point withAttributes:(NSDictionary *)attributes {
  [attributed(self, attributes) drawAtPoint:point];
}
- (void)drawInRect:(CGRect)rect withAttributes:(NSDictionary *)attributes {
  [attributed(self, attributes) drawInRect:rect];
}
@end

@implementation NSString (NSExtendedStringDrawing)
- (void)drawWithRect:(CGRect)rect
             options:(NSStringDrawingOptions)options
          attributes:(NSDictionary *)attributes
             context:(NSStringDrawingContext *)context {
  [attributed(self, attributes) drawWithRect:rect options:options context:context];
}
- (CGRect)boundingRectWithSize:(CGSize)size
                       options:(NSStringDrawingOptions)options
                    attributes:(NSDictionary *)attributes
                       context:(NSStringDrawingContext *)context {
  if (!self.length) return CGRectMake(0, 0, 0, [self sizeWithAttributes:attributes].height);
  return [attributed(self, attributes) boundingRectWithSize:size options:options context:context];
}
@end

// The iOS 6 methods rounded sizes up and truncated by the mode passed.
@implementation NSString (UIStringDrawing)
static ApxTextLayout *old(NSString *s, UIFont *font, CGSize size, NSLineBreakMode mode, NSTextAlignment alignment) {
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  p.alignment = alignment;
  if (mode == NSLineBreakByCharWrapping) p.lineBreakMode = mode;
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[NSParagraphStyleAttributeName] = p;
  if (font) a[NSFontAttributeName] = font;
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (c) a[NSForegroundColorAttributeName] = [UIColor colorWithCGColor:ApxCGContextGetFillColor(c)];
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:attributed(s, a) size:size];
  l.truncation = mode;
  l.limitsToHeight = size.height > 0;
  l.defaultFont = font;
  return l;
}
static CGSize rounded(ApxTextLayout *l) {
  CGSize s = l.usedSize;
  return CGSizeMake(ceil(s.width), ceil(s.height));
}
- (CGSize)sizeWithFont:(UIFont *)font {
  return self.length ? rounded(old(self, font, CGSizeZero, NSLineBreakByWordWrapping, NSTextAlignmentLeft))
                     : CGSizeZero;
}
- (CGSize)sizeWithFont:(UIFont *)font constrainedToSize:(CGSize)size {
  return [self sizeWithFont:font constrainedToSize:size lineBreakMode:NSLineBreakByWordWrapping];
}
- (CGSize)sizeWithFont:(UIFont *)font constrainedToSize:(CGSize)size lineBreakMode:(NSLineBreakMode)mode {
  return self.length ? rounded(old(self, font, size, mode, NSTextAlignmentLeft)) : CGSizeZero;
}
- (CGSize)drawAtPoint:(CGPoint)point withFont:(UIFont *)font {
  ApxTextLayout *l = old(self, font, CGSizeZero, NSLineBreakByWordWrapping, NSTextAlignmentLeft);
  [l drawAtPoint:point];
  return rounded(l);
}
- (CGSize)drawInRect:(CGRect)rect withFont:(UIFont *)font {
  return [self drawInRect:rect withFont:font lineBreakMode:NSLineBreakByWordWrapping alignment:NSTextAlignmentLeft];
}
- (CGSize)drawInRect:(CGRect)rect
            withFont:(UIFont *)font
       lineBreakMode:(NSLineBreakMode)mode
           alignment:(NSTextAlignment)alignment {
  ApxTextLayout *l = old(self, font, rect.size, mode, alignment);
  [l drawAtPoint:rect.origin];
  return rounded(l);
}
@end
