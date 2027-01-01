// Pages in rows. Only those near what is seen have views, and a page that is zoomed in on has its visible part drawn once more, finely.
#import "PDFSheets.h"
#include <math.h>

enum { PIXELS = 8 << 20 };  // the most that one page is drawn with

@interface ApxPDFMarks : UIView @end
@interface ApxPDFPageView ()
- (void)refine:(CGRect)seen scale:(CGFloat)scale;
- (instancetype)initWithPage:(PDFPage *)page view:(PDFView *)view;
@end
@interface ApxPDFPart_ : UIView @end  // the visible part

@implementation ApxPDFPageView {
  __weak PDFView *_view;
  ApxPDFMarks *_marks;
  ApxPDFPart_ *_part;
  NSArray *_elements;
}
- (instancetype)initWithPage:(PDFPage *)page view:(PDFView *)view {
  self = [super initWithFrame:CGRectZero];
  _page = page;
  _view = view;
  self.backgroundColor = UIColor.whiteColor;
  self.contentMode = UIViewContentModeRedraw;
  self.clearsContextBeforeDrawing = YES;
  _part = [ApxPDFPart_ new];
  _part.userInteractionEnabled = NO;
  _part.hidden = YES;
  _part.backgroundColor = UIColor.whiteColor;
  _marks = [ApxPDFMarks new];
  _marks.userInteractionEnabled = NO;
  _marks.opaque = NO;
  _marks.backgroundColor = UIColor.clearColor;
  [self addSubview:_part];
  [self addSubview:_marks];
  if (view.pageShadowsEnabled) {
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = .3;
    self.layer.shadowRadius = 3;
    self.layer.shadowOffset = CGSizeMake(0, 1);
  }
  return self;
}
- (PDFView *)view { return _view; }
- (void)layoutSubviews {
  [super layoutSubviews];
  _marks.frame = self.bounds;
  _overlay.frame = self.bounds;
}
- (void)setOverlay:(UIView *)overlay {
  if (_overlay == overlay) return;
  [_overlay removeFromSuperview];
  _overlay = overlay;
  if (overlay) {
    overlay.frame = self.bounds;
    [self addSubview:overlay];
  }
}
- (void)draw:(void (^)(CGContextRef c))what {  // as the app's methods have it: from the lower left corner of the box up
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, 0, self.bounds.size.height);
  CGContextScaleCTM(c, 1, -1);
  CGContextSetInterpolationQuality(c, _view.interpolationQuality == kPDFInterpolationQualityNone ? kCGInterpolationNone : _view.interpolationQuality == kPDFInterpolationQualityLow ? kCGInterpolationLow : kCGInterpolationHigh);
  what(c);
  CGContextRestoreGState(c);
}
- (void)drawRect:(CGRect)rect {
  [self draw:^(CGContextRef c) { [self->_view drawPage:self->_page toContext:c]; }];
}
- (void)drawMarks {
  [self draw:^(CGContextRef c) { [self->_view drawPagePost:self->_page toContext:c]; }];
}
- (void)redraw {
  _elements = nil;
  [self setNeedsDisplay];
  [_part setNeedsDisplay];
  [_marks setNeedsDisplay];
}
- (void)remark { [_marks setNeedsDisplay]; }
static void set_scale(UIView *v, CGFloat scale) {
  if (fabs(v.contentScaleFactor - scale) < .01) return;
  v.contentScaleFactor = scale;
  [v setNeedsDisplay];
}
static CGFloat most(CGSize s, CGFloat scale) { return fmin(scale, sqrt(PIXELS / fmax(1, s.width * s.height))); }
- (void)refine:(CGRect)seen scale:(CGFloat)scale {
  CGFloat own = most(self.bounds.size, scale);
  set_scale(self, own);
  set_scale(_marks, own);
  CGRect r = CGRectIntersection(seen, self.bounds);
  _part.hidden = own >= scale - .01 || CGRectIsEmpty(r);
  if (_part.hidden) {
    _part.frame = CGRectZero;
    return;
  }
  if (!CGRectEqualToRect(_part.frame, r)) {
    _part.frame = r;
    [_part setNeedsDisplay];
  }
  set_scale(_part, most(r.size, scale));
}

// ---- For the reader, and for who drives the app: lines of text, links and fields ----
- (BOOL)isAccessibilityElement { return NO; }
- (CGRect)rectOf:(CGRect)r {  // of page space
  PDFDisplayBox box = _view.displayBox;
  CGRect q = CGRectApplyAffineTransform(r, [_page transformForBox:box]);
  return CGRectMake(q.origin.x, self.bounds.size.height - CGRectGetMaxY(q), q.size.width, q.size.height);
}
- (NSArray *)accessibilityElements {
  if (_elements) return _elements;
  NSMutableArray *all = [NSMutableArray array];
  ApxPDFLayout *text = _page._apxLayout;
  for (NSValue *line in text.lines) {
    CGRect r = [text boundsOf:line.rangeValue];
    if (CGRectIsNull(r)) continue;
    UIAccessibilityElement *e = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:self];
    e.accessibilityLabel = [text.string substringWithRange:line.rangeValue];
    e.accessibilityTraits = UIAccessibilityTraitStaticText;
    e.accessibilityFrameInContainerSpace = [self rectOf:r];
    [all addObject:e];
  }
  for (PDFAnnotation *a in _page.annotations) {
    if (!a.shouldDisplay) continue;
    NSString *type = a.type, *label = a.contents;
    UIAccessibilityTraits traits = UIAccessibilityTraitNone;
    NSString *value;
    if ([type isEqual:@"Link"]) {
      if (!label.length) label = [_page selectionForRect:a.bounds].string ?: a.URL.absoluteString;
      traits = UIAccessibilityTraitLink;
    } else if ([type isEqual:@"Widget"]) {
      label = [a valueForAnnotationKey:PDFAnnotationKeyWidgetTextLabelUI] ?: a.widgetControlType == kPDFWidgetPushButtonControl ? a.caption ?: a.fieldName : a.fieldName;
      if (a.widgetControlType != kPDFWidgetUnknownControl) traits = UIAccessibilityTraitButton | (a.buttonWidgetState == kPDFWidgetOnState ? UIAccessibilityTraitSelected : 0);
      else value = a.isPasswordField ? nil : a._apxShownValue;
      if (a.isReadOnly) traits |= UIAccessibilityTraitNotEnabled;
    }
    if (!label.length) continue;
    UIAccessibilityElement *e = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:self];
    e.accessibilityLabel = label;
    e.accessibilityValue = value;
    e.accessibilityTraits = traits;
    e.accessibilityFrameInContainerSpace = [self rectOf:a.bounds];
    [all addObject:e];
  }
  return _elements = all;
}
@end
@implementation ApxPDFMarks
- (void)drawRect:(CGRect)rect { [(ApxPDFPageView *)self.superview drawMarks]; }
@end
@implementation ApxPDFPart_
- (void)drawRect:(CGRect)rect {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, -self.frame.origin.x, -self.frame.origin.y);
  [(ApxPDFPageView *)self.superview drawRect:self.superview.bounds];
  CGContextRestoreGState(c);
}
@end

@implementation ApxPDFScroller {
  __weak PDFView *_view;
  NSMutableArray<NSValue *> *_frames;  // of the pages
  NSMapTable<PDFPage *, ApxPDFPageView *> *_views;
  CGSize _size;
  BOOL _isArranging;
}
- (instancetype)initWithView:(PDFView *)view {
  self = [super initWithFrame:view.bounds];
  _view = view;
  _row = NSNotFound;
  _views = [NSMapTable strongToStrongObjectsMapTable];
  _sheet = [UIView new];
  [self addSubview:_sheet];
  self.delegate = self;
  self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  self.backgroundColor = UIColor.clearColor;
  return self;
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return _sheet; }
- (NSArray<ApxPDFPageView *> *)views { return _views.objectEnumerator.allObjects; }
- (ApxPDFPageView *)viewOf:(PDFPage *)page { return page ? [_views objectForKey:page] : nil; }
- (CGRect)frameOf:(PDFPage *)page {
  NSUInteger i = page ? [_pages indexOfObjectIdenticalTo:page] : NSNotFound;
  return i == NSNotFound ? CGRectNull : _frames[i].CGRectValue;
}
- (void)arrange {
  PDFView *v = _view;
  NSArray<NSArray<PDFPage *> *> *rows = [v _apxRows];
  if (_row != NSNotFound) rows = _row < rows.count ? @[ rows[_row] ] : @[];
  UIEdgeInsets m = [v _apxMargins];
  BOOL across = v.displayDirection == kPDFDisplayDirectionHorizontal && _row == NSNotFound;
  PDFDisplayBox box = v.displayBox;
  NSMutableArray *pages = [NSMutableArray array], *frames = [NSMutableArray array], *sizes = [NSMutableArray array];
  CGFloat widest = 0, highest = 0;
  for (NSArray<PDFPage *> *row in rows) {
    CGSize s = CGSizeZero;
    for (PDFPage *p in row) {
      CGSize one = [p _apxSizeForBox:box];
      s = CGSizeMake(s.width + one.width + m.left + m.right, fmax(s.height, one.height + m.top + m.bottom));
    }
    [sizes addObject:[NSValue valueWithCGSize:s]];
    widest = fmax(widest, s.width);
    highest = fmax(highest, s.height);
  }
  BOOL two = v.displayMode == kPDFDisplayTwoUp || v.displayMode == kPDFDisplayTwoUpContinuous;
  CGFloat at = 0;
  for (NSUInteger i = 0; i < rows.count; i++) {
    CGSize s = [sizes[i] CGSizeValue];
    CGFloat x = across ? at : (widest - s.width) / 2, y = across ? (highest - s.height) / 2 : at;
    // The two halves of a book meet in the middle, and its cover is on the side where it is opened
    if (two && !across && rows[i].count == 1 && (v.displaysAsBook || i + 1 == rows.count)) {
      BOOL cover = v.displaysAsBook && i == 0 && _row == NSNotFound;
      x = (cover != v.displaysRTL) && widest >= 2 * s.width ? widest / 2 : fmax(0, widest / 2 - s.width);
      if (widest < 2 * s.width) x = (widest - s.width) / 2;
    }
    for (PDFPage *p in v.displaysRTL ? rows[i].reverseObjectEnumerator.allObjects : rows[i]) {
      CGSize one = [p _apxSizeForBox:box];
      [pages addObject:p];
      [frames addObject:[NSValue valueWithCGRect:CGRectMake(x + m.left, y + m.top + (s.height - m.top - m.bottom - one.height) / 2, one.width, one.height)]];
      x += one.width + m.left + m.right;
    }
    at += across ? s.width : s.height;
  }
  _size = across ? CGSizeMake(at, highest) : CGSizeMake(widest, at);
  if (across && v.displaysRTL)
    for (NSUInteger i = 0; i < frames.count; i++) {
      CGRect r = [frames[i] CGRectValue];
      r.origin.x = _size.width - CGRectGetMaxX(r);
      frames[i] = [NSValue valueWithCGRect:r];
    }
  _pages = pages;
  _frames = frames;
  for (PDFPage *p in _views.keyEnumerator.allObjects) if ([pages indexOfObjectIdenticalTo:p] == NSNotFound) [self drop:p];
  CGFloat scale = self.zoomScale;
  _isArranging = YES;
  _sheet.bounds = CGRectMake(0, 0, _size.width, _size.height);
  _sheet.center = CGPointMake(_size.width * scale / 2, _size.height * scale / 2);
  self.contentSize = CGSizeMake(_size.width * scale, _size.height * scale);
  _isArranging = NO;
  [self centre];
  for (PDFPage *p in _views) [_views objectForKey:p].frame = [self frameOf:p];
  [self populate];
}
- (void)drop:(PDFPage *)p {
  ApxPDFPageView *v = [_views objectForKey:p];
  if (!v) return;
  [_view _apxGoes:v];
  [v removeFromSuperview];
  [_views removeObjectForKey:p];
}
- (CGRect)seenRect {  // of the sheet
  CGFloat k = fmax(self.zoomScale, 1e-6);
  CGRect b = self.bounds;
  return CGRectMake(b.origin.x / k, b.origin.y / k, b.size.width / k, b.size.height / k);
}
- (void)populate {
  if (_isArranging) return;
  CGRect seen = [self seenRect], near = CGRectInset(seen, -seen.size.width / 2, -seen.size.height / 2);
  if (CGRectIsEmpty(seen)) return;
  CGFloat scale = self.zoomScale * (self.window.screen.scale ?: UIScreen.mainScreen.scale);
  for (NSUInteger i = 0; i < _pages.count; i++) {
    PDFPage *p = _pages[i];
    CGRect r = _frames[i].CGRectValue;
    ApxPDFPageView *v = [_views objectForKey:p];
    if (!CGRectIntersectsRect(r, near)) {
      if (v) [self drop:p];
      continue;
    }
    if (!v) {
      v = [[ApxPDFPageView alloc] initWithPage:p view:_view];
      v.frame = r;
      [_views setObject:v forKey:p];
      [_sheet addSubview:v];
      [_view _apxAppears:v];
    }
    // While it is zoomed or thrown it stays as it is drawn
    if (!self.isZooming && !self.isZoomBouncing && !self.isDecelerating && !self.isDragging) [v refine:CGRectOffset(seen, -r.origin.x, -r.origin.y) scale:scale];
  }
}
- (void)centre {
  CGSize b = self.bounds.size, c = self.contentSize;
  CGFloat x = fmax(0, (b.width - c.width) / 2), y = fmax(0, (b.height - c.height) / 2);
  UIEdgeInsets i = UIEdgeInsetsMake(y, x, y, x);
  if (!UIEdgeInsetsEqualToEdgeInsets(i, self.contentInset)) {
    self.contentInset = i;
    CGPoint o = self.contentOffset;
    if (x > 0) o.x = -x;
    if (y > 0) o.y = -y;
    self.contentOffset = o;
  }
}
- (NSArray<PDFPage *> *)seen {
  CGRect r = [self seenRect];
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < _pages.count; i++) if (CGRectIntersectsRect(_frames[i].CGRectValue, r)) [all addObject:_pages[i]];
  return all;
}
- (PDFPage *)middle {
  CGRect r = [self seenRect];
  BOOL across = _view.displayDirection == kPDFDisplayDirectionHorizontal;
  CGFloat at = across ? CGRectGetMidX(r) : CGRectGetMidY(r), least = INFINITY;
  PDFPage *best;
  for (NSUInteger i = 0; i < _pages.count; i++) {
    CGRect f = _frames[i].CGRectValue;
    CGFloat from = across ? CGRectGetMinX(f) : CGRectGetMinY(f), to = across ? CGRectGetMaxX(f) : CGRectGetMaxY(f);
    CGFloat away = at < from ? from - at : at > to ? at - to : 0;
    if (away < least) least = away, best = _pages[i];
  }
  return best;
}
- (CGFloat)fit {
  CGSize b = self.bounds.size;
  if (!(b.width > 0 && b.height > 0 && _size.width > 0 && _size.height > 0)) return 1;
  PDFDisplayMode mode = _view.displayMode;
  BOOL all = _row != NSNotFound || mode == kPDFDisplaySinglePage || mode == kPDFDisplayTwoUp;
  CGFloat w = b.width / _size.width, h = b.height / _size.height;
  return all ? fmin(w, h) : _view.displayDirection == kPDFDisplayDirectionHorizontal ? h : w;
}
- (void)takeScale:(CGFloat)scale {
  if (fabs(self.zoomScale - scale) < 1e-6) return;
  // What is in the middle stays there
  CGRect r = [self seenRect];
  CGPoint middle = CGPointMake(CGRectGetMidX(r), CGRectGetMinY(r) <= 0 ? 0 : CGRectGetMidY(r));
  BOOL top = CGRectGetMinY(r) <= 0;
  self.zoomScale = scale;
  [self centre];
  CGSize b = self.bounds.size, c = self.contentSize;
  UIEdgeInsets i = self.contentInset;
  CGFloat x = middle.x * scale - b.width / 2, y = top ? -i.top : middle.y * scale - b.height / 2;
  self.contentOffset = CGPointMake(fmax(-i.left, fmin(x, c.width + i.right - b.width)), fmax(-i.top, fmin(y, c.height + i.bottom - b.height)));
  [self populate];
}
- (void)show:(CGRect)rect corner:(BOOL)corner {
  CGFloat k = self.zoomScale;
  CGRect r = CGRectMake(rect.origin.x * k, rect.origin.y * k, rect.size.width * k, rect.size.height * k);
  CGSize b = self.bounds.size, c = self.contentSize;
  UIEdgeInsets i = self.contentInset;
  CGPoint o = self.contentOffset;
  if (corner) o = r.origin;
  else {
    if (CGRectGetMaxX(r) > o.x + b.width || r.origin.x < o.x) o.x = r.size.width > b.width ? r.origin.x : CGRectGetMidX(r) - b.width / 2;
    if (CGRectGetMaxY(r) > o.y + b.height || r.origin.y < o.y) o.y = r.size.height > b.height ? r.origin.y : CGRectGetMidY(r) - b.height / 2;
  }
  self.contentOffset = CGPointMake(fmax(-i.left, fmin(o.x, c.width + i.right - b.width)), fmax(-i.top, fmin(o.y, c.height + i.bottom - b.height)));
  [self populate];
}
- (void)scrollViewDidScroll:(UIScrollView *)s {
  if (_isArranging) return;
  [self populate];
  [_view _apxMoved:self];
}
- (void)scrollViewDidZoom:(UIScrollView *)s {
  [self centre];
  [_view _apxScaled:self byHand:self.isZooming];
}
- (void)scrollViewDidEndZooming:(UIScrollView *)s withView:(UIView *)v atScale:(CGFloat)scale { [self populate]; }
- (void)scrollViewDidEndDecelerating:(UIScrollView *)s { [self populate]; }
- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)on { if (!on) [self populate]; }
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)s { [self populate]; }
@end
