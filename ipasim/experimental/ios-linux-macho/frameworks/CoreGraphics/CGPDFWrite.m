// What a PDF that an app writes has beside the pages that cairo draws: boxes, links, places to link to, an outline, metadata and passwords. The
// file is read again and its objects written anew, as nothing of that is known to cairo or before the end. APX_NO_ARC
#import "CGPDFInternal.h"
#include <CommonCrypto/CommonDigest.h>
#include <math.h>
#include <zlib.h>

typedef struct { NSMutableData *to; const PDFLock *lock; int number; ApxPDFMaker *maker; ApxCGPDFDocument *from; } Out;  // `maker`: gives the objects of `from`, another file, their numbers
static void say(Out *o, NSString *s) { [o->to appendData:[s dataUsingEncoding:NSISOLatin1StringEncoding]]; }
#define SAY(...) say(o, [NSString stringWithFormat:__VA_ARGS__])
static void bytes(Out *o, const uint8_t *p, size_t n) {
  NSData *d = o->lock ? ApxPDFLocked(o->lock, p, n, o->number) : [NSData dataWithBytes:p length:n];
  p = [d bytes], n = [d length];
  NSMutableString *s = [NSMutableString stringWithCapacity:n * 2 + 2];
  for (size_t i = 0; i < n; i++) [s appendFormat:@"%02X", p[i]];
  SAY(@"<%@>", s);
}
static void words(Out *o, NSString *s) {  // plain ones as they are, others in UTF-16 (7.9.2.2)
  NSData *d = [s dataUsingEncoding:NSASCIIStringEncoding];
  if (!d) {
    NSMutableData *wide = [NSMutableData dataWithBytes:"\xFE\xFF" length:2];
    [wide appendData:[s dataUsingEncoding:NSUTF16BigEndianStringEncoding]];
    d = wide;
  }
  bytes(o, [d bytes], [d length]);
}
static void name(Out *o, const char *s) {
  NSMutableString *t = [NSMutableString stringWithString:@"/"];
  for (; *s; s++) {
    uint8_t c = (uint8_t)*s;
    if (c <= 32 || c >= 127 || c == '#' || ApxPDFIsDelimiter(c)) [t appendFormat:@"#%02X", c];
    else [t appendFormat:@"%c", c];
  }
  say(o, t);
}
@interface ApxPDFMaker ()
- (int)numberOf:(const PDFObject *)o in:(ApxCGPDFDocument *)of;
@end
static NSString *number(double v) { return v == rint(v) && fabs(v) < 1e9 ? [NSString stringWithFormat:@"%lld", (long long)v] : [NSString stringWithFormat:@"%.5f", v]; }
static void rect(Out *o, CGRect r) { SAY(@"[%@ %@ %@ %@]", number(CGRectGetMinX(r)), number(CGRectGetMinY(r)), number(CGRectGetMaxX(r)), number(CGRectGetMaxY(r))); }
static void object(Out *o, const PDFObject *x, int depth);
static void entries(Out *o, PDFDict *d, int depth, NSSet *without) {
  for (size_t i = 0; i < d->count; i++) {
    if ([without containsObject:[NSString stringWithUTF8String:d->keys[i]] ?: @""]) continue;
    name(o, d->keys[i]);
    say(o, @" ");
    object(o, &d->at[i], depth + 1);
    say(o, @"\n");
  }
}
static void object(Out *o, const PDFObject *x, int depth) {
  if (depth > 60) { say(o, @"null"); return; }
  switch (x->type) {
    case kCGPDFObjectTypeBoolean: say(o, x->b ? @"true" : @"false"); break;
    case kCGPDFObjectTypeInteger: SAY(@"%lld", (long long)x->i); break;
    case kCGPDFObjectTypeReal: say(o, number(x->r)); break;
    case kCGPDFObjectTypeName: name(o, x->name); break;
    case kCGPDFObjectTypeString: bytes(o, x->string->bytes, x->string->length); break;
    case kCGPDFObjectTypeArray:
      say(o, @"[");
      for (size_t i = 0; i < x->array->count; i++) { if (i) say(o, @" "); object(o, &x->array->at[i], depth + 1); }
      say(o, @"]");
      break;
    case kCGPDFObjectTypeDictionary:
      say(o, @"<<\n");
      entries(o, x->dict, depth, nil);
      say(o, @">>");
      break;
    case PDF_REF: {
      int n = o->maker ? [o->maker numberOf:x in:o->from] : x->ref.number;
      if (n) SAY(@"%d 0 R", n);
      else say(o, @"null");
      break;
    }
    default: say(o, @"null");
  }
}
static void stream(Out *o, const uint8_t *p, size_t n) {
  NSData *d = o->lock ? ApxPDFLocked(o->lock, p, n, o->number) : [NSData dataWithBytesNoCopy:(void *)p length:n freeWhenDone:NO];
  SAY(@"/Length %zu >>\nstream\n", (size_t)[d length]);
  [o->to appendData:d];
  say(o, @"\nendstream");
}

// The lines of an outline (12.3.3), each an object: the numbers of the first and last, and how many there are.
typedef struct { int first, last, count; } Lines;
static const CGRect *rect_in(id data) { return [data isKindOfClass:[NSData class]] && [data length] == sizeof(CGRect) ? [data bytes] : NULL; }
static Lines outline(NSArray *children, int parent, int *next, int depth, void (^add)(int, void (^)(Out *)), int (^page)(int), CGPoint (^origin)(int)) {
  Lines all = {0, 0, 0};
  NSMutableArray *kept = [NSMutableArray array];
  for (id c in [children isKindOfClass:[NSArray class]] && depth < 32 ? children : nil) if ([c isKindOfClass:[NSDictionary class]]) [kept addObject:c];
  all.first = *next;
  *next += (int)[kept count];
  all.last = *next - 1;
  all.count = (int)[kept count];
  for (int i = 0; i < all.count; i++) {
    NSDictionary *c = [kept objectAtIndex:(NSUInteger)i];
    int own = all.first + i;
    Lines in = outline([c objectForKey:(id)kCGPDFOutlineChildren], own, next, depth + 1, add, page, origin);
    add(own, ^(Out *o) {
      say(o, @"<< /Title ");
      id title = [c objectForKey:(id)kCGPDFOutlineTitle], to = [c objectForKey:(id)kCGPDFOutlineDestination];
      words(o, [title isKindOfClass:[NSString class]] ? title : @"");
      SAY(@" /Parent %d 0 R", parent);
      if (i) SAY(@" /Prev %d 0 R", own - 1);
      if (i + 1 < all.count) SAY(@" /Next %d 0 R", own + 1);
      if (in.count) SAY(@" /First %d 0 R /Last %d 0 R /Count %d", in.first, in.last, in.count);
      if ([to isKindOfClass:[NSURL class]]) {
        say(o, @" /A << /S /URI /URI ");
        words(o, [to absoluteString]);
        say(o, @" >>");
      } else if ([to isKindOfClass:[NSNumber class]] && page([to intValue])) {
        const CGRect *r = rect_in([c objectForKey:(id)kCGPDFOutlineDestinationRect]);
        CGPoint p = origin([to intValue]);
        if (r) { SAY(@" /Dest [%d 0 R /FitR %@ %@ %@ %@]", page([to intValue]), number(CGRectGetMinX(*r) - p.x), number(CGRectGetMinY(*r) - p.y), number(CGRectGetMaxX(*r) - p.x), number(CGRectGetMaxY(*r) - p.y)); }
        else SAY(@" /Dest [%d 0 R /Fit]", page([to intValue]));
      }
      say(o, @" >>");
    });
  }
  return all;
}

// ---- Tags ----
// The end of cairo's drawing of the shape that CGPDFContext.m puts between the elements, if it begins at i; else 0
static size_t shape_end(const uint8_t *p, size_t n, size_t i) {
  static const char *shape = "0.043 0.027 m 0.09 0.035 l 0.066 0.113 l 0.02 0.074 l h 0.043 0.027 m f";
  for (const char *s = shape; *s; s++) {
    if (*s != ' ') { if (i >= n || p[i++] != (uint8_t)*s) return 0; continue; }
    size_t was = i;  // lines are broken where cairo likes
    while (i < n && ApxPDFIsSpace(p[i])) i++;
    if (i == was) return 0;
  }
  return i == n || ApxPDFIsSpace(p[i]) ? i : 0;
}
static bool paints(const uint8_t *p, const uint8_t *end) {  // a word in a text may look like it, which does no harm
  static const char *all = " f f* F S s B B* b b* sh Do Tj TJ ' \" ";
  while (p < end) {
    const uint8_t *q = p;
    while (q < end && !ApxPDFIsSpace(*q)) {
      bool ends = ApxPDFIsDelimiter(*q);
      q++;
      if (ends) p = q;
    }
    char word[8];
    if (q > p && q - p < 5) {
      snprintf(word, sizeof word, " %.*s ", (int)(q - p), (const char *)p);
      if (strstr(all, word)) return true;
    }
    p = q + 1;
  }
  return false;
}
// The contents with marked content for the shapes. `marks`: the element from each on, or one below 0. `ids`: what each got in the page, or -1; nil
// if there are not as many shapes, and then there is no marked content, as nobody knows what is whose.
static NSData *marked(NSData *contents, NSArray *marks, NSArray *elements, NSMutableArray **ids) {
  const uint8_t *p = [contents bytes];
  size_t n = [contents length], from = 0;
  NSMutableArray *shapes = [NSMutableArray array];
  for (size_t i = 0; i < n; i++) {
    size_t end = p[i] == '0' && (!i || ApxPDFIsSpace(p[i - 1])) ? shape_end(p, n, i) : 0;
    if (!end) continue;
    [shapes addObject:[NSValue valueWithRange:NSMakeRange(i, end - i)]];
    i = end - 1;
  }
  bool good = [shapes count] == [marks count];
  *ids = good ? [NSMutableArray array] : nil;
  if (![shapes count]) return contents;
  NSMutableData *out = [NSMutableData dataWithCapacity:n];
  int next = 0;
  for (NSUInteger i = 0; i < [shapes count]; i++) {
    NSRange r = [[shapes objectAtIndex:i] rangeValue];
    [out appendBytes:p + from length:r.location - from];
    from = NSMaxRange(r);
    if (!good) continue;
    size_t to = i + 1 < [shapes count] ? [[shapes objectAtIndex:i + 1] rangeValue].location : n;
    int now = [[marks objectAtIndex:i] intValue];
    bool is = now != -1 && paints(p + from, p + to);
    [*ids addObject:[NSNumber numberWithInt:is && now >= 0 ? next : -1]];
    if (!is) continue;
    NSString *begin = now < 0 ? @"/Artifact BMC" : [NSString stringWithFormat:@"/%@ << /MCID %d >> BDC", [[elements objectAtIndex:(NSUInteger)now] objectForKey:@"type"], next++];
    [out appendData:[begin dataUsingEncoding:NSASCIIStringEncoding]];
    [out appendBytes:p + from length:to - from];
    [out appendBytes:"EMC\n" length:4];
    from = to;
  }
  [out appendBytes:p + from length:n - from];
  return out;
}
static NSData *packed(NSData *d) {
  uLongf most = compressBound([d length]);
  NSMutableData *to = [NSMutableData dataWithLength:most];
  compress2([to mutableBytes], &most, [d bytes], [d length], 6);
  [to setLength:most];
  return to;
}

// `pages`: for each a dictionary with "origin" (of its media box, which cairo has at 0, 0), "boxes" by their names in the file, "links", each with
// "rect", "url" or "name", and "element" that it is of, or -1, "places": points by name, and "marks": the element that is drawn from each shape on. `whole`:
// "outline", "metadata", "info": lists of words by name, "owner", "user", "bits", "permissions", and "elements": what the tags have made, whose "kids"
// are the places of others, or [page, mark], or [page, -1 - link]. Rectangles and points are NSData.
NSData *ApxPDFFinished(NSData *file, NSArray *pages, NSDictionary *whole) {
  CGDataProviderRef from = CGDataProviderCreateWithCFData((CFDataRef)file);
  CGPDFDocumentRef made = CGPDFDocumentCreateWithProvider(from);
  CGDataProviderRelease(from);
  ApxCGPDFDocument *d = (ApxCGPDFDocument *)made;
  // Of cairo there can be one more, for what is drawn after the last page or if there is none
  if (!d || CGPDFDocumentGetNumberOfPages(made) < [pages count]) {
    apx_gap("CGPDFContextClose: a file that cannot be read again, so it lacks what the app has said beside the pages");
    CGPDFDocumentRelease(made);
    return [whole objectForKey:@"owner"] ? nil : file;  // never one without the password that it is to have
  }
  uint8_t digest[16];
  CC_MD5([file bytes], (CC_LONG)[file length], digest);
  PDFLock lock = {0};
  NSString *owner = [whole objectForKey:@"owner"];
  if (owner) {
    lock.length = [[whole objectForKey:@"bits"] intValue] / 8;
    lock.permissions = [[whole objectForKey:@"permissions"] intValue];
    ApxPDFLockMake(&lock, [[whole objectForKey:@"user"] ?: @"" UTF8String], [owner UTF8String], digest);
  }
  NSMutableData *out = [NSMutableData dataWithBytes:"%PDF-1.5\n%\xE2\xE3\xCF\xD3\n" length:15];
  NSMutableArray *places = [NSMutableArray array];  // [number, where it begins]
  int count = (int)d->count;
  __block int next = count;
  const PDFLock *key = owner ? &lock : NULL;
  // Writes object n
  void (^add)(int, void (^)(Out *)) = ^(int n, void (^write)(Out *)) {
    Out x = {out, key, n}, *o = &x;
    [places addObject:[NSArray arrayWithObjects:[NSNumber numberWithInt:n], [NSNumber numberWithUnsignedInteger:[out length]], nil]];
    SAY(@"%d 0 obj\n", n);
    write(o);
    say(o, @"\nendobj\n");
  };
  int *at = calloc([pages count] + 1, sizeof *at), root = 0;
  const PDFObject *catalog = NULL;
  for (size_t i = 0; i < d->trailer->count; i++) if (!strcmp(d->trailer->keys[i], "Root") && d->trailer->at[i].type == PDF_REF) root = d->trailer->at[i].ref.number;
  int (^page)(int) = ^(int n) { return n > 0 && n <= (int)[pages count] ? at[n - 1] : 0; };
  CGPoint (^origin)(int) = ^(int n) { CGPoint p; [[[pages objectAtIndex:(NSUInteger)n - 1] objectForKey:@"origin"] getBytes:&p length:sizeof p]; return p; };
  const PDFObject **all = calloc((size_t)count + 1, sizeof *all);
  for (int n = 1; n < count; n++) {
    if (!d->places[n].kind) continue;
    PDFObject ref = {.type = PDF_REF, .ref = {n, d->places[n].kind == 1 ? d->places[n].generation : 0}};
    all[n] = ApxPDFFollow(d, &ref);
    if (n == root) catalog = all[n];
    for (size_t i = 0; i < [pages count]; i++) if (all[n]->type == kCGPDFObjectTypeDictionary && all[n]->dict == ((ApxCGPDFPage *)CGPDFDocumentGetPage(made, i + 1))->dict) at[i] = n;
  }
  // What is new comes first, for the catalog and the pages name it
  NSArray *elements = [whole objectForKey:@"elements"];
  int structure = 0, parents = 0, first = 0;  // the objects of the tree, of what finds an element, and the first element
  if (elements) {
    structure = next++;
    parents = next++;
    first = next;
    next += (int)[elements count];
  }
  NSMutableDictionary *contents = [NSMutableDictionary dictionary], *forms = [NSMutableDictionary dictionary];  // new ones, and the page of a form that has all of them
  NSMutableIndexSet *plain = [NSMutableIndexSet indexSet];  // the pages that have it in their own contents
  NSMutableArray *ids = [NSMutableArray array], *annotations = [NSMutableArray array], *finds = [NSMutableArray array];  // all by page; `finds`: what is in `parents`
  for (size_t i = 0; elements && i < [pages count]; i++) {
    NSArray *marks = [[pages objectAtIndex:i] objectForKey:@"marks"];
    [ids addObject:[NSArray array]];
    [annotations addObject:[NSMutableArray array]];
    if (![marks count] || !at[i]) continue;
    PDFDict *own = ApxPDFDictOf(all[at[i]]);
    // Where a page has what cairo mixes as a whole, its contents only show a form that has everything, or shows one that does
    NSMutableArray *streams = [NSMutableArray array];
    for (size_t k = 0; own && k < own->count; k++) if (!strcmp(own->keys[k], "Contents") && own->at[k].type == PDF_REF) [streams addObject:[NSNumber numberWithInt:own->at[k].ref.number]];
    PDFDict *in = own;
    for (NSUInteger next = 1; in && [streams count] < 256; next++) {
      PDFDict *shown = ApxPDFDictOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(in, "Resources")), "XObject"));
      for (size_t k = 0; shown && k < shown->count; k++) {
        NSNumber *n = shown->at[k].type == PDF_REF ? [NSNumber numberWithInt:shown->at[k].ref.number] : nil;
        if (n && ![streams containsObject:n]) [streams addObject:n];
      }
      int n = next < [streams count] ? [[streams objectAtIndex:next] intValue] : 0;
      if (next >= [streams count]) break;
      in = n > 0 && n < count && all[n] ? ApxPDFDictOf(all[n]) : own;
    }
    bool done = false;
    for (NSNumber *n in streams) {
      PDFStream *s = [n intValue] > 0 && [n intValue] < count && all[[n intValue]] ? ApxPDFStreamOf(all[[n intValue]]) : NULL;
      const char *kind = s ? ApxPDFNameOf(ApxPDFGet(s->dict, "Subtype")) : NULL;
      if (!s || (kind && strcmp(kind, "Form"))) continue;
      CGPDFDataFormat format;
      NSData *was = ApxPDFData(s, &format);
      NSMutableArray *got = nil;
      NSData *is = was ? marked(was, marks, elements, &got) : nil;
      if (!is || is == was) continue;
      [contents setObject:packed(is) forKey:n];
      if (!got || done) continue;
      done = true;
      [ids replaceObjectAtIndex:i withObject:got];
      if (n != [streams firstObject]) [forms setObject:[NSNumber numberWithInt:(int)i] forKey:n];
      else [plain addIndex:i];
      NSMutableString *find = [NSMutableString stringWithFormat:@"%zu [", i];
      for (NSUInteger k = 0; k < [got count]; k++) if ([[got objectAtIndex:k] intValue] >= 0) [find appendFormat:@"%d 0 R ", first + [[marks objectAtIndex:k] intValue]];
      [find appendString:@"]"];
      [finds addObject:find];
    }
    if (!done) apx_gap("CGPDFContextBeginTag: a page whose drawing cairo has turned into a picture, so it does not say what its parts are");
  }
  int tagged = 0;  // links
  NSMutableDictionary *links = [NSMutableDictionary dictionary], *named = [NSMutableDictionary dictionary];
  for (size_t i = 0; i < [pages count]; i++) {
    NSDictionary *p = [pages objectAtIndex:i];
    CGPoint o0 = origin((int)i + 1);
    NSMutableArray *mine = [NSMutableArray array];
    for (NSDictionary *l in [p objectForKey:@"links"]) {
      int n = next++;
      [mine addObject:[NSNumber numberWithInt:n]];
      int element = [[l objectForKey:@"element"] intValue], place = -1;
      if (elements) [[annotations objectAtIndex:i] addObject:[NSNumber numberWithInt:n]];
      if (elements && element >= 0) {
        place = (int)[pages count] + tagged++;
        [finds addObject:[NSString stringWithFormat:@"%d %d 0 R", place, first + element]];
      }
      CGRect r = CGRectOffset(*rect_in([l objectForKey:@"rect"]), -o0.x, -o0.y);
      add(n, ^(Out *o) {
        say(o, @"<< /Type /Annot /Subtype /Link /Border [0 0 0] /Rect ");
        rect(o, r);
        if ([l objectForKey:@"url"]) { say(o, @" /A << /S /URI /URI "); words(o, [l objectForKey:@"url"]); say(o, @" >>"); }
        else { say(o, @" /Dest "); words(o, [l objectForKey:@"name"]); }
        if (place >= 0) SAY(@" /StructParent %d", place);
        say(o, @" >>");
      });
    }
    if ([mine count]) [links setObject:mine forKey:[NSNumber numberWithInt:at[i]]];
    NSDictionary *points = [p objectForKey:@"places"];
    for (NSString *n in points) {
      CGPoint q;
      [[points objectForKey:n] getBytes:&q length:sizeof q];
      [named setObject:[NSString stringWithFormat:@"[%d 0 R /XYZ %@ %@ null]", at[i], number(q.x - o0.x), number(q.y - o0.y)] forKey:n];
    }
  }
  if (elements) {
    NSMutableDictionary *formOf = [NSMutableDictionary dictionary];
    for (NSNumber *n in forms) [formOf setObject:n forKey:[forms objectForKey:n]];
    for (int n = 0; n < (int)[elements count]; n++) {
      NSDictionary *e = [elements objectAtIndex:(NSUInteger)n], *with = [e objectForKey:@"with"];
      int parent = [[e objectForKey:@"parent"] intValue];
      add(first + n, ^(Out *o) {
        SAY(@"<< /Type /StructElem /S /%@ /P %d 0 R", [e objectForKey:@"type"], parent < 0 ? structure : first + parent);
        const struct { NSString *key; CGPDFTagProperty from; } texts[] = {{@"Alt", kCGPDFTagPropertyAlternativeText}, {@"ActualText", kCGPDFTagPropertyActualText}, {@"T", kCGPDFTagPropertyTitleText}, {@"Lang", kCGPDFTagPropertyLanguageText}};
        for (int i = 0; i < 4; i++) {
          NSString *text = [with objectForKey:(id)texts[i].from];
          if ([text isKindOfClass:[NSString class]]) { SAY(@" /%@ ", texts[i].key); words(o, text); }
        }
        say(o, @" /K [");
        for (id kid in [e objectForKey:@"kids"]) {
          if ([kid isKindOfClass:[NSNumber class]]) { SAY(@"%d 0 R ", first + [kid intValue]); continue; }
          NSUInteger i = [[kid objectAtIndex:0] unsignedIntegerValue];
          NSInteger place = [[kid objectAtIndex:1] integerValue];
          if (place < 0) { SAY(@"<< /Type /OBJR /Pg %d 0 R /Obj %@ 0 R >> ", at[i], [[annotations objectAtIndex:i] objectAtIndex:(NSUInteger)(-1 - place)]); continue; }
          int is = place < (NSInteger)[[ids objectAtIndex:i] count] ? [[[ids objectAtIndex:i] objectAtIndex:(NSUInteger)place] intValue] : -1;
          NSNumber *form = [formOf objectForKey:[NSNumber numberWithInt:(int)i]];
          if (is >= 0) SAY(@"<< /Type /MCR /Pg %d 0 R%@ /MCID %d >> ", at[i], form ? [NSString stringWithFormat:@" /Stm %@ 0 R", form] : @"", is);
        }
        say(o, @"] >>");
      });
    }
    add(parents, ^(Out *o) {
      say(o, @"<< /Nums [\n");
      for (NSString *f in finds) SAY(@"%@\n", f);
      say(o, @"] >>");
    });
    add(structure, ^(Out *o) {
      say(o, @"<< /Type /StructTreeRoot /K [");
      for (int n = 0; n < (int)[elements count]; n++) if ([[[elements objectAtIndex:(NSUInteger)n] objectForKey:@"parent"] intValue] < 0) SAY(@"%d 0 R ", first + n);
      SAY(@"] /ParentTree %d 0 R /ParentTreeNextKey %d >>", parents, (int)[pages count] + tagged);
    });
  }
  int names = 0, lines = 0, metadata = 0;
  if ([named count]) {  // a tree of names of one node, sorted by their bytes (7.9.6)
    names = next++;
    add(names, ^(Out *o) {
      say(o, @"<< /Names [\n");
      for (NSString *n in [[named allKeys] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        // One that is not ASCII is written as UTF-16 with a mark, 0xFE, before it
        bool first = [a canBeConvertedToEncoding:NSASCIIStringEncoding], second = [b canBeConvertedToEncoding:NSASCIIStringEncoding];
        return first != second ? (first ? NSOrderedAscending : NSOrderedDescending) : [a compare:b options:NSLiteralSearch];
      }]) { words(o, n); SAY(@" %@\n", [named objectForKey:n]); }
      say(o, @"] >>");
    });
  }
  NSDictionary *top = [whole objectForKey:@"outline"];
  if (top) {
    lines = next++;
    Lines in = outline([top objectForKey:(id)kCGPDFOutlineChildren], lines, &next, 0, add, page, origin);
    if (in.count) add(lines, ^(Out *o) { SAY(@"<< /Type /Outlines /First %d 0 R /Last %d 0 R /Count %d >>", in.first, in.last, in.count); });
    else lines = 0;
  }
  NSData *xml = [whole objectForKey:@"metadata"];
  if (xml) {
    metadata = next++;
    add(metadata, ^(Out *o) { say(o, @"<< /Type /Metadata /Subtype /XML "); stream(o, [xml bytes], [xml length]); });
  }
  PDFDict *info = ApxPDFDictOf(ApxPDFGet(d->trailer, "Info"));
  NSDictionary *said = [whole objectForKey:@"info"];
  for (int n = 1; n < count; n++) {
    const PDFObject *x = all[n];
    if (!x) continue;
    PDFDict *dict = ApxPDFDictOf(x);
    NSArray *mine = [links objectForKey:[NSNumber numberWithInt:n]];
    int which = -1;
    for (size_t i = 0; i < [pages count]; i++) if (at[i] == n) which = (int)i;
    add(n, ^(Out *o) {
      if (!dict) { object(o, x, 0); return; }
      say(o, @"<<\n");
      PDFStream *s = ApxPDFStreamOf(x);
      NSMutableSet *without = [NSMutableSet setWithArray:dict == info ? [said allKeys] : [NSArray array]];
      if (s) [without addObject:@"Length"];
      NSNumber *own = [NSNumber numberWithInt:n], *form = [forms objectForKey:own];
      NSData *content = [contents objectForKey:own];
      if (elements) [without addObject:@"StructParents"];  // cairo's own numbers
      if (content) [without addObjectsFromArray:[NSArray arrayWithObjects:@"Filter", @"DecodeParms", nil]];
      if (n == root && !owner) [without addObject:@"Version"];
      entries(o, dict, 0, without);
      if (which >= 0) {
        NSDictionary *boxes = [[pages objectAtIndex:(NSUInteger)which] objectForKey:@"boxes"];
        CGPoint p = origin(which + 1);
        for (NSString *b in boxes) { SAY(@"/%@ ", b); rect(o, CGRectOffset(*rect_in([boxes objectForKey:b]), -p.x, -p.y)); say(o, @"\n"); }
        if ([plain containsIndex:(NSUInteger)which]) SAY(@"/StructParents %d\n", which);
        if (elements) say(o, @"/Tabs /S\n");  // in the order of the structure
        if (mine) { say(o, @"/Annots ["); for (NSNumber *l in mine) SAY(@"%@ 0 R ", l); say(o, @"]\n"); }
      }
      if (dict == info) for (NSString *k in said) {
        SAY(@"/%@ [", k);
        for (NSString *w in [said objectForKey:k]) words(o, w);
        say(o, @"]\n");
      }
      if (x == catalog) {
        if (names) SAY(@"/Names << /Dests %d 0 R >>\n", names);
        if (lines) SAY(@"/Outlines %d 0 R\n", lines);
        if (metadata) SAY(@"/Metadata %d 0 R\n", metadata);
        if (structure) SAY(@"/StructTreeRoot %d 0 R\n/MarkInfo << /Marked true >>\n", structure);
      }
      if (form) SAY(@"/StructParents %@\n", form);
      if (content) { say(o, @"/Filter /FlateDecode\n"); stream(o, [content bytes], [content length]); }
      else if (s) stream(o, s->raw, s->length);
      else say(o, @">>");
    });
  }
  int encrypt = 0;
  if (owner) {
    encrypt = next++;
    add(encrypt, ^(Out *o) {
      o->lock = NULL;  // it says how the others are
      SAY(@"<< /Filter /Standard /V 2 /R 3 /Length %d /P %d /O ", lock.length * 8, lock.permissions);
      bytes(o, lock.owner, 32);
      say(o, @" /U ");
      bytes(o, lock.user, 32);
      say(o, @" >>");
    });
  }
  size_t table = [out length];
  int64_t *where = calloc((size_t)next, sizeof *where);
  for (NSArray *p in places) where[[[p objectAtIndex:0] intValue]] = [[p objectAtIndex:1] longLongValue];
  Out x = {out, NULL, 0}, *o = &x;
  SAY(@"xref\n0 %d\n", next);
  for (int n = 0; n < next; n++) say(o, where[n] ? [NSString stringWithFormat:@"%010lld 00000 n \n", where[n]] : @"0000000000 65535 f \n");
  SAY(@"trailer\n<< /Size %d /Root %d 0 R ", next, root);
  for (size_t i = 0; i < d->trailer->count; i++) if (!strcmp(d->trailer->keys[i], "Info") && d->trailer->at[i].type == PDF_REF) SAY(@"/Info %d 0 R ", d->trailer->at[i].ref.number);
  if (encrypt) SAY(@"/Encrypt %d 0 R ", encrypt);
  say(o, @"/ID [");
  bytes(o, digest, 16);
  bytes(o, digest, 16);
  SAY(@"] >>\nstartxref\n%zu\n%%%%EOF\n", table);
  free(where);
  free(all);
  free(at);
  CGPDFDocumentRelease(made);
  return out;
}

// ---- Put together ----
@implementation ApxPDFWord
+ (ApxPDFWord *)word:(NSString *)text { ApxPDFWord *w = [[[self alloc] init] autorelease]; w->text = [text copy]; return w; }
- (void)dealloc { [text release]; [super dealloc]; }
@end
@implementation ApxPDFLink
+ (ApxPDFLink *)to:(int)number { ApxPDFLink *l = [[[self alloc] init] autorelease]; l->number = number; return l; }
@end
@implementation ApxPDFPart
+ (ApxPDFPart *)part:(const PDFObject *)object of:(ApxCGPDFDocument *)of {
  ApxPDFPart *p = [[[self alloc] init] autorelease];
  p->of = [of retain];
  p->object = object;
  return p;
}
- (void)dealloc { [of release]; [super dealloc]; }
@end
@implementation ApxPDFBody
+ (ApxPDFBody *)body:(NSData *)data entries:(NSDictionary *)entries {
  ApxPDFBody *b = [[[self alloc] init] autorelease];
  b->data = [data copy];
  b->entries = [entries copy];
  return b;
}
- (void)dealloc { [data release]; [entries release]; [super dealloc]; }
@end

@implementation ApxPDFMaker {
  NSMutableData *_out;
  NSMutableDictionary *_places;  // where each object begins
  NSMutableDictionary *_numbers;  // of the objects of other files, by where they are in memory
  NSMutableArray *_waiting;  // [number, ApxPDFPart]
  int _next;
  PDFLock _lock;
  bool _isLocked;
  NSData *(^_pack)(CGImageRef, bool, size_t *, size_t *);
  NSMutableSet *_masks;  // pictures that are masks of others
  uint8_t _digest[16];
}
- (instancetype)initWithOwner:(NSString *)owner user:(NSString *)user permissions:(int)permissions {
  self = [super init];
  // Letters beyond ASCII are the same for every reader only with the longer lock, which is of PDF 2.0
  bool isLong = owner && !([owner canBeConvertedToEncoding:NSASCIIStringEncoding] && (!user || [user canBeConvertedToEncoding:NSASCIIStringEncoding]));
  _out = [[NSMutableData alloc] initWithBytes:isLong ? "%PDF-2.0\n%\xE2\xE3\xCF\xD3\n" : "%PDF-1.7\n%\xE2\xE3\xCF\xD3\n" length:15];
  _places = [[NSMutableDictionary alloc] init];
  _numbers = [[NSMutableDictionary alloc] init];
  _waiting = [[NSMutableArray alloc] init];
  _next = 1;
  arc4random_buf(_digest, sizeof _digest);
  if (owner) {
    _isLocked = true;
    _lock.length = isLong ? 32 : 16;
    _lock.permissions = permissions;
    ApxPDFLockMake(&_lock, [user ?: @"" UTF8String], [owner UTF8String], _digest);
  }
  return self;
}
- (void)packPictures:(NSData *(^)(CGImageRef, bool, size_t *, size_t *))pack {
  _pack = [pack copy];
  _masks = [[NSMutableSet alloc] init];
}
- (void)dealloc { [_pack release]; [_masks release]; [_out release]; [_places release]; [_numbers release]; [_waiting release]; [super dealloc]; }
- (int)reserve { return _next++; }
- (int)add:(id)value {
  int n = [self reserve];
  [self set:n to:value];
  return n;
}
- (void)page:(PDFDict *)page is:(int)number { [_numbers setObject:[NSNumber numberWithInt:number] forKey:[NSValue valueWithPointer:page]]; }
- (int)numberOf:(const PDFObject *)o in:(ApxCGPDFDocument *)of {  // 0: it is not to come along
  const PDFObject *x = ApxPDFFollow(of, o);
  if (x->type == kCGPDFObjectTypeNull) return 0;
  PDFDict *dict = ApxPDFDictOf(x);
  // What is the same is one object again: a dictionary by itself, another by its place among the file's
  NSValue *key = [NSValue valueWithPointer:dict ? (const void *)dict : (const void *)x];
  NSNumber *known = [_numbers objectForKey:key];
  if (known) return [known intValue];
  const char *type = x->type == kCGPDFObjectTypeDictionary ? ApxPDFNameOf(ApxPDFGet(dict, "Type")) : NULL;
  if (type && (!strcmp(type, "Page") || !strcmp(type, "Pages") || !strcmp(type, "Catalog"))) return 0;
  int n = [self reserve];
  [_numbers setObject:[NSNumber numberWithInt:n] forKey:key];
  [_waiting addObject:[NSArray arrayWithObjects:[NSNumber numberWithInt:n], [ApxPDFPart part:x of:of], nil]];
  return n;
}
static void value(Out *o, id v, int depth) {
  if (depth > 60 || !v || v == [NSNull null]) { say(o, @"null"); return; }
  if ([v isKindOfClass:[ApxPDFWord class]]) name(o, [((ApxPDFWord *)v)->text UTF8String]);
  else if ([v isKindOfClass:[ApxPDFLink class]]) SAY(@"%d 0 R", ((ApxPDFLink *)v)->number);
  else if ([v isKindOfClass:[ApxPDFPart class]]) {
    o->from = ((ApxPDFPart *)v)->of;
    object(o, ((ApxPDFPart *)v)->object, depth);
  }
  else if ([v isKindOfClass:[NSString class]]) words(o, v);
  else if ([v isKindOfClass:[NSData class]]) bytes(o, [v bytes], [v length]);
  else if ([v isKindOfClass:[NSNumber class]]) say(o, CFGetTypeID((CFTypeRef)v) == CFBooleanGetTypeID() ? ([v boolValue] ? @"true" : @"false") : isfinite([v doubleValue]) ? number([v doubleValue]) : @"0");
  else if ([v isKindOfClass:[NSArray class]]) {
    say(o, @"[");
    for (id x in v) { value(o, x, depth + 1); say(o, @" "); }
    say(o, @"]");
  } else if ([v isKindOfClass:[NSDictionary class]]) {
    say(o, @"<<");
    for (NSString *k in v) { name(o, [k UTF8String]); say(o, @" "); value(o, [v objectForKey:k], depth + 1); say(o, @"\n"); }
    say(o, @">>");
  } else say(o, @"null");
}
// A picture that the caller can say with fewer bytes. Not one that is a mask or whose mask is in its numbers.
- (bool)picture:(PDFStream *)s to:(Out *)o {
  PDFDict *d = s->dict;
  const char *type = ApxPDFNameOf(ApxPDFGet(d, "Subtype"));
  if (!_pack || !type || strcmp(type, "Image")) return false;
  const PDFObject *isMask = ApxPDFGet(d, "ImageMask");
  // Those of a picture are met only after it
  PDFStream *masks[2] = {ApxPDFStreamOf(ApxPDFGet(d, "SMask")), ApxPDFStreamOf(ApxPDFGet(d, "Mask"))};
  for (int i = 0; i < 2; i++) if (masks[i]) [_masks addObject:[NSValue valueWithPointer:masks[i]]];
  if ((isMask->type == kCGPDFObjectTypeBoolean && isMask->b) || [_masks containsObject:[NSValue valueWithPointer:s]] || ApxPDFArrayOf(ApxPDFGet(d, "Mask")) || ApxPDFNumber(ApxPDFGet(d, "SMaskInData"), 0) ||
      (masks[0] && ApxPDFArrayOf(ApxPDFGet(masks[0]->dict, "Matte")))) return false;
  CGPDFDataFormat format = CGPDFDataFormatRaw;
  ApxPDFData(s, &format);
  pthread_mutex_lock(&o->from->lock);
  CGImageRef image = ApxPDFPicture(o->from, s);
  pthread_mutex_unlock(&o->from->lock);
  size_t w = 0, h = 0;
  NSData *small = image ? _pack(image, format == CGPDFDataFormatJPEGEncoded, &w, &h) : nil;
  CGImageRelease(image);
  if (!small || [small length] >= s->length) return false;
  SAY(@"<< /Filter /DCTDecode /ColorSpace /DeviceRGB /BitsPerComponent 8 /Width %zu /Height %zu\n", w, h);
  entries(o, d, 0, [NSSet setWithObjects:@"Length", @"Filter", @"DecodeParms", @"F", @"FFilter", @"FDecodeParms", @"DL", @"ColorSpace", @"BitsPerComponent", @"Decode", @"Width", @"Height", nil]);
  stream(o, [small bytes], [small length]);
  return true;
}
- (void)set:(int)n to:(id)v {
  Out x = {_out, _isLocked ? &_lock : NULL, n, self, nil}, *o = &x;
  @autoreleasepool {
    [_places setObject:[NSNumber numberWithUnsignedInteger:[_out length]] forKey:[NSNumber numberWithInt:n]];
    SAY(@"%d 0 obj\n", n);
    ApxPDFPart *part = [v isKindOfClass:[ApxPDFPart class]] ? v : nil;
    PDFStream *s = part ? ApxPDFStreamOf(part->object) : NULL;
    if (s) {
      o->from = part->of;
      if (![self picture:s to:o]) {
        say(o, @"<<\n");
        entries(o, s->dict, 0, [NSSet setWithObject:@"Length"]);
        NSData *data = ApxPDFDecrypted(s);
        stream(o, [data bytes], [data length]);
      }
    } else if ([v isKindOfClass:[ApxPDFBody class]]) {
      ApxPDFBody *b = v;
      NSData *small = packed(b->data);
      say(o, @"<< /Filter /FlateDecode\n");
      for (NSString *k in b->entries) { name(o, [k UTF8String]); say(o, @" "); value(o, [b->entries objectForKey:k], 0); say(o, @"\n"); }
      stream(o, [small bytes], [small length]);
    } else value(o, v, 0);
    say(o, @"\nendobj\n");
  }
}
- (NSData *)fileWithRoot:(int)root info:(int)info {
  while ([_waiting count]) {
    NSArray *first = [[[_waiting lastObject] retain] autorelease];
    [_waiting removeLastObject];
    [self set:[[first objectAtIndex:0] intValue] to:[first objectAtIndex:1]];
  }
  int encrypt = 0;
  if (_isLocked) {
    encrypt = [self reserve];
    _isLocked = false;  // it says how the others are
    bool isLong = _lock.length == 32;
    NSUInteger size = isLong ? 48 : 32;
    NSMutableDictionary *e = [NSMutableDictionary dictionaryWithObjectsAndKeys:[ApxPDFWord word:@"Standard"], @"Filter", [NSNumber numberWithInt:isLong ? 5 : 2], @"V", [NSNumber numberWithInt:isLong ? 6 : 3], @"R", [NSNumber numberWithInt:_lock.length * 8], @"Length",
                                                  [NSNumber numberWithInt:_lock.permissions], @"P", [NSData dataWithBytes:_lock.owner length:size], @"O", [NSData dataWithBytes:_lock.user length:size], @"U", nil];
    if (isLong) {
      NSDictionary *how = [NSDictionary dictionaryWithObjectsAndKeys:[ApxPDFWord word:@"AESV3"], @"CFM", [ApxPDFWord word:@"DocOpen"], @"AuthEvent", [NSNumber numberWithInt:32], @"Length", nil];
      [e setObject:[NSDictionary dictionaryWithObject:how forKey:@"StdCF"] forKey:@"CF"];
      [e setObject:[ApxPDFWord word:@"StdCF"] forKey:@"StmF"];
      [e setObject:[ApxPDFWord word:@"StdCF"] forKey:@"StrF"];
      [e setObject:[NSData dataWithBytes:_lock.ownerKey length:32] forKey:@"OE"];
      [e setObject:[NSData dataWithBytes:_lock.userKey length:32] forKey:@"UE"];
      [e setObject:[NSData dataWithBytes:_lock.sealed length:16] forKey:@"Perms"];
    }
    [self set:encrypt to:e];
  }
  size_t table = [_out length];
  Out x = {_out, NULL, 0, self, nil}, *o = &x;
  SAY(@"xref\n0 %d\n", _next);
  for (int n = 0; n < _next; n++) {
    NSNumber *at = [_places objectForKey:[NSNumber numberWithInt:n]];
    say(o, at ? [NSString stringWithFormat:@"%010lld 00000 n \n", [at longLongValue]] : @"0000000000 65535 f \n");
  }
  SAY(@"trailer\n<< /Size %d /Root %d 0 R ", _next, root);
  if (info) SAY(@"/Info %d 0 R ", info);
  if (encrypt) SAY(@"/Encrypt %d 0 R ", encrypt);
  say(o, @"/ID [");
  bytes(o, _digest, 16);
  bytes(o, _digest, 16);
  SAY(@"] >>\nstartxref\n%zu\n%%%%EOF\n", table);
  return [[_out copy] autorelease];
}
@end
