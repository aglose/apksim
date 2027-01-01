// The view of a document. UNDOCUMENTED, so chosen: the margins and limits of the scale that it begins with, what a finger does (a tap follows
// links, turns buttons and opens fields; two taps or a long press select a word, and the ends can then be moved), and all colours.
#import "PDFSheets.h"
#include <math.h>

NSNotificationName const _ApxPDFLooks = @"_ApxPDFPageLooks", _ApxPDFNotes = @"_ApxPDFPageAnnotations", _ApxPDFPages = @"_ApxPDFDocumentPages";

@interface ApxPDFRange : UITextRange { @public PDFSelection *selection; PDFDocument *document; } @end  // what was found, for UIFindInteraction
@implementation ApxPDFRange
- (BOOL)isEmpty { return selection._apxIsEmpty; }
- (NSUInteger)hash { return selection.hash; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:ApxPDFRange.class] && [((ApxPDFRange *)o)->selection isEqual:selection]; }
@end

@interface ApxPDFKnob : UIView @end  // an end of what is selected
@implementation ApxPDFKnob
- (instancetype)init {
  self = [super initWithFrame:CGRectMake(0, 0, 32, 32)];
  self.backgroundColor = UIColor.clearColor;
  self.opaque = NO;
  return self;
}
- (void)drawRect:(CGRect)rect {
  [self.tintColor setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(self.bounds, 10, 10)] fill];
}
@end

@interface ApxPDFLeaf : UIViewController { @public ApxPDFScroller *sheets; __weak PDFView *of; } @end  // a row, for a UIPageViewController
@implementation ApxPDFLeaf
- (void)dealloc { for (ApxPDFPageView *v in sheets.views) [of _apxGoes:v]; }
- (void)loadView { self.view = sheets; }
@end

@interface PDFView () <UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIEditMenuInteractionDelegate, UIFindInteractionDelegate, UITextSearching, UITextFieldDelegate, UITextViewDelegate>
@end

@implementation PDFView {
  ApxPDFScroller *_shown;
  UIPageViewController *_pager;
  NSDictionary *_pagerOptions;
  NSArray<NSArray<PDFPage *> *> *_rows;
  NSUInteger _row;  // of modes that show one
  PDFPage *_current;
  NSArray<PDFPage *> *_seen;
  NSMutableArray<PDFDestination *> *_past, *_future;
  CGSize _laidOut;
  BOOL _isFitting;
  PDFDestination *_anchor;
  ApxPDFKnob *_knobs[2];
  UITapGestureRecognizer *_tap, *_twice;
  UILongPressGestureRecognizer *_press;
  UIEditMenuInteraction *_menu;
  UIFindInteraction *_find;
  UIView *_editor;  // a text field or text view over a field of the document
  PDFAnnotation *_edited;
  NSMutableOrderedSet<ApxPDFRange *> *_found;
  ApxPDFRange *_foundNow;
  id<UITextSearchAggregator> _finding;
}
@synthesize backgroundColor = _back;

- (void)_apxSetUp {
  _displayMode = kPDFDisplaySinglePageContinuous;
  _displaysPageBreaks = YES;
  _pageBreakMargins = UIEdgeInsetsMake(4, 4, 4, 4);
  _displayBox = kPDFDisplayBoxCropBox;
  _interpolationQuality = kPDFInterpolationQualityHigh;
  _pageShadowsEnabled = YES;
  _minScaleFactor = .1;
  _maxScaleFactor = 10;
  _past = [NSMutableArray array];
  _future = [NSMutableArray array];
  _found = [NSMutableOrderedSet orderedSet];
  self.clipsToBounds = YES;
  self.backgroundColor = nil;
  [self _apxFresh];
  _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTapped:)];
  _twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTappedTwice:)];
  _twice.numberOfTapsRequired = 2;
  _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPressed:)];
  for (UIGestureRecognizer *g in @[ _tap, _twice, _press ]) {
    g.delegate = self;
    [self addGestureRecognizer:g];
  }
  _menu = [[UIEditMenuInteraction alloc] initWithDelegate:self];
  [self addInteraction:_menu];
  NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
  [c addObserver:self selector:@selector(_apxLooksChanged:) name:_ApxPDFLooks object:nil];
  [c addObserver:self selector:@selector(_apxLooksChanged:) name:_ApxPDFNotes object:nil];
  [c addObserver:self selector:@selector(_apxPagesChanged:) name:_ApxPDFPages object:nil];
  [c addObserver:self selector:@selector(_apxPagesChanged:) name:PDFDocumentDidUnlockNotification object:nil];
}
- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  self = [super initWithCoder:coder];
  [self _apxSetUp];
  return self;
}
- (void)_apxTell:(NSNotificationName)name { [NSNotificationCenter.defaultCenter postNotificationName:name object:self]; }
- (void)_apxTell:(NSNotificationName)name annotation:(PDFAnnotation *)a { [NSNotificationCenter.defaultCenter postNotificationName:name object:self userInfo:@{@"PDFAnnotationHit" : a}]; }

// ---- How it is laid out ----
- (void)_apxFresh {
  [_shown removeFromSuperview];
  for (ApxPDFPageView *v in _shown.views) [self _apxGoes:v];
  _shown = [[ApxPDFScroller alloc] initWithView:self];
  _shown.minimumZoomScale = _minScaleFactor;
  _shown.maximumZoomScale = _maxScaleFactor;
  [self insertSubview:_shown atIndex:0];
}
- (BOOL)_apxIsPaged { return _pager || _displayMode == kPDFDisplaySinglePage || _displayMode == kPDFDisplayTwoUp; }
- (UIEdgeInsets)_apxMargins { return _displaysPageBreaks ? _pageBreakMargins : UIEdgeInsetsZero; }
- (NSArray<NSArray<PDFPage *> *> *)_apxRows {
  if (_rows) return _rows;
  NSMutableArray *rows = [NSMutableArray array];
  BOOL two = _displayMode == kPDFDisplayTwoUp || _displayMode == kPDFDisplayTwoUpContinuous;
  NSUInteger n = _document.pageCount;
  for (NSUInteger i = 0; i < n;) {
    NSMutableArray *row = [NSMutableArray arrayWithObject:[_document pageAtIndex:i++]];
    if (two && !(_displaysAsBook && i == 1) && i < n) [row addObject:[_document pageAtIndex:i++]];
    [rows addObject:row];
  }
  return _rows = rows;
}
- (NSUInteger)_apxRowOf:(PDFPage *)page {
  NSArray *rows = [self _apxRows];
  for (NSUInteger i = 0; page && i < rows.count; i++) if ([rows[i] indexOfObjectIdenticalTo:page] != NSNotFound) return i;
  return NSNotFound;
}
- (void)layoutDocumentView {
  PDFPage *was = _current;
  _rows = nil;
  NSArray *rows = [self _apxRows];
  NSUInteger row = [self _apxRowOf:was];
  if (row == NSNotFound) row = MIN(_row, rows.count ? rows.count - 1 : 0);
  _row = row;
  if (_pager) {
    [self _apxLeaf:row animated:NO];
  } else {
    _shown.row = self._apxIsPaged ? _row : NSNotFound;
    [_shown arrange];
  }
  [self _apxFit];
  [self _apxMoved:_shown];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  if (_pager) _pager.view.frame = b;
  BOOL changed = !CGSizeEqualToSize(b.size, _laidOut);
  if (!changed) return;
  _laidOut = b.size;
  BOOL isTop = _shown.contentOffset.y <= .5 - _shown.contentInset.top && _shown.contentOffset.x <= .5 - _shown.contentInset.left;
  PDFDestination *at = isTop ? nil : self.currentDestination;
  _shown.frame = b;
  [_shown arrange];
  [self _apxFit];
  if (at.page && !self._apxIsPaged) [self _apxGo:at];
  else if (isTop) _shown.contentOffset = CGPointMake(-_shown.contentInset.left, -_shown.contentInset.top);
  [self _apxMoved:_shown];
}
- (void)_apxFit {
  if (!_autoScales || CGRectIsEmpty(_shown.bounds)) return;
  _isFitting = YES;
  CGFloat fit = _shown.fit;
  _shown.minimumZoomScale = fmin(_minScaleFactor, fit);
  _shown.maximumZoomScale = fmax(_maxScaleFactor, fit);
  [_shown takeScale:fit];
  _isFitting = NO;
}
- (CGFloat)scaleFactorForSizeToFit { [self layoutIfNeeded]; return _shown.fit; }
- (CGFloat)scaleFactor { return _shown.zoomScale; }
- (void)setScaleFactor:(CGFloat)scale {
  if (!(scale > 0) || !isfinite(scale)) return;
  _autoScales = NO;
  [_shown takeScale:fmin(_maxScaleFactor, fmax(_minScaleFactor, scale))];
}
- (void)setMinScaleFactor:(CGFloat)v { _minScaleFactor = v; _shown.minimumZoomScale = v; if (!_autoScales && self.scaleFactor < v) self.scaleFactor = v; }
- (void)setMaxScaleFactor:(CGFloat)v { _maxScaleFactor = v; _shown.maximumZoomScale = v; if (!_autoScales && self.scaleFactor > v) self.scaleFactor = v; }
- (void)setAutoScales:(BOOL)on { _autoScales = on; [self _apxFit]; }
- (BOOL)canZoomIn { return _document && self.scaleFactor < _maxScaleFactor - 1e-6; }
- (BOOL)canZoomOut { return _document && self.scaleFactor > _minScaleFactor + 1e-6; }
- (void)zoomIn:(id)sender { if (self.canZoomIn) self.scaleFactor *= M_SQRT2; }
- (void)zoomOut:(id)sender { if (self.canZoomOut) self.scaleFactor /= M_SQRT2; }
- (CGSize)rowSizeForPage:(PDFPage *)page {
  NSUInteger i = [self _apxRowOf:page];
  if (i == NSNotFound) return CGSizeZero;
  UIEdgeInsets m = self._apxMargins;
  CGSize s = CGSizeZero;
  for (PDFPage *p in self._apxRows[i]) {
    CGSize one = [p _apxSizeForBox:_displayBox];
    s = CGSizeMake(s.width + one.width + m.left + m.right, fmax(s.height, one.height + m.top + m.bottom));
  }
  return CGSizeMake(s.width * self.scaleFactor, s.height * self.scaleFactor);
}
#define SETTER(name, type, field, after) - (void)name:(type)v { field = v; after; }
- (void)setDisplayDirection:(PDFDisplayDirection)direction {
  if (direction == _displayDirection) return;
  _displayDirection = direction;
  if (_pager) [self _apxNewPager];  // a page view controller keeps the way it was made for
  [self _apxArrangeAnew];
}
SETTER(setDisplaysPageBreaks, BOOL, _displaysPageBreaks, [self _apxArrangeAnew])
SETTER(setPageBreakMargins, UIEdgeInsets, _pageBreakMargins, [self _apxArrangeAnew])
SETTER(setDisplaysAsBook, BOOL, _displaysAsBook, [self _apxArrangeAnew])
SETTER(setDisplaysRTL, BOOL, _displaysRTL, [self _apxArrangeAnew])
SETTER(setInterpolationQuality, PDFInterpolationQuality, _interpolationQuality, for (ApxPDFPageView *p in _shown.views) [p redraw])
SETTER(enablePageShadows, BOOL, _pageShadowsEnabled, for (ApxPDFPageView *p in _shown.views) p.layer.shadowOpacity = v ? .3 : 0)
- (void)_apxArrangeAnew {  // the page stays the same, wherever it is now
  PDFPage *was = _current;
  [self layoutDocumentView];
  if (was && !self._apxIsPaged) [self _apxGo:[[PDFDestination alloc] initWithPage:was atPoint:CGPointMake(kPDFDestinationUnspecifiedValue, kPDFDestinationUnspecifiedValue)]];
}
- (void)setDisplayMode:(PDFDisplayMode)mode {
  if (_displayMode == mode) return;
  _displayMode = mode;
  [self _apxArrangeAnew];
  [self _apxTell:PDFViewDisplayModeChangedNotification];
}
- (void)setDisplayBox:(PDFDisplayBox)box {
  if (_displayBox == box) return;
  _displayBox = box;
  [self layoutDocumentView];
  for (ApxPDFPageView *p in _shown.views) [p redraw];
  [self _apxTell:PDFViewDisplayBoxChangedNotification];
}
- (UIColor *)backgroundColor { return _back; }
- (void)setBackgroundColor:(UIColor *)color {
  _back = color ?: [UIColor colorWithWhite:.5 alpha:1];
  [super setBackgroundColor:_back];
}
- (UIView *)documentView { return _shown.sheet; }
- (void)setDocument:(PDFDocument *)document {
  if (_document == document) return;
  [self _apxEndEditing];
  _document = document;
  _rows = nil;
  _finding = nil;
  _current = nil;
  _row = 0;
  [_past removeAllObjects];
  [_future removeAllObjects];
  [_found removeAllObjects];
  _highlightedSelections = nil;
  [self setCurrentSelection:nil];
  if (!_pager) [self _apxFresh], _shown.frame = self.bounds;
  _shown.zoomScale = fmin(_maxScaleFactor, fmax(_minScaleFactor, 1));
  [self layoutDocumentView];
  if (!_pager) _shown.contentOffset = CGPointMake(-_shown.contentInset.left, -_shown.contentInset.top);
  if (_displaysRTL && _displayDirection == kPDFDisplayDirectionHorizontal && _current) [self goToFirstPage:nil], [_past removeAllObjects];
  [self _apxTell:PDFViewDocumentChangedNotification];
}
- (void)_apxLooksChanged:(NSNotification *)n { [[_shown viewOf:n.object] redraw]; }
- (void)annotationsChangedOnPage:(PDFPage *)page { [[_shown viewOf:page] redraw]; [self _apxTell:@"_ApxPDFViewPages"]; }
- (void)_apxPagesChanged:(NSNotification *)n {
  if (n.object != _document) return;
  [self layoutDocumentView];
  [self _apxTell:@"_ApxPDFViewPages"];
}

// ---- A page at a time ----
- (BOOL)isUsingPageViewController { return _pager != nil; }
- (void)_apxNewPager {
  [_pager.view removeFromSuperview];
  UIPageViewControllerNavigationOrientation o = _displayDirection == kPDFDisplayDirectionHorizontal ? UIPageViewControllerNavigationOrientationHorizontal : UIPageViewControllerNavigationOrientationVertical;
  _pager = [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll navigationOrientation:o options:_pagerOptions];
  _pager.dataSource = self;
  _pager.delegate = self;
  _pager.view.backgroundColor = UIColor.clearColor;
  _pager.view.frame = self.bounds;
  [self insertSubview:_pager.view atIndex:0];
}
- (void)usePageViewController:(BOOL)enable withViewOptions:(NSDictionary *)options {
  if (enable == (_pager != nil)) return;
  if (enable) {
    [_shown removeFromSuperview];
    _pagerOptions = [options copy];
    [self _apxNewPager];
  } else {
    [_pager.view removeFromSuperview];
    _pager = nil;
    [self _apxFresh];
    _shown.frame = self.bounds;
  }
  [self _apxArrangeAnew];
  [self _apxTell:PDFViewScaleChangedNotification];
}
- (ApxPDFLeaf *)_apxMake:(NSUInteger)row {
  if (row >= self._apxRows.count) return nil;
  ApxPDFLeaf *leaf = [ApxPDFLeaf new];
  leaf->of = self;
  leaf->sheets = [[ApxPDFScroller alloc] initWithView:self];
  leaf->sheets.minimumZoomScale = _minScaleFactor;
  leaf->sheets.maximumZoomScale = _maxScaleFactor;
  leaf->sheets.frame = self.bounds;
  leaf->sheets.row = row;
  [leaf->sheets arrange];
  CGFloat fit = leaf->sheets.fit;
  if (_autoScales) leaf->sheets.minimumZoomScale = fmin(_minScaleFactor, fit);
  [leaf->sheets takeScale:_autoScales || !_shown ? fit : self.scaleFactor];
  return leaf;
}
- (void)_apxLeaf:(NSUInteger)row animated:(BOOL)animated {
  ApxPDFLeaf *leaf = [self _apxMake:row];
  BOOL forward = (row >= _row) != _displaysRTL;
  _row = row;
  _pager.view.hidden = !leaf;  // it cannot be without a page, and a document can
  if (!leaf) return;
  _shown = leaf->sheets;
  [_pager setViewControllers:@[ leaf ] direction:forward ? UIPageViewControllerNavigationDirectionForward : UIPageViewControllerNavigationDirectionReverse animated:animated completion:nil];
}
- (UIViewController *)pageViewController:(UIPageViewController *)p viewControllerBeforeViewController:(UIViewController *)c {
  NSUInteger row = ((ApxPDFLeaf *)c)->sheets.row;
  return _displaysRTL ? [self _apxMake:row + 1] : row ? [self _apxMake:row - 1] : nil;
}
- (UIViewController *)pageViewController:(UIPageViewController *)p viewControllerAfterViewController:(UIViewController *)c {
  NSUInteger row = ((ApxPDFLeaf *)c)->sheets.row;
  return !_displaysRTL ? [self _apxMake:row + 1] : row ? [self _apxMake:row - 1] : nil;
}
- (void)pageViewController:(UIPageViewController *)p didFinishAnimating:(BOOL)f previousViewControllers:(NSArray *)before transitionCompleted:(BOOL)completed {
  ApxPDFLeaf *leaf = (ApxPDFLeaf *)p.viewControllers.firstObject;
  if (!completed || !leaf) return;
  _shown = leaf->sheets;
  _row = _shown.row;
  [self _apxMoved:_shown];
}

// ---- What the sheets say ----
- (void)_apxAppears:(ApxPDFPageView *)v {
  id<PDFPageOverlayViewProvider> p = _pageOverlayViewProvider;
  UIView *over = [p pdfView:self overlayViewForPage:v.page];
  if (!over) return;
  if ([p respondsToSelector:@selector(pdfView:willDisplayOverlayView:forPage:)]) [p pdfView:self willDisplayOverlayView:over forPage:v.page];
  v.overlay = over;
}
- (void)_apxGoes:(ApxPDFPageView *)v {
  id<PDFPageOverlayViewProvider> p = _pageOverlayViewProvider;
  UIView *over = v.overlay;
  if (over && [p respondsToSelector:@selector(pdfView:willEndDisplayingOverlayView:forPage:)]) [p pdfView:self willEndDisplayingOverlayView:over forPage:v.page];
  v.overlay = nil;
}
- (void)setPageOverlayViewProvider:(id<PDFPageOverlayViewProvider>)provider {
  for (ApxPDFPageView *v in _shown.views) [self _apxGoes:v];
  _pageOverlayViewProvider = provider;
  for (ApxPDFPageView *v in _shown.views) [self _apxAppears:v];
}
- (void)_apxMoved:(ApxPDFScroller *)sheets {
  if (sheets != _shown) return;
  [self _apxPlaceKnobs];
  [self _apxPlaceEditor];
  NSArray *seen = _shown.seen;
  if (![seen isEqual:_seen ?: @[]]) {
    _seen = seen;
    [self _apxTell:PDFViewVisiblePagesChangedNotification];
  }
  PDFPage *now = self._apxIsPaged ? (_row < self._apxRows.count ? self._apxRows[_row].firstObject : nil) : _shown.middle;
  if (now == _current) return;
  _current = now;
  [self _apxTell:PDFViewPageChangedNotification];
}
- (void)_apxScaled:(ApxPDFScroller *)sheets byHand:(BOOL)byHand {
  if (sheets != _shown) return;
  [self _apxMoved:sheets];
  [self _apxTell:PDFViewScaleChangedNotification];
}
- (NSArray<PDFPage *> *)visiblePages { [self layoutIfNeeded]; return _shown.seen; }

// ---- Where ----
- (CGAffineTransform)_apxToSheet:(PDFPage *)page {  // from page space; y down
  CGRect f = [_shown frameOf:page];
  if (CGRectIsNull(f)) return CGAffineTransformIdentity;
  return CGAffineTransformConcat([page transformForBox:_displayBox], CGAffineTransformMake(1, 0, 0, -1, f.origin.x, CGRectGetMaxY(f)));
}
- (CGAffineTransform)_apxToView:(PDFPage *)page {
  CGFloat k = _shown.zoomScale;
  CGPoint o = _shown.contentOffset, at = [self convertPoint:CGPointZero fromView:_shown.superview];
  CGAffineTransform t = CGAffineTransformConcat([self _apxToSheet:page], CGAffineTransformMakeScale(k, k));
  return CGAffineTransformConcat(t, CGAffineTransformMakeTranslation(_shown.frame.origin.x + at.x - o.x, _shown.frame.origin.y + at.y - o.y));
}
- (PDFPage *)pageForPoint:(CGPoint)point nearest:(BOOL)nearest {
  [self layoutIfNeeded];
  CGPoint p = [self convertPoint:point toView:_shown.sheet];
  PDFPage *best;
  CGFloat least = INFINITY;
  for (PDFPage *page in _shown.pages) {
    CGRect f = [_shown frameOf:page];
    if (CGRectContainsPoint(f, p)) return page;
    CGFloat dx = fmax(fmax(CGRectGetMinX(f) - p.x, p.x - CGRectGetMaxX(f)), 0), dy = fmax(fmax(CGRectGetMinY(f) - p.y, p.y - CGRectGetMaxY(f)), 0);
    if (hypot(dx, dy) < least) least = hypot(dx, dy), best = page;
  }
  return nearest ? best : nil;
}
- (CGPoint)convertPoint:(CGPoint)point toPage:(PDFPage *)page { return CGPointApplyAffineTransform(point, CGAffineTransformInvert([self _apxToView:page])); }
- (CGRect)convertRect:(CGRect)rect toPage:(PDFPage *)page { return CGRectApplyAffineTransform(rect, CGAffineTransformInvert([self _apxToView:page])); }
- (CGPoint)convertPoint:(CGPoint)point fromPage:(PDFPage *)page { return CGPointApplyAffineTransform(point, [self _apxToView:page]); }
- (CGRect)convertRect:(CGRect)rect fromPage:(PDFPage *)page { return CGRectApplyAffineTransform(rect, [self _apxToView:page]); }

// ---- To go somewhere ----
- (PDFPage *)currentPage { [self layoutIfNeeded]; return _current; }
- (PDFDestination *)currentDestination {
  PDFPage *p = _current;
  if (!p) return nil;
  CGPoint q = [self convertPoint:CGPointZero toPage:p];
  CGRect b = [p boundsForBox:_displayBox];
  PDFDestination *d = [[PDFDestination alloc] initWithPage:p atPoint:CGPointMake(fmin(fmax(q.x, CGRectGetMinX(b)), CGRectGetMaxX(b)), fmin(fmax(q.y, CGRectGetMinY(b)), CGRectGetMaxY(b)))];
  return d;
}
- (void)_apxGo:(PDFDestination *)to {
  PDFPage *page = to.page;
  NSUInteger row = [self _apxRowOf:page];
  if (row == NSNotFound) return;
  if (self._apxIsPaged && row != _row) {
    if (_pager) [self _apxLeaf:row animated:NO];
    else _row = row, _shown.row = row, [_shown arrange];
    [self _apxFit];
  }
  CGRect f = [_shown frameOf:page];
  CGFloat none = kPDFDestinationUnspecifiedValue;
  CGPoint p = to.point;
  CGRect b = [page boundsForBox:_displayBox];
  CGPoint q = CGPointApplyAffineTransform(CGPointMake(p.x == none ? CGRectGetMinX(b) : p.x, p.y == none ? CGRectGetMaxY(b) : p.y), [self _apxToSheet:page]);
  UIEdgeInsets m = self._apxMargins;
  if (p.x == none) q.x = f.origin.x - m.left;
  if (p.y == none) q.y = f.origin.y - m.top;
  if (_displaysRTL && _displayDirection == kPDFDisplayDirectionHorizontal && p.x == none) q.x = CGRectGetMaxX(f) + m.right - _shown.bounds.size.width / fmax(_shown.zoomScale, 1e-6);
  [_shown show:CGRectMake(q.x, q.y, 0, 0) corner:YES];
  // The last page can end above the middle, but it is where the app went
  if (page != _current && [_shown.seen containsObject:page]) {
    _current = self._apxIsPaged ? self._apxRows[_row].firstObject : page;
    [self _apxTell:PDFViewPageChangedNotification];
  }
}
- (void)_apxRemember {
  PDFDestination *here = self.currentDestination;
  if (!here) return;
  [_past addObject:here];
  [_future removeAllObjects];
  [self _apxTell:PDFViewChangedHistoryNotification];
}
- (void)goToDestination:(PDFDestination *)to {
  if (!to.page || [self _apxRowOf:to.page] == NSNotFound) return;
  [self layoutIfNeeded];
  [self _apxRemember];
  if (to.zoom > 0 && to.zoom != kPDFDestinationUnspecifiedValue && !_autoScales) self.scaleFactor = to.zoom;
  [self _apxGo:to];
}
- (void)goToPage:(PDFPage *)page {
  if (page) [self goToDestination:[[PDFDestination alloc] initWithPage:page atPoint:CGPointMake(kPDFDestinationUnspecifiedValue, kPDFDestinationUnspecifiedValue)]];
}
- (void)goToRect:(CGRect)rect onPage:(PDFPage *)page {
  if ([self _apxRowOf:page] == NSNotFound) return;
  [self layoutIfNeeded];
  if (!CGRectIsNull([_shown frameOf:page]) && CGRectContainsRect(self.bounds, [self convertRect:rect fromPage:page])) return;
  [self _apxRemember];
  if (self._apxIsPaged && [self _apxRowOf:page] != _row) [self _apxGo:[[PDFDestination alloc] initWithPage:page atPoint:CGPointMake(kPDFDestinationUnspecifiedValue, kPDFDestinationUnspecifiedValue)]];
  [_shown show:CGRectApplyAffineTransform(rect, [self _apxToSheet:page]) corner:NO];
}
- (void)goToSelection:(PDFSelection *)selection {
  PDFPage *p = selection.pages.firstObject;
  if (!p) return;
  [self goToRect:[p characterBoundsAtIndex:(NSInteger)[selection _apxOn:p].firstIndex] onPage:p];
}
- (NSInteger)_apxPlace { return _current ? (NSInteger)[self _apxRowOf:_current] : -1; }
- (BOOL)canGoToFirstPage { return self.canGoToPreviousPage; }
- (BOOL)canGoToPreviousPage { [self layoutIfNeeded]; return self._apxPlace > 0; }
- (BOOL)canGoToNextPage { [self layoutIfNeeded]; return self._apxPlace >= 0 && self._apxPlace + 1 < (NSInteger)self._apxRows.count; }
- (BOOL)canGoToLastPage { return self.canGoToNextPage; }
- (void)goToFirstPage:(id)sender { [self goToPage:self._apxRows.firstObject.firstObject]; }
- (void)goToLastPage:(id)sender { [self goToPage:self._apxRows.lastObject.firstObject]; }
- (void)goToNextPage:(id)sender { if (self.canGoToNextPage) [self goToPage:self._apxRows[(NSUInteger)self._apxPlace + 1].firstObject]; }
- (void)goToPreviousPage:(id)sender { if (self.canGoToPreviousPage) [self goToPage:self._apxRows[(NSUInteger)self._apxPlace - 1].firstObject]; }
- (BOOL)canGoBack { return _past.count > 0; }
- (BOOL)canGoForward { return _future.count > 0; }
- (void)_apxStep:(NSMutableArray *)from to:(NSMutableArray *)to {
  PDFDestination *there = from.lastObject, *here = self.currentDestination;
  if (!there) return;
  [from removeLastObject];
  if (here) [to addObject:here];
  [self _apxGo:there];
  [self _apxTell:PDFViewChangedHistoryNotification];
}
- (void)goBack:(id)sender { [self _apxStep:_past to:_future]; }
- (void)goForward:(id)sender { [self _apxStep:_future to:_past]; }

// ---- Drawing ----
- (void)drawPage:(PDFPage *)page toContext:(CGContextRef)context {
  CGSize s = [page _apxSizeForBox:_displayBox];
  CGContextSetGrayFillColor(context, 1, 1);
  CGContextFillRect(context, CGRectMake(0, 0, s.width, s.height));
  [page drawWithBox:_displayBox toContext:context];
}
- (void)_apxMark:(PDFSelection *)s on:(PDFPage *)page color:(UIColor *)color context:(CGContextRef)c {
  NSIndexSet *places = [s _apxOn:page];
  if (!places) return;
  ApxPDFLayout *text = page._apxLayout;
  CGContextSaveGState(c);
  CGContextConcatCTM(c, [page transformForBox:_displayBox]);
  CGContextSetFillColorWithColor(c, color.CGColor);
  for (NSValue *line in text.lines)
    [places enumerateRangesInRange:line.rangeValue options:0 usingBlock:^(NSRange r, BOOL *stop) {
      CGRect b = [text boundsOf:r];
      if (!CGRectIsNull(b)) CGContextFillRect(c, b);
    }];
  CGContextRestoreGState(c);
}
- (void)drawPagePost:(PDFPage *)page toContext:(CGContextRef)context {
  // It is above the page, so it has to let the text through
  for (PDFSelection *s in _highlightedSelections) [self _apxMark:s on:page color:[s.color ?: UIColor.yellowColor colorWithAlphaComponent:.4] context:context];
  for (ApxPDFRange *r in _found) if (r != _foundNow) [self _apxMark:r->selection on:page color:[UIColor colorWithRed:1 green:.85 blue:0 alpha:.35] context:context];
  if (_foundNow) [self _apxMark:_foundNow->selection on:page color:[UIColor colorWithRed:1 green:.6 blue:0 alpha:.6] context:context];
  if (_currentSelection) [self _apxMark:_currentSelection on:page color:[_currentSelection.color ?: self.tintColor colorWithAlphaComponent:.25] context:context];
}
- (void)_apxRemark { for (ApxPDFPageView *v in _shown.views) [v remark]; }
- (void)setHighlightedSelections:(NSArray<PDFSelection *> *)all { _highlightedSelections = [all copy]; [self _apxRemark]; }

// ---- What is selected ----
- (void)setCurrentSelection:(PDFSelection *)selection {
  if (selection._apxIsEmpty) selection = nil;
  if (_currentSelection == selection) return;
  _currentSelection = selection;
  if (!selection) for (int i = 0; i < 2; i++) [_knobs[i] removeFromSuperview], _knobs[i] = nil;
  [self _apxRemark];
  [self _apxPlaceKnobs];
  [self _apxTell:PDFViewSelectionChangedNotification];
}
- (void)setCurrentSelection:(PDFSelection *)selection animate:(BOOL)animate {
  self.currentSelection = selection;
  if (!animate || !selection) return;
  // What is selected swells for a moment
  PDFPage *p = selection.pages.firstObject;
  if (CGRectIsNull([_shown frameOf:p])) return;
  UIView *flash = [[UIView alloc] initWithFrame:CGRectInset([self convertRect:[selection boundsForPage:p] fromPage:p], -2, -2)];
  flash.backgroundColor = [UIColor colorWithRed:1 green:.85 blue:0 alpha:.6];
  flash.layer.cornerRadius = 3;
  flash.userInteractionEnabled = NO;
  [self addSubview:flash];
  [UIView animateWithDuration:.4 animations:^{
    flash.transform = CGAffineTransformMakeScale(1.3, 1.3);
    flash.alpha = 0;
  } completion:^(BOOL f) { [flash removeFromSuperview]; }];
}
- (void)clearSelection { self.currentSelection = nil; }
- (void)selectAll:(id)sender { self.currentSelection = _document.selectionForEntireDocument; }
- (void)scrollSelectionToVisible:(id)sender { if (_currentSelection) [self goToSelection:_currentSelection]; }
- (void)copy:(id)sender {
  if (!_currentSelection) return;
  if (!_document.allowsCopying) {
    [self _apxTell:PDFViewCopyPermissionNotification];
    return;
  }
  UIPasteboard.generalPasteboard.string = _currentSelection.string;
}
- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
  if (action == @selector(copy:)) return _currentSelection != nil;
  if (action == @selector(selectAll:)) return _document != nil && !_document.isLocked;
  return [super canPerformAction:action withSender:sender];
}
- (CGRect)_apxEnd:(int)which {  // of the selection, in the view
  PDFPage *p = which ? _currentSelection.pages.lastObject : _currentSelection.pages.firstObject;
  NSIndexSet *s = [_currentSelection _apxOn:p];
  if (!s.count || CGRectIsNull([_shown frameOf:p])) return CGRectNull;
  NSUInteger i = which ? s.lastIndex : s.firstIndex;
  while (which && i > s.firstIndex && [p._apxLayout.string characterAtIndex:i] == '\n') i--;
  CGRect r = [self convertRect:[p characterBoundsAtIndex:(NSInteger)i] fromPage:p];
  return CGRectMake(which ? CGRectGetMaxX(r) : CGRectGetMinX(r), r.origin.y, 0, r.size.height);
}
- (void)_apxPlaceKnobs {
  for (int i = 0; i < 2; i++) {
    if (!_knobs[i]) continue;
    CGRect r = [self _apxEnd:i];
    _knobs[i].hidden = CGRectIsNull(r);
    if (!CGRectIsNull(r)) _knobs[i].center = CGPointMake(r.origin.x, i ? CGRectGetMaxY(r) + 4 : CGRectGetMinY(r) - 4);
  }
}
- (void)_apxShowKnobs {
  for (int i = 0; i < 2 && _currentSelection; i++) {
    if (_knobs[i]) continue;
    _knobs[i] = [ApxPDFKnob new];
    [_knobs[i] addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxKnob:)]];
    [self addSubview:_knobs[i]];
  }
  [self _apxPlaceKnobs];
}
- (PDFDestination *)_apxAt:(CGPoint)p {
  PDFPage *page = [self pageForPoint:p nearest:YES];
  return page ? [[PDFDestination alloc] initWithPage:page atPoint:[self convertPoint:p toPage:page]] : nil;
}
- (void)_apxSelectFrom:(PDFDestination *)a to:(PDFDestination *)b by:(PDFSelectionGranularity)g {
  if (!a.page || !b.page) return;
  PDFSelection *s = [_document selectionFromPage:a.page atPoint:a.point toPage:b.page atPoint:b.point withGranularity:g];
  if (s && ![s isEqual:_currentSelection]) self.currentSelection = s;
}
- (void)_apxKnob:(UIPanGestureRecognizer *)g {
  int i = g.view == _knobs[1];
  if (g.state == UIGestureRecognizerStateBegan) {
    CGRect r = [self _apxEnd:!i];
    _anchor = CGRectIsNull(r) ? nil : [self _apxAt:CGPointMake(r.origin.x, CGRectGetMidY(r))];
    [_menu dismissMenu];
  }
  CGPoint p = [g locationInView:self];
  if (g.state == UIGestureRecognizerStateChanged) [self _apxSelectFrom:_anchor to:[self _apxAt:CGPointMake(p.x, p.y + (i ? -12 : 12))] by:PDFSelectionGranularityCharacter];
  if (g.state == UIGestureRecognizerStateEnded) [self _apxShowMenu];
}
- (void)_apxShowMenu {
  CGRect r = [self _apxEnd:0];
  if (CGRectIsNull(r) || !_currentSelection) return;
  [_menu presentEditMenuWithConfiguration:[UIEditMenuConfiguration configurationWithIdentifier:nil sourcePoint:CGPointMake(CGRectGetMidX(r), r.origin.y)]];
}

// ---- A finger ----
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g != _tap && g != _twice && g != _press) return [super gestureRecognizerShouldBegin:g];
  if (!_document || (_inMarkupMode && g != _tap)) return NO;
  return !_editor || !CGRectContainsPoint(_editor.frame, [g locationInView:self]);
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
  for (UIView *v = touch.view; v && v != self; v = v.superview)
    if ([v isKindOfClass:ApxPDFKnob.class] || v == _editor || ([v.superview isKindOfClass:ApxPDFPageView.class] && ((ApxPDFPageView *)v.superview).overlay == v)) return NO;
  return YES;
}
- (PDFAnnotation *)_apxAnnotationAt:(CGPoint)p {
  PDFPage *page = [self pageForPoint:p nearest:NO];
  return [page annotationAtPoint:[self convertPoint:p toPage:page]];
}
- (void)_apxTapped:(UITapGestureRecognizer *)g {
  CGPoint p = [g locationInView:self];
  PDFAnnotation *a = [self _apxAnnotationAt:p];
  if (_editor && a != _edited) [self _apxEndEditing];
  if (a) {
    [self _apxTell:PDFViewAnnotationWillHitNotification annotation:a];
    [self _apxTell:PDFViewAnnotationHitNotification annotation:a];
    [self _apxPress:a];
    return;
  }
  NSURL *url = _enableDataDetectors ? [self _apxDetect:p] : nil;
  if (url) [self _apxOpen:url];
  else if (_currentSelection) {
    [_menu dismissMenu];
    [self clearSelection];
  }
}
- (BOOL)_apxSelectWordAt:(CGPoint)p {
  PDFPage *page = [self pageForPoint:p nearest:NO];
  PDFSelection *w = [page selectionForWordAtPoint:[self convertPoint:p toPage:page]];
  if (!w) return NO;
  self.currentSelection = w;
  [self becomeFirstResponder];
  return YES;
}
- (void)_apxTappedTwice:(UITapGestureRecognizer *)g {
  if (![self _apxSelectWordAt:[g locationInView:self]]) return;
  [self _apxShowKnobs];
  [self _apxShowMenu];
}
- (void)_apxPressed:(UILongPressGestureRecognizer *)g {
  CGPoint p = [g locationInView:self];
  if (g.state == UIGestureRecognizerStateBegan) {
    _anchor = [self _apxAt:p];
    if (![self _apxSelectWordAt:p]) _anchor = nil;
  } else if (g.state == UIGestureRecognizerStateChanged && _anchor) [self _apxSelectFrom:_anchor to:[self _apxAt:p] by:PDFSelectionGranularityWord];
  else if (g.state == UIGestureRecognizerStateEnded && _anchor) {
    [self _apxShowKnobs];
    [self _apxShowMenu];
  }
}
- (NSURL *)_apxDetect:(CGPoint)p {
  PDFPage *page = [self pageForPoint:p nearest:NO];
  NSInteger at = page ? [page characterIndexAtPoint:[self convertPoint:p toPage:page]] : -1;
  if (at < 0) return nil;
  NSString *text = page._apxLayout.string;
  for (NSTextCheckingResult *r in [[NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:NULL] matchesInString:text options:0 range:NSMakeRange(0, text.length)])
    if (NSLocationInRange((NSUInteger)at, r.range)) return r.URL;
  return nil;
}
- (PDFAreaOfInterest)areaOfInterestForPoint:(CGPoint)point {
  PDFPage *page = [self pageForPoint:point nearest:NO];
  if (!page) return kPDFNoArea;
  CGPoint p = [self convertPoint:point toPage:page];
  PDFAreaOfInterest area = kPDFPageArea;
  if ([page characterIndexAtPoint:p] >= 0) area |= kPDFTextArea;
  PDFAnnotation *a = [page annotationAtPoint:p];
  if (a) {
    area |= kPDFAnnotationArea;
    if ([a.type isEqual:@"Link"]) area |= kPDFLinkArea;
    if ([a.type isEqual:@"Text"]) area |= kPDFIconArea;
    if ([a.type isEqual:@"Popup"]) area |= kPDFPopupArea;
    if ([a.type isEqual:@"Widget"]) area |= [a.widgetFieldType isEqual:PDFAnnotationWidgetSubtypeText] ? kPDFTextFieldArea : kPDFControlArea;
  }
  return area;
}
- (PDFAreaOfInterest)areaOfInterestForMouse:(UIEvent *)event {
  UITouch *t = event.allTouches.anyObject;
  return t ? [self areaOfInterestForPoint:[t locationInView:self]] : kPDFNoArea;
}

// ---- What annotations do ----
- (void)_apxOpen:(NSURL *)url {
  id<PDFViewDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(PDFViewWillClickOnLink:withURL:)]) [d PDFViewWillClickOnLink:self withURL:url];
  else [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}
- (void)performAction:(PDFAction *)action {
  id<PDFViewDelegate> d = _delegate;
  if ([action isKindOfClass:PDFActionGoTo.class]) [self goToDestination:((PDFActionGoTo *)action).destination];
  else if ([action isKindOfClass:PDFActionURL.class]) {
    if (((PDFActionURL *)action).URL) [self _apxOpen:((PDFActionURL *)action).URL];
  } else if ([action isKindOfClass:PDFActionRemoteGoTo.class]) {
    if ([d respondsToSelector:@selector(PDFViewOpenPDF:forRemoteGoToAction:)]) [d PDFViewOpenPDF:self forRemoteGoToAction:(PDFActionRemoteGoTo *)action];
  } else if ([action isKindOfClass:PDFActionResetForm.class]) {
    PDFActionResetForm *r = (PDFActionResetForm *)action;
    for (NSUInteger i = 0; i < _document.pageCount; i++)
      for (PDFAnnotation *a in [_document pageAtIndex:i].annotations) {
        if (![a.type isEqual:@"Widget"]) continue;
        BOOL named = a.fieldName && [r.fields containsObject:a.fieldName];
        if (!r.fields.count || named == r.fieldsIncludedAreCleared) [a _apxReset];
      }
  } else if ([action isKindOfClass:PDFActionNamed.class]) {
    switch (((PDFActionNamed *)action).name) {
      case kPDFActionNamedNextPage: [self goToNextPage:nil]; break;
      case kPDFActionNamedPreviousPage: [self goToPreviousPage:nil]; break;
      case kPDFActionNamedFirstPage: [self goToFirstPage:nil]; break;
      case kPDFActionNamedLastPage: [self goToLastPage:nil]; break;
      case kPDFActionNamedGoBack: [self goBack:nil]; break;
      case kPDFActionNamedGoForward: [self goForward:nil]; break;
      case kPDFActionNamedZoomIn: [self zoomIn:nil]; break;
      case kPDFActionNamedZoomOut: [self zoomOut:nil]; break;
      case kPDFActionNamedGoToPage: if ([d respondsToSelector:@selector(PDFViewPerformGoToPage:)]) [d PDFViewPerformGoToPage:self]; break;
      case kPDFActionNamedFind:
        if ([d respondsToSelector:@selector(PDFViewPerformFind:)]) [d PDFViewPerformFind:self];
        else [_find presentFindNavigatorShowingReplace:NO];
        break;
      case kPDFActionNamedPrint: {
        if (!_document.allowsPrinting) { [self _apxTell:PDFViewPrintPermissionNotification]; break; }
        UIPrintInteractionController *print = [UIPrintInteractionController sharedPrintController];
        print.printingItem = _document.dataRepresentation;
        [print presentAnimated:YES completionHandler:nil];
        break;
      }
      default: break;
    }
  }
}
- (UIViewController *)_apxParent {
  id<PDFViewDelegate> d = _delegate;
  UIViewController *c = [d respondsToSelector:@selector(PDFViewParentViewController)] ? [d PDFViewParentViewController] : nil;
  for (UIResponder *r = self; r && !c; r = r.nextResponder) if ([r isKindOfClass:UIViewController.class]) c = (UIViewController *)r;
  c = c ?: self.window.rootViewController;
  while (c.presentedViewController) c = c.presentedViewController;
  return c;
}
- (void)_apxPress:(PDFAnnotation *)a {
  NSString *type = a.type;
  if ([type isEqual:@"Widget"]) {
    BOOL mayFill = _document.allowsFormFieldEntry && !a.isReadOnly;
    PDFWidgetControlType control = a.widgetControlType;
    if (control == kPDFWidgetPushButtonControl) {
      if (a.action) [self performAction:a.action];
    } else if (!mayFill) return;
    else if (control != kPDFWidgetUnknownControl) [self _apxTurn:a];
    else if ([a.widgetFieldType isEqual:PDFAnnotationWidgetSubtypeChoice]) [self _apxChoose:a];
    else if ([a.widgetFieldType isEqual:PDFAnnotationWidgetSubtypeText]) [self _apxEdit:a];
    return;
  }
  if ([type isEqual:@"Text"] || a.popup.contents.length) {
    NSString *text = a.contents ?: a.popup.contents;
    if (!text.length) return;
    UIAlertController *note = [UIAlertController alertControllerWithTitle:a.userName message:text preferredStyle:UIAlertControllerStyleAlert];
    [note addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
    [self._apxParent presentViewController:note animated:YES completion:nil];
    return;
  }
  if (a.action) [self performAction:a.action];
  else if (a.destination) [self goToDestination:a.destination];
}
- (void)_apxTurn:(PDFAnnotation *)a {
  BOOL on = a.buttonWidgetState == kPDFWidgetOnState, radio = a.widgetControlType == kPDFWidgetRadioButtonControl;
  if (radio && on && !a.allowsToggleToOff) return;
  PDFWidgetCellState to = on ? kPDFWidgetOffState : kPDFWidgetOnState;
  // Those of its name go with it: the same state is on for all, or for this one alone
  for (NSUInteger i = 0; a.fieldName && i < _document.pageCount; i++)
    for (PDFAnnotation *b in [_document pageAtIndex:i].annotations) {
      if (b == a || ![b.type isEqual:@"Widget"] || ![b.fieldName isEqual:a.fieldName] || b.widgetControlType != a.widgetControlType) continue;
      BOOL same = [b.buttonWidgetStateString isEqual:a.buttonWidgetStateString] && (!radio || a.radiosInUnison);
      PDFWidgetCellState next = same ? to : kPDFWidgetOffState;
      if (b.buttonWidgetState != next && (same || to == kPDFWidgetOnState)) b.buttonWidgetState = next;
    }
  a.buttonWidgetState = to;
}
- (void)_apxChoose:(PDFAnnotation *)a {
  UIAlertController *list = [UIAlertController alertControllerWithTitle:[a valueForAnnotationKey:PDFAnnotationKeyWidgetTextLabelUI] ?: a.fieldName message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  NSArray *values = a.values;
  [a.choices enumerateObjectsUsingBlock:^(NSString *one, NSUInteger i, BOOL *stop) {
    [list addAction:[UIAlertAction actionWithTitle:one style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { a.widgetStringValue = i < values.count ? values[i] : one; }]];
  }];
  [list addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  list.popoverPresentationController.sourceView = self;
  list.popoverPresentationController.sourceRect = [self convertRect:a.bounds fromPage:a.page];
  [self._apxParent presentViewController:list animated:YES completion:nil];
}

// ---- A field that is typed in ----
- (void)_apxEdit:(PDFAnnotation *)a {
  if (a == _edited) return;
  [self _apxEndEditing];
  _edited = a;
  if (a.isMultiline) {
    UITextView *t = [UITextView new];
    t.text = a.widgetStringValue;
    t.textAlignment = a.alignment;
    t.textColor = a.fontColor;
    t.textContainerInset = UIEdgeInsetsZero;
    t.delegate = self;
    _editor = t;
  } else {
    UITextField *t = [UITextField new];
    t.text = a.widgetStringValue;
    t.textAlignment = a.alignment;
    t.textColor = a.fontColor;
    t.secureTextEntry = a.isPasswordField;
    t.delegate = self;
    [t addTarget:self action:@selector(_apxTyped) forControlEvents:UIControlEventEditingChanged];
    _editor = t;
  }
  _editor.accessibilityLabel = [a valueForAnnotationKey:PDFAnnotationKeyWidgetTextLabelUI] ?: a.fieldName;
  _editor.backgroundColor = a.backgroundColor && CGColorGetAlpha(a.backgroundColor.CGColor) == 1 ? a.backgroundColor : UIColor.whiteColor;
  [self addSubview:_editor];
  [self _apxPlaceEditor];
  [_editor becomeFirstResponder];
}
- (void)_apxPlaceEditor {
  if (!_editor) return;
  CGRect r = [self convertRect:_edited.bounds fromPage:_edited.page];
  _editor.hidden = CGRectIsNull([_shown frameOf:_edited.page]);
  _editor.frame = r;
  [(UITextField *)_editor setFont:[_edited.font fontWithSize:_edited.font.pointSize * _shown.zoomScale]];
}
- (void)_apxTyped { _edited.widgetStringValue = ((UITextField *)_editor).text; }
- (void)textViewDidChange:(UITextView *)t { [self _apxTyped]; }
- (BOOL)_apxFits:(NSString *)text { return _edited.maximumLength <= 0 || (NSInteger)text.length <= _edited.maximumLength; }
- (BOOL)textField:(UITextField *)t shouldChangeCharactersInRange:(NSRange)r replacementString:(NSString *)s { return !s.length || [self _apxFits:[t.text stringByReplacingCharactersInRange:r withString:s]]; }
- (BOOL)textView:(UITextView *)t shouldChangeTextInRange:(NSRange)r replacementText:(NSString *)s { return !s.length || [self _apxFits:[t.text stringByReplacingCharactersInRange:r withString:s]]; }
- (BOOL)textFieldShouldReturn:(UITextField *)t { [self _apxEndEditing]; return NO; }
- (void)textFieldDidEndEditing:(UITextField *)t { [self _apxEndEditing]; }
- (void)textViewDidEndEditing:(UITextView *)t { [self _apxEndEditing]; }
- (void)_apxEndEditing {
  UIView *e = _editor;
  if (!e) return;
  _editor = nil;
  _edited = nil;
  [e resignFirstResponder];
  [e removeFromSuperview];
}

// ---- To find something (iOS 16) ----
- (BOOL)isFindInteractionEnabled { return _find != nil; }
- (void)setFindInteractionEnabled:(BOOL)on {
  if (on == (_find != nil)) return;
  if (on) [self addInteraction:self.findInteraction];
  else {
    [_find dismissFindNavigator];
    [self removeInteraction:_find];
    _find = nil;
  }
}
- (UIFindInteraction *)findInteraction { return _find ?: (_find = [[UIFindInteraction alloc] initWithSessionDelegate:self]); }
- (UIFindSession *)findInteraction:(UIFindInteraction *)i sessionForView:(UIView *)v { return [[UITextSearchingFindSession alloc] initWithSearchableObject:self]; }
- (void)findInteraction:(UIFindInteraction *)i didEndFindSession:(UIFindSession *)s { [self clearAllDecoratedFoundText]; }
- (UITextRange *)selectedTextRange {
  if (!_currentSelection) return nil;
  ApxPDFRange *r = [ApxPDFRange new];
  r->selection = _currentSelection;
  r->document = _document;
  return r;
}
- (NSComparisonResult)compareFoundRange:(UITextRange *)a toRange:(UITextRange *)b inDocument:(UITextSearchDocumentIdentifier)document {
  PDFSelection *x = ((ApxPDFRange *)a)->selection, *y = ((ApxPDFRange *)b)->selection;
  PDFPage *p = x.pages.firstObject, *q = y.pages.firstObject;
  NSUInteger i = [_document indexForPage:p], j = [_document indexForPage:q];
  if (i == j) i = [x _apxOn:p].firstIndex, j = [y _apxOn:q].firstIndex;
  return i < j ? NSOrderedAscending : i > j ? NSOrderedDescending : NSOrderedSame;
}
- (void)performTextSearchWithQueryString:(NSString *)string usingOptions:(UITextSearchOptions *)options resultAggregator:(id<UITextSearchAggregator>)aggregator {
  _finding = aggregator;
  [self _apxFind:string options:options page:0 for:aggregator];
}
- (void)_apxFind:(NSString *)string options:(UITextSearchOptions *)options page:(NSUInteger)i for:(id<UITextSearchAggregator>)to {  // a page at a time
  if (_finding != to) return;
  PDFDocument *d = _document;
  if (i >= d.pageCount) {
    [to finishedSearching];
    return;
  }
  PDFPage *page = [d pageAtIndex:i];
  NSString *text = [page.string stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
  NSCharacterSet *letters = NSCharacterSet.alphanumericCharacterSet;
  for (NSRange rest = NSMakeRange(0, text.length), r; string.length && (r = [text rangeOfString:string options:options.stringCompareOptions & ~(NSUInteger)NSBackwardsSearch range:rest]).length; rest = NSMakeRange(NSMaxRange(r), text.length - NSMaxRange(r))) {
    BOOL starts = !r.location || ![letters characterIsMember:[text characterAtIndex:r.location - 1]], ends = NSMaxRange(r) == text.length || ![letters characterIsMember:[text characterAtIndex:NSMaxRange(r)]];
    if (options.wordMatchMethod != UITextSearchMatchMethodContains && !starts) continue;
    if (options.wordMatchMethod == UITextSearchMatchMethodFullWord && !ends) continue;
    ApxPDFRange *found = [ApxPDFRange new];
    found->document = d;
    found->selection = [page selectionForRange:r];
    [to foundRange:found forSearchString:string inDocument:nil];
  }
  dispatch_async(dispatch_get_main_queue(), ^{ [self _apxFind:string options:options page:i + 1 for:to]; });
}
- (void)decorateFoundTextRange:(UITextRange *)range inDocument:(UITextSearchDocumentIdentifier)document usingStyle:(UITextSearchFoundTextStyle)style {
  ApxPDFRange *r = (ApxPDFRange *)range;
  if (style == UITextSearchFoundTextStyleNormal) [_found removeObject:r];
  else [_found addObject:r];
  if (style == UITextSearchFoundTextStyleHighlighted) _foundNow = _found[[_found indexOfObject:r]];
  else if ([_foundNow isEqual:r]) _foundNow = nil;
  for (PDFPage *p in r->selection.pages) [[_shown viewOf:p] remark];
}
- (void)clearAllDecoratedFoundText {
  [_found removeAllObjects];
  _foundNow = nil;
  [self _apxRemark];
}
- (void)scrollRangeToVisible:(UITextRange *)range inDocument:(UITextSearchDocumentIdentifier)document {
  PDFSelection *s = ((ApxPDFRange *)range)->selection;
  PDFPage *p = s.pages.firstObject;
  [self goToRect:[s boundsForPage:p] onPage:p];
}
@end

// ---- Small pages to choose from ----
@interface ApxPDFThumb : UIImageView { @public PDFPage *page; CGSize drawn; } @end
@implementation ApxPDFThumb @end

@implementation PDFThumbnailView {
  UIScrollView *_scroll;
  NSMutableArray<ApxPDFThumb *> *_thumbs;
  UIColor *_back;
}
@synthesize backgroundColor = _back;
- (void)_apxSetUp {
  _thumbnailSize = CGSizeMake(40, 56);  // UNDOCUMENTED
  _thumbs = [NSMutableArray array];
  _scroll = [[UIScrollView alloc] initWithFrame:self.bounds];
  _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _scroll.delegate = (id<UIScrollViewDelegate>)self;
  [self addSubview:_scroll];
  UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTapped:)];
  tap.delegate = self;
  [self addGestureRecognizer:tap];
  NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
  for (NSNotificationName n in @[ PDFViewDocumentChangedNotification, PDFViewPageChangedNotification, @"_ApxPDFViewPages" ]) [c addObserver:self selector:@selector(_apxChanged:) name:n object:nil];
}
- (instancetype)initWithFrame:(CGRect)frame { self = [super initWithFrame:frame]; [self _apxSetUp]; return self; }
- (instancetype)initWithCoder:(NSCoder *)coder { self = [super initWithCoder:coder]; [self _apxSetUp]; return self; }
- (UIColor *)backgroundColor { return _back; }
- (void)setBackgroundColor:(UIColor *)color { _back = [color copy]; [super setBackgroundColor:color]; }
- (void)_apxChanged:(NSNotification *)n {
  if (n.object != _PDFView || !_PDFView) return;
  if ([n.name isEqual:PDFViewPageChangedNotification]) {
    [self _apxMark];
    ApxPDFThumb *now = [self _apxCurrent];
    if (now) [_scroll scrollRectToVisible:CGRectInset(now.frame, -4, -4) animated:YES];
  } else [self _apxReload];
}
- (void)setPDFView:(PDFView *)view { _PDFView = view; [self _apxReload]; }
- (void)setThumbnailSize:(CGSize)size { _thumbnailSize = size; [self setNeedsLayout]; }
- (void)setLayoutMode:(PDFThumbnailLayoutMode)mode { _layoutMode = mode; [self setNeedsLayout]; }
- (void)setContentInset:(UIEdgeInsets)inset { _contentInset = inset; _scroll.contentInset = inset; }
- (ApxPDFThumb *)_apxCurrent {
  for (ApxPDFThumb *t in _thumbs) if (t->page == _PDFView.currentPage) return t;
  return nil;
}
- (NSArray<PDFPage *> *)selectedPages { ApxPDFThumb *t = [self _apxCurrent]; return t ? @[ t->page ] : @[]; }
- (void)_apxMark {
  ApxPDFThumb *now = [self _apxCurrent];
  for (ApxPDFThumb *t in _thumbs) {
    t.layer.borderWidth = t == now ? 2 : .5;
    t.layer.borderColor = t == now ? self.tintColor.CGColor : [UIColor colorWithWhite:0 alpha:.3].CGColor;
    t.accessibilityTraits = UIAccessibilityTraitButton | (t == now ? UIAccessibilityTraitSelected : 0);
  }
}
- (void)_apxReload {
  for (ApxPDFThumb *t in _thumbs) [t removeFromSuperview];
  [_thumbs removeAllObjects];
  PDFDocument *d = _PDFView.document;
  for (NSUInteger i = 0; i < d.pageCount; i++) {
    ApxPDFThumb *t = [ApxPDFThumb new];
    t->page = [d pageAtIndex:i];
    t.backgroundColor = UIColor.whiteColor;
    t.isAccessibilityElement = YES;
    t.accessibilityLabel = [NSString stringWithFormat:@"Page %@", t->page.label];
    [_scroll addSubview:t];
    [_thumbs addObject:t];
  }
  [self _apxMark];
  [self setNeedsLayout];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _scroll.frame = self.bounds;
  BOOL across = _layoutMode == PDFThumbnailLayoutModeHorizontal;
  CGSize b = self.bounds.size;
  CGFloat gap = 6, at = gap;
  for (ApxPDFThumb *t in _thumbs) {
    CGSize s = [t->page _apxSizeForBox:kPDFDisplayBoxCropBox];
    CGFloat k = fmin(_thumbnailSize.width / fmax(s.width, 1), _thumbnailSize.height / fmax(s.height, 1));
    CGSize fits = CGSizeMake(round(s.width * k), round(s.height * k));
    t.frame = across ? CGRectMake(at, (b.height - _contentInset.top - _contentInset.bottom - fits.height) / 2, fits.width, fits.height) : CGRectMake((b.width - _contentInset.left - _contentInset.right - fits.width) / 2, at, fits.width, fits.height);
    at += (across ? fits.width : fits.height) + gap;
  }
  _scroll.contentSize = across ? CGSizeMake(at, b.height - _contentInset.top - _contentInset.bottom) : CGSizeMake(b.width - _contentInset.left - _contentInset.right, at);
  [self scrollViewDidScroll:_scroll];
}
- (void)scrollViewDidScroll:(UIScrollView *)s {
  CGRect near = CGRectInset(_scroll.bounds, -100, -100);
  for (ApxPDFThumb *t in _thumbs) {
    if (!CGRectIntersectsRect(t.frame, near) || CGSizeEqualToSize(t->drawn, t.frame.size)) continue;
    t->drawn = t.frame.size;
    t.image = [t->page thumbnailOfSize:t.frame.size forBox:kPDFDisplayBoxCropBox];
  }
}
- (void)_apxTapped:(UITapGestureRecognizer *)g {
  CGPoint p = [g locationInView:_scroll];
  for (ApxPDFThumb *t in _thumbs) if (CGRectContainsPoint(CGRectInset(t.frame, -3, -3), p)) [_PDFView goToPage:t->page];
}
@end
