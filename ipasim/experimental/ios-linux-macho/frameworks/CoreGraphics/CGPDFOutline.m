// Where a link or a line of the outline of a PDF that is read leads to (ISO 32000-1, 12.3). APX_NO_ARC
#import "CGPDFInternal.h"

// The value for a name in a tree of them (7.9.6): `n` names and values by turns, or kids.
static const PDFObject *in_tree(PDFDict *node, const PDFString *key, int depth, int *left) {
  static const PDFObject none = {.type = kCGPDFObjectTypeNull};
  PDFArray *names = ApxPDFArrayOf(ApxPDFGet(node, "Names")), *kids = ApxPDFArrayOf(ApxPDFGet(node, "Kids"));
  for (size_t i = 0; names && i + 1 < names->count; i += 2) {
    const PDFObject *n = ApxPDFAt(names, i);
    if (n->type == kCGPDFObjectTypeString && n->string->length == key->length && !memcmp(n->string->bytes, key->bytes, key->length)) return ApxPDFAt(names, i + 1);
  }
  for (size_t i = 0; kids && depth < 32 && i < kids->count && --*left > 0; i++) {
    const PDFObject *found = in_tree(ApxPDFDictOf(ApxPDFAt(kids, i)), key, depth + 1, left);
    if (found->type != kCGPDFObjectTypeNull) return found;
  }
  return &none;
}
PDFArray *ApxPDFDestination(ApxCGPDFDocument *d, const PDFObject *to) {
  PDFDict *catalog = (PDFDict *)CGPDFDocumentGetCatalog((CGPDFDocumentRef)d);
  int left = 20000;  // branches can lead back to one another
  if (to->type == kCGPDFObjectTypeName) to = ApxPDFGet(ApxPDFDictOf(ApxPDFGet(catalog, "Dests")), to->name);
  else if (to->type == kCGPDFObjectTypeString) to = in_tree(ApxPDFDictOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(catalog, "Names")), "Dests")), to->string, 0, &left);
  if (to->type == kCGPDFObjectTypeDictionary) to = ApxPDFGet(to->dict, "D");
  return ApxPDFArrayOf(to);
}
size_t ApxPDFPageNumber(ApxCGPDFDocument *d, const PDFObject *page) {
  size_t count = CGPDFDocumentGetNumberOfPages((CGPDFDocumentRef)d);
  if (page->type == kCGPDFObjectTypeInteger) return page->i >= 0 && (size_t)page->i < count ? (size_t)page->i + 1 : 0;  // from 0, of another file
  PDFDict *is = ApxPDFDictOf(page);
  return is && is->of == d ? is->page : 0;
}
static NSString *text(const PDFObject *o) {
  return o->type == kCGPDFObjectTypeString ? [(NSString *)CGPDFStringCopyTextString(o->string) autorelease] : nil;
}
static NSArray *lines(ApxCGPDFDocument *d, PDFDict *parent, int depth, int *left) {
  NSMutableArray *all = [NSMutableArray array];
  for (PDFDict *l = ApxPDFDictOf(ApxPDFGet(parent, "First")); l && depth < 32 && --*left > 0; l = ApxPDFDictOf(ApxPDFGet(l, "Next"))) {
    NSMutableDictionary *line = [NSMutableDictionary dictionary];
    [line setObject:text(ApxPDFGet(l, "Title")) ?: @"" forKey:(id)kCGPDFOutlineTitle];
    const PDFObject *to = ApxPDFGet(l, "Dest");
    PDFDict *action = ApxPDFDictOf(ApxPDFGet(l, "A"));
    const char *does = ApxPDFNameOf(ApxPDFGet(action, "S"));
    if (does && !strcmp(does, "GoTo")) to = ApxPDFGet(action, "D");
    NSString *url = does && !strcmp(does, "URI") ? text(ApxPDFGet(action, "URI")) : nil;
    PDFArray *place = ApxPDFDestination(d, to);
    size_t page = place ? ApxPDFPageNumber(d, ApxPDFAt(place, 0)) : 0;
    if (page) {
      [line setObject:[NSNumber numberWithUnsignedInteger:page] forKey:(id)kCGPDFOutlineDestination];
      const char *kind = ApxPDFNameOf(ApxPDFAt(place, 1));
      if (kind && !strcmp(kind, "FitR") && place->count >= 6) {
        double v[4];
        for (size_t i = 0; i < 4; i++) v[i] = ApxPDFNumber(ApxPDFAt(place, i + 2), 0);
        CGRect r = CGRectStandardize(CGRectMake(v[0], v[1], v[2] - v[0], v[3] - v[1]));
        [line setObject:[NSData dataWithBytes:&r length:sizeof r] forKey:(id)kCGPDFOutlineDestinationRect];
      }
    } else if (url && [NSURL URLWithString:url]) {
      [line setObject:[NSURL URLWithString:url] forKey:(id)kCGPDFOutlineDestination];
    }
    NSArray *in = lines(d, l, depth + 1, left);
    if ([in count]) [line setObject:in forKey:(id)kCGPDFOutlineChildren];
    [all addObject:line];
  }
  return all;
}
CFDictionaryRef CGPDFDocumentGetOutline(CGPDFDocumentRef ref) {
  ApxCGPDFDocument *d = (ApxCGPDFDocument *)ref;
  if (!d || !CGPDFDocumentIsUnlocked(ref)) return NULL;
  pthread_mutex_lock(&d->lock);
  if (!d->outline) {
    int left = 100000;  // lines can lead back to one another
    @autoreleasepool {
      NSArray *all = lines(d, ApxPDFDictOf(ApxPDFGet((PDFDict *)CGPDFDocumentGetCatalog(ref), "Outlines")), 0, &left);
      d->outline = [([all count] ? [NSDictionary dictionaryWithObject:all forKey:(id)kCGPDFOutlineChildren] : [NSDictionary dictionary]) retain];
    }
  }
  pthread_mutex_unlock(&d->lock);
  return [d->outline count] ? (CFDictionaryRef)d->outline : NULL;
}
