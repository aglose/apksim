// A document as a file again: pages of files come with all that they lead to, new ones are drawn, and what the app has changed is said anew.
#import "PDFKit_Private.h"

static NSData *drawn(CGRect box, void (^draw)(CGContextRef c)) {  // a file of one page
  NSMutableData *data = [NSMutableData data];
  CGDataConsumerRef to = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
  CGContextRef c = CGPDFContextCreate(to, &box, NULL);
  CGDataConsumerRelease(to);
  if (!c) return nil;
  CGPDFContextBeginPage(c, NULL);
  draw(c);
  CGPDFContextEndPage(c);
  CGPDFContextClose(c);
  CGContextRelease(c);
  return data;
}
static ApxCGPDFDocument *read_again(NSData *data) {
  CGDataProviderRef from = data ? CGDataProviderCreateWithCFData((__bridge CFDataRef)data) : NULL;
  ApxCGPDFDocument *d = from ? CFBridgingRelease(CGPDFDocumentCreateWithProvider(from)) : nil;
  CGDataProviderRelease(from);
  return d;
}
static NSData *contents_of(ApxCGPDFPage *page) {
  const PDFObject *o = ApxPDFGet(page->dict, "Contents");
  PDFArray *all = ApxPDFArrayOf(o);
  NSMutableData *data = [NSMutableData data];
  for (size_t i = 0; i < (all ? all->count : 1); i++) {
    PDFStream *s = ApxPDFStreamOf(all ? ApxPDFAt(all, i) : o);
    CGPDFDataFormat format;
    if (s) [data appendData:ApxPDFData(s, &format) ?: NSData.data], [data appendBytes:"\n" length:1];
  }
  return data;
}
// 12.5.5: a look, which is a drawing of its own, of the size of `r`
static int form(ApxPDFMaker *m, CGRect r, void (^draw)(CGContextRef c)) {
  CGRect box = CGRectMake(0, 0, fmax(r.size.width, 1), fmax(r.size.height, 1));
  ApxCGPDFDocument *d = read_again(drawn(box, ^(CGContextRef c) {
    CGContextTranslateCTM(c, -r.origin.x, -r.origin.y);
    draw(c);
  }));
  CGPDFPageRef page = d ? CGPDFDocumentGetPage((__bridge CGPDFDocumentRef)d, 1) : NULL;
  NSMutableDictionary *e = [@{@"Type" : [ApxPDFWord word:@"XObject"], @"Subtype" : [ApxPDFWord word:@"Form"], @"BBox" : ApxPDFRectValue(box)} mutableCopy];
  if (!page) return [m add:[ApxPDFBody body:NSData.data entries:e]];
  ApxCGPDFPage *p = (__bridge ApxCGPDFPage *)(void *)page;
  e[@"Resources"] = [ApxPDFPart part:ApxPDFInherited(p, "Resources") of:d];
  return [m add:[ApxPDFBody body:contents_of(p) entries:e]];
}
static BOOL draws_itself(PDFAnnotation *a) {  // a class of the app's
  static IMP own;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ own = [PDFAnnotation instanceMethodForSelector:@selector(drawWithBox:inContext:)]; });
  return [a methodForSelector:@selector(drawWithBox:inContext:)] != own;
}
// Highlight darkens what is below it: only the form as a whole can say so
static int marks(ApxPDFMaker *m, PDFAnnotation *a) {
  CGRect b = a.bounds;
  NSArray *n = ApxPDFNumbersOf(a.color);
  NSMutableString *s = [NSMutableString stringWithString:@"/G gs\n"];
  if (n.count == 3) [s appendFormat:@"%.4f %.4f %.4f rg\n", [n[0] doubleValue], [n[1] doubleValue], [n[2] doubleValue]];
  NSArray<NSValue *> *q = a.quadrilateralPoints;
  if (q.count < 4) [s appendFormat:@"0 0 %.3f %.3f re f\n", b.size.width, b.size.height];
  for (NSUInteger i = 0; i + 3 < q.count; i += 4) {
    CGPoint ul = q[i].CGPointValue, ur = q[i + 1].CGPointValue, ll = q[i + 2].CGPointValue, lr = q[i + 3].CGPointValue;
    [s appendFormat:@"%.3f %.3f m %.3f %.3f l %.3f %.3f l %.3f %.3f l h f\n", ul.x, ul.y, ur.x, ur.y, lr.x, lr.y, ll.x, ll.y];
  }
  CGFloat red, green, blue, alpha = 1;
  [a.color getRed:&red green:&green blue:&blue alpha:&alpha];
  return [m add:[ApxPDFBody body:[s dataUsingEncoding:NSASCIIStringEncoding]
                         entries:@{
                           @"Type" : [ApxPDFWord word:@"XObject"], @"Subtype" : [ApxPDFWord word:@"Form"], @"BBox" : ApxPDFRectValue(CGRectMake(0, 0, b.size.width, b.size.height)),
                           @"Group" : @{@"S" : [ApxPDFWord word:@"Transparency"]},
                           @"Resources" : @{@"ExtGState" : @{@"G" : @{@"Type" : [ApxPDFWord word:@"ExtGState"], @"BM" : [ApxPDFWord word:@"Multiply"], @"ca" : @(alpha)}}}
                         }]];
}
static NSDictionary *look(ApxPDFMaker *m, PDFAnnotation *a) {  // /AP
  BOOL own = draws_itself(a);
  void (^draw)(CGContextRef) = ^(CGContextRef c) { [a drawWithBox:kPDFDisplayBoxMediaBox inContext:c]; };
  if ([a.type isEqual:@"Highlight"] && !own) return @{@"N" : [ApxPDFLink to:marks(m, a)]};
  PDFWidgetControlType control = [a.type isEqual:@"Widget"] ? a.widgetControlType : kPDFWidgetUnknownControl;
  if (control != kPDFWidgetRadioButtonControl && control != kPDFWidgetCheckBoxControl) return @{@"N" : [ApxPDFLink to:form(m, a.bounds, draw)]};
  // One for each state
  PDFAnnotation *twin = [a copy];
  NSMutableDictionary *states = [NSMutableDictionary dictionary];
  for (int on = 0; on < 2; on++) {
    twin.buttonWidgetState = on ? kPDFWidgetOnState : kPDFWidgetOffState;
    [twin _apxTouch];
    states[on ? a.buttonWidgetStateString : @"Off"] = [ApxPDFLink to:form(m, a.bounds, ^(CGContextRef c) { [twin drawWithBox:kPDFDisplayBoxMediaBox inContext:c]; })];
  }
  return @{@"N" : states};
}

// ---- The form (12.7) ----
@interface ApxPDFField : NSObject { @public NSString *name; int number; NSMutableArray<PDFAnnotation *> *widgets; NSMutableArray<NSNumber *> *numbers; NSMutableDictionary<NSString *, ApxPDFField *> *below; NSMutableArray<ApxPDFField *> *order; } @end
@implementation ApxPDFField
- (instancetype)init {
  self = [super init];
  widgets = [NSMutableArray array];
  numbers = [NSMutableArray array];
  below = [NSMutableDictionary dictionary];
  order = [NSMutableArray array];
  return self;
}
- (ApxPDFField *)at:(NSString *)part {
  ApxPDFField *f = below[part];
  if (!f) {
    f = below[part] = [ApxPDFField new];
    f->name = part;
    [order addObject:f];
  }
  return f;
}
@end
static NSArray<NSString *> *parts_of(NSString *name) {  // a file can have a name of nothing but dots
  NSArray *all = [name componentsSeparatedByString:@"."];
  return all.count <= 64 ? all : [[all subarrayWithRange:NSMakeRange(0, 63)] arrayByAddingObject:[[all subarrayWithRange:NSMakeRange(63, all.count - 63)] componentsJoinedByString:@"."]];
}
static void put_field(ApxPDFMaker *m, ApxPDFField *f, int parent, NSDictionary<NSNumber *, NSMutableDictionary *> *widgets) {  // its number is there already
  PDFAnnotation *first = f->widgets.firstObject;
  for (PDFAnnotation *w in f->widgets) if (w._apxHasNewValue) { first = w; break; }
  NSMutableDictionary *d = first ? [[first _apxFieldValues] mutableCopy] : [NSMutableDictionary dictionary];
  if (f->name) d[@"T"] = f->name;
  if (parent) d[@"Parent"] = [ApxPDFLink to:parent];
  if ([first.widgetFieldType isEqual:PDFAnnotationWidgetSubtypeButton] && first.widgetControlType != kPDFWidgetPushButtonControl) {
    // One value for all of them: of that which is on
    NSString *on;
    for (PDFAnnotation *w in f->widgets) if (w.buttonWidgetState == kPDFWidgetOnState) on = w.buttonWidgetStateString;
    d[@"V"] = [ApxPDFWord word:on ?: @"Off"];
  }
  if (f->widgets.count == 1 && !f->order.count) {  // both in one
    NSMutableDictionary *w = widgets[f->numbers[0]];
    [w addEntriesFromDictionary:d];
    return;
  }
  NSMutableArray *kids = [NSMutableArray array];
  for (NSNumber *n in f->numbers) {
    widgets[n][@"Parent"] = [ApxPDFLink to:f->number];
    [kids addObject:[ApxPDFLink to:n.intValue]];
  }
  for (ApxPDFField *b in f->order) {
    b->number = b->widgets.count == 1 && !b->order.count ? b->numbers[0].intValue : [m reserve];
    put_field(m, b, f->number, widgets);
    [kids addObject:[ApxPDFLink to:b->number]];
  }
  d[@"Kids"] = kids;
  [m set:f->number to:d];
}

// ---- The outline (12.3.3) ----
static NSUInteger put_lines(ApxPDFMaker *m, PDFOutline *of, int number, NSMapTable *pages, NSMutableDictionary *into, int depth) {  // how many are seen when it is open
  NSUInteger n = depth < 64 ? of.numberOfChildren : 0, seen = n;
  if (!n) return 0;
  NSMutableArray<NSNumber *> *numbers = [NSMutableArray array];
  for (NSUInteger i = 0; i < n; i++) [numbers addObject:@([m reserve])];
  for (NSUInteger i = 0; i < n; i++) {
    PDFOutline *o = [of childAtIndex:i];
    NSMutableDictionary *d = [@{@"Title" : o.label ?: @"", @"Parent" : [ApxPDFLink to:number]} mutableCopy];
    if (i) d[@"Prev"] = [ApxPDFLink to:numbers[i - 1].intValue];
    if (i + 1 < n) d[@"Next"] = [ApxPDFLink to:numbers[i + 1].intValue];
    NSArray *to = [o.destination _apxValueWithPages:pages];
    if (to) d[@"Dest"] = to;
    else d[@"A"] = [o.action _apxValueWithPages:pages];
    NSUInteger inside = put_lines(m, o, numbers[i].intValue, pages, d, depth + 1);
    if (inside) d[@"Count"] = @(o.isOpen ? (NSInteger)inside : -(NSInteger)inside);
    if (o.isOpen) seen += inside;
    [m set:numbers[i].intValue to:d];
  }
  into[@"First"] = [ApxPDFLink to:numbers.firstObject.intValue];
  into[@"Last"] = [ApxPDFLink to:numbers.lastObject.intValue];
  return seen;
}

// ---- All of it ----
static NSString *words(id v) { return [v isKindOfClass:NSString.class] && [v length] ? v : nil; }
static NSDate *date(id v) { return [v isKindOfClass:NSDate.class] ? v : nil; }
static NSData *date_bytes(NSDate *d) {
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  f.dateFormat = @"'D:'yyyyMMddHHmmss'Z'";
  return [[f stringFromDate:d] dataUsingEncoding:NSASCIIStringEncoding];
}
static NSDictionary *info_of(PDFDocument *document) {
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  [document.documentAttributes enumerateKeysAndObjectsUsingBlock:^(id key, id v, BOOL *stop) {
    if (![key isKindOfClass:NSString.class]) return;
    if ([key isEqual:PDFDocumentKeywordsAttribute]) {
      NSArray *words = [v isKindOfClass:NSArray.class] ? v : @[ v ];
      info[@"Keywords"] = [words componentsJoinedByString:@", "];
    } else if (date(v)) info[key] = date_bytes(v);
    else if ([v isKindOfClass:NSString.class] || [v isKindOfClass:NSNumber.class]) info[key] = v;
  }];
  return info;
}
// UNDOCUMENTED: how good the JPEG is, and what is enough for a screen: two pixels for each point of the longest side of a page (`most`; 0 leaves the size).
static NSData *smaller(CGImageRef image, BOOL isJPEG, CGFloat most, size_t *width, size_t *height) {
  size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  CGFloat by = most ? most / MAX(w, h) : 1;
  if (by >= 1 && isJPEG) return nil;
  UIImage *made = nil;
  if (by < 1) {
    w = MAX((size_t)lround(w * by), 1), h = MAX((size_t)lround(h * by), 1);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!c) return nil;
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
    CGImageRef small = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    if (small) made = [UIImage imageWithCGImage:small];
    CGImageRelease(small);
  } else made = [UIImage imageWithCGImage:image];
  *width = w, *height = h;
  return made ? UIImageJPEGRepresentation(made, 0.75) : nil;
}
NSData *ApxPDFDocumentData(PDFDocument *document, NSArray<PDFPage *> *pages, NSDictionary *options) {
  NSString *user = words(options[PDFDocumentUserPasswordOption]), *owner = words(options[PDFDocumentOwnerPasswordOption]);
  int may = -4;
  id access = options[PDFDocumentAccessPermissionsOption];
  if ([access isKindOfClass:NSNumber.class]) {  // table 22
    NSUInteger a = [access unsignedIntegerValue];
    static const struct { NSUInteger option; int bit; } BITS[] = {{PDFAllowsLowQualityPrinting | PDFAllowsHighQualityPrinting, 3}, {PDFAllowsDocumentChanges, 4}, {PDFAllowsContentCopying, 5}, {PDFAllowsCommenting, 6}, {PDFAllowsFormFieldEntry, 9}, {PDFAllowsContentAccessibility, 10}, {PDFAllowsDocumentAssembly, 11}, {PDFAllowsHighQualityPrinting, 12}};
    for (size_t i = 0; i < sizeof BITS / sizeof *BITS; i++) if (!(a & BITS[i].option)) may &= ~(1 << (BITS[i].bit - 1));
  }
  if ([options[PDFDocumentSaveTextFromOCROption] boolValue]) apx_gap("PDFKit: text read from the pictures of a document");
  BOOL burn = [options[PDFDocumentBurnInAnnotationsOption] boolValue];
  // Without an owner's password the user's is the owner's too (7.6.3.3)
  ApxPDFMaker *m = [[ApxPDFMaker alloc] initWithOwner:owner ?: user user:user permissions:may];
  BOOL forScreen = [options[PDFDocumentOptimizeImagesForScreenOption] boolValue];
  if (forScreen || [options[PDFDocumentSaveImagesAsJPEGOption] boolValue]) {
    CGFloat side = 0;
    for (PDFPage *p in pages) {
      CGSize size = [p boundsForBox:kPDFDisplayBoxMediaBox].size;
      side = MAX(side, MAX(size.width, size.height));
    }
    CGFloat most = forScreen ? MIN(MAX(side * 2, 256), 8192) : 0;
    [m packPictures:^(CGImageRef image, bool isJPEG, size_t *w, size_t *h) { return smaller(image, isJPEG, most, w, h); }];
  }
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;

  int root = [m reserve], tree = [m reserve];
  NSMapTable *numbers = [NSMapTable strongToStrongObjectsMapTable];
  NSMutableArray<NSNumber *> *places = [NSMutableArray array];
  NSMutableSet *drawnAnew = [NSMutableSet set];
  NSMutableArray *kids = [NSMutableArray array];
  for (PDFPage *p in pages) {
    int n = [m reserve];
    [places addObject:@(n)];
    [kids addObject:[ApxPDFLink to:n]];
    if ([numbers objectForKey:p]) continue;
    [numbers setObject:@(n) forKey:p];
    if (p._apxDict) [m page:p._apxDict is:n];
  }
  // Numbers of all annotations first, as they lead to one another
  NSMapTable<PDFAnnotation *, NSNumber *> *notes = [NSMapTable strongToStrongObjectsMapTable];
  if (!burn)
    for (PDFPage *p in pages)
      for (PDFAnnotation *a in p.annotations) {
        if ([notes objectForKey:a]) continue;
        int n = [m reserve];
        [notes setObject:@(n) forKey:a];
      }
  ApxPDFField *form = [ApxPDFField new];
  NSMutableDictionary<NSNumber *, NSMutableDictionary *> *widgets = [NSMutableDictionary dictionary];
  NSMutableSet *fonts = [NSMutableSet set];
  ApxCGPDFDocument *file = document._apxFile;

  for (NSUInteger i = 0; i < pages.count; i++) {
    @autoreleasepool {
      PDFPage *p = pages[i];
      NSDictionary *which = @{PDFDocumentPageIndexKey : @(i)};
      if (document) [center postNotificationName:PDFDocumentDidBeginPageWriteNotification object:document userInfo:which];
      CGRect media = [p boundsForBox:kPDFDisplayBoxMediaBox];
      NSMutableDictionary *d = [@{@"Type" : [ApxPDFWord word:@"Page"], @"Parent" : [ApxPDFLink to:tree], @"MediaBox" : ApxPDFRectValue(media), @"Rotate" : @(p.rotation)} mutableCopy];
      ApxCGPDFPage *ref = (__bridge ApxCGPDFPage *)(void *)p.pageRef;
      static IMP plain;
      static dispatch_once_t once;
      dispatch_once(&once, ^{ plain = [PDFPage instanceMethodForSelector:@selector(drawWithBox:toContext:)]; });
      if (ref) {
        ApxCGPDFDocument *of = ref->of;
        pthread_mutex_lock(&of->lock);
        for (size_t k = 0; k < ref->dict->count; k++) {
          NSString *key = [NSString stringWithUTF8String:ref->dict->keys[k]];
          if (!key || d[key] || [@[ @"Annots", @"CropBox", @"BleedBox", @"TrimBox", @"ArtBox", @"B", @"StructParents", @"Tabs" ] containsObject:key]) continue;
          d[key] = [ApxPDFPart part:&ref->dict->at[k] of:of];
        }
        d[@"Resources"] = [ApxPDFPart part:ApxPDFInherited(ref, "Resources") of:of];
        pthread_mutex_unlock(&of->lock);
      }
      // What a class of the app's draws on the page is drawn with it when annotations are to stay
      BOOL own = [p methodForSelector:@selector(drawWithBox:toContext:)] != plain;
      if (!ref || own || burn) {
        NSData *sheet = drawn(CGRectMake(0, 0, media.size.width, media.size.height), ^(CGContextRef c) {
          CGContextTranslateCTM(c, -media.origin.x, -media.origin.y);
          if (own) {
            // It draws as the page is seen
            CGContextConcatCTM(c, CGAffineTransformInvert([p transformForBox:kPDFDisplayBoxMediaBox]));
            BOOL shows = p.displaysAnnotations;
            p.displaysAnnotations = burn;
            [p drawWithBox:kPDFDisplayBoxMediaBox toContext:c];
            p.displaysAnnotations = shows;
            return;
          }
          [p _apxDrawPlain:c];
          if (burn)
            for (PDFAnnotation *a in p.annotations) {
              if (!a.shouldDisplay) continue;
              CGContextSaveGState(c);
              [a drawWithBox:kPDFDisplayBoxMediaBox inContext:c];
              CGContextRestoreGState(c);
            }
        });
        ApxCGPDFDocument *s = read_again(sheet);
        CGPDFPageRef one = s ? CGPDFDocumentGetPage((__bridge CGPDFDocumentRef)s, 1) : NULL;
        if (one) {
          ApxCGPDFPage *q = (__bridge ApxCGPDFPage *)(void *)one;
          NSMutableData *all = [[[NSString stringWithFormat:@"q 1 0 0 1 %.4f %.4f cm\n", media.origin.x, media.origin.y] dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
          [all appendData:contents_of(q)];
          [all appendBytes:"Q\n" length:2];
          d[@"Contents"] = [ApxPDFLink to:[m add:[ApxPDFBody body:all entries:@{}]]];
          d[@"Resources"] = [ApxPDFPart part:ApxPDFInherited(q, "Resources") of:s];
          const PDFObject *group = ApxPDFGet(q->dict, "Group");
          if (group->type != kCGPDFObjectTypeNull) d[@"Group"] = [ApxPDFPart part:group of:s];
        }
      }
      CGRect crop = [p boundsForBox:kPDFDisplayBoxCropBox];
      if (!CGRectEqualToRect(crop, media)) d[@"CropBox"] = ApxPDFRectValue(crop);
      NSString *names[] = {@"BleedBox", @"TrimBox", @"ArtBox"};
      for (int k = 0; k < 3; k++) {
        CGRect r = [p boundsForBox:kPDFDisplayBoxBleedBox + k];
        if (!CGRectEqualToRect(r, crop)) d[names[k]] = ApxPDFRectValue(r);
      }
      NSMutableArray *annots = [NSMutableArray array];
      for (PDFAnnotation *a in burn ? @[] : p.annotations) {
        NSNumber *n = [notes objectForKey:a];
        [annots addObject:[ApxPDFLink to:n.intValue]];
        if ([drawnAnew containsObject:a]) continue;  // the same page twice
        [drawnAnew addObject:a];
        NSMutableDictionary *w = [[a _apxOwnValues] mutableCopy];
        w[@"P"] = [ApxPDFLink to:places[i].intValue];
        NSNumber *popup = a.popup ? [notes objectForKey:a.popup] : nil;
        if (popup) w[@"Popup"] = [ApxPDFLink to:popup.intValue];
        if ([a.type isEqual:@"Popup"])
          for (PDFAnnotation *b in p.annotations) if (b.popup == a) w[@"Parent"] = [ApxPDFLink to:[notes objectForKey:b].intValue];
        NSDictionary *does = [a.action _apxValueWithPages:numbers];
        if (does) w[@"A"] = does;
        else if (a.destination) w[@"Dest"] = [a.destination _apxValueWithPages:numbers];
        if ([a _apxNeedsLook] || draws_itself(a)) {
          if (![@[ @"Link", @"Popup" ] containsObject:a.type] || draws_itself(a)) w[@"AP"] = look(m, a);
        } else w[@"AP"] = [a valueForAnnotationKey:(PDFAnnotationKey) @"/ApxLook"];
        if ([a.type isEqual:@"Widget"]) {
          if (!w[@"AS"] && [a.widgetFieldType isEqual:PDFAnnotationWidgetSubtypeButton] && a.widgetControlType != kPDFWidgetPushButtonControl) w[@"AS"] = [ApxPDFWord word:a.buttonWidgetState == kPDFWidgetOnState ? a.buttonWidgetStateString : @"Off"];
          widgets[n] = w;
          ApxPDFField *f = form;
          for (NSString *part in a.fieldName.length ? parts_of(a.fieldName) : @[ [NSString stringWithFormat:@"\n%@", n] ]) f = [f at:part];
          if ([f->name hasPrefix:@"\n"]) f->name = nil;
          [f->widgets addObject:a];
          [f->numbers addObject:n];
          if (![a.widgetFieldType isEqual:PDFAnnotationWidgetSubtypeSignature] && a.font) [fonts addObject:a.font.fontName];
        } else [m set:n.intValue to:w];
      }
      if (annots.count) d[@"Annots"] = annots;
      [m set:places[i].intValue to:d];
      if (document) [center postNotificationName:PDFDocumentDidEndPageWriteNotification object:document userInfo:which];
    }
  }
  // From here on the parsers of all the files are read, and always locked in the same order
  NSMutableSet<ApxCGPDFDocument *> *files = [NSMutableSet set];
  if (file) [files addObject:file];
  for (PDFPage *p in pages) {
    if (p._apxFile) [files addObject:p._apxFile];
    for (PDFAnnotation *a in p.annotations) if (a._apxFile) [files addObject:a._apxFile];
  }
  NSArray<ApxCGPDFDocument *> *inOrder = [files.allObjects sortedArrayUsingComparator:^NSComparisonResult(id a, id b) { return (uintptr_t)a < (uintptr_t)b ? NSOrderedAscending : NSOrderedDescending; }];
  NSDictionary *info = document ? info_of(document) : nil;
  PDFOutline *outline = document.outlineRoot;
  for (ApxCGPDFDocument *f in inOrder) pthread_mutex_lock(&f->lock);
  [m set:tree to:@{@"Type" : [ApxPDFWord word:@"Pages"], @"Kids" : kids, @"Count" : @(kids.count)}];

  NSMutableDictionary *top = [@{@"Type" : [ApxPDFWord word:@"Catalog"], @"Pages" : [ApxPDFLink to:tree]} mutableCopy];
  PDFDict *old = file ? (PDFDict *)CGPDFDocumentGetCatalog((__bridge CGPDFDocumentRef)file) : NULL;
  for (NSString *key in @[ @"PageLayout", @"PageMode", @"ViewerPreferences", @"Lang", @"OCProperties", @"Metadata", @"Names", @"Dests" ]) {
    // What was said of the file is no longer so once the app has said otherwise; names of places can still be needed by links
    if ([key isEqual:@"Metadata"] && document._apxHasNewAttributes) continue;  // it says the title and the author too
    const PDFObject *o = ApxPDFGet(old, key.UTF8String);
    if (o->type != kCGPDFObjectTypeNull) top[key] = [ApxPDFPart part:o of:file];
  }
  if (form->order.count) {
    NSMutableArray *fields = [NSMutableArray array];
    for (ApxPDFField *f in form->order) {
      f->number = f->widgets.count == 1 && !f->order.count ? f->numbers[0].intValue : [m reserve];
      put_field(m, f, 0, widgets);
      [fields addObject:[ApxPDFLink to:f->number]];
    }
    for (NSNumber *n in widgets) [m set:n.intValue to:widgets[n]];
    PDFDict *was = ApxPDFDictOf(ApxPDFGet(old, "AcroForm")), *kept = ApxPDFDictOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(was, "DR")), "Font"));
    NSMutableDictionary *named = [NSMutableDictionary dictionary];
    for (NSString *f in fonts) named[[f stringByReplacingOccurrencesOfString:@" " withString:@""]] = @{@"Type" : [ApxPDFWord word:@"Font"], @"Subtype" : [ApxPDFWord word:@"Type1"], @"BaseFont" : [ApxPDFWord word:[f stringByReplacingOccurrencesOfString:@" " withString:@""]], @"Encoding" : [ApxPDFWord word:@"WinAnsiEncoding"]};
    for (size_t k = 0; kept && k < kept->count; k++) named[[NSString stringWithUTF8String:kept->keys[k]] ?: @"?"] = [ApxPDFPart part:&kept->at[k] of:file];
    top[@"AcroForm"] = @{@"Fields" : fields, @"DR" : @{@"Font" : named}, @"DA" : @"/Helvetica 0 Tf 0 g"};
  }
  if (outline.numberOfChildren) {
    int n = [m reserve];
    NSMutableDictionary *lines = [@{@"Type" : [ApxPDFWord word:@"Outlines"]} mutableCopy];
    lines[@"Count"] = @(put_lines(m, outline, n, numbers, lines, 0));
    [m set:n to:lines];
    top[@"Outlines"] = [ApxPDFLink to:n];
  }
  [m set:root to:top];
  NSData *whole = [m fileWithRoot:root info:info ? [m add:info] : 0];
  for (ApxCGPDFDocument *f in inOrder) pthread_mutex_unlock(&f->lock);
  return whole;
}
