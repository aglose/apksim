// Lines, frames, runs and typesetters, all over ApxTextLayout: a line is one of a layout's lines.
#import <CoreText/CoreText.h>
#import <UIKit/NSParagraphStyle.h>
#import <UIKit/NSTextAttachment.h>
#import <UIKit/UIGeometry.h>
#import <UIKit/UIGraphics.h>
#import "CoreGraphics/CGPrivate.h"
#import "UIKit/gfx/ApxTextLayout.h"
#import "UIKit/gfx/ApxTextShape.h"
#include "apx.h"
#include <math.h>
#include <string.h>

@interface ApxCTLine : NSObject {
 @public
  ApxTextLayout *layout;
  ApxTextLine *line;
  NSUInteger shift;  // of the layout's text in the framesetter's or typesetter's
  NSArray *runs;
  // A truncated line is laid out from what is left of its text: hidden is what went, tokenLength what stands there.
  BOOL cut;
  NSRange hidden, whole;
  NSUInteger tokenLength;
}
@end
@interface ApxCTRun : NSObject {
 @public
  ApxCTLine *line;
  NSRange range;  // in the layout's text
  BOOL rtl;       // its glyphs are in the order of the line, from the last character to the first
  NSDictionary *attributes;
}
@end
@interface ApxCTFrame : NSObject {
 @public
  ApxTextLayout *layout;
  NSUInteger shift, length;
  NSDictionary *attributes;
  BOOL vertical;  // lines are columns, from right to left; the layout is that of the page turned to the left
  id path;
  CGRect box;
  NSArray *lines;
}
@end
@interface ApxCTText : NSObject {  // a framesetter or a typesetter
 @public
  NSAttributedString *text;
}
@end
@implementation ApxCTLine
- (CFTypeID)_cfTypeID { return CTLineGetTypeID(); }
@end
@implementation ApxCTRun
- (CFTypeID)_cfTypeID { return CTRunGetTypeID(); }
@end
@implementation ApxCTFrame
- (CFTypeID)_cfTypeID { return CTFrameGetTypeID(); }
@end
@implementation ApxCTText
- (CFTypeID)_cfTypeID { return CTFramesetterGetTypeID(); }
@end
#define GIVE(type, object) ((__bridge_retained type)(object))
static ApxCTLine *ln(CTLineRef l) { return (__bridge ApxCTLine *)l; }
static ApxCTRun *rn(CTRunRef r) { return (__bridge ApxCTRun *)r; }
static ApxCTFrame *fr(CTFrameRef f) { return (__bridge ApxCTFrame *)f; }

// Core Text draws with y up: the layout's y goes the other way, from the point given.
static void draw(CGContextRef c, ApxTextLayout *layout, NSRange range, CGPoint topLeft) {
  ApxCGContextBeginText(c);
  CGContextTranslateCTM(c, topLeft.x, topLeft.y);
  CGContextScaleCTM(c, 1, -1);
  UIGraphicsPushContext(c);
  [layout drawRange:range atPoint:CGPointZero color:nil];
  UIGraphicsPopContext();
  ApxCGContextEndText(c);
}

// ---- Lines ----

CFTypeID CTLineGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCTLine class]; }
static ApxCTLine *line_of(ApxTextLayout *layout, NSUInteger i, NSUInteger shift) {
  ApxCTLine *l = [[ApxCTLine alloc] init];
  l->layout = layout;
  l->line = layout.lines[i];
  l->shift = shift;
  return l;
}
// The line's left edge in the layout: a right-to-left line begins with its trailing white space.
static CGFloat left_of(ApxCTLine *l) {
  CGFloat x = l->line.usedRect.origin.x;
  return l->line.rightToLeft ? x - CTLineGetTrailingWhitespaceWidth((__bridge CTLineRef)l) : x;
}
static ApxCTLine *whole_line(NSAttributedString *text, NSUInteger shift) {
  // One line whatever it holds: newlines are characters without width.
  if ([text.string rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].length) {
    NSMutableAttributedString *flat = [text mutableCopy];
    for (NSUInteger i = 0; i < flat.length; i++)
      if ([[NSCharacterSet newlineCharacterSet] characterIsMember:[flat.string characterAtIndex:i]])
        [flat replaceCharactersInRange:NSMakeRange(i, 1) withString:@"\u200B"];
    text = flat;
  }
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:text size:CGSizeZero];
  l.plainLinks = YES;  // a link is none of Core Text's attributes
  return line_of(l, 0, shift);
}
CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef text) {
  return text ? GIVE(CTLineRef, whole_line((__bridge NSAttributedString *)text, 0)) : NULL;
}
// The place of the character i of the line's layout in the text that the line was made from; of a token's characters,
// the place in the token.
static CFIndex string_index(ApxCTLine *l, NSUInteger i) {
  if (l->cut && i >= l->hidden.location)
    i = i < l->hidden.location + l->tokenLength ? i - l->hidden.location - l->shift
                                                : i - l->tokenLength + l->hidden.length;
  return i + l->shift;
}
static NSUInteger layout_index(ApxCTLine *l, CFIndex at) {
  NSUInteger i = at < (CFIndex)l->shift ? 0 : at - l->shift;
  if (!l->cut || i < l->hidden.location) return i;
  return i < NSMaxRange(l->hidden) ? l->hidden.location : i - l->hidden.length + l->tokenLength;
}
static NSUInteger cluster_start(NSString *s, NSUInteger i) {
  return i < s.length ? [s rangeOfComposedCharacterSequenceAtIndex:i].location : i;
}
CTLineRef CTLineCreateTruncatedLine(CTLineRef ref, double width, CTLineTruncationType type, CTLineRef token) {
  if (!ref) return NULL;
  ApxCTLine *l = ln(ref);
  if (l->line.usedRect.size.width <= width + 0.01) return CFRetain(ref);
  // Without a token the line just ends (documented); one that is wider than the place makes it impossible.
  CGFloat room = width - (token ? ln(token)->line.usedRect.size.width : 0);
  if (room < 0) return NULL;
  NSAttributedString *text = l->layout.attributedString, *dots = token ? ln(token)->layout.attributedString : nil;
  NSString *string = text.string;
  NSUInteger start = l->line.range.location, end = NSMaxRange(l->line.range), from = start, to = end;
  CGFloat head = 0, tail = 0;
  CGFloat headRoom = type == kCTLineTruncationEnd ? room : type == kCTLineTruncationStart ? 0 : room / 2;
  while (from < end && head + [l->layout advanceAtIndex:from] <= headRoom + 0.01)
    head += [l->layout advanceAtIndex:from++];
  from = MAX(start, cluster_start(string, from));
  NSCharacterSet *white = [NSCharacterSet whitespaceAndNewlineCharacterSet];
  if (type != kCTLineTruncationEnd) {
    while (to > from && [white characterIsMember:[string characterAtIndex:to - 1]]) to--;
    end = to;
    while (to > from && tail + [l->layout advanceAtIndex:to - 1] <= room - head + 0.01)
      tail += [l->layout advanceAtIndex:--to];
    if (to < end && cluster_start(string, to) < to)
      to = NSMaxRange([string rangeOfComposedCharacterSequenceAtIndex:to]);
    while (to < end && [white characterIsMember:[string characterAtIndex:to]]) to++;
  }
  while (from > start && [white characterIsMember:[string characterAtIndex:from - 1]]) from--;
  NSMutableAttributedString *left = [[text attributedSubstringFromRange:NSMakeRange(start, from - start)] mutableCopy];
  if (dots) [left appendAttributedString:dots];
  if (to < end) [left appendAttributedString:[text attributedSubstringFromRange:NSMakeRange(to, end - to)]];
  ApxCTLine *cut = whole_line(left, l->shift + start);
  cut->cut = YES;
  cut->hidden = NSMakeRange(from - start, to - from);
  cut->whole = NSMakeRange(string_index(l, start), l->line.range.length);
  cut->tokenLength = dots.length;
  return GIVE(CTLineRef, cut);
}
// Spaces take up what is missing, or every character where there are none.
CTLineRef CTLineCreateJustifiedLine(CTLineRef ref, CGFloat factor, double width) {
  if (!ref) return NULL;
  ApxCTLine *l = ln(ref);
  NSRange r = l->line.visibleRange;
  double missing = (width - l->line.usedRect.size.width) * fmin(factor, 1);
  if (factor <= 0 || !r.length || fabs(missing) < 0.01) return CFRetain(ref);
  NSMutableAttributedString *text =
      [[l->layout.attributedString attributedSubstringFromRange:l->line.range] mutableCopy];
  NSMutableIndexSet *spaces = [NSMutableIndexSet indexSet], *all = [NSMutableIndexSet indexSet];
  for (NSUInteger i = r.location; i < NSMaxRange(r); i++) {
    if ([l->layout advanceAtIndex:i] <= 0) continue;
    [all addIndex:i - l->line.range.location];
    unichar c = [text.string characterAtIndex:i - l->line.range.location];
    if (c == ' ' || c == 0xA0) [spaces addIndex:i - l->line.range.location];
  }
  if (!spaces.count) {
    [all removeIndex:all.lastIndex];
    spaces = all;
  }
  if (!spaces.count) return NULL;
  double each = missing / spaces.count;
  [spaces enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    double kern = [[text attribute:NSKernAttributeName atIndex:i effectiveRange:NULL] doubleValue];
    [text addAttribute:NSKernAttributeName value:@(kern + each) range:NSMakeRange(i, 1)];
  }];
  return GIVE(CTLineRef, whole_line(text, l->shift + l->line.range.location));
}
CFRange CTLineGetStringRange(CTLineRef l) {
  if (l && ln(l)->cut) return CFRangeMake(ln(l)->whole.location, ln(l)->whole.length);
  return l ? CFRangeMake(ln(l)->line.range.location + ln(l)->shift, ln(l)->line.range.length) : CFRangeMake(0, 0);
}
double CTLineGetTypographicBounds(CTLineRef l, CGFloat *ascent, CGFloat *descent, CGFloat *leading) {
  if (!l) return 0;
  ApxTextLine *t = ln(l)->line;
  if (ascent) *ascent = t.ascent;
  if (descent) *descent = t.descent;
  if (leading) *leading = t.leading;
  return t.usedRect.size.width + CTLineGetTrailingWhitespaceWidth(l);
}
double CTLineGetTrailingWhitespaceWidth(CTLineRef ref) {
  if (!ref) return 0;
  ApxCTLine *l = ln(ref);
  if (l->line.truncated) return 0;
  NSUInteger end = NSMaxRange(l->line.visibleRange), last = NSMaxRange(l->line.range);
  double w = 0;
  for (NSValue *r in [l->layout rectsForRange:NSMakeRange(end, last - end)]) w += r.CGRectValue.size.width;
  return w;
}
CGRect CTLineGetBoundsWithOptions(CTLineRef l, CTLineBoundsOptions options) {
  CGFloat a = 0, d = 0, g = 0, w = CTLineGetTypographicBounds(l, &a, &d, &g);
  if (!l) return CGRectZero;
  // Optical bounds "override glyph path bounds". Where a font has none (its table is not read) they are those of its letters' places.
  if (options & kCTLineBoundsUseGlyphPathBounds && !(options & kCTLineBoundsUseOpticalBounds)) {
    CGRect ink = CTLineGetImageBounds(l, NULL);
    return CGRectIsNull(ink) ? CGRectZero : ink;
  }
  if (options & kCTLineBoundsExcludeTypographicLeading) g = 0;
  if (options & kCTLineBoundsExcludeTypographicShifts) {  // as if all of it stood on the baseline
    CGFloat up = 0, down = 0;
    for (id r in (__bridge NSArray *)CTLineGetGlyphRuns(l)) {
      CGFloat ra = 0, rd = 0;
      CTRunGetTypographicBounds((__bridge CTRunRef)r, CFRangeMake(0, 0), &ra, &rd, NULL);
      up = fmax(up, ra), down = fmax(down, rd);
    }
    if (up > 0) a = fmin(a, up), d = fmin(d, down);
  }
  CGFloat before = 0;
  if (options & kCTLineBoundsUseHangingPunctuation) before = ln(l)->line.hangsBefore, w -= before + ln(l)->line.hangsAfter;
  CGRect all = CGRectMake(before, -d, w, a + d + g);
  // "Avoid clipping that the typographic bounds may cause". UNDOCUMENTED: how much; ours is what the letters of this line need.
  CGRect ink = options & kCTLineBoundsIncludeLanguageExtents ? CTLineGetImageBounds(l, NULL) : CGRectNull;
  return CGRectIsNull(ink) ? all : CGRectUnion(all, ink);
}
// The glyphs of characters of a run, in their order. What shows as one emoji is one glyph, at the first of its units,
// and 0 for the rest of them, also when `range` has only some of its units.
CGGlyph ApxCTGlyphOf(UIFont *font, NSString *text);
static UIFont *font_of(ApxCTRun *r) { return r->attributes[NSFontAttributeName] ?: [UIFont fontWithName:@"Helvetica" size:12]; }
static void glyphs_of(ApxCTRun *r, NSRange range, CGGlyph out[]) {
  if (!range.length) return;
  ApxTextLayout *l = r->line->layout;
  UIFont *f = font_of(r);
  NSString *s = l.attributedString.string;
  NSUInteger first = range.location, last = NSMaxRange(range), end = NSMaxRange(r->range);
  // The range may begin in the middle of an emoji. What begins before the run is drawn apart, so it has its own glyph.
  NSUInteger i = MAX([s rangeOfComposedCharacterSequenceAtIndex:first].location, r->range.location);
  while (i < last) {
    NSUInteger at = i++;
    // It has a character beyond U+FFFF, which may come second as a skin tone does, or asks for a picture with U+FE0F.
    BOOL far = ([s characterAtIndex:at] & 0xF800) == 0xD800;
    unichar next = i < end ? [s characterAtIndex:i] : 0;
    if (at >= first && !far) out[at - first] = ApxCTGlyphOf(f, [s substringWithRange:NSMakeRange(at, 1)]);
    if (!far && (next & 0xF800) != 0xD800 && next != 0xFE0F) continue;
    i = MIN(NSMaxRange([s rangeOfComposedCharacterSequenceAtIndex:at]), end);
    if (!far && i == at + 1) continue;  // a character by itself, with an emoji after it
    if (at >= first) out[at - first] = ApxCTGlyphOf(f, [s substringWithRange:NSMakeRange(at, i - at)]);
    for (NSUInteger k = MAX(at + 1, first); k < MIN(i, last); k++) out[k - first] = 0;
  }
}
// The ink of a part of a run, from the outlines of its letters.
static CGRect ink(ApxCTRun *r, NSRange range) {
  CGRect all = CGRectNull;
  CTFontRef f = (__bridge CTFontRef)font_of(r);
  NSString *string = r->line->layout.attributedString.string;
  NSMutableData *glyphs = [NSMutableData dataWithLength:range.length * sizeof(CGGlyph)];
  CGGlyph *g = glyphs.mutableBytes;
  glyphs_of(r, range, g);
  for (NSUInteger i = 0; i < range.length; i++) {
    if ([string characterAtIndex:range.location + i] == NSAttachmentCharacter) continue;
    CGRect box = CTFontGetBoundingRectsForGlyphs(f, kCTFontOrientationDefault, &g[i], NULL, 1);
    NSValue *at = [r->line->layout rectsForRange:NSMakeRange(range.location + i, 1)].firstObject;
    if (!CGRectIsEmpty(box)) all = CGRectUnion(all, CGRectOffset(box, at.CGRectValue.origin.x - left_of(r->line), 0));
  }
  return all;
}
CGRect CTLineGetImageBounds(CTLineRef l, CGContextRef c) {
  if (!l) return CGRectNull;
  CGRect all = CGRectNull;
  for (id each in (__bridge NSArray *)CTLineGetGlyphRuns(l)) {
    ApxCTRun *r = each;
    all = CGRectUnion(all, ink(r, r->range));
  }
  CGPoint p = c ? CGContextGetTextPosition(c) : CGPointZero;
  return CGRectIsNull(all) ? all : CGRectOffset(all, p.x, p.y);
}
double CTLineGetPenOffsetForFlush(CTLineRef l, CGFloat factor, double width) {
  double spare = l ? width - ln(l)->line.usedRect.size.width : 0;
  return spare > 0 ? spare * fmin(fmax(factor, 0), 1) : 0;
}
CFIndex CTLineGetStringIndexForPosition(CTLineRef ref, CGPoint p) {
  if (!ref) return kCFNotFound;
  ApxCTLine *l = ln(ref);
  return string_index(l, [l->layout closestIndexToPoint:CGPointMake(p.x + left_of(l), CGRectGetMidY(l->line.rect))]);
}
CGFloat CTLineGetOffsetForStringIndex(CTLineRef ref, CFIndex index, CGFloat *secondary) {
  CGFloat x = 0;
  if (ref) {
    ApxCTLine *l = ln(ref);
    NSRange r = l->line.range;
    NSUInteger i = layout_index(l, index);
    bool first = i <= r.location, last = i >= NSMaxRange(r);
    if (r.length && [l->layout rightToLeftAtIndex:first ? r.location : last ? NSMaxRange(r) - 1 : i])
      first = last = false;
    x = last && l->line.rightToLeft ? 0
        : last                      ? CTLineGetTypographicBounds(ref, NULL, NULL, NULL)
        : first                     ? 0
                                    : [l->layout caretRectForIndex:i].origin.x - left_of(l);
  }
  if (secondary) *secondary = x;
  return x;
}
void CTLineEnumerateCaretOffsets(CTLineRef ref, void (^block)(double, CFIndex, bool, bool *)) {
  if (!ref || !block) return;
  NSRange r = ln(ref)->line.range;
  bool stop = false;
  for (NSUInteger i = r.location; i < NSMaxRange(r) && !stop; i++) {
    CGFloat w = [ln(ref)->layout advanceAtIndex:i];
    if (w <= 0) continue;
    CFIndex at = string_index(ln(ref), i);
    CGFloat x = CTLineGetOffsetForStringIndex(ref, at, NULL);
    bool rtl = [ln(ref)->layout rightToLeftAtIndex:i];
    block(x, at, true, &stop);
    if (!stop) block(rtl ? x - w : x + w, at, false, &stop);
  }
}
void CTLineDraw(CTLineRef ref, CGContextRef c) {
  if (!ref || !c) return;
  ApxCTLine *l = ln(ref);
  CGPoint p = CGContextGetTextPosition(c);
  CGAffineTransform m = CGContextGetTextMatrix(c);
  ApxCGContextBeginText(c);
  CGContextTranslateCTM(c, p.x, p.y);
  CGContextConcatCTM(c, CGAffineTransformMake(m.a, m.b, m.c, m.d, 0, 0));
  draw(c, l->layout, l->line.range, CGPointMake(-left_of(l), l->line.baseline));
  ApxCGContextEndText(c);
  CGContextSetTextPosition(c, p.x + CTLineGetTypographicBounds(ref, NULL, NULL, NULL), p.y);
}

// ---- Runs ----

CFTypeID CTRunGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCTRun class]; }
static CGFloat x_of(ApxCTRun *r, NSUInteger i) {  // left edge of the character
  ApxCTLine *l = r->line;
  if (i >= NSMaxRange(l->line.range)) return CTLineGetTypographicBounds((__bridge CTLineRef)l, NULL, NULL, NULL);
  if ([l->layout rightToLeftAtIndex:i])
    return [l->layout rectsForRange:NSMakeRange(i, 1)].firstObject.CGRectValue.origin.x - left_of(l);
  return [l->layout caretRectForIndex:i].origin.x - left_of(l);
}
CFArrayRef CTLineGetGlyphRuns(CTLineRef ref) {
  if (!ref) return NULL;
  ApxCTLine *l = ln(ref);
  @synchronized(l) {
    if (l->runs) return (__bridge CFArrayRef)l->runs;
    NSMutableArray *all = [NSMutableArray array];
    NSRange whole = l->line.truncated ? l->line.visibleRange : l->line.range;
    for (NSUInteger i = whole.location; i < NSMaxRange(whole);) {
      ApxCTRun *r = [[ApxCTRun alloc] init];
      NSRange range;
      r->attributes = [l->layout.attributedString attributesAtIndex:i effectiveRange:&range];
      r->range = NSMakeRange(i, MIN(NSMaxRange(range), NSMaxRange(whole)) - i);  // the attributes may begin earlier
      r->rtl = [l->layout rightToLeftAtIndex:i];
      if (l->cut)  // the token's runs are its own, even with the same attributes
        for (NSUInteger edge = l->hidden.location, n = 0; n < 2; n++, edge += l->tokenLength)
          if (edge > i && edge < NSMaxRange(r->range)) r->range.length = edge - i;
      for (NSUInteger k = i + 1; k < NSMaxRange(r->range); k++)
        if ([l->layout rightToLeftAtIndex:k] != r->rtl) r->range.length = k - i;
      ApxCTLine *owner = [[ApxCTLine alloc] init];  // without the runs: no cycle
      owner->layout = l->layout, owner->line = l->line, owner->shift = l->shift;
      owner->cut = l->cut, owner->hidden = l->hidden, owner->tokenLength = l->tokenLength;
      r->line = owner;
      [all addObject:r];
      i = NSMaxRange(r->range);
    }
    // Runs are in order from left to right, whatever the text's.
    [all sortWithOptions:NSSortStable usingComparator:^(ApxCTRun *a, ApxCTRun *b) {
      CGFloat x = x_of(a, a->range.location), y = x_of(b, b->range.location);
      return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    l->runs = all;
    return (__bridge CFArrayRef)all;
  }
}
CFIndex CTLineGetGlyphCount(CTLineRef l) {
  return l ? (CFIndex)(ln(l)->line.truncated ? ln(l)->line.visibleRange : ln(l)->line.range).length : 0;
}
CFIndex CTRunGetGlyphCount(CTRunRef r) { return r ? rn(r)->range.length : 0; }
CFDictionaryRef CTRunGetAttributes(CTRunRef r) { return r ? (__bridge CFDictionaryRef)rn(r)->attributes : NULL; }
CTRunStatus CTRunGetStatus(CTRunRef r) {
  return r && rn(r)->rtl ? kCTRunStatusRightToLeft : kCTRunStatusNoStatus;
}
CFRange CTRunGetStringRange(CTRunRef r) {
  return r ? CFRangeMake(string_index(rn(r)->line, rn(r)->range.location), rn(r)->range.length) : CFRangeMake(0, 0);
}
// The characters of a range of glyphs; length 0 means to the end.
static NSRange part(CTRunRef r, CFRange range) {
  NSRange all = rn(r)->range;
  NSRange p = NSIntersectionRange(
      all, NSMakeRange(all.location + range.location, range.length ? range.length : all.length - range.location));
  if (rn(r)->rtl) p.location = all.location + NSMaxRange(all) - NSMaxRange(p);
  return p;
}
static NSUInteger nth(CTRunRef r, NSRange p, NSUInteger i) {  // the character of a part's glyph
  return rn(r)->rtl ? NSMaxRange(p) - 1 - i : p.location + i;
}
static CGFloat width_of(ApxCTRun *r, NSRange p) {
  CGFloat w = 0;
  for (NSUInteger i = p.location; i < NSMaxRange(p); i++) w += [r->line->layout advanceAtIndex:i];
  return w;
}
void CTRunGetGlyphs(CTRunRef r, CFRange range, CGGlyph buffer[]) {
  NSRange p = part(r, range);
  glyphs_of(rn(r), p, buffer);
  for (NSUInteger i = 0; rn(r)->rtl && i < p.length / 2; i++) {
    CGGlyph g = buffer[i];
    buffer[i] = buffer[p.length - 1 - i];
    buffer[p.length - 1 - i] = g;
  }
}
void CTRunGetPositions(CTRunRef r, CFRange range, CGPoint buffer[]) {
  NSRange p = part(r, range);
  for (NSUInteger i = 0; i < p.length; i++) buffer[i] = CGPointMake(x_of(rn(r), nth(r, p, i)), 0);
}
void CTRunGetAdvances(CTRunRef r, CFRange range, CGSize buffer[]) {
  NSRange p = part(r, range);
  for (NSUInteger i = 0; i < p.length; i++)
    buffer[i] = CGSizeMake(width_of(rn(r), NSMakeRange(nth(r, p, i), 1)), 0);
}
void CTRunGetStringIndices(CTRunRef r, CFRange range, CFIndex buffer[]) {
  NSRange p = part(r, range);
  for (NSUInteger i = 0; i < p.length; i++) buffer[i] = string_index(rn(r)->line, nth(r, p, i));
}
double CTRunGetTypographicBounds(CTRunRef r, CFRange range, CGFloat *ascent, CGFloat *descent, CGFloat *leading) {
  if (!r) return 0;
  UIFont *f = rn(r)->attributes[NSFontAttributeName] ?: [UIFont fontWithName:@"Helvetica" size:12];
  if (ascent) *ascent = f.ascender;
  if (descent) *descent = -f.descender;
  if (leading) *leading = f.leading;
  id<ApxTextRunDelegate> own = rn(r)->attributes[(__bridge id)kCTRunDelegateAttributeName];
  if (own) {
    if (ascent) *ascent = own.ascent;
    if (descent) *descent = own.descent;
    if (leading) *leading = 0;
  }
  NSRange p = part(r, range);
  return width_of(rn(r), p);
}
void CTRunDraw(CTRunRef ref, CGContextRef c, CFRange range) {
  if (!ref || !c) return;
  ApxCTLine *l = rn(ref)->line;
  CGPoint p = CGContextGetTextPosition(c);
  CGAffineTransform m = CGContextGetTextMatrix(c);
  ApxCGContextBeginText(c);
  CGContextTranslateCTM(c, p.x, p.y);
  CGContextConcatCTM(c, CGAffineTransformMake(m.a, m.b, m.c, m.d, 0, 0));
  draw(c, l->layout, part(ref, range), CGPointMake(-left_of(l), l->line.baseline));
  ApxCGContextEndText(c);
}
CGAffineTransform CTRunGetTextMatrix(CTRunRef r) { return CGAffineTransformIdentity; }
CGRect CTRunGetImageBounds(CTRunRef r, CGContextRef c, CFRange range) {
  if (!r) return CGRectNull;
  CGRect all = ink(rn(r), part(r, range));
  CGPoint p = c ? CGContextGetTextPosition(c) : CGPointZero;
  return CGRectIsNull(all) ? all : CGRectOffset(all, p.x, p.y);
}

// ---- Frames ----

CFTypeID CTFramesetterGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCTText class]; }
CFTypeID CTFrameGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCTFrame class]; }
static ApxCTText *holder(CFAttributedStringRef text) {
  ApxCTText *t = [[ApxCTText alloc] init];
  t->text = [(__bridge NSAttributedString *)text copy];
  return t;
}
CTFramesetterRef CTFramesetterCreateWithAttributedString(CFAttributedStringRef text) {
  return text ? GIVE(CTFramesetterRef, holder(text)) : NULL;
}
static NSRange clamp(NSAttributedString *text, CFRange r) {  // length 0 means to the end
  NSUInteger n = text.length, from = r.location < 0 ? 0 : (NSUInteger)r.location > n ? n : r.location;
  NSUInteger length = r.length <= 0 || (NSUInteger)r.length > n - from ? n - from : r.length;
  return NSMakeRange(from, length);
}
static ApxTextLayout *lay_out(ApxCTText *t, NSRange range, CGSize size, BOOL columns) {
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:[t->text attributedSubstringFromRange:range]
                                                                size:size];
  l.limitsToHeight = YES;
  l.columns = columns;
  l.plainLinks = YES;
  l.paragraphLineBreakModes = YES;  // a paragraph that truncates is one line
  return l;
}
const CFStringRef kCTFrameProgressionAttributeName = CFSTR("CTFrameProgression");
const CFStringRef kCTFramePathFillRuleAttributeName = CFSTR("CTFramePathFillRule");
const CFStringRef kCTFramePathWidthAttributeName = CFSTR("CTFramePathWidth");
const CFStringRef kCTFrameClippingPathsAttributeName = CFSTR("CTFrameClippingPaths");
const CFStringRef kCTFramePathClippingPathAttributeName = CFSTR("CTFramePathClippingPath");
static BOOL is_vertical(CFDictionaryRef attributes) {
  return [((__bridge NSDictionary *)attributes)[(__bridge id)kCTFrameProgressionAttributeName] intValue] ==
         kCTFrameProgressionRightToLeft;
}
CGSize CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterRef f, CFRange range, CFDictionaryRef attributes,
                                                    CGSize limits, CFRange *fit) {
  if (!f) return CGSizeZero;
  BOOL vertical = is_vertical(attributes);
  if (vertical) limits = CGSizeMake(limits.height, limits.width);
  ApxCTText *t = (__bridge ApxCTText *)f;
  NSRange r = clamp(t->text, range);
  if (!r.length) return CGSizeZero;
  ApxTextLayout *l = lay_out(t, r, limits, vertical);
  if (fit) *fit = CFRangeMake(r.location, NSMaxRange(l.lines.lastObject.range));
  CGSize s = l.usedSize;
  return vertical ? CGSizeMake(ceil(s.height), s.width) : CGSizeMake(s.width, ceil(s.height));
}
CTFrameRef CTFramesetterCreateFrame(CTFramesetterRef ref, CFRange range, CGPathRef path, CFDictionaryRef attributes) {
  if (!ref || !path) return NULL;
  ApxCTText *t = (__bridge ApxCTText *)ref;
  ApxCTFrame *f = [[ApxCTFrame alloc] init];
  CGRect box;
  NSDictionary *how = (__bridge NSDictionary *)attributes;
  NSArray *clips = how[(__bridge id)kCTFrameClippingPathsAttributeName];
  CGFloat margin = [how[(__bridge id)kCTFramePathWidthAttributeName] doubleValue] / 2;
  BOOL rect = CGPathIsRect(path, &box) && !clips.count;
  if (!rect) box = CGPathGetPathBoundingBox(path);
  NSRange r = clamp(t->text, range);
  f->vertical = is_vertical(attributes);
  f->attributes = how;
  f->layout = lay_out(t, r, f->vertical ? CGSizeMake(box.size.height, box.size.width) : box.size, f->vertical);
  if (!rect || margin > 0) {
    // From the path's coordinates to the layout's: y goes down, and a page of columns is turned to the left.
    CGAffineTransform map = f->vertical ? CGAffineTransformMake(0, -1, -1, 0, CGRectGetMaxY(box), CGRectGetMaxX(box))
                                        : CGAffineTransformMake(1, 0, 0, -1, -box.origin.x, CGRectGetMaxY(box));
    NSNumber *rule = how[(__bridge id)kCTFramePathFillRuleAttributeName];
    ApxTextShape *shape = [[ApxTextShape alloc] init];
    [shape addPath:path
               map:map
           evenOdd:rule.intValue == kCTFramePathFillEvenOdd
              hole:NO
            margin:CGSizeMake(margin, margin)];
    for (NSDictionary *each in clips) {
      BOOL own = [each isKindOfClass:[NSDictionary class]];
      CGPathRef hole = (__bridge CGPathRef)(own ? each[(__bridge id)kCTFramePathClippingPathAttributeName] : each);
      int holeRule = own ? [each[(__bridge id)kCTFramePathFillRuleAttributeName] intValue] : kCTFramePathFillEvenOdd;
      if (hole) [shape addPath:hole map:map evenOdd:holeRule == kCTFramePathFillEvenOdd hole:YES margin:CGSizeZero];
    }
    f->layout.spans = [shape spansInWidth:f->layout.size.width];
  }
  f->shift = r.location;
  f->length = r.length;
  f->path = (__bridge id)path;
  f->box = box;
  NSMutableArray *lines = [NSMutableArray array];
  ApxTextLine *last = f->layout.lines.lastObject;
  bool none = !r.length || (f->layout.lines.count == 1 && (last.rect.size.height > f->layout.size.height + 0.01 ||
                                                           !last.range.length));  // not even the first line fits
  for (NSUInteger i = 0; !none && i < f->layout.lines.count; i++) [lines addObject:line_of(f->layout, i, r.location)];
  f->lines = lines;
  return GIVE(CTFrameRef, f);
}
CFRange CTFrameGetStringRange(CTFrameRef f) { return f ? CFRangeMake(fr(f)->shift, fr(f)->length) : CFRangeMake(0, 0); }
CFRange CTFrameGetVisibleStringRange(CTFrameRef f) {
  if (!f || !fr(f)->lines.count) return CFRangeMake(f ? fr(f)->shift : 0, 0);
  return CFRangeMake(fr(f)->shift, NSMaxRange(fr(f)->layout.lines.lastObject.range));
}
CGPathRef CTFrameGetPath(CTFrameRef f) { return f ? (__bridge CGPathRef)fr(f)->path : NULL; }
CFDictionaryRef CTFrameGetFrameAttributes(CTFrameRef f) {
  return f ? (__bridge CFDictionaryRef)fr(f)->attributes : NULL;
}
CFArrayRef CTFrameGetLines(CTFrameRef f) { return f ? (__bridge CFArrayRef)fr(f)->lines : NULL; }
void CTFrameGetLineOrigins(CTFrameRef f, CFRange range, CGPoint origins[]) {  // from the box's bottom left
  if (!f) return;
  NSUInteger n = fr(f)->lines.count, end = range.length ? range.location + range.length : n;
  for (NSUInteger i = range.location; i < end && i < n; i++) {
    ApxTextLine *l = fr(f)->layout.lines[i];
    CGFloat x = left_of(fr(f)->lines[i]);
    CGSize box = fr(f)->box.size;
    // The baseline of a column goes down from its origin; it stands where that of the turned line does.
    origins[i - range.location] =
        fr(f)->vertical ? CGPointMake(box.width - l.baseline, box.height - x) : CGPointMake(x, box.height - l.baseline);
  }
}
void CTFrameDraw(CTFrameRef f, CGContextRef c) {
  if (!f || !c || !fr(f)->lines.count) return;
  CGRect box = fr(f)->box;
  if (!fr(f)->vertical) {
    draw(c, fr(f)->layout, NSMakeRange(0, fr(f)->length), CGPointMake(CGRectGetMinX(box), CGRectGetMaxY(box)));
    return;
  }
  ApxCGContextBeginText(c);
  CGContextTranslateCTM(c, CGRectGetMaxX(box), CGRectGetMaxY(box));
  CGContextRotateCTM(c, -M_PI_2);
  draw(c, fr(f)->layout, NSMakeRange(0, fr(f)->length), CGPointZero);
  ApxCGContextEndText(c);
}

// ---- Typesetters ----

CFTypeID CTTypesetterGetTypeID(void) { return CTFramesetterGetTypeID(); }
CTTypesetterRef CTTypesetterCreateWithAttributedString(CFAttributedStringRef text) {
  return text ? GIVE(CTTypesetterRef, holder(text)) : NULL;
}
CTLineRef CTTypesetterCreateLine(CTTypesetterRef ref, CFRange range) {
  if (!ref) return NULL;
  ApxCTText *t = (__bridge ApxCTText *)ref;
  NSRange r = clamp(t->text, range);
  return GIVE(CTLineRef, whole_line([t->text attributedSubstringFromRange:r], r.location));
}
CTTypesetterRef CTTypesetterCreateWithAttributedStringAndOptions(CFAttributedStringRef text, CFDictionaryRef options) {
  return CTTypesetterCreateWithAttributedString(text);
}
CTTypesetterRef CTFramesetterGetTypesetter(CTFramesetterRef f) { return (CTTypesetterRef)f; }  // both hold the text
// The offset is where the line starts, which only tab stops could tell.
CTLineRef CTTypesetterCreateLineWithOffset(CTTypesetterRef t, CFRange range, double offset) {
  return CTTypesetterCreateLine(t, range);
}
static CFIndex suggest(CTTypesetterRef ref, CFIndex start, double width, NSLineBreakMode mode) {
  ApxCTText *t = (__bridge ApxCTText *)ref;
  if (!t || start >= (CFIndex)t->text.length) return 0;
  // Enough text for the line, and not all that follows for each of its lines.
  for (NSUInteger window = 512;; window *= 4) {
    NSRange r = clamp(t->text, CFRangeMake(start, window));
    ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:[t->text attributedSubstringFromRange:r]
                                                                  size:CGSizeMake(fmax(width, 0.1), 0)];
    l.maximumNumberOfLines = 1;
    l.truncation = mode;
    NSUInteger n = l.lines[0].range.length;
    if (n < r.length || NSMaxRange(r) == t->text.length) return n;
  }
}
CFIndex CTTypesetterSuggestLineBreak(CTTypesetterRef t, CFIndex start, double width) {
  return suggest(t, start, width, NSLineBreakByWordWrapping);
}
CFIndex CTTypesetterSuggestClusterBreak(CTTypesetterRef t, CFIndex start, double width) {
  return suggest(t, start, width, NSLineBreakByCharWrapping);
}
CFIndex CTTypesetterSuggestLineBreakWithOffset(CTTypesetterRef t, CFIndex start, double width, double offset) {
  return CTTypesetterSuggestLineBreak(t, start, width);
}
CFIndex CTTypesetterSuggestClusterBreakWithOffset(CTTypesetterRef t, CFIndex start, double width, double offset) {
  return CTTypesetterSuggestClusterBreak(t, start, width);
}
