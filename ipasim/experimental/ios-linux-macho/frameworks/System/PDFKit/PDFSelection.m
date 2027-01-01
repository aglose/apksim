// Pieces of the text of pages: for each page a set of places in its string
#import "PDFKit_Private.h"

@implementation PDFSelection {
  __weak PDFDocument *_document;
  NSMutableArray<PDFPage *> *_pages;  // by their place in the document
  NSMutableArray<NSMutableIndexSet *> *_places;
}
- (instancetype)initWithDocument:(PDFDocument *)document {
  self = [super init];
  _document = document;
  _pages = [NSMutableArray array];
  _places = [NSMutableArray array];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  PDFSelection *s = [[PDFSelection alloc] initWithDocument:_document];
  [s addSelection:self];
  s.color = _color;
  return s;
}
- (NSUInteger)hash { return _pages.count ^ _places.firstObject.firstIndex << 4 ^ _places.firstObject.count << 24 ^ _pages.firstObject.hash; }
- (BOOL)isEqual:(id)o {
  PDFSelection *s = o;
  return s == self || ([s isKindOfClass:PDFSelection.class] && [s->_pages isEqual:_pages] && [s->_places isEqual:_places]);
}
- (NSString *)description { return [NSString stringWithFormat:@"%@ '%@'", super.description, self.string]; }
- (NSArray<PDFPage *> *)pages { return [_pages copy]; }
- (BOOL)_apxIsEmpty { return !_pages.count; }
- (NSIndexSet *)_apxOn:(PDFPage *)page {
  NSUInteger i = [_pages indexOfObjectIdenticalTo:page];
  return i == NSNotFound ? nil : _places[i];
}
static NSUInteger number_of(PDFDocument *d, PDFPage *p) { return p.document && p.document == d ? [d indexForPage:p] : NSNotFound; }
- (void)_apxAdd:(NSRange)range on:(PDFPage *)page {
  if (!range.length || !page) return;
  NSUInteger i = [_pages indexOfObjectIdenticalTo:page];
  if (i == NSNotFound) {
    NSUInteger n = number_of(_document, page);
    for (i = 0; i < _pages.count && number_of(_document, _pages[i]) <= n; i++) {}
    [_pages insertObject:page atIndex:i];
    [_places insertObject:[NSMutableIndexSet indexSet] atIndex:i];
  }
  [_places[i] addIndexesInRange:range];
}
- (void)addSelection:(PDFSelection *)selection {
  for (NSUInteger i = 0; i < selection->_pages.count; i++) {
    PDFPage *page = selection->_pages[i];
    [selection->_places[i] enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) { [self _apxAdd:r on:page]; }];
  }
}
- (void)addSelections:(NSArray<PDFSelection *> *)selections {
  for (PDFSelection *s in selections) [self addSelection:s];
}
- (NSUInteger)numberOfTextRangesOnPage:(PDFPage *)page {
  __block NSUInteger n = 0;
  [[self _apxOn:page] enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) { n++; }];
  return n;
}
- (NSRange)rangeAtIndex:(NSUInteger)index onPage:(PDFPage *)page {
  __block NSRange found = NSMakeRange(NSNotFound, 0);
  __block NSUInteger n = 0;
  [[self _apxOn:page] enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) {
    if (n++ == index) found = r, *stop = YES;
  }];
  return found;
}
// UNDOCUMENTED: pieces that do not touch are lines of their own
- (NSString *)string {
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < _pages.count; i++) {
    NSString *text = _pages[i]._apxLayout.string;
    [_places[i] enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) {
      if (NSMaxRange(r) <= text.length) [all addObject:[text substringWithRange:r]];
    }];
  }
  return [all componentsJoinedByString:@"\n"];
}
- (NSAttributedString *)attributedString {
  NSMutableAttributedString *all = [NSMutableAttributedString new];
  for (NSUInteger i = 0; i < _pages.count; i++) {
    NSAttributedString *text = _pages[i].attributedString;
    [_places[i] enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) {
      if (NSMaxRange(r) > text.length) return;
      if (all.length) [all appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
      [all appendAttributedString:[text attributedSubstringFromRange:r]];
    }];
  }
  return all;
}
- (CGRect)boundsForPage:(PDFPage *)page {
  __block CGRect all = CGRectNull;
  ApxPDFLayout *text = page._apxLayout;
  [[self _apxOn:page] enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) { all = CGRectUnion(all, [text boundsOf:r]); }];
  return CGRectIsNull(all) ? CGRectZero : all;
}
- (NSArray<PDFSelection *> *)selectionsByLine {
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < _pages.count; i++) {
    for (NSValue *line in _pages[i]._apxLayout.lines) {
      __block PDFSelection *one;
      [_places[i] enumerateRangesInRange:line.rangeValue options:0 usingBlock:^(NSRange r, BOOL *stop) {
        if (!one) one = [[PDFSelection alloc] initWithDocument:self->_document];
        [one _apxAdd:r on:self->_pages[i]];
      }];
      if (one) one.color = _color, [all addObject:one];
    }
  }
  return all;
}
- (void)extendSelectionAtEnd:(NSInteger)succeed {
  PDFPage *page = _pages.lastObject;
  if (!page) return;
  if (succeed < 0) {  // UNDOCUMENTED: shorter, but not away
    NSUInteger last = _places.lastObject.lastIndex, first = _places.lastObject.firstIndex, less = MIN((NSUInteger)-succeed, last - first);
    [_places.lastObject removeIndexesInRange:NSMakeRange(last + 1 - less, less)];
    return;
  }
  NSUInteger at = _places.lastObject.lastIndex + 1, left = (NSUInteger)succeed, n = number_of(_document, page);
  while (left && page) {
    NSUInteger room = page.numberOfCharacters - at, take = MIN(room, left);
    [self _apxAdd:NSMakeRange(at, take) on:page];
    left -= take;
    at = 0;
    page = n != NSNotFound && ++n < _document.pageCount ? [_document pageAtIndex:n] : nil;
  }
}
- (void)extendSelectionAtStart:(NSInteger)precede {
  PDFPage *page = _pages.firstObject;
  if (!page) return;
  if (precede < 0) {
    NSUInteger last = _places[0].lastIndex, first = _places[0].firstIndex;
    [_places[0] removeIndexesInRange:NSMakeRange(first, MIN((NSUInteger)-precede, last - first))];
    return;
  }
  NSUInteger at = _places[0].firstIndex, left = (NSUInteger)precede, n = number_of(_document, page);
  while (left && page) {
    NSUInteger take = MIN(at, left);
    [self _apxAdd:NSMakeRange(at - take, take) on:page];
    left -= take;
    page = n != NSNotFound && n-- > 0 ? [_document pageAtIndex:n] : nil;
    at = page.numberOfCharacters;
  }
}
- (void)extendSelectionForLineBoundaries {
  for (NSUInteger i = 0; i < _pages.count; i++) {
    NSMutableIndexSet *more = [NSMutableIndexSet indexSet];
    for (NSValue *line in _pages[i]._apxLayout.lines) if ([_places[i] intersectsIndexesInRange:line.rangeValue]) [more addIndexesInRange:line.rangeValue];
    [_places[i] addIndexes:more];
  }
}
- (void)drawForPage:(PDFPage *)page active:(BOOL)active { [self drawForPage:page withBox:kPDFDisplayBoxCropBox active:active]; }
// UNDOCUMENTED: the colours, but for the blue of a selection in iOS's text fields, and that it darkens what is there. The context is the one of
// UIKit, turned already, with the box's corner at its origin.
- (void)drawForPage:(PDFPage *)page withBox:(PDFDisplayBox)box active:(BOOL)active {
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (!c) return;
  ApxPDFLayout *text = page._apxLayout;
  CGContextSaveGState(c);
  [page transformContext:c forBox:box];
  CGContextSetBlendMode(c, kCGBlendModeMultiply);
  CGContextSetFillColorWithColor(c, (_color ?: (active ? [UIColor colorWithRed:.7 green:.84 blue:1 alpha:1] : [UIColor colorWithWhite:.86 alpha:1])).CGColor);
  for (NSValue *line in text.lines)
    [[self _apxOn:page] enumerateRangesInRange:line.rangeValue options:0 usingBlock:^(NSRange r, BOOL *stop) {
      CGRect b = [text boundsOf:r];
      if (!CGRectIsNull(b)) CGContextFillRect(c, b);
    }];
  CGContextRestoreGState(c);
}
@end
