// A page: one of a file, a picture or an empty sheet, with other boxes and another turn than the file has, and annotations
#import "PDFKit_Private.h"
#include <math.h>

@implementation PDFPage {
  __weak PDFDocument *_document;
  CGPDFPageRef _ref;
  UIImage *_image;
  NSMutableDictionary<NSString *, NSValue *> *_boxes;  // that were set, by their name in the file
  NSInteger _rotation;
  NSMutableArray<PDFAnnotation *> *_annotations;
  ApxPDFLayout *_layout;
}
- (instancetype)init {
  self = [super init];
  _boxes = [NSMutableDictionary dictionary];
  _displaysAnnotations = YES;
  return self;
}
- (instancetype)initWithImage:(UIImage *)image options:(NSDictionary<PDFPageImageInitializationOption, id> *)options {
  if (!image) return nil;
  self = [super init];
  _boxes = [NSMutableDictionary dictionary];
  _displaysAnnotations = YES;
  CGSize size = image.size;
  id box = options[PDFPageImageInitializationOptionMediaBox];
  CGRect media = [box isKindOfClass:NSValue.class] ? [box CGRectValue] : CGRectMake(0, 0, size.width, size.height);
  // UNDOCUMENTED: a smaller picture is in the middle, as large as it is
  if (CGRectIsEmpty(media)) media = CGRectMake(0, 0, size.width, size.height);
  BOOL larger = [options[PDFPageImageInitializationOptionUpscaleIfSmaller] boolValue];
  double k = size.width > 0 && size.height > 0 ? fmin(media.size.width / size.width, media.size.height / size.height) : 1;
  if (k > 1 && !larger) k = 1;
  CGSize shown = CGSizeMake(size.width * k, size.height * k);
  if (shown.width != media.size.width || shown.height != media.size.height) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
    f.scale = fmax(image.scale, 1 / fmax(k, 1e-6));
    f.opaque = NO;
    image = [[[UIGraphicsImageRenderer alloc] initWithSize:media.size format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
      [image drawInRect:CGRectMake((media.size.width - shown.width) / 2, (media.size.height - shown.height) / 2, shown.width, shown.height)];
    }];
  }
  id quality = options[PDFPageImageInitializationOptionCompressionQuality];
  if (quality) image = [UIImage imageWithData:UIImageJPEGRepresentation(image, [quality doubleValue]) ?: NSData.data] ?: image;
  _image = image;
  _boxes[@"MediaBox"] = [NSValue valueWithCGRect:media];
  self.rotation = [options[PDFPageImageInitializationOptionRotation] integerValue];
  return self;
}
- (instancetype)initWithImage:(UIImage *)image { return [self initWithImage:image options:@{}]; }
- (void)dealloc { CGPDFPageRelease(_ref); }
- (void)_apxAttach:(CGPDFPageRef)ref to:(PDFDocument *)document {
  _document = document;
  if (!ref) return;
  _ref = CGPDFPageRetain(ref);
  _rotation = ((CGPDFPageGetRotationAngle(ref) % 360) + 360) % 360;
}
- (id)copyWithZone:(NSZone *)zone {
  PDFPage *p = [self.class new];
  p->_ref = CGPDFPageRetain(_ref);
  p->_image = _image;
  p->_rotation = _rotation;
  [p->_boxes addEntriesFromDictionary:_boxes];
  p->_displaysAnnotations = _displaysAnnotations;
  p->_annotations = [NSMutableArray array];
  NSMapTable *copies = [NSMapTable strongToStrongObjectsMapTable];
  for (PDFAnnotation *a in self.annotations) {
    PDFAnnotation *b = [a copy];
    [p addAnnotation:b];
    [copies setObject:b forKey:a];
  }
  for (PDFAnnotation *a in copies) if (a.popup) [[copies objectForKey:a] setPopup:[copies objectForKey:a.popup]];
  return p;
}
- (PDFDocument *)document { return _document; }
- (CGPDFPageRef)pageRef { return _ref; }
- (ApxCGPDFDocument *)_apxFile { return _ref ? ((__bridge ApxCGPDFPage *)(void *)_ref)->of : nil; }
- (PDFDict *)_apxDict { return _ref ? ((__bridge ApxCGPDFPage *)(void *)_ref)->dict : NULL; }
- (NSDictionary *)_apxBoxes { return _boxes; }
- (UIImage *)_apxImage { return _image; }
- (NSString *)description { return [NSString stringWithFormat:@"%@ %@", super.description, self.label]; }

// 12.4.2: names for the pages from one on, `2` or `iv` or `A-7`
static NSString *counted(const char *style, NSInteger n) {
  if (!style || n < 1) return @"";
  if (*style == 'D') return [NSString stringWithFormat:@"%ld", (long)n];
  NSMutableString *s = [NSMutableString string];
  if (*style == 'A' || *style == 'a') {
    for (NSInteger i = 0; i <= (n - 1) / 26 && i < 100; i++) [s appendFormat:@"%c", (char)(*style + (n - 1) % 26)];
    return s;
  }
  static const struct { int value; const char *text; } PARTS[] = {{1000, "m"}, {900, "cm"}, {500, "d"}, {400, "cd"}, {100, "c"}, {90, "xc"}, {50, "l"}, {40, "xl"}, {10, "x"}, {9, "ix"}, {5, "v"}, {4, "iv"}, {1, "i"}};
  NSInteger left = MIN(n, 100000);
  for (size_t i = 0; i < sizeof PARTS / sizeof *PARTS; i++) while (left >= PARTS[i].value) [s appendString:@(PARTS[i].text)], left -= PARTS[i].value;
  return *style == 'R' ? s.uppercaseString : s;
}
static void labels(PDFDict *node, NSInteger index, NSInteger *from, PDFDict **found, int depth, int *left) {  // `left`: a node can be the kid of many
  PDFArray *nums = ApxPDFArrayOf(ApxPDFGet(node, "Nums")), *kids = ApxPDFArrayOf(ApxPDFGet(node, "Kids"));
  for (size_t i = 0; nums && i + 1 < nums->count; i += 2) {
    double at = ApxPDFNumber(ApxPDFAt(nums, i), -1);
    if (at >= 0 && at <= index && (NSInteger)at >= *from) *from = (NSInteger)at, *found = ApxPDFDictOf(ApxPDFAt(nums, i + 1));
  }
  for (size_t i = 0; kids && depth < 32 && i < kids->count && --*left > 0; i++) labels(ApxPDFDictOf(ApxPDFAt(kids, i)), index, from, found, depth + 1, left);
}
- (NSString *)label {
  PDFDocument *d = _document;
  NSUInteger i = d ? [d indexForPage:self] : NSNotFound;
  if (i == NSNotFound) return nil;
  // The file's names are for its own pages
  ApxCGPDFPage *page = (__bridge ApxCGPDFPage *)(void *)_ref;
  if (page && page->of == d._apxFile) {
    PDFDict *found = NULL;
    NSInteger from = 0, index = (NSInteger)page->number - 1;
    int left = 100000;
    LOCKED(page->of);
    labels(ApxPDFDictOf(ApxPDFGet((PDFDict *)CGPDFDocumentGetCatalog(d.documentRef), "PageLabels")), index, &from, &found, 0, &left);
    if (found) return [ApxPDFString(ApxPDFGet(found, "P")) ?: @"" stringByAppendingString:counted(ApxPDFNameOf(ApxPDFGet(found, "S")), index - from + (NSInteger)ApxPDFNumber(ApxPDFGet(found, "St"), 1))];
  }
  return [NSString stringWithFormat:@"%lu", (unsigned long)i + 1];
}

static NSString *const BOXES[] = {@"MediaBox", @"CropBox", @"BleedBox", @"TrimBox", @"ArtBox"};
- (CGRect)boundsForBox:(PDFDisplayBox)box {
  if (box < 0 || box > kPDFDisplayBoxArtBox) box = kPDFDisplayBoxMediaBox;
  CGRect media = _boxes[@"MediaBox"] ? _boxes[@"MediaBox"].CGRectValue : _ref ? CGPDFPageGetBoxRect(_ref, kCGPDFMediaBox) : CGRectMake(0, 0, 612, 792);  // UNDOCUMENTED: an empty page is a letter
  if (box == kPDFDisplayBoxMediaBox) return media;
  CGRect r;
  if (_boxes[BOXES[box]]) r = _boxes[BOXES[box]].CGRectValue;
  else {
    // What is not said is the crop box, and that the media box, also where those were set
    ApxCGPDFPage *page = (__bridge ApxCGPDFPage *)(void *)_ref;
    r = page ? ApxPDFRect(box == kPDFDisplayBoxCropBox ? ApxPDFInherited(page, "CropBox") : ApxPDFGet(page->dict, BOXES[box].UTF8String)) : CGRectNull;
    if (CGRectIsNull(r) || CGRectIsEmpty(r)) r = box == kPDFDisplayBoxCropBox ? media : [self boundsForBox:kPDFDisplayBoxCropBox];
  }
  CGRect both = CGRectIntersection(r, media);
  return CGRectIsEmpty(both) ? media : both;
}
- (void)setBounds:(CGRect)bounds forBox:(PDFDisplayBox)box {
  if (box < 0 || box > kPDFDisplayBoxArtBox) [NSException raise:NSRangeException format:@"-[PDFPage setBounds:forBox:]: no box %ld", (long)box];
  if (CGRectEqualToRect(bounds, CGRectZero)) {
    if (box != kPDFDisplayBoxMediaBox) _boxes[BOXES[box]] = [NSValue valueWithCGRect:[self boundsForBox:box == kPDFDisplayBoxCropBox ? kPDFDisplayBoxMediaBox : kPDFDisplayBoxCropBox]];
  } else _boxes[BOXES[box]] = [NSValue valueWithCGRect:CGRectStandardize(bounds)];
}
- (NSInteger)rotation { return _rotation; }
- (void)setRotation:(NSInteger)rotation {
  if (rotation % 90) [NSException raise:NSInvalidArgumentException format:@"-[PDFPage setRotation:]: %ld is no multiple of 90", (long)rotation];
  _rotation = (rotation % 360 + 360) % 360;
}
- (CGSize)_apxSizeForBox:(PDFDisplayBox)box {
  CGSize s = [self boundsForBox:box].size;
  return _rotation % 180 ? CGSizeMake(s.height, s.width) : s;
}
- (CGAffineTransform)transformForBox:(PDFDisplayBox)box {
  CGRect r = [self boundsForBox:box];
  CGAffineTransform t = CGAffineTransformMakeTranslation(-r.origin.x, -r.origin.y);
  CGFloat w = r.size.width, h = r.size.height;
  switch (_rotation) {  // clockwise
    case 90: return CGAffineTransformConcat(t, CGAffineTransformMake(0, -1, 1, 0, 0, w));
    case 180: return CGAffineTransformConcat(t, CGAffineTransformMake(-1, 0, 0, -1, w, h));
    case 270: return CGAffineTransformConcat(t, CGAffineTransformMake(0, 1, -1, 0, h, 0));
    default: return t;
  }
}
- (void)transformContext:(CGContextRef)context forBox:(PDFDisplayBox)box { CGContextConcatCTM(context, [self transformForBox:box]); }
- (void)_apxDrawPlain:(CGContextRef)c {
  if (_ref) {
    // It is cut at the file's crop box there, which here may be another by now
    pthread_mutex_t *lock = &((__bridge ApxCGPDFPage *)(void *)_ref)->of->lock;
    pthread_mutex_lock(lock);
    if (_boxes.count) ApxPDFDrawWhole(c, (__bridge ApxCGPDFPage *)(void *)_ref);
    else CGContextDrawPDFPage(c, _ref);
    pthread_mutex_unlock(lock);
  } else if (_image) {
    CGRect r = [self boundsForBox:kPDFDisplayBoxMediaBox];
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, r.origin.x, CGRectGetMaxY(r));
    CGContextScaleCTM(c, 1, -1);
    UIGraphicsPushContext(c);
    [_image drawInRect:CGRectMake(0, 0, r.size.width, r.size.height)];
    UIGraphicsPopContext();
    CGContextRestoreGState(c);
  }
}
- (void)drawWithBox:(PDFDisplayBox)box toContext:(CGContextRef)context {
  if (!context) return;
  CGContextSaveGState(context);
  [self transformContext:context forBox:box];
  CGContextClipToRect(context, [self boundsForBox:box]);
  [self _apxDrawPlain:context];
  if (_displaysAnnotations) {
    for (PDFAnnotation *a in self.annotations) {
      if (!a.shouldDisplay) continue;
      CGContextSaveGState(context);
      [a drawWithBox:box inContext:context];
      CGContextRestoreGState(context);
    }
  }
  CGContextRestoreGState(context);
}
- (UIImage *)thumbnailOfSize:(CGSize)size forBox:(PDFDisplayBox)box {
  CGSize whole = [self _apxSizeForBox:box];
  double k = fmin(size.width / fmax(whole.width, 1e-6), size.height / fmax(whole.height, 1e-6));
  if (!(k > 0) || !isfinite(k)) return [UIImage new];
  CGSize fits = CGSizeMake(fmax(1, round(whole.width * k)), fmax(1, round(whole.height * k)));
  return [[[UIGraphicsImageRenderer alloc] initWithSize:fits] imageWithActions:^(UIGraphicsImageRendererContext *context) {
    CGContextRef c = context.CGContext;
    [UIColor.whiteColor setFill];
    UIRectFill(CGRectMake(0, 0, fits.width, fits.height));
    CGContextTranslateCTM(c, 0, fits.height);
    CGContextScaleCTM(c, fits.width / whole.width, -fits.height / whole.height);
    [self drawWithBox:box toContext:c];
  }];
}

// ---- Annotations ----
- (NSArray<PDFAnnotation *> *)_apxLoadedAnnotations { return _annotations; }
- (NSArray<PDFAnnotation *> *)annotations {
  LOCKED(self._apxFile);
  if (!_annotations) {
    _annotations = [NSMutableArray array];
    PDFDocument *d = _document;
    PDFArray *all = ApxPDFArrayOf(ApxPDFGet(self._apxDict, "Annots"));
    NSMutableDictionary<NSValue *, PDFAnnotation *> *by = [NSMutableDictionary dictionary];
    for (size_t i = 0; all && i < all->count; i++) {
      PDFDict *dict = ApxPDFDictOf(ApxPDFAt(all, i));
      NSString *type = ApxPDFSlashed(ApxPDFGet(dict, "Subtype"));
      if (!type || by[[NSValue valueWithPointer:dict]]) continue;
      Class c = [d.delegate respondsToSelector:@selector(classForAnnotationType:)] ? [d.delegate classForAnnotationType:[type substringFromIndex:1]] : nil;
      if (![c isSubclassOfClass:PDFAnnotation.class]) c = PDFAnnotation.class;
      PDFAnnotation *a = [[c alloc] initWithBounds:ApxPDFRect(ApxPDFGet(dict, "Rect")) forType:type withProperties:nil];
      if (!a) continue;
      by[[NSValue valueWithPointer:dict]] = a;
      a.page = self;
      [a _apxLoad:dict document:d page:self];
      [_annotations addObject:a];
    }
    for (size_t i = 0; all && i < all->count; i++) {
      PDFDict *dict = ApxPDFDictOf(ApxPDFAt(all, i)), *popup = ApxPDFDictOf(ApxPDFGet(dict, "Popup"));
      PDFAnnotation *a = by[[NSValue valueWithPointer:dict]], *p = by[[NSValue valueWithPointer:popup]];
      if (a && p && !a.popup && [p.type isEqual:@"Popup"] && ![a.type isEqual:@"Popup"]) a.popup = p;
    }
  }
  return [_annotations copy];
}
- (void)addAnnotation:(PDFAnnotation *)annotation {
  if (!annotation) return;
  (void)self.annotations;
  if ([_annotations containsObject:annotation]) return;
  [annotation.page removeAnnotation:annotation];
  [_annotations addObject:annotation];
  annotation.page = self;
  [NSNotificationCenter.defaultCenter postNotificationName:@"_ApxPDFPageAnnotations" object:self];
}
- (void)removeAnnotation:(PDFAnnotation *)annotation {
  (void)self.annotations;
  if (![_annotations containsObject:annotation]) return;
  [_annotations removeObjectIdenticalTo:annotation];
  annotation.page = nil;
  [NSNotificationCenter.defaultCenter postNotificationName:@"_ApxPDFPageAnnotations" object:self];
}
- (PDFAnnotation *)annotationAtPoint:(CGPoint)point {
  for (PDFAnnotation *a in self.annotations.reverseObjectEnumerator)
    if (a.shouldDisplay && ![a.type isEqual:@"Popup"] && CGRectContainsPoint(a.bounds, point)) return a;
  return nil;
}

// ---- Text ----
- (ApxPDFLayout *)_apxLayout {
  LOCKED(self._apxFile);
  if (!_layout) _layout = [[ApxPDFLayout alloc] initWithPage:_ref];
  return _layout;
}
- (NSString *)string { return [self._apxLayout.string copy]; }
- (NSUInteger)numberOfCharacters { return self._apxLayout.string.length; }
- (NSAttributedString *)attributedString {
  // UNDOCUMENTED, and a limit: the size is the page's, the font is the system's, for the file's own is not one that UIFont has
  ApxPDFLayout *text = self._apxLayout;
  NSMutableAttributedString *all = [[NSMutableAttributedString alloc] initWithString:text.string];
  for (NSUInteger i = 0, j; i < text.string.length; i = j) {
    CGFloat size = [text sizeAt:i];
    for (j = i + 1; j < text.string.length && fabs([text sizeAt:j] - size) < .01; j++) {}
    [all addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:size] range:NSMakeRange(i, j - i)];
  }
  return all;
}
- (CGRect)characterBoundsAtIndex:(NSInteger)index { return index >= 0 && (NSUInteger)index < self.numberOfCharacters ? [self._apxLayout boundsAt:(NSUInteger)index] : CGRectZero; }
- (NSInteger)characterIndexAtPoint:(CGPoint)point { return [self._apxLayout indexAt:point]; }
- (PDFSelection *)_apxSelect:(NSRange)range {
  if (!range.length) return nil;
  PDFSelection *s = [[PDFSelection alloc] initWithDocument:(PDFDocument *_Nonnull)_document];
  [s _apxAdd:range on:self];
  return s;
}
- (PDFSelection *)selectionForRange:(NSRange)range {
  if (!range.length || NSMaxRange(range) > self.numberOfCharacters || range.location > self.numberOfCharacters)
    [NSException raise:NSRangeException format:@"-[PDFPage selectionForRange:]: %@ of %lu", NSStringFromRange(range), (unsigned long)self.numberOfCharacters];
  return [self _apxSelect:range];
}
- (PDFSelection *)selectionForRect:(CGRect)rect {
  ApxPDFLayout *text = self._apxLayout;
  PDFSelection *s = [[PDFSelection alloc] initWithDocument:(PDFDocument *_Nonnull)_document];
  for (NSUInteger i = 0; i < text.string.length; i++) {
    CGRect r = [text boundsAt:i];
    if ([text.string characterAtIndex:i] != '\n' && CGRectContainsPoint(rect, CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)))) [s _apxAdd:NSMakeRange(i, 1) on:self];
  }
  return s._apxIsEmpty ? nil : s;
}
- (PDFSelection *)selectionForWordAtPoint:(CGPoint)point {
  NSInteger i = [self characterIndexAtPoint:point];
  if (i < 0) return nil;
  __block NSRange word = NSMakeRange(0, 0);
  NSString *s = self._apxLayout.string;
  [s enumerateSubstringsInRange:[self._apxLayout lineAt:(NSUInteger)i] options:NSStringEnumerationByWords usingBlock:^(NSString *w, NSRange r, NSRange e, BOOL *stop) {
    if (NSLocationInRange((NSUInteger)i, r)) word = r, *stop = YES;
  }];
  return [self _apxSelect:word];
}
- (PDFSelection *)selectionForLineAtPoint:(CGPoint)point {
  NSInteger i = [self characterIndexAtPoint:point];
  return i < 0 ? nil : [self _apxSelect:[self._apxLayout lineAt:(NSUInteger)i]];
}
- (PDFSelection *)selectionFromPoint:(CGPoint)a toPoint:(CGPoint)b {
  NSUInteger i = [self._apxLayout placeNear:a], j = [self._apxLayout placeNear:b];
  return [self _apxSelect:NSMakeRange(MIN(i, j), MAX(i, j) - MIN(i, j))];
}
- (NSData *)dataRepresentation { return ApxPDFDocumentData(nil, @[ self ], nil); }
@end
