// Run delegates and ruby annotations: values of attributes.
#import <CoreText/CoreText.h>
#import "UIKit/gfx/ApxTextLayout.h"
#include "apx.h"

#define GIVE(type, object) ((__bridge_retained type)(object))

@interface ApxCTRunDelegate : NSObject <ApxTextRunDelegate> {
 @public
  CTRunDelegateCallbacks callbacks;
  void *info;
}
@end
@implementation ApxCTRunDelegate
- (void)dealloc {
  if (callbacks.dealloc) callbacks.dealloc(info);
}
- (CFTypeID)_cfTypeID { return CTRunDelegateGetTypeID(); }
- (CGFloat)width { return callbacks.getWidth ? callbacks.getWidth(info) : 0; }
- (CGFloat)ascent { return callbacks.getAscent ? callbacks.getAscent(info) : 0; }
- (CGFloat)descent { return callbacks.getDescent ? callbacks.getDescent(info) : 0; }
@end
CFTypeID CTRunDelegateGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCTRunDelegate class]; }
CTRunDelegateRef CTRunDelegateCreate(const CTRunDelegateCallbacks *callbacks, void *info) {
  if (!callbacks) return NULL;
  ApxCTRunDelegate *d = [[ApxCTRunDelegate alloc] init];
  d->callbacks = *callbacks;
  d->info = info;
  return GIVE(CTRunDelegateRef, d);
}
void *CTRunDelegateGetRefCon(CTRunDelegateRef d) { return d ? ((__bridge ApxCTRunDelegate *)d)->info : NULL; }

@interface ApxCTRuby : NSObject <ApxTextRuby> {
 @public
  CTRubyAlignment alignment;
  CTRubyOverhang overhang;
  CGFloat factor;
  NSString *text[kCTRubyPositionCount];
}
@end
@implementation ApxCTRuby
- (CFTypeID)_cfTypeID { return CTRubyAnnotationGetTypeID(); }
- (NSString *)_apxRubyText:(int)place { return text[place]; }
- (int)_apxRubyAlignment { return alignment; }
- (CGFloat)_apxRubyFactor { return factor; }
@end
static ApxCTRuby *ruby(CTRubyAnnotationRef r) { return (__bridge ApxCTRuby *)r; }
CFTypeID CTRubyAnnotationGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCTRuby class]; }
CTRubyAnnotationRef CTRubyAnnotationCreate(CTRubyAlignment alignment, CTRubyOverhang overhang, CGFloat factor,
                                           CFStringRef text[kCTRubyPositionCount]) {
  ApxCTRuby *r = [[ApxCTRuby alloc] init];
  r->alignment = alignment;
  r->overhang = overhang;
  r->factor = factor;
  for (int i = 0; text && i < kCTRubyPositionCount; i++) r->text[i] = [(__bridge NSString *)text[i] copy];
  return GIVE(CTRubyAnnotationRef, r);
}
CTRubyAnnotationRef CTRubyAnnotationCreateWithAttributes(CTRubyAlignment alignment, CTRubyOverhang overhang,
                                                         CTRubyPosition position, CFStringRef string,
                                                         CFDictionaryRef attributes) {
  CFStringRef text[kCTRubyPositionCount] = {NULL};
  if (position < kCTRubyPositionCount) text[position] = string;
  NSNumber *factor =
      [(__bridge NSDictionary *)attributes objectForKey:(__bridge id)kCTRubyAnnotationSizeFactorAttributeName];
  return CTRubyAnnotationCreate(alignment, overhang, factor ? factor.doubleValue : 0.5, text);
}
CTRubyAnnotationRef CTRubyAnnotationCreateCopy(CTRubyAnnotationRef r) { return r ? CFRetain(r) : NULL; }
CTRubyAlignment CTRubyAnnotationGetAlignment(CTRubyAnnotationRef r) {
  return r ? ruby(r)->alignment : kCTRubyAlignmentInvalid;
}
CTRubyOverhang CTRubyAnnotationGetOverhang(CTRubyAnnotationRef r) {
  return r ? ruby(r)->overhang : kCTRubyOverhangInvalid;
}
CGFloat CTRubyAnnotationGetSizeFactor(CTRubyAnnotationRef r) { return r ? ruby(r)->factor : 0; }
CFStringRef CTRubyAnnotationGetTextForPosition(CTRubyAnnotationRef r, CTRubyPosition position) {
  return r && position < kCTRubyPositionCount ? (__bridge CFStringRef)ruby(r)->text[position] : NULL;
}
