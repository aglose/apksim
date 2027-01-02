// Tagged PDF files: the tree of what the parts are, and the marked content on the pages that it points to.
#import "check.h"

static NSString *text(CGPDFDictionaryRef d, const char *key) {
  CGPDFStringRef s = NULL;
  return CGPDFDictionaryGetString(d, key, &s) ? CFBridgingRelease(CGPDFStringCopyTextString(s)) : nil;
}
static const char *name(CGPDFDictionaryRef d, const char *key) {
  const char *s = NULL;
  return CGPDFDictionaryGetName(d, key, &s) ? s : "-";
}
static NSString *contents(CGPDFPageRef page) {
  CGPDFContentStreamRef s = CGPDFContentStreamCreateWithPage(page);
  NSMutableString *all = [NSMutableString string];
  CFArrayRef streams = CGPDFContentStreamGetStreams(s);
  for (CFIndex i = 0; i < CFArrayGetCount(streams); i++)
    [all appendString:[[NSString alloc] initWithData:CFBridgingRelease(CGPDFStreamCopyData((CGPDFStreamRef)CFArrayGetValueAtIndex(streams, i), NULL)) encoding:NSISOLatin1StringEncoding]];
  CGPDFContentStreamRelease(s);
  return all;
}
// The tree in brackets: an element by its type, marked content as page:id, a link's place as @page
static NSString *tree(CGPDFDocumentRef d, CGPDFDictionaryRef of, int depth) {
  NSMutableString *s = [NSMutableString string];
  CGPDFArrayRef kids = NULL;
  CGPDFDictionaryGetArray(of, "K", &kids);
  for (size_t i = 0; kids && depth < 9 && i < CGPDFArrayGetCount(kids); i++) {
    CGPDFDictionaryRef k = NULL, page = NULL;
    if (!CGPDFArrayGetDictionary(kids, i, &k)) continue;
    if ([s length]) [s appendString:@" "];
    if (!strcmp(name(k, "Type"), "StructElem")) { [s appendFormat:@"%s(%@)", name(k, "S"), tree(d, k, depth + 1)]; continue; }
    CGPDFDictionaryGetDictionary(k, "Pg", &page);
    size_t n = 1;
    while (n <= CGPDFDocumentGetNumberOfPages(d) && CGPDFPageGetDictionary(CGPDFDocumentGetPage(d, n)) != page) n++;
    CGPDFInteger id = -1;
    CGPDFDictionaryGetInteger(k, "MCID", &id);
    if (id >= 0) [s appendFormat:@"%zu:%ld", n, (long)id];
    else [s appendFormat:@"@%zu", n];
  }
  return s;
}
static void square(CGContextRef c, CGFloat x) { CGContextFillRect(c, CGRectMake(x, 10, 10, 10)); }

void tags(void) {
  NSMutableData *data = [NSMutableData data];
  CGDataConsumerRef to = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
  CGRect media = CGRectMake(0, 0, 100, 50);
  CGContextRef c = CGPDFContextCreate(to, &media, NULL);
  CGDataConsumerRelease(to);
  CGPDFContextEndTag(c);  // of nothing
  CGPDFContextBeginTag(c, CGPDFTagTypeDocument, (__bridge CFDictionaryRef)@{(id)kCGPDFTagPropertyLanguageText: @"de", (id)kCGPDFTagPropertyTitleText: @"Größe"});
  CGPDFContextBeginPage(c, NULL);
  CGContextSaveGState(c);
  CGContextClipToRect(c, CGRectMake(5, 5, 90, 40));
  CGContextSetRGBFillColor(c, 1, 0, 0, 1);
  CGContextMoveToPoint(c, 5, 5);  // a path goes on over a tag
  CGPDFContextBeginTag(c, CGPDFTagTypeHeader1, NULL);
  CGContextAddLineToPoint(c, 15, 5);
  CGContextAddLineToPoint(c, 5, 15);
  CGContextFillPath(c);
  CGPDFContextEndTag(c);
  CGPDFContextBeginTag(c, CGPDFTagTypeFigure, (__bridge CFDictionaryRef)@{(id)kCGPDFTagPropertyAlternativeText: @"a square", (id)kCGPDFTagPropertyActualText: @"no text", @"other": @3});
  CGContextSetAlpha(c, .5);
  CGContextBeginTransparencyLayer(c, NULL);
  square(c, 20);
  CGContextEndTransparencyLayer(c);
  CGPDFContextEndTag(c);
  CGContextRestoreGState(c);
  square(c, 30);  // the document's own
  CGPDFContextBeginTag(c, 9999, NULL);  // no part of the structure
  square(c, 40);
  CGPDFContextBeginTag(c, CGPDFTagTypeParagraph, NULL);
  square(c, 50);
  CGPDFContextEndTag(c);
  CGPDFContextEndTag(c);
  CGPDFContextBeginTag(c, CGPDFTagTypeParagraph, NULL);
  square(c, 60);
  CGPDFContextEndPage(c);
  CGPDFContextBeginPage(c, NULL);
  square(c, 60);  // the paragraph goes on
  CGPDFContextBeginTag(c, CGPDFTagTypeLink, NULL);
  square(c, 70);
  CGPDFContextSetURLForRect(c, (__bridge CFURLRef)[NSURL URLWithString:@"https://example.com/"], CGRectMake(70, 10, 10, 10));
  CGPDFContextEndTag(c);
  CGPDFContextEndTag(c);
  CGPDFContextEndPage(c);
  CGPDFContextBeginPage(c, NULL);
  square(c, 60);
  CGPDFContextBeginTag(c, CGPDFTagTypeSpan, NULL);
  square(c, 75);
  CGContextSetBlendMode(c, kCGBlendModeXOR);  // cairo makes a form of all that is on the page
  square(c, 65);
  CGPDFContextEndPage(c);
  CGPDFContextClose(c);
  CGContextRelease(c);

  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
  CGPDFDocumentRef d = CGPDFDocumentCreateWithProvider(from);
  CGDataProviderRelease(from);
  CGPDFDictionaryRef catalog = CGPDFDocumentGetCatalog(d), info = NULL, root = NULL, find = NULL;
  CGPDFBoolean is = 0;
  CHECK(CGPDFDictionaryGetDictionary(catalog, "MarkInfo", &info) && CGPDFDictionaryGetBoolean(info, "Marked", &is) && is, "a tagged file", "does not say so");
  CHECK(CGPDFDictionaryGetDictionary(catalog, "StructTreeRoot", &root), "the tree of tags", "none");
  if (!root) { CGPDFDocumentRelease(d); return; }
  SAME(tree(d, root, 0), @"Document(H1(1:0) Figure(1:1) 1:2 P(1:3 2:0 Link(2:1 @2)) 3:0 Span(3:1))", "the tree of tags");
  CGPDFArrayRef a = NULL, kids = NULL;
  CGPDFDictionaryRef document = NULL, figure = NULL;
  CGPDFDictionaryGetArray(root, "K", &a);
  CGPDFArrayGetDictionary(a, 0, &document);
  SAME(text(document, "Lang"), @"de", "a tag's language");
  SAME(text(document, "T"), @"Größe", "a tag's title");
  CGPDFDictionaryGetArray(document, "K", &kids);
  CGPDFArrayGetDictionary(kids, 1, &figure);
  SAME(text(figure, "Alt"), @"a square", "what stands for a picture");
  SAME(text(figure, "ActualText"), @"no text", "the text of a picture");
  // From marked content back to its element
  CGPDFArrayRef all = NULL, mine = NULL;
  CGPDFInteger key = -1;
  CGPDFDictionaryRef found = NULL;
  CGPDFDictionaryGetDictionary(root, "ParentTree", &find);
  CGPDFDictionaryGetArray(find, "Nums", &all);
  CGPDFDictionaryGetInteger(CGPDFPageGetDictionary(CGPDFDocumentGetPage(d, 1)), "StructParents", &key);
  CHECK(key == 0 && CGPDFArrayGetArray(all, 1, &mine) && CGPDFArrayGetCount(mine) == 4 && CGPDFArrayGetDictionary(mine, 1, &found) && found == figure, "an element by its content", "not found, %ld", (long)key);
  CGPDFInteger link = -1;
  CGPDFArrayRef notes = NULL;
  CGPDFDictionaryRef note = NULL, element = NULL;
  CGPDFDictionaryGetArray(CGPDFPageGetDictionary(CGPDFDocumentGetPage(d, 2)), "Annots", &notes);
  CGPDFArrayGetDictionary(notes, 0, &note);
  CGPDFDictionaryGetInteger(note, "StructParent", &link);
  for (size_t i = 0; i + 1 < CGPDFArrayGetCount(all); i += 2) {
    CGPDFInteger n = -1;
    if (CGPDFArrayGetInteger(all, i, &n) && n == link) CGPDFArrayGetDictionary(all, i + 1, &element);
  }
  CHECK(element && !strcmp(name(element, "S"), "Link"), "a link's element", "not found, %ld", (long)link);
  NSString *first = contents(CGPDFDocumentGetPage(d, 1));
  NEAR([first componentsSeparatedByString:@"BDC"].count - 1, 4, 0, "marked content");
  NEAR([first componentsSeparatedByString:@"/Artifact BMC"].count - 1, 1, 0, "an artifact");
  NEAR([first componentsSeparatedByString:@"EMC"].count - 1, 5, 0, "ends of marked content");
  CHECK([first rangeOfString:@"0.043"].length == 0, "what stood for the tags", "is still in the page");
  CGContextRef b = bitmap(100, 50);
  CGContextDrawPDFPage(b, CGPDFDocumentGetPage(d, 1));
  PIXEL(at(b, 7, 42), 255, 0, 0, 255, 2, "a path over a tag");
  PIXEL(at(b, 25, 35), 255, 0, 0, 128, 2, "a layer in a tag");
  PIXEL(at(b, 45, 35), 0, 0, 0, 255, 2, "an artifact is drawn");
  PIXEL(at(b, 0, 0), 0, 0, 0, 0, 0, "the corner");
  CGContextRelease(b);
  CGPDFDocumentRelease(d);
  CHECK(!strcmp(CGPDFTagTypeGetName(CGPDFTagTypeHeader1), "/H1") && !CGPDFTagTypeGetName(9999) && !CGPDFTagTypeGetName(112), "names of tags", "%s", CGPDFTagTypeGetName(CGPDFTagTypeHeader1));
}
