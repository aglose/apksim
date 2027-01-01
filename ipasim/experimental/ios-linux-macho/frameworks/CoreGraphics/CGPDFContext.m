// PDF files that apps write, by cairo's PDF surface. Pages are drawn as into a bitmap: fonts, paths and images stay
// what they are where cairo can. What cairo has no words for is put in at the end (CGPDFWrite.m). APX_NO_ARC
#import "CGPDFInternal.h"

const CFStringRef kCGPDFContextMediaBox = CFSTR("kCGPDFContextMediaBox");
const CFStringRef kCGPDFContextCropBox = CFSTR("kCGPDFContextCropBox");
const CFStringRef kCGPDFContextBleedBox = CFSTR("kCGPDFContextBleedBox");
const CFStringRef kCGPDFContextTrimBox = CFSTR("kCGPDFContextTrimBox");
const CFStringRef kCGPDFContextArtBox = CFSTR("kCGPDFContextArtBox");
const CFStringRef kCGPDFContextTitle = CFSTR("kCGPDFContextTitle");
const CFStringRef kCGPDFContextAuthor = CFSTR("kCGPDFContextAuthor");
const CFStringRef kCGPDFContextCreator = CFSTR("kCGPDFContextCreator");
const CFStringRef kCGPDFContextSubject = CFSTR("kCGPDFContextSubject");
const CFStringRef kCGPDFContextKeywords = CFSTR("kCGPDFContextKeywords");
const CFStringRef kCGPDFContextUserPassword = CFSTR("kCGPDFContextUserPassword");
const CFStringRef kCGPDFContextOwnerPassword = CFSTR("kCGPDFContextOwnerPassword");
const CFStringRef kCGPDFContextAllowsPrinting = CFSTR("kCGPDFContextAllowsPrinting");
const CFStringRef kCGPDFContextAllowsCopying = CFSTR("kCGPDFContextAllowsCopying");
const CFStringRef kCGPDFContextEncryptionKeyLength = CFSTR("kCGPDFContextEncryptionKeyLength");
const CFStringRef kCGPDFOutlineTitle = CFSTR("Title");
const CFStringRef kCGPDFOutlineChildren = CFSTR("Children");
const CFStringRef kCGPDFOutlineDestination = CFSTR("Destination");
const CFStringRef kCGPDFOutlineDestinationRect = CFSTR("DestinationRect");

@interface ApxCGPDF : NSObject {
 @public
  CGDataConsumerRef consumer;
  cairo_surface_t *surface;
  CGRect box;
  bool open, page;
  ApxGState *outer;  // of the document, below that of the open page
  NSMutableData *file;
  NSMutableArray *pages;  // as CGPDFWrite.m has them
  NSMutableDictionary *whole, *boxes;  // the boxes are of all pages that say nothing else
  NSMutableArray *elements;  // what the tags have made, with "type", "with", "parent" (its place here) and "kids" (see CGPDFWrite.m)
  NSMutableArray *tags;  // the open ones: places in `elements`, or OUTSIDE or ARTIFACT
  bool isMore;  // than cairo writes
  bool isTagged;
}
@end
enum { OUTSIDE = -1, ARTIFACT = -2 };
static void close_pdf(ApxCGPDF *p) {
  if (!p->open) return;
  p->open = false;
  cairo_surface_finish(p->surface);  // the last bytes come
  @autoreleasepool {
    if (p->isTagged) [p->whole setObject:p->elements ?: [NSArray array] forKey:@"elements"];
    NSData *all = p->isMore ? ApxPDFFinished(p->file, p->pages, p->whole) : p->file;
    ApxCGDataConsumerPut(p->consumer, [all bytes], [all length]);
  }
  [p->file setLength:0];
  CGDataConsumerRelease(p->consumer);  // which writes a file when it goes: apps read it before they release the context
  p->consumer = NULL;
}
@implementation ApxCGPDF
- (void)dealloc {
  close_pdf(self);
  cairo_surface_destroy(surface);
  [file release];
  [pages release];
  [whole release];
  [boxes release];
  [elements release];
  [tags release];
  [super dealloc];
}
@end

static int put(void *file, const unsigned char *data, unsigned length) {
  [(NSMutableData *)file appendBytes:data length:length];
  return 0;
}
static const CGRect *box_in(NSDictionary *d, CFStringRef key) {
  NSData *b = [d objectForKey:(id)key];
  return [b isKindOfClass:[NSData class]] && [b length] == sizeof(CGRect) ? [b bytes] : NULL;
}
static void add_boxes(NSMutableDictionary *to, NSDictionary *info) {
  const struct { CFStringRef key; NSString *name; } all[] = {{kCGPDFContextCropBox, @"CropBox"}, {kCGPDFContextBleedBox, @"BleedBox"}, {kCGPDFContextTrimBox, @"TrimBox"}, {kCGPDFContextArtBox, @"ArtBox"}};
  for (int i = 0; i < 4; i++) {
    const CGRect *r = box_in(info, all[i].key);
    if (!r) continue;
    CGRect s = CGRectStandardize(*r);
    [to setObject:[NSData dataWithBytes:&s length:sizeof s] forKey:all[i].name];
  }
}
// Documented: of 32 bytes in ASCII; with another one nothing is created.
static NSString *password(NSDictionary *info, CFStringRef key, bool *bad) {
  NSString *s = [info objectForKey:(id)key];
  if (!s) return nil;
  if (![s isKindOfClass:[NSString class]] || ![s canBeConvertedToEncoding:NSASCIIStringEncoding]) { *bad = true; return nil; }
  return [s length] > 32 ? [s substringToIndex:32] : s;
}
static ApxCGPDF *pdf_of(CGContextRef c) { return c ? ((ApxCGContext *)c)->pdf : nil; }

CGContextRef CGPDFContextCreate(CGDataConsumerRef consumer, const CGRect *box, CFDictionaryRef info) {
  if (!consumer) return NULL;
  bool bad = false;
  NSString *owner = password((NSDictionary *)info, kCGPDFContextOwnerPassword, &bad), *user = password((NSDictionary *)info, kCGPDFContextUserPassword, &bad);
  if (bad) return NULL;
  ApxCGPDF *p = [[ApxCGPDF alloc] init];
  p->file = [[NSMutableData alloc] init];
  p->pages = [[NSMutableArray alloc] init];
  p->whole = [[NSMutableDictionary alloc] init];
  p->boxes = [[NSMutableDictionary alloc] init];
  p->elements = [[NSMutableArray alloc] init];
  p->tags = [[NSMutableArray alloc] init];
  add_boxes(p->boxes, (NSDictionary *)info);
  p->consumer = CGDataConsumerRetain(consumer);
  p->box = box ? CGRectStandardize(*box) : CGRectMake(0, 0, 612, 792);  // US Letter
  p->surface = cairo_pdf_surface_create_for_stream(put, p->file, p->box.size.width, p->box.size.height);
  cairo_pdf_surface_restrict_to_version(p->surface, 0);  // 1.4, which every reader knows
  p->open = true;
  struct {
    CFStringRef key;
    int what;
  } texts[] = {{kCGPDFContextTitle, 0}, {kCGPDFContextAuthor, 1}, {kCGPDFContextSubject, 2}, {kCGPDFContextCreator, 4}};
  for (int i = 0; i < 4; i++) {
    NSString *s = [(NSDictionary *)info objectForKey:(id)texts[i].key];
    if ([s isKindOfClass:[NSString class]]) cairo_pdf_surface_set_metadata(p->surface, texts[i].what, [s UTF8String]);
  }
  id keywords = [(NSDictionary *)info objectForKey:(id)kCGPDFContextKeywords];
  if ([keywords isKindOfClass:[NSArray class]]) {
    [p->whole setObject:[NSDictionary dictionaryWithObject:keywords forKey:@"AAPL:Keywords"] forKey:@"info"];
    p->isMore = true;
    keywords = [keywords componentsJoinedByString:@","];
  }
  if ([keywords isKindOfClass:[NSString class]]) cairo_pdf_surface_set_metadata(p->surface, 3, [keywords UTF8String]);
  if (owner) {
    id bits = [(NSDictionary *)info objectForKey:(id)kCGPDFContextEncryptionKeyLength], prints = [(NSDictionary *)info objectForKey:(id)kCGPDFContextAllowsPrinting],
       copies = [(NSDictionary *)info objectForKey:(id)kCGPDFContextAllowsCopying];
    int n = [bits isKindOfClass:[NSNumber class]] ? [bits intValue] : 40;
    if (n < 40 || n > 128 || n % 8) n = 40;
    // Table 22: 3 and 12 are printing, 5 and 10 copying
    int may = -4 & ~(prints && ![prints boolValue] ? 1 << 2 | 1 << 11 : 0) & ~(copies && ![copies boolValue] ? 1 << 4 | 1 << 9 : 0);
    [p->whole setObject:owner forKey:@"owner"];
    if (user) [p->whole setObject:user forKey:@"user"];
    [p->whole setObject:[NSNumber numberWithInt:n] forKey:@"bits"];
    [p->whole setObject:[NSNumber numberWithInt:may] forKey:@"permissions"];
    p->isMore = true;
  }
  ApxCGContext *c = [[ApxCGContext alloc] init];
  c->pdf = p;
  cairo_matrix_init(&c->base, 1, 0, 0, -1, -p->box.origin.x, p->box.origin.y + p->box.size.height);
  cairo_t *cr = cairo_create(p->surface);
  cairo_save(cr);
  ApxCGContextInit(c, cr);
  return (CGContextRef)c;
}
CGContextRef CGPDFContextCreateWithURL(CFURLRef url, const CGRect *box, CFDictionaryRef info) {
  CGDataConsumerRef d = CGDataConsumerCreateWithURL(url);
  CGContextRef c = CGPDFContextCreate(d, box, info);
  CGDataConsumerRelease(d);
  return c;
}
// ---- Tags ----
// Where one element's content ends and the next one's begins, cairo draws a small shape that nothing else draws. In the finished file marked content
// (14.6) takes its place. It is drawn beside the context, so what is in a transparency layer belongs to the element that is open at the layer's end.
static int open_tag(ApxCGPDF *p) { return [p->tags count] ? [[p->tags lastObject] intValue] : OUTSIDE; }
static void mark(ApxCGPDF *p, bool isOpen) {
  if (!p->page) return;
  NSMutableArray *marks = [[p->pages lastObject] objectForKey:@"marks"];
  int now = isOpen ? open_tag(p) : OUTSIDE;
  if (now >= 0) {
    NSArray *place = [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInteger:[p->pages count] - 1], [NSNumber numberWithUnsignedInteger:[marks count]], nil];
    [[[p->elements objectAtIndex:(NSUInteger)now] objectForKey:@"kids"] addObject:place];
  }
  [marks addObject:[NSNumber numberWithInt:now]];
  cairo_t *cr = cairo_create(p->surface);
  const double unit = 1 / 256.;  // of cairo's own numbers
  cairo_move_to(cr, 11 * unit, 7 * unit);
  cairo_line_to(cr, 23 * unit, 9 * unit);
  cairo_line_to(cr, 17 * unit, 29 * unit);
  cairo_line_to(cr, 5 * unit, 19 * unit);
  cairo_close_path(cr);
  cairo_fill(cr);
  cairo_destroy(cr);
}
const CGPDFTagProperty kCGPDFTagPropertyActualText = CFSTR("CGPDFTagPropertyActualText");
const CGPDFTagProperty kCGPDFTagPropertyAlternativeText = CFSTR("CGPDFTagPropertyAlternativeText");
const CGPDFTagProperty kCGPDFTagPropertyTitleText = CFSTR("CGPDFTagPropertyTitleText");
const CGPDFTagProperty kCGPDFTagPropertyLanguageText = CFSTR("CGPDFTagPropertyLanguageText");
const char *CGPDFTagTypeGetName(CGPDFTagType type) {
  static const struct { int first; const char *names[13]; } all[] = {  // the structure types of 14.8.4
      {100, {"/Document", "/Part", "/Art", "/Sect", "/Div", "/BlockQuote", "/Caption", "/TOC", "/TOCI", "/Index", "/NonStruct", "/Private"}},
      {200, {"/P", "/H", "/H1", "/H2", "/H3", "/H4", "/H5", "/H6"}},
      {300, {"/L", "/LI", "/Lbl", "/LBody"}},
      {400, {"/Table", "/TR", "/TH", "/TD", "/THead", "/TBody", "/TFoot"}},
      {500, {"/Span", "/Quote", "/Note", "/Reference", "/BibEntry", "/Code", "/Link", "/Annot"}},
      {600, {"/Ruby", "/RB", "/RT", "/RP", "/Warichu", "/WT", "/WP"}},
      {700, {"/Figure", "/Formula", "/Form"}},
      {800, {"/OBJR"}}};
  int row = type / 100 - 1, n = type % 100;
  return type >= 100 && row < 8 && n < 12 ? all[row].names[n] : NULL;
}
// UNDOCUMENTED: an object's tag makes no element, for nobody says which object it is: what it holds is its parent's. A number without a name can only
// be the artifact's, which is no part of the structure, nor is what is in it.
void CGPDFContextBeginTag(CGContextRef ref, CGPDFTagType type, CFDictionaryRef properties) {
  ApxCGPDF *p = pdf_of(ref);
  if (!p || !p->open) return;
  int in = open_tag(p), now = in;
  const char *name = CGPDFTagTypeGetName(type);
  if (!name) now = ARTIFACT;
  else if (type != CGPDFTagTypeObject && in != ARTIFACT) {
    now = (int)[p->elements count];
    NSDictionary *with = [(NSDictionary *)properties isKindOfClass:[NSDictionary class]] ? [[(NSDictionary *)properties copy] autorelease] : [NSDictionary dictionary];
    [p->elements addObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSString stringWithUTF8String:name + 1], @"type", with, @"with", [NSNumber numberWithInt:in], @"parent", [NSMutableArray array], @"kids", nil]];
    if (in >= 0) [[[p->elements objectAtIndex:(NSUInteger)in] objectForKey:@"kids"] addObject:[NSNumber numberWithInt:now]];
  }
  p->isMore = p->isTagged = true;
  [p->tags addObject:[NSNumber numberWithInt:now]];
  if (now != in) mark(p, true);
}
void CGPDFContextEndTag(CGContextRef ref) {
  ApxCGPDF *p = pdf_of(ref);
  if (!p || !p->open || ![p->tags count]) return;
  int was = open_tag(p);
  [p->tags removeLastObject];
  if (open_tag(p) != was) mark(p, true);
}
void CGPDFContextBeginPage(CGContextRef ref, CFDictionaryRef info) {
  ApxCGPDF *p = pdf_of(ref);
  if (!p || !p->open) return;
  if (p->page) CGPDFContextEndPage(ref);
  CGRect box = p->box;
  if (box_in((NSDictionary *)info, kCGPDFContextMediaBox)) box = *box_in((NSDictionary *)info, kCGPDFContextMediaBox);
  box = CGRectStandardize(box);
  cairo_pdf_surface_set_size(p->surface, box.size.width, box.size.height);
  // Every page counts from the bottom left of its own box, and begins with a new graphics state.
  ApxCGContext *c = (ApxCGContext *)ref;
  p->outer = c->g;
  CGContextSaveGState(ref);
  cairo_matrix_init(&c->base, 1, 0, 0, -1, -box.origin.x, CGRectGetMaxY(box));
  CGContextConcatCTM(ref, CGAffineTransformIdentity);  // for cairo's matrix
  p->page = true;
  NSMutableDictionary *boxes = [NSMutableDictionary dictionaryWithDictionary:p->boxes];
  add_boxes(boxes, (NSDictionary *)info);
  p->isMore |= [boxes count] > 0;
  [p->pages addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:[NSData dataWithBytes:&box.origin length:sizeof box.origin], @"origin", boxes, @"boxes", [NSMutableArray array], @"links",
                                                                        [NSMutableDictionary dictionary], @"places", [NSMutableArray array], @"marks", nil]];
  if ([p->tags count]) mark(p, true);
}
// ---- Links ----
static NSMutableDictionary *open_page(CGContextRef ref) {
  ApxCGPDF *p = pdf_of(ref);
  if (!p || !p->open || !p->page) return nil;
  p->isMore = true;
  return [p->pages lastObject];
}
static void add_link(CGContextRef ref, NSString *key, NSString *to, CGRect r) {
  NSMutableArray *links = [open_page(ref) objectForKey:@"links"];
  if (!to || !links) return;
  r = CGRectStandardize(r);
  // Within a tag for a link it is that element's
  ApxCGPDF *p = pdf_of(ref);
  int in = open_tag(p);
  while (in >= 0 && ![[[p->elements objectAtIndex:(NSUInteger)in] objectForKey:@"type"] isEqual:@"Link"]) in = [[[p->elements objectAtIndex:(NSUInteger)in] objectForKey:@"parent"] intValue];
  if (in >= 0) {
    NSArray *place = [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInteger:[p->pages count] - 1], [NSNumber numberWithInteger:-1 - (NSInteger)[links count]], nil];
    [[[p->elements objectAtIndex:(NSUInteger)in] objectForKey:@"kids"] addObject:place];
  }
  [links addObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSData dataWithBytes:&r length:sizeof r], @"rect", to, key, [NSNumber numberWithInt:in], @"element", nil]];
}
void CGPDFContextSetURLForRect(CGContextRef ref, CFURLRef url, CGRect rect) { add_link(ref, @"url", [(NSURL *)url absoluteString], rect); }
void CGPDFContextSetDestinationForRect(CGContextRef ref, CFStringRef name, CGRect rect) { add_link(ref, @"name", [[(NSString *)name copy] autorelease], rect); }
void CGPDFContextAddDestinationAtPoint(CGContextRef ref, CFStringRef name, CGPoint point) {
  if (name) [[open_page(ref) objectForKey:@"places"] setObject:[NSData dataWithBytes:&point length:sizeof point] forKey:(id)name];
}
static void set_whole(CGContextRef ref, NSString *key, id value) {
  ApxCGPDF *p = pdf_of(ref);
  if (!p || !p->open) return;
  if (value) [p->whole setObject:value forKey:key], p->isMore = true;
  else [p->whole removeObjectForKey:key];
}
void CGPDFContextAddDocumentMetadata(CGContextRef ref, CFDataRef xml) { set_whole(ref, @"metadata", (id)xml); }
// UNDOCUMENTED: a destination is an NSNumber, the page's as CGPDFDocumentGetPage counts them, or an NSURL; the rectangle is NSData of a CGRect. The
// outline itself is an entry whose children count.
void CGPDFContextSetOutline(CGContextRef ref, CFDictionaryRef outline) { set_whole(ref, @"outline", (id)outline); }
void CGPDFContextEndPage(CGContextRef ref) {
  ApxCGPDF *p = pdf_of(ref);
  if (!p || !p->page) return;
  if (open_tag(p) != OUTSIDE) mark(p, false);
  p->page = false;
  ApxCGContext *c = (ApxCGContext *)ref;
  while (c->g != p->outer && c->g->next) CGContextRestoreGState(ref);  // also what the page has left on the stack
  cairo_show_page(c->cr);
}
void CGContextBeginPage(CGContextRef c, const CGRect *box) {
  NSData *own = box ? [NSData dataWithBytes:box length:sizeof *box] : nil;
  CGPDFContextBeginPage(
      c, own ? (CFDictionaryRef)[NSDictionary dictionaryWithObject:own forKey:(id)kCGPDFContextMediaBox] : NULL);
}
void CGContextEndPage(CGContextRef c) { CGPDFContextEndPage(c); }
void CGPDFContextClose(CGContextRef ref) {
  ApxCGPDF *p = pdf_of(ref);
  if (!p) return;
  CGPDFContextEndPage(ref);
  close_pdf(p);
}
