// What draws pages: the page renderer, and the formatters of text, of markup and of a view.
#import "Print_Private.h"
#import "../gfx/ApxTextLayout.h"
#import <WebKit/WebKit.h>

@implementation UIPrintPageRenderer {
  // Apps set these by their key ("paperRect", "printableRect") to make a PDF without the printing sheet.
  CGRect _paperRect, _printableRect;
  NSMutableArray<UIPrintFormatter *> *_formatters;
}
@synthesize headerHeight = _headerHeight, footerHeight = _footerHeight;
- (instancetype)init {
  if ((self = [super init])) _formatters = [NSMutableArray array];
  return self;
}
- (CGRect)paperRect { return _paperRect; }
- (CGRect)printableRect { return _printableRect; }
- (void)_apxSetPaper:(UIPrintPaper *)paper {
  _paperRect = (CGRect){CGPointZero, paper.paperSize};
  _printableRect = paper.printableRect;
}
- (CGRect)_apxContentRect {
  CGRect r = self.printableRect;
  r.origin.y += _headerHeight;
  r.size.height = MAX(r.size.height - _headerHeight - _footerHeight, 0);
  return r;
}
- (NSInteger)numberOfPages {
  NSInteger n = 0;
  for (UIPrintFormatter *f in _formatters) n = MAX(n, f.startPage + f.pageCount);
  return n;
}
- (NSArray<UIPrintFormatter *> *)printFormatters { return _formatters.count ? [_formatters copy] : nil; }
- (void)setPrintFormatters:(NSArray<UIPrintFormatter *> *)formatters {
  for (UIPrintFormatter *f in [_formatters copy]) [f removeFromPrintPageRenderer];
  for (UIPrintFormatter *f in formatters) [self addPrintFormatter:f startingAtPageAtIndex:f.startPage];
}
- (void)addPrintFormatter:(UIPrintFormatter *)formatter startingAtPageAtIndex:(NSInteger)pageIndex {
  [formatter removeFromPrintPageRenderer];
  [_formatters addObject:formatter];
  formatter.startPage = pageIndex;
  [formatter _apxSetRenderer:self];
}
- (void)_apxRemove:(UIPrintFormatter *)formatter { [_formatters removeObjectIdenticalTo:formatter]; }
- (NSArray<UIPrintFormatter *> *)printFormattersForPageAtIndex:(NSInteger)pageIndex {
  NSMutableArray *out = [NSMutableArray array];
  for (UIPrintFormatter *f in _formatters)
    if (pageIndex >= f.startPage && pageIndex < f.startPage + f.pageCount) [out addObject:f];
  return out.count ? out : nil;
}
- (void)prepareForDrawingPages:(NSRange)range {}
- (void)drawPageAtIndex:(NSInteger)pageIndex inRect:(CGRect)printableRect {
  CGRect header, content, footer;
  CGRectDivide(printableRect, &header, &content, _headerHeight, CGRectMinYEdge);
  CGRectDivide(content, &footer, &content, _footerHeight, CGRectMaxYEdge);
  if (_headerHeight > 0) [self drawHeaderForPageAtIndex:pageIndex inRect:header];
  [self drawContentForPageAtIndex:pageIndex inRect:content];
  for (UIPrintFormatter *f in [self printFormattersForPageAtIndex:pageIndex]) [self drawPrintFormatter:f forPageAtIndex:pageIndex];
  if (_footerHeight > 0) [self drawFooterForPageAtIndex:pageIndex inRect:footer];
}
- (void)drawHeaderForPageAtIndex:(NSInteger)pageIndex inRect:(CGRect)headerRect {}
- (void)drawContentForPageAtIndex:(NSInteger)pageIndex inRect:(CGRect)contentRect {}
- (void)drawPrintFormatter:(UIPrintFormatter *)printFormatter forPageAtIndex:(NSInteger)pageIndex {
  [printFormatter drawInRect:[printFormatter rectForPageAtIndex:pageIndex] forPageAtIndex:pageIndex];
}
- (void)drawFooterForPageAtIndex:(NSInteger)pageIndex inRect:(CGRect)footerRect {}
- (UIPrintRenderingQuality)currentRenderingQualityForRequestedRenderingQuality:(UIPrintRenderingQuality)requested { return requested; }
@end

@implementation UIPrintFormatter {
  __weak UIPrintPageRenderer *_renderer;
  // Of those with text: pages of whole lines.
  ApxTextLayout *_layout;
  NSMutableArray<NSValue *> *_pages;  // the lines of each
  CGRect _madeFor[2];
}
@synthesize perPageContentInsets = _perPageContentInsets, maximumContentHeight = _maximumContentHeight, maximumContentWidth = _maximumContentWidth,
            contentInsets = _contentInsets, startPage = _startPage;
- (instancetype)init {
  if ((self = [super init])) _maximumContentWidth = _maximumContentHeight = FLT_MAX;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UIPrintFormatter *f = [[self class] new];
  f.perPageContentInsets = _perPageContentInsets;
  f.maximumContentHeight = _maximumContentHeight;
  f.maximumContentWidth = _maximumContentWidth;
  f.contentInsets = _contentInsets;
  f.startPage = _startPage;
  return f;
}
- (UIPrintPageRenderer *)printPageRenderer { return _renderer; }
- (void)_apxSetRenderer:(UIPrintPageRenderer *)renderer { _renderer = renderer; }
- (void)removeFromPrintPageRenderer {
  [_renderer _apxRemove:self];
  _renderer = nil;
}
- (BOOL)requiresMainThread { return YES; }
// Where the content of its page `index` (0 the first of the formatter's) stands. The margins of each page are measured from
// the edges of the paper, so that those inside what the printer cannot reach have no effect.
- (CGRect)_apxArea:(NSInteger)index {
  UIPrintPageRenderer *r = _renderer;
  CGRect area = CGRectIntersection([r _apxContentRect], UIEdgeInsetsInsetRect(r.paperRect, _perPageContentInsets));
  if (CGRectIsNull(area)) return CGRectZero;
  area = UIEdgeInsetsInsetRect(area, UIEdgeInsetsMake(index ? 0 : _contentInsets.top, _contentInsets.left, 0, _contentInsets.right));
  area.size.width = MIN(area.size.width, _maximumContentWidth);
  area.size.height = MIN(area.size.height, _maximumContentHeight);
  return area.size.width > 0 && area.size.height > 0 ? area : CGRectZero;
}
- (NSAttributedString *)_apxText { return nil; }
- (void)_apxChanged { _pages = nil; }
- (void)_apxLay {
  CGRect first = [self _apxArea:0], next = [self _apxArea:1];
  if (_pages && CGRectEqualToRect(first, _madeFor[0]) && CGRectEqualToRect(next, _madeFor[1])) return;
  _madeFor[0] = first;
  _madeFor[1] = next;
  _pages = [NSMutableArray array];
  NSAttributedString *text = [self _apxText];
  if (!text.length || CGRectIsEmpty(first)) return;
  _layout = [[ApxTextLayout alloc] initWithAttributedString:text size:CGSizeMake(first.size.width, CGFLOAT_MAX)];
  NSArray<ApxTextLine *> *lines = _layout.lines;
  NSUInteger from = 0;
  for (NSUInteger i = 0; i < lines.count; i++) {
    CGFloat room = (_pages.count ? next : first).size.height;
    if (i > from && lines[i].rowTop == lines[i - 1].rowTop) continue;  // a table's row stays whole
    if (i > from && lines[i].rowBottom - lines[from].rowTop > room + 0.01) {
      [_pages addObject:[NSValue valueWithRange:NSMakeRange(from, i - from)]];
      from = i;
    }
  }
  [_pages addObject:[NSValue valueWithRange:NSMakeRange(from, lines.count - from)]];
}
- (NSInteger)pageCount {
  [self _apxLay];
  return _pages.count;
}
// Of the content on its page `index`.
- (CGFloat)_apxHeight:(NSInteger)index {
  NSRange r = _pages[index].rangeValue;
  return _layout.lines[NSMaxRange(r) - 1].rowBottom - _layout.lines[r.location].rowTop;
}
- (CGRect)rectForPageAtIndex:(NSInteger)pageIndex {
  NSInteger i = pageIndex - _startPage;
  if (i < 0 || i >= self.pageCount) return CGRectZero;
  CGRect area = [self _apxArea:i];
  area.size.height = MIN(area.size.height, [self _apxHeight:i]);
  return area;
}
- (void)drawInRect:(CGRect)rect forPageAtIndex:(NSInteger)pageIndex {
  NSInteger i = pageIndex - self.startPage;
  if (i < 0 || i >= self.pageCount) return;
  NSRange r = _pages[i].rangeValue;
  ApxTextLine *first = _layout.lines[r.location], *last = _layout.lines[NSMaxRange(r) - 1];
  [_layout drawRange:NSMakeRange(first.range.location, NSMaxRange(last.range) - first.range.location)
             atPoint:CGPointMake(rect.origin.x, rect.origin.y - first.rowTop) color:nil];
}
@end

@implementation UISimpleTextPrintFormatter {
  NSAttributedString *_attributed;
  NSString *_text;
}
@synthesize font = _font, color = _color, textAlignment = _textAlignment;
- (instancetype)init {
  if ((self = [super init])) _textAlignment = NSTextAlignmentNatural;
  return self;
}
- (instancetype)initWithText:(NSString *)text {
  if ((self = [self init])) self.text = text;
  return self;
}
- (instancetype)initWithAttributedText:(NSAttributedString *)attributedText {
  if ((self = [self init])) self.attributedText = attributedText;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UISimpleTextPrintFormatter *f = [super copyWithZone:zone];
  f->_attributed = _attributed;
  f->_text = _text;
  f.font = _font;
  f.color = _color;
  f.textAlignment = _textAlignment;
  return f;
}
- (NSString *)text { return _attributed ? _attributed.string : _text; }
- (void)setText:(NSString *)text {
  _text = [text copy];
  _attributed = nil;
  [self _apxChanged];
}
- (NSAttributedString *)attributedText { return _attributed ?: [self _apxText]; }
- (void)setAttributedText:(NSAttributedString *)text {
  _attributed = [text copy];
  _text = nil;
  [self _apxChanged];
}
- (void)setFont:(UIFont *)font {
  _font = font;
  [self _apxChanged];
}
- (void)setColor:(UIColor *)color {
  _color = color;
  [self _apxChanged];
}
- (void)setTextAlignment:(NSTextAlignment)alignment {
  _textAlignment = alignment;
  [self _apxChanged];
}
- (NSAttributedString *)_apxText {
  if (_attributed || !_text) return _attributed;
  NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
  style.alignment = _textAlignment;
  return [[NSAttributedString alloc] initWithString:_text attributes:@{
    NSFontAttributeName : _font ?: [UIFont systemFontOfSize:12],
    NSForegroundColorAttributeName : _color ?: UIColor.blackColor,
    NSParagraphStyleAttributeName : style,
  }];
}
@end

@implementation UIMarkupTextPrintFormatter {
  NSString *_markupText;
  NSAttributedString *_read;
}
- (instancetype)initWithMarkupText:(NSString *)markupText {
  if ((self = [super init])) self.markupText = markupText;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UIMarkupTextPrintFormatter *f = [super copyWithZone:zone];
  f.markupText = _markupText;
  return f;
}
- (NSString *)markupText { return _markupText; }
- (void)setMarkupText:(NSString *)text {
  _markupText = [text copy];
  _read = nil;
  [self _apxChanged];
}
// By the reader of HTML documents that attributed strings have.
- (NSAttributedString *)_apxText {
  if (!_read && _markupText.length)
    _read = [[NSAttributedString alloc] initWithData:[_markupText dataUsingEncoding:NSUTF8StringEncoding]
                                             options:@{NSDocumentTypeDocumentAttribute : NSHTMLTextDocumentType,
                                                       NSCharacterEncodingDocumentAttribute : @(NSUTF8StringEncoding)}
                                  documentAttributes:NULL error:NULL];
  return _read;
}
@end

// A view as it looks, all that can be scrolled to, made smaller where it is wider than the page.
@implementation UIViewPrintFormatter {
  UIView *_view;
}
- (instancetype)_initApx:(UIView *)view {
  if ((self = [super init])) _view = view;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UIViewPrintFormatter *f = [super copyWithZone:zone];
  f->_view = _view;
  return f;
}
- (UIView *)view { return _view; }
- (NSAttributedString *)_apxText { return [_view isKindOfClass:[UITextView class]] ? ((UITextView *)_view).attributedText : nil; }
- (UIView *)_apxDrawn { return [_view isKindOfClass:[WKWebView class]] ? ((WKWebView *)_view).scrollView : _view; }
- (CGSize)_apxSize {
  UIView *v = [self _apxDrawn];
  return [v isKindOfClass:[UIScrollView class]] && ((UIScrollView *)v).contentSize.height > 0 ? ((UIScrollView *)v).contentSize : v.bounds.size;
}
- (CGFloat)_apxScale {
  CGFloat width = [self _apxSize].width;
  return width > 0 ? MIN(1, [self _apxArea:0].size.width / width) : 0;
}
- (NSInteger)pageCount {
  if ([self _apxText]) return [super pageCount];
  CGFloat rest = [self _apxSize].height * [self _apxScale] - [self _apxArea:0].size.height, more = [self _apxArea:1].size.height;
  if ([self _apxScale] <= 0 || !more) return 0;
  return rest <= 0.01 ? 1 : 1 + (NSInteger)ceil((rest - 0.01) / more);
}
- (CGFloat)_apxBefore:(NSInteger)index { return !index ? 0 : [self _apxArea:0].size.height + (index - 1) * [self _apxArea:1].size.height; }
- (CGFloat)_apxHeight:(NSInteger)index {
  if ([self _apxText]) return [super _apxHeight:index];
  return MIN([self _apxArea:index].size.height, [self _apxSize].height * [self _apxScale] - [self _apxBefore:index]);
}
- (void)drawInRect:(CGRect)rect forPageAtIndex:(NSInteger)pageIndex {
  if ([self _apxText]) return [super drawInRect:rect forPageAtIndex:pageIndex];
  UIView *v = [self _apxDrawn];
  CGFloat scale = [self _apxScale];
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  CGContextClipToRect(c, rect);
  CGContextTranslateCTM(c, rect.origin.x, rect.origin.y - [self _apxBefore:pageIndex - self.startPage]);
  CGContextScaleCTM(c, scale, scale);
  // Larger for a moment, so that a list has all its rows; its layer draws from the origin of the bounds.
  CGRect bounds = v.bounds;
  CGSize size = [self _apxSize];
  BOOL scrolls = [v isKindOfClass:[UIScrollView class]] && (size.height > bounds.size.height || size.width > bounds.size.width || bounds.origin.y);
  if (scrolls) {
    v.bounds = (CGRect){CGPointZero, size};
    [v layoutIfNeeded];
  }
  [v.layer renderInContext:c];
  if (scrolls) {
    v.bounds = bounds;
    [v layoutIfNeeded];
  }
  CGContextRestoreGState(c);
}
@end
@implementation UIView (UIPrintFormatter)
- (UIViewPrintFormatter *)viewPrintFormatter { return [[UIViewPrintFormatter alloc] _initApx:self]; }
@end
