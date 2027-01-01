// PDF files that are read: their objects, pages, text and pictures. The samples in Resources/ are by samples.py. As a tool it draws any file:
//   apksim-ios-linux CheckPDF.ipa -- render FILE.pdf OUT [SCALE] [PASSWORD]     OUT-1.ppm, OUT-2.ppm ...; what it is on standard output
#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#include <sys/resource.h>
#import "check.h"

int failures, checks;

static int render(int argc, char **argv) {
  CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)argv[2], (CFIndex)strlen(argv[2]), false);
  CGPDFDocumentRef d = CGPDFDocumentCreateWithURL(url);
  double scale = argc > 4 ? atof(argv[4]) : 1;
  CFRelease(url);
  if (d && argc > 5) CGPDFDocumentUnlockWithPassword(d, argv[5]);
  size_t count = CGPDFDocumentGetNumberOfPages(d);
  printf("pages %zu%s\n", count, !d ? " (no document)" : CGPDFDocumentIsUnlocked(d) ? "" : " (locked)");
  for (size_t n = 1; n <= count && n <= 3; n++) {
    @autoreleasepool {
      CGPDFPageRef page = CGPDFDocumentGetPage(d, n);
      CGRect box = CGRectIntersection(CGPDFPageGetBoxRect(page, kCGPDFCropBox), CGPDFPageGetBoxRect(page, kCGPDFMediaBox));
      bool turned = CGPDFPageGetRotationAngle(page) % 180;
      size_t w = (size_t)ceil((turned ? box.size.height : box.size.width) * scale), h = (size_t)ceil((turned ? box.size.width : box.size.height) * scale);
      if (!w || !h || w * h > 40000000) continue;
      CGContextRef c = bitmap(w, h);
      CGContextSetRGBFillColor(c, 1, 1, 1, 1);
      CGContextFillRect(c, CGRectMake(0, 0, w, h));
      CGContextScaleCTM(c, scale, scale);
      CGContextConcatCTM(c, CGPDFPageGetDrawingTransform(page, kCGPDFCropBox, CGRectMake(0, 0, w / scale, h / scale), 0, true));
      CGContextDrawPDFPage(c, page);
      char name[1024];
      snprintf(name, sizeof name, "%s-%zu.ppm", argv[3], n);
      FILE *f = fopen(name, "wb");
      if (!f) return printf("%s: not written\n", name), 1;
      fprintf(f, "P6 %zu %zu 255\n", w, h);
      const uint8_t *p = CGBitmapContextGetData(c);
      for (size_t y = 0; y < h; y++)
        for (size_t x = 0; x < w; x++) fwrite(p + y * CGBitmapContextGetBytesPerRow(c) + x * 4, 1, 3, f);
      fclose(f);
      CGContextRelease(c);
    }
  }
  CGPDFDocumentRelease(d);
  return 0;
}

CGContextRef bitmap(size_t w, size_t h) {
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  return c;
}

Px at(CGContextRef c, int x, int y) {
  const uint8_t *p = (const uint8_t *)CGBitmapContextGetData(c) + (size_t)y * CGBitmapContextGetBytesPerRow(c) + (size_t)x * 4;
  return (Px){p[0], p[1], p[2], p[3]};
}

static CGPDFDocumentRef sample(NSString *name) CF_RETURNS_RETAINED {
  return CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSBundle.mainBundle URLForResource:name withExtension:@"pdf"]);
}
static CGPDFDocumentRef from_data(NSData *data) CF_RETURNS_RETAINED {
  CGDataProviderRef p = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
  CGPDFDocumentRef d = CGPDFDocumentCreateWithProvider(p);
  CGDataProviderRelease(p);
  return d;
}
static CGContextRef drawn(CGPDFPageRef page, size_t w, size_t h, double scale) CF_RETURNS_RETAINED {  // on white
  CGContextRef c = bitmap((size_t)(w * scale), (size_t)(h * scale));
  CGContextSetRGBFillColor(c, 1, 1, 1, 1);
  CGContextFillRect(c, CGRectMake(0, 0, w * scale, h * scale));
  CGContextScaleCTM(c, scale, scale);
  CGContextDrawPDFPage(c, page);
  return c;
}

static void page_one(void) {
  CGPDFDocumentRef d = sample(@"plain");
  CGContextRef c = drawn(CGPDFDocumentGetPage(d, 1), 200, 200, 1);
  CGPDFDocumentRelease(d);
#define ON(x, y, r, g, b, name) PIXEL(at(c, x, 199 - (y)), r, g, b, 255, 3, name)  // counted from the bottom, as in samples.py
#define WHITE(x, y, name) ON(x, y, 255, 255, 255, name)
  ON(25, 175, 255, 0, 0, "RGB");
  ON(65, 175, 255, 0, 255, "CMYK");
  ON(145, 175, 0, 128, 128, "a separation, by a calculator function");
  Px lab = at(c, 105, 24);
  CHECK(lab.r < 20 && abs(lab.g - 168) < 12 && abs(lab.b - 70) < 12, "Lab", "got %d %d %d", lab.r, lab.g, lab.b);
  ON(15, 125, 0, 0, 255, "f*");
  WHITE(25, 135, "the hole of f*");
  Px first = at(c, 51, 64), last = at(c, 78, 64);
  CHECK(first.r > 220 && first.g < 35, "an axial shading's start", "got %d %d %d", first.r, first.g, first.b);
  ON(64, 135, 8, 247, 0, "the middle of functions in a row");
  CHECK(last.b > 220 && last.g < 35, "an axial shading's end, by samples", "got %d %d %d", last.r, last.g, last.b);
  Px center = at(c, 105, 64), half = at(c, 112, 64);
  CHECK(center.r < 20, "a radial shading's center", "got %d", center.r);
  CHECK(abs(half.r - 128) < 12, "a radial shading's middle", "got %d", half.r);
  WHITE(92, 122, "a radial shading beyond its end");
  ON(132, 121, 255, 128, 0, "a tile");
  ON(135, 125, 0, 128, 255, "a tile's other part");
  WHITE(135, 121, "between tiles");
  ON(140, 129, 255, 128, 0, "the next tile");
  ON(172, 130, 255, 0, 255, "a tile without colours of its own");
  WHITE(179, 130, "between those");
  ON(185, 130, 255, 0, 255, "the next of those");
  ON(25, 95, 128, 0, 0, "alpha");
  ON(65, 105, 0, 255, 255, "a form that is turned");
  ON(75, 85, 0, 0, 0, "a form's corner");
  WHITE(55, 95, "outside of a form's box");
  ON(95, 95, 0, 0, 255, "a soft mask's white");
  ON(115, 95, 128, 128, 255, "a soft mask's gray");
  WHITE(145, 95, "a layer that is off");
  ON(177, 103, 255, 0, 0, "an inline picture's first");
  ON(192, 103, 0, 255, 0, "an inline picture's second");
  ON(177, 87, 0, 0, 255, "an inline picture's third");
  ON(192, 87, 255, 255, 0, "an inline picture's fourth");
  ON(13, 55, 255, 0, 0, "an indexed picture's first");
  ON(21, 55, 0, 255, 0, "an indexed picture's second");
  ON(28, 55, 0, 0, 255, "an indexed picture's third");
  ON(36, 55, 0, 0, 0, "an indexed picture's fourth");
  WHITE(57, 55, "a colour that is left out");
  ON(72, 55, 128, 128, 128, "a colour that is not");
  ON(95, 55, 0, 255, 255, "a picture where its mask is white");
  WHITE(115, 55, "a picture where its mask is black");
  ON(137, 62, 0, 128, 0, "a stencil");
  WHITE(152, 62, "a stencil's hole");
  WHITE(137, 47, "a stencil's second row");
  ON(152, 47, 0, 128, 0, "a stencil's second row, painted");
  ON(180, 55, 0, 0, 0, "a fax");
  WHITE(168, 43, "a fax's corner");
  ON(15, 18, 255, 0, 0, "a letter that is a drawing");
  ON(25, 12, 255, 0, 0, "the next such letter");
  WHITE(25, 18, "above that letter");
  WHITE(38, 15, "the space between words");
  ON(50, 15, 255, 0, 0, "after that space");
  ON(82, 20, 0, 0, 255, "a clip by a letter");
  WHITE(73, 20, "outside of that letter");
  ON(14, 155, 0, 0, 0, "a dash");
  WHITE(20, 155, "between dashes");
  ON(26, 155, 0, 0, 0, "the next dash");
  int ink = 0;
  for (int y = 180; y < 192; y++) for (int x = 108; x < 200; x++) ink += at(c, x, y).r < 128;
  CHECK(ink > 60 && ink < 400, "text", "%d dark pixels", ink);
  CGContextRelease(c);
}

static void same_as_plain(void) {
  CGPDFDocumentRef d = sample(@"plain");
  CGContextRef want = drawn(CGPDFDocumentGetPage(d, 1), 200, 200, 1);
  CGPDFDocumentRelease(d);
  static const struct { const char *name, *password; bool encrypted; } files[] = {{"damaged"}, {"streams"}, {"linear"}, {"rc4-40", "user", true}, {"rc4-40", "owner", true}, {"rc4-128", NULL, true}, {"aes-128", "user", true},
                                                                                  {"aes-128", "owner", true}, {"aes-256", "user", true}, {"aes-256", "owner", true}};
  for (size_t i = 0; i < sizeof files / sizeof *files; i++) {
    const char *name = files[i].name;
    d = sample(@(name));
    CHECK(d && CGPDFDocumentIsEncrypted(d) == files[i].encrypted, name, "encrypted: %d", CGPDFDocumentIsEncrypted(d));
    CHECK(CGPDFDocumentIsUnlocked(d) == !files[i].password, name, "unlocked: %d", CGPDFDocumentIsUnlocked(d));
    if (files[i].password) {
      CHECK(!CGPDFDocumentUnlockWithPassword(d, "wrong"), name, "opened by a wrong password");
      CHECK(!CGPDFDocumentGetPage(d, 1), name, "a page of a file that is locked");
      CHECK(CGPDFDocumentUnlockWithPassword(d, files[i].password) && CGPDFDocumentIsUnlocked(d), name, "not opened by %s", files[i].password);
    }
    NEAR(CGPDFDocumentGetNumberOfPages(d), 2, 0, name);
    CGPDFStringRef title = NULL;
    CHECK(CGPDFDictionaryGetString(CGPDFDocumentGetInfo(d), "Title", &title), name, "no title");
    SAME(CFBridgingRelease(CGPDFStringCopyTextString(title)), @"Samples", name);
    CGContextRef c = drawn(CGPDFDocumentGetPage(d, 1), 200, 200, 1);
    CHECK(!memcmp(CGBitmapContextGetData(c), CGBitmapContextGetData(want), 200 * 200 * 4), name, "the page is another");
    CGContextRelease(c);
    CGPDFDocumentRelease(d);
  }
  CGContextRelease(want);
  d = sample(@"rc4-128");
  CHECK(!CGPDFDocumentAllowsPrinting(d) && CGPDFDocumentAllowsCopying(d), "permissions", "%d %d", CGPDFDocumentAllowsPrinting(d), CGPDFDocumentAllowsCopying(d));
  CGPDFDocumentUnlockWithPassword(d, "owner");
  CHECK(CGPDFDocumentAllowsPrinting(d), "the owner's permissions", "may not print");
  CGPDFDocumentRelease(d);
  d = sample(@"aes-256");
  CGPDFDocumentUnlockWithPassword(d, "user");
  CHECK(CGPDFDocumentAllowsPrinting(d) && !CGPDFDocumentAllowsCopying(d), "permissions by revision 6", "%d %d", CGPDFDocumentAllowsPrinting(d), CGPDFDocumentAllowsCopying(d));
  CGPDFDocumentRelease(d);
}

static void codecs(void) {
  static const char *const names[] = {"raw", "fax", "fax3", "jbig2 0", "jbig2 1", "jbig2 2", "jbig2 3", "jbig2 fax", "jbig2 refined 0", "jbig2 refined 1", "jbig2 letters", "jbig2 halftone",
                                      "raw gray", "jpx gray", "jpx stream", "jpx indexed", "dct gray", "lzw", "run", "hex", "85", "brotli", "png up", "tiff predictor",
                                      "raw rgb", "jpx rgb", "jpx alpha", "dct rgb", "dct cmyk", "16 bits", "matte"};
  CGPDFDocumentRef d = sample(@"codecs");
  CGContextRef c = drawn(CGPDFDocumentGetPage(d, 1), 220, 220, 2);
  for (int i = 0; i < 31; i++) {
    int like = i / 12 * 12, worst = 0, ink = 0;
    bool half = !strcmp(names[i], "jpx alpha") || !strcmp(names[i], "matte");
    for (int y = 0; y < 64; y++)
      for (int x = 0; x < 64; x++) {
        Px a = at(c, 8 + i % 6 * 72 + x, 8 + i / 6 * 72 + y), b = at(c, 8 + like % 6 * 72 + x, 8 + like / 6 * 72 + y);
        if (half) b = (Px){(b.r + 255) / 2, (b.g + 255) / 2, (b.b + 255) / 2, 255};
        worst = MAX(worst, MAX(abs(a.r - b.r), MAX(abs(a.g - b.g), abs(a.b - b.b))));
        ink += a.r < 200;
      }
    CHECK(worst <= (strstr(names[i], "dct") ? 4 : half ? 2 : 0), names[i], "differs by %d", worst);
    CHECK(ink > 900 && ink < 4000, names[i], "%d dark pixels", ink);
  }
  CGContextRelease(c);
  // What a stream's data is, for an app that decodes it itself
  CGPDFDictionaryRef resources = NULL, pictures = NULL;
  CGPDFDictionaryGetDictionary(CGPDFPageGetDictionary(CGPDFDocumentGetPage(d, 1)), "Resources", &resources);
  CHECK(CGPDFDictionaryGetDictionary(resources, "XObject", &pictures) && CGPDFDictionaryGetCount(pictures) == 31, "the pictures", "%zu", CGPDFDictionaryGetCount(pictures));
  static const struct { const char *name; CGPDFDataFormat format; size_t length; } data[] = {{"I12", CGPDFDataFormatRaw, 1024}, {"I13", CGPDFDataFormatJPEG2000, 0}, {"I16", CGPDFDataFormatJPEGEncoded, 0}, {"I21", CGPDFDataFormatRaw, 1024}, {"I3", CGPDFDataFormatRaw, 512}};
  for (int i = 0; i < 5; i++) {
    CGPDFStreamRef s = NULL;
    CGPDFDataFormat format = 9;
    CGPDFDictionaryGetStream(pictures, data[i].name, &s);
    NSData *bytes = CFBridgingRelease(CGPDFStreamCopyData(s, &format));
    CHECK(format == data[i].format && (data[i].length ? bytes.length == data[i].length : bytes.length > 100), data[i].name, "format %d, %zu bytes", (int)format, (size_t)bytes.length);
    if (format != CGPDFDataFormatJPEGEncoded) continue;
    CGSize size = [UIImage imageWithData:bytes].size;
    CHECK(size.width == 32 && size.height == 32, "a JPEG of a stream", "%g x %g", size.width, size.height);
  }
  CGPDFDocumentRelease(d);
}

static void objects(void) {
  CGPDFDocumentRef d = sample(@"plain");
  int major = 0, minor = 0;
  CGPDFDocumentGetVersion(d, &major, &minor);
  CHECK(major == 1 && minor == 5, "version", "%d.%d", major, minor);
  CGPDFStringRef text = NULL;
  CGPDFDictionaryGetString(CGPDFDocumentGetInfo(d), "Author", &text);
  SAME(CFBridgingRelease(CGPDFStringCopyTextString(text)), @"\u00c9", "UTF-16");
  CHECK(CGPDFDictionaryGetString(CGPDFDocumentGetCatalog(d), "Lang", &text) && !memcmp(CGPDFStringGetBytePtr(text), "en", 2), "the catalog", "no language");
  CHECK(CGPDFArrayGetCount(CGPDFDocumentGetID(d)) == 2 && CGPDFArrayGetString(CGPDFDocumentGetID(d), 1, &text) && CGPDFStringGetLength(text) == 16 && CGPDFStringGetBytePtr(text)[15] == 0xFF, "the identifier", "not there");
  CHECK(!CGPDFDocumentGetPage(d, 0) && !CGPDFDocumentGetPage(d, 3), "pages that are not there", "one is");

  CGPDFPageRef page = CGPDFDocumentGetPage(d, 1);
  CHECK(CGPDFPageGetDocument(page) == d && CGPDFPageGetPageNumber(page) == 1, "a page", "number %zu", CGPDFPageGetPageNumber(page));
  RECT(CGPDFPageGetBoxRect(page, kCGPDFMediaBox), 0, 0, 200, 200, 0, "the media box, which the page has from above");
  RECT(CGPDFPageGetBoxRect(page, kCGPDFTrimBox), 5, 5, 190, 190, 0, "the trim box");
  RECT(CGPDFPageGetBoxRect(page, kCGPDFArtBox), 0, 0, 200, 200, 0, "the art box, which is the crop box");
  page = CGPDFDocumentGetPage(d, 2);
  RECT(CGPDFPageGetBoxRect(page, kCGPDFMediaBox), 0, 0, 200, 300, 0, "the page's own media box");
  RECT(CGPDFPageGetBoxRect(page, kCGPDFCropBox), 50, 50, 100, 200, 0, "the crop box");
  NEAR(CGPDFPageGetRotationAngle(page), 90, 0, "the angle");
  // Turned by 90 degrees clockwise, 100 x 200 fits into 200 x 100
  CGAffineTransform m = CGPDFPageGetDrawingTransform(page, kCGPDFCropBox, CGRectMake(0, 0, 200, 100), 0, true);
  RECT(CGRectApplyAffineTransform(CGRectMake(50, 50, 100, 200), m), 0, 0, 200, 100, 1e-9, "the drawing transform");
  CGPoint p = CGPointApplyAffineTransform(CGPointMake(50, 50), m);
  CHECK(fabs(p.x) < 1e-9 && fabs(p.y - 100) < 1e-9, "where the lower left corner goes", "%g, %g", p.x, p.y);
  CGContextRef c = bitmap(200, 100);
  CGContextSetRGBFillColor(c, 1, 1, 1, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 200, 100));
  CGContextConcatCTM(c, m);
  CGContextDrawPDFPage(c, page);
  PIXEL(at(c, 100, 25), 255, 255, 255, 255, 1, "a turned page's empty side");
  PIXEL(at(c, 100, 75), 0, 128, 0, 255, 1, "a turned page's other side");
  CGContextRelease(c);

  CGPDFDictionaryRef t = NULL;
  CHECK(CGPDFDictionaryGetDictionary(CGPDFPageGetDictionary(page), "Test", &t) && CGPDFDictionaryGetCount(t) == 8, "a dictionary", "%zu", CGPDFDictionaryGetCount(t));
  CGPDFBoolean yes = 0;
  CGPDFInteger whole = 0;
  CGPDFReal part = 0, wide = 0;
  const char *name = NULL;
  CHECK(CGPDFDictionaryGetBoolean(t, "Yes", &yes) && yes, "a boolean", "%d", yes);
  CHECK(CGPDFDictionaryGetInteger(t, "Whole", &whole) && whole == 7, "an integer", "%ld", (long)whole);
  CHECK(CGPDFDictionaryGetNumber(t, "Whole", &wide) && wide == 7, "an integer as a number", "%g", wide);
  CHECK(CGPDFDictionaryGetNumber(t, "Part", &part) && part == 2.5 && !CGPDFDictionaryGetName(t, "Part", &name), "a number", "%g", part);
  CHECK(CGPDFDictionaryGetName(t, "Name", &name) && !strcmp(name, "A B"), "a name", "%s", name);
  CGPDFDictionaryGetString(t, "Text", &text);
  SAME(CFBridgingRelease(CGPDFStringCopyTextString(text)), @"a(b)A", "escapes");
  CGPDFDictionaryGetString(t, "Wide", &text);
  SAME(CFBridgingRelease(CGPDFStringCopyTextString(text)), @"\u00e9!", "a hexadecimal string");
  CGPDFDictionaryGetString(t, "When", &text);
  NEAR([(NSDate *)CFBridgingRelease(CGPDFStringCopyDate(text)) timeIntervalSince1970], 1709204445, 0, "a date");
  CGPDFArrayRef list = NULL;
  CHECK(CGPDFDictionaryGetArray(t, "List", &list) && CGPDFArrayGetCount(list) == 4 && CGPDFArrayGetNull(list, 2) && !CGPDFArrayGetNull(list, 1) && !CGPDFArrayGetNull(list, 9), "an array", "%zu", CGPDFArrayGetCount(list));
  __block int seen = 0;
  CGPDFArrayApplyBlock(list, ^bool(size_t index, CGPDFObjectRef value, void *info) { return seen += (int)CGPDFObjectGetType(value), index < 1; }, NULL);
  NEAR(seen, kCGPDFObjectTypeInteger + kCGPDFObjectTypeReal, 0, "objects of an array, up to one");
  NSMutableSet *keys = [NSMutableSet set];
  CGPDFDictionaryApplyBlock(t, ^bool(const char *key, CGPDFObjectRef value, void *info) { return [keys addObject:@(key)], true; }, NULL);
  SAME(keys, ([NSSet setWithObjects:@"Yes", @"Whole", @"Part", @"Name", @"Text", @"Wide", @"List", @"When", nil]), "keys");
  CGPDFDocumentRelease(d);
  for (NSData *bad in @[[NSData data], [@"%PDF-1.4" dataUsingEncoding:NSASCIIStringEncoding], [@"not one" dataUsingEncoding:NSASCIIStringEncoding]]) {
    d = from_data(bad);
    CHECK(!CGPDFDocumentGetNumberOfPages(d), "a file that is not one", "has pages");
    CGPDFDocumentRelease(d);
  }
}

typedef struct { int shows, stops; double size, colors[3]; char font[16]; NSMutableString *__unsafe_unretained text; } Found;
static void on_font(CGPDFScannerRef s, void *info) {
  Found *f = info;
  const char *name = NULL;
  CGPDFScannerPopNumber(s, &f->size);
  if (!CGPDFScannerPopName(s, &name)) return;
  strlcpy(f->font, name, sizeof f->font);
  CGPDFObjectRef font = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "Font", name);
  CGPDFDictionaryRef d = NULL;
  CHECK(CGPDFObjectGetValue(font, kCGPDFObjectTypeDictionary, &d) && CGPDFDictionaryGetName(d, "Subtype", &name), "a font of a content stream", "not there");
}
static void on_show(CGPDFScannerRef s, void *info) {
  CGPDFArrayRef a = NULL;
  Found *f = info;
  if (!CGPDFScannerPopArray(s, &a)) return;
  f->shows++;
  for (size_t i = 0; i < CGPDFArrayGetCount(a); i++) {
    CGPDFStringRef t = NULL;
    if (CGPDFArrayGetString(a, i, &t)) [f->text appendString:CFBridgingRelease(CGPDFStringCopyTextString(t))];
  }
}
static void on_color(CGPDFScannerRef s, void *info) {
  for (int i = 2; i >= 0; i--) CGPDFScannerPopNumber(s, &((Found *)info)->colors[i]);
  CHECK(!CGPDFScannerPopNumber(s, NULL), "operands that are not there", "one more");
}
static void on_stop(CGPDFScannerRef s, void *info) {
  ((Found *)info)->stops++;
  CGPDFScannerStop(s);
}
static void scanner(void) {
  CGPDFDocumentRef d = sample(@"plain");
  CGPDFContentStreamRef cs = CGPDFContentStreamCreateWithPage(CGPDFDocumentGetPage(d, 1));
  CGPDFOperatorTableRef t = CGPDFOperatorTableCreate();
  CGPDFOperatorTableSetCallback(t, "Tf", on_font);
  CGPDFOperatorTableSetCallback(t, "TJ", on_show);
  CGPDFOperatorTableSetCallback(t, "rg", on_color);
  NSMutableString *text = [NSMutableString string];
  Found f = {.text = text};
  CGPDFScannerRef s = CGPDFScannerCreate(cs, t, &f);
  CHECK(CGPDFScannerScan(s), "scanning", "stopped");
  CGPDFScannerRelease(s);
  CHECK(f.shows == 1 && f.size == 12 && !strcmp(f.font, "Text"), "what was scanned", "%d, %g, %s", f.shows, f.size, f.font);
  SAME(text, @"Hello \u00e9", "the text");
  CHECK(f.colors[0] == 0 && f.colors[2] == 1, "the last colour", "%g %g %g", f.colors[0], f.colors[1], f.colors[2]);
  NEAR(CFArrayGetCount(CGPDFContentStreamGetStreams(cs)), 2, 0, "a page's streams");
  CGPDFOperatorTableSetCallback(t, "re", on_stop);
  s = CGPDFScannerCreate(cs, t, &f);
  CGPDFScannerScan(s);
  NEAR(f.stops, 1, 0, "a scanner that was stopped");
  CGPDFScannerRelease(s);
  CGPDFOperatorTableRelease(t);
  CGPDFContentStreamRelease(cs);
  CGPDFDocumentRelease(d);
}

// What the app writes itself
static void written(void) {
  NSData *data = [[[UIGraphicsPDFRenderer alloc] initWithBounds:CGRectMake(0, 0, 100, 150)] PDFDataWithActions:^(UIGraphicsPDFRendererContext *r) {
    [r beginPage];
    [UIColor.redColor setFill];
    UIRectFill(CGRectMake(10, 10, 30, 30));
    [@"Words" drawAtPoint:CGPointMake(10, 60) withAttributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:20]}];
    CGContextRef dots = bitmap(2, 1);
    CGContextSetRGBFillColor(dots, 0, 0, 1, 1);
    CGContextFillRect(dots, CGRectMake(0, 0, 1, 1));
    CGImageRef i = CGBitmapContextCreateImage(dots);
    [[UIImage imageWithCGImage:i] drawInRect:CGRectMake(50, 10, 40, 20)];
    CGImageRelease(i);
    CGContextRelease(dots);
    CGContextSetAlpha(r.CGContext, .5);
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(50, 100, 40, 40)] fill];
    [r beginPageWithBounds:CGRectMake(0, 0, 60, 40) pageInfo:@{}];
    [UIColor.greenColor setFill];
    UIRectFill(r.pdfContextBounds);
  }];
  CGPDFDocumentRef d = from_data(data);
  NEAR(CGPDFDocumentGetNumberOfPages(d), 2, 0, "pages that were written");
  RECT(CGPDFPageGetBoxRect(CGPDFDocumentGetPage(d, 1), kCGPDFMediaBox), 0, 0, 100, 150, .01, "a page that was written");
  RECT(CGPDFPageGetBoxRect(CGPDFDocumentGetPage(d, 2), kCGPDFMediaBox), 0, 0, 60, 40, .01, "one of another size");
  CGContextRef c = drawn(CGPDFDocumentGetPage(d, 1), 100, 150, 1);
  PIXEL(at(c, 25, 25), 255, 0, 0, 255, 2, "a square that was written");
  PIXEL(at(c, 45, 25), 255, 255, 255, 255, 2, "beside it");
  PIXEL(at(c, 55, 20), 0, 0, 255, 255, 2, "a picture that was written");
  PIXEL(at(c, 85, 20), 255, 255, 255, 255, 2, "its clear half");
  PIXEL(at(c, 70, 120), 255, 128, 128, 255, 3, "alpha that was written");
  int ink = 0;
  for (int y = 60; y < 85; y++) for (int x = 10; x < 90; x++) ink += at(c, x, y).g < 128;
  CHECK(ink > 100 && ink < 900, "text that was written", "%d dark pixels", ink);
  CGContextRelease(c);
  c = drawn(CGPDFDocumentGetPage(d, 2), 60, 40, 1);
  PIXEL(at(c, 30, 20), 0, 255, 0, 255, 2, "the second page");
  CGContextRelease(c);
  CGPDFDocumentRelease(d);
}

static NSData *box(double x, double y, double w, double h) { CGRect r = CGRectMake(x, y, w, h); return [NSData dataWithBytes:&r length:sizeof r]; }
static CGRect numbers(CGPDFDictionaryRef d, const char *key) {
  CGPDFArrayRef a = NULL;
  CGPDFReal v[4] = {0};
  if (CGPDFDictionaryGetArray(d, key, &a)) for (size_t i = 0; i < 4; i++) CGPDFArrayGetNumber(a, i, &v[i]);
  return CGRectMake(v[0], v[1], v[2] - v[0], v[3] - v[1]);
}
// Beside the pages: boxes, links, an outline, words about the file and passwords
static void finished(void) {
  NSMutableData *data = [NSMutableData data];
  CGDataConsumerRef to = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
  CGRect media = CGRectMake(100, 200, 80, 60);
  CGContextRef c = CGPDFContextCreate(to, &media, (__bridge CFDictionaryRef)@{(id)kCGPDFContextTitle: @"Größe", (id)kCGPDFContextKeywords: @[@"one", @"two"], (id)kCGPDFContextOwnerPassword: @"boss", (id)kCGPDFContextUserPassword: @"guest",
    (id)kCGPDFContextEncryptionKeyLength: @128, (id)kCGPDFContextAllowsCopying: @NO, (id)kCGPDFContextCropBox: box(110, 210, 60, 40)});
  for (int n = 1; n <= 2; n++) {
    CGPDFContextBeginPage(c, n == 2 ? (__bridge CFDictionaryRef)@{(id)kCGPDFContextTrimBox: box(120, 220, 10, 10)} : NULL);
    CGContextSetRGBFillColor(c, n == 1, 0, n == 2, 1);
    CGContextFillRect(c, CGRectMake(100, 200, 40, 60));
    if (n == 1) {
      CGPDFContextSetURLForRect(c, (__bridge CFURLRef)[NSURL URLWithString:@"https://example.com/a?b=c"], CGRectMake(100, 200, 20, 10));
      CGPDFContextSetDestinationForRect(c, CFSTR("Ziel ü"), CGRectMake(120, 200, 20, 10));
    } else {
      CGPDFContextAddDestinationAtPoint(c, CFSTR("Ziel ü"), CGPointMake(110, 250));
    }
    CGPDFContextEndPage(c);
  }
  CGPDFContextAddDocumentMetadata(c, (__bridge CFDataRef)[@"<x/>" dataUsingEncoding:NSUTF8StringEncoding]);
  NSDictionary *inner = @{(id)kCGPDFOutlineTitle: @"Inner", (id)kCGPDFOutlineDestination: @2, (id)kCGPDFOutlineDestinationRect: box(110, 220, 30, 10)};
  CGPDFContextSetOutline(c, (__bridge CFDictionaryRef)@{(id)kCGPDFOutlineChildren: @[@{(id)kCGPDFOutlineTitle: @"Überall", (id)kCGPDFOutlineDestination: @1, (id)kCGPDFOutlineChildren: @[inner]},
                                                                                     @{(id)kCGPDFOutlineTitle: @"Web", (id)kCGPDFOutlineDestination: [NSURL URLWithString:@"https://example.com/"]}]});
  CGPDFContextClose(c);
  CGContextRelease(c);
  CGDataConsumerRelease(to);

  CGPDFDocumentRef d = from_data(data);
  CHECK(CGPDFDocumentIsEncrypted(d) && !CGPDFDocumentIsUnlocked(d) && !CGPDFDocumentUnlockWithPassword(d, "nobody"), "a password", "not needed");
  CHECK(CGPDFDocumentUnlockWithPassword(d, "guest") && CGPDFDocumentAllowsPrinting(d) && !CGPDFDocumentAllowsCopying(d), "the user's password", "%d %d", CGPDFDocumentAllowsPrinting(d), CGPDFDocumentAllowsCopying(d));
  CHECK(CGPDFDocumentUnlockWithPassword(d, "boss") && CGPDFDocumentAllowsCopying(d), "the owner's password", "may not copy");
  NEAR(CGPDFDocumentGetNumberOfPages(d), 2, 0, "pages of a file that is finished");
  CGPDFStringRef s = NULL;
  CGPDFDictionaryGetString(CGPDFDocumentGetInfo(d), "Title", &s);
  SAME(CFBridgingRelease(CGPDFStringCopyTextString(s)), @"Größe", "the title");
  CGPDFDictionaryGetString(CGPDFDocumentGetInfo(d), "Keywords", &s);
  SAME(CFBridgingRelease(CGPDFStringCopyTextString(s)), @"one,two", "keywords");
  CGPDFArrayRef a = NULL;
  CHECK(CGPDFDictionaryGetArray(CGPDFDocumentGetInfo(d), "AAPL:Keywords", &a) && CGPDFArrayGetCount(a) == 2, "keywords one by one", "%zu", CGPDFArrayGetCount(a));
  CGPDFStreamRef m = NULL;
  CHECK(CGPDFDictionaryGetStream(CGPDFDocumentGetCatalog(d), "Metadata", &m), "metadata", "none");
  SAME([[NSString alloc] initWithData:CFBridgingRelease(CGPDFStreamCopyData(m, NULL)) encoding:NSUTF8StringEncoding], @"<x/>", "metadata");
  // Its boxes count from the corner of the media box, which is where the page begins here
  CGPDFPageRef one = CGPDFDocumentGetPage(d, 1), two = CGPDFDocumentGetPage(d, 2);
  RECT(CGPDFPageGetBoxRect(one, kCGPDFCropBox), 10, 10, 60, 40, .01, "a crop box for all pages");
  RECT(CGPDFPageGetBoxRect(two, kCGPDFTrimBox), 20, 20, 10, 10, .01, "a page's own box");
  c = drawn(two, 80, 60, 1);
  PIXEL(at(c, 20, 30), 0, 0, 255, 255, 2, "a page of it");
  CGContextRelease(c);
  CHECK(CGPDFDictionaryGetArray(CGPDFPageGetDictionary(one), "Annots", &a) && CGPDFArrayGetCount(a) == 2, "links", "%zu", CGPDFArrayGetCount(a));
  CGPDFDictionaryRef l = NULL, action = NULL;
  CGPDFArrayGetDictionary(a, 0, &l);
  RECT(numbers(l, "Rect"), 0, 0, 20, 10, .01, "where a link is");
  CHECK(CGPDFDictionaryGetDictionary(l, "A", &action) && CGPDFDictionaryGetString(action, "URI", &s), "a link's address", "none");
  SAME(CFBridgingRelease(CGPDFStringCopyTextString(s)), @"https://example.com/a?b=c", "a link's address");
  CGPDFArrayGetDictionary(a, 1, &l);
  CGPDFDictionaryGetString(l, "Dest", &s);
  SAME(CFBridgingRelease(CGPDFStringCopyTextString(s)), @"Ziel ü", "a link within the file");
  NSDictionary *o = (__bridge NSDictionary *)CGPDFDocumentGetOutline(d);
  NSArray *lines = o[(id)kCGPDFOutlineChildren];
  SAME([lines valueForKey:(id)kCGPDFOutlineTitle], (@[@"Überall", @"Web"]), "the outline");
  SAME(lines.firstObject[(id)kCGPDFOutlineDestination], @1, "a line's page");
  SAME(lines.lastObject[(id)kCGPDFOutlineDestination], [NSURL URLWithString:@"https://example.com/"], "a line's address");
  NSDictionary *deep = [lines.firstObject[(id)kCGPDFOutlineChildren] firstObject];
  SAME(deep[(id)kCGPDFOutlineDestination], @2, "a line in a line");
  SAME(deep[(id)kCGPDFOutlineDestinationRect], box(10, 20, 30, 10), "its rectangle");
  CGPDFDocumentRelease(d);
  data = [NSMutableData data];
  UIGraphicsBeginPDFContextToData(data, CGRectMake(0, 0, 100, 50), nil);
  UIGraphicsBeginPDFPage();
  UIGraphicsSetPDFContextURLForRect([NSURL URLWithString:@"https://example.com/"], CGRectMake(1, 2, 3, 4));
  UIGraphicsSetPDFContextDestinationForRect(@"there", CGRectMake(5, 6, 7, 8));
  UIGraphicsAddPDFContextDestinationAtPoint(@"there", CGPointMake(9, 10));
  UIGraphicsEndPDFContext();
  d = from_data(data);
  CHECK(CGPDFDictionaryGetArray(CGPDFPageGetDictionary(CGPDFDocumentGetPage(d, 1)), "Annots", &a) && CGPDFArrayGetCount(a) == 2, "UIKit's links", "%zu", CGPDFArrayGetCount(a));
  CGPDFArrayGetDictionary(a, 0, &l);
  RECT(numbers(l, "Rect"), 1, 2, 3, 4, .01, "where UIKit's link is");
  CGPDFDocumentRelease(d);
  CHECK(!(c = CGPDFContextCreate(to, NULL, (__bridge CFDictionaryRef)@{(id)kCGPDFContextOwnerPassword: @"ü"})), "a password that is not ASCII", "was taken");
}

// Forms that each show the next one twice: looked through one by one they would be a million million million
static void shared_forms(void) {
  NSMutableString *s = [NSMutableString stringWithString:@"%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
                                                         "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] /Group << /S /Transparency >> /Resources << /XObject << /A 10 0 R >> >> /Contents 4 0 R >> endobj\n"
                                                         "4 0 obj << /Length 29 >> stream\n1 0 0 rg 0 0 10 10 re f /A Do\nendstream endobj\n"];
  for (int n = 10; n < 70; n++)
    [s appendFormat:@"%d 0 obj << /Type /XObject /Subtype /Form /BBox [0 0 10 10] /Length 21 /Resources << /XObject << /A %d 0 R /B %d 0 R >> >> >> stream\n0 0 1 rg 0 0 5 9 re f\nendstream endobj\n", n, n + 1, n + 1];
  [s appendString:@"trailer << /Root 1 0 R >>\n"];
  CGPDFDocumentRef d = from_data([s dataUsingEncoding:NSASCIIStringEncoding]);
  CFAbsoluteTime before = CFAbsoluteTimeGetCurrent();
  CGContextRef c = drawn(CGPDFDocumentGetPage(d, 1), 10, 10, 1);
  CHECK(CFAbsoluteTimeGetCurrent() - before < 5, "forms that are shared", "took %g s", CFAbsoluteTimeGetCurrent() - before);
  PIXEL(at(c, 2, 5), 0, 0, 255, 255, 1, "the first of them");
  PIXEL(at(c, 8, 5), 255, 0, 0, 255, 1, "beside it");
  CGContextRelease(c);
  CGPDFDocumentRelease(d);
}

// ---- Files that ask for more than they are: each is read to its end at once, and what is right in it is still drawn ----
// A page of 100 by 100 with a red square drawn last at 80, 80. `resources` and `contents` of the page, and objects from 10 on.
static CGPDFDocumentRef hostile_file(NSString *resources, NSString *contents, NSArray<NSString *> *objects) {
  NSMutableString *s = [NSMutableString stringWithString:@"%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"];
  [s appendFormat:@"3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << %@ >> /Contents 4 0 R >> endobj\n", resources];
  contents = [contents stringByAppendingString:@"\nq 1 0 0 rg 80 80 20 20 re f Q"];
  [s appendFormat:@"4 0 obj << /Length %zu >> stream\n%@\nendstream endobj\n", (size_t)contents.length, contents];
  for (NSUInteger i = 0; i < objects.count; i++) [s appendFormat:@"%zu 0 obj %@ endobj\n", (size_t)i + 10, objects[i]];
  [s appendString:@"trailer << /Root 1 0 R >>\n"];
  return from_data([s dataUsingEncoding:NSISOLatin1StringEncoding]);
}
static CGContextRef hostile(const char *name, NSString *resources, NSString *contents, NSArray<NSString *> *objects) CF_RETURNS_RETAINED {
  CFAbsoluteTime before = CFAbsoluteTimeGetCurrent();
  CGPDFDocumentRef d = hostile_file(resources, contents, objects);
  CGContextRef c = drawn(CGPDFDocumentGetPage(d, 1), 100, 100, 1);
  double took = CFAbsoluteTimeGetCurrent() - before;
  // Without an end to it each would take hours. Twelve seconds is what an emulated processor needs for the longest.
  CHECK(took < 40, name, "took %g s", took);
  CGPDFDocumentRelease(d);
  return c;
}
#define HOSTILE(name, resources, contents, ...)                               \
  do {                                                                        \
    CGContextRef c_ = hostile(name, resources, contents, @[ __VA_ARGS__ ]);   \
    PIXEL(at(c_, 90, 10), 255, 0, 0, 255, 1, name);                           \
    CGContextRelease(c_);                                                     \
  } while (0)
static NSString *hexed(const uint8_t *p, size_t n) {
  NSMutableString *s = [NSMutableString string];
  for (size_t i = 0; i < n; i++) [s appendFormat:@"%02X", p[i]];
  return s;
}
static NSString *picture(NSString *more, NSString *hex) {
  return [NSString stringWithFormat:@"<< /Type /XObject /Subtype /Image /Width 32 /Height 32 /BitsPerComponent 1 /ColorSpace /DeviceGray %@ /Length %zu >> stream\n%@>\nendstream", more, (size_t)hex.length + 1, hex];
}
static void hostile_files(void) {
  // Functions
  HOSTILE("a table of 2^64 and some numbers", @"/ColorSpace << /S [/Separation /X /DeviceRGB 10 0 R] >>", @"/S cs 0.5 scn 0 0 10 10 re f",
          @"<< /FunctionType 0 /Domain [0 1 0 1 0 1 0 1] /Range [0 1 0 1 0 1] /Size [65536 65536 65536 65536] /BitsPerSample 8 /Length 3 >> stream\nabc\nendstream");
  HOSTILE("a function that has itself as its parts", @"/ColorSpace << /S [/Separation /X /DeviceRGB 10 0 R] >>", @"/S cs 0.5 scn 0 0 10 10 re f",
          @"<< /FunctionType 3 /Domain [0 1] /Bounds [0.1 0.2 0.3] /Encode [0 1 0 1 0 1 0 1] /Functions [11 0 R 11 0 R 10 0 R 10 0 R] >>",
          @"<< /FunctionType 3 /Domain [0 1] /Bounds [0.1 0.2 0.3] /Encode [0 1 0 1 0 1 0 1] /Functions [10 0 R 11 0 R 10 0 R 11 0 R] >>");
  HOSTILE("a shading whose function wants four numbers", @"/Shading << /S << /ShadingType 2 /ColorSpace /DeviceGray /Coords [0 0 10 0] /Function 10 0 R >> >>", @"q 0 0 10 10 re W n /S sh Q",
          @"<< /FunctionType 4 /Domain [0 1 0 1 0 1 0 1] /Range [0 1] /Length 17 >> stream\n{ pop pop pop }  \nendstream");
  HOSTILE("a mesh with flags of 2000000000 bits", @"/Shading << /S 10 0 R >>", @"q 0 0 10 10 re W n /S sh Q",
          @"<< /ShadingType 4 /ColorSpace /DeviceGray /BitsPerCoordinate 8 /BitsPerComponent 8 /BitsPerFlag 2000000000 /Decode [0 1 0 1 0 1] /Length 40 >> stream\n0123456789012345678901234567890123456789\nendstream");
  // Pictures
  NSMutableString *nothing = [NSMutableString string];  // runs of 0 white and 0 black dots: 00110101 0000110111, four times to the nine bytes
  for (int i = 0; i < 4000; i++) [nothing appendString:@"350DCD437350DCD437"];
  HOSTILE("fax rows of runs without dots", @"/XObject << /P 10 0 R >>", @"q 10 0 0 10 0 0 cm /P Do Q",
          picture(@"/Filter [/ASCIIHexDecode /CCITTFaxDecode] /DecodeParms [null << /K 0 /Columns 8 /Rows 2000000000 >>]", nothing));
  HOSTILE("fax rows of -5", @"/XObject << /P 10 0 R >>", @"q 10 0 0 10 0 0 cm /P Do Q", picture(@"/Filter [/ASCIIHexDecode /CCITTFaxDecode] /DecodeParms [null << /K -1 /Columns 65536 /Rows -5 >>]", @"FFFFFFFF"));
  // JBIG2: a page, and a region whose first pixel that moves (at 100, 100) was not read yet
  uint8_t segments[] = {0, 0, 0, 0, 0x30, 0, 1, 0, 0, 0, 19, 0, 0, 0, 32, 0, 0, 0, 32, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0x26, 0, 1, 0, 0, 0, 34, 0, 0, 0, 32, 0, 0, 0, 32, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                        0, 100, 100, 0xFD, 0xFF, 2, 0xFE, 0xFE, 0xFE, 1, 2, 3, 4, 5, 6, 7, 8};
  HOSTILE("a JBIG2 pixel by one that is not there yet", @"/XObject << /P 10 0 R >>", @"q 10 0 0 10 0 0 cm /P Do Q", picture(@"/Filter [/ASCIIHexDecode /JBIG2Decode]", hexed(segments, sizeof segments)));
  HOSTILE("JBIG2 that shares itself", @"/XObject << /P 10 0 R >>", @"q 10 0 0 10 0 0 cm /P Do Q",
          picture(@"/Filter [/ASCIIHexDecode /JBIG2Decode] /DecodeParms [null << /JBIG2Globals 10 0 R >>]", hexed(segments, sizeof segments)));
  HOSTILE("rows of 1.2 GB before they are packed", @"/XObject << /P 10 0 R >>", @"q 10 0 0 10 0 0 cm /P Do Q",
          picture(@"/Filter [/ASCIIHexDecode /LZWDecode] /DecodeParms [null << /Predictor 15 /Colors 64 /BitsPerComponent 16 /Columns 10000000 >>]", @"800B6050220D0C8501"));
  // Objects
  NSMutableArray *chain = [NSMutableArray array];
  for (int i = 0; i < 20000; i++) [chain addObject:[NSString stringWithFormat:@"<< /Length %d 0 R >> stream\n0 1 0 rg 0 0 10 10 re f\nendstream", i + 11]];
  CGContextRef c = hostile("lengths in streams with lengths in streams", @"/XObject << /A 10 0 R >>", @"/A Do", chain);
  PIXEL(at(c, 90, 10), 255, 0, 0, 255, 1, "after streams with lengths in streams");
  CGContextRelease(c);
  NSMutableString *cycle = [NSMutableString stringWithString:@"%PDF-1.5\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n3 0 obj << /Type /Page /Parent 2 0 R >> endobj\n"];
  size_t one = cycle.length, two;
  NSString *(^table)(size_t) = ^(size_t other) { return [NSString stringWithFormat:@"xref\n0 1\n0000000000 65535 f \ntrailer << /Root 1 0 R /Size 4 /XRefStm %08zu >>\n", other]; };
  two = one + table(0).length;
  [cycle appendFormat:@"%@%@startxref\n%zu\n%%%%EOF\n", table(two), table(one), one];
  CGPDFDocumentRef d = from_data([cycle dataUsingEncoding:NSASCIIStringEncoding]);
  NEAR(CGPDFDocumentGetNumberOfPages(d), 1, 0, "tables that are beside each other");
  CGPDFDocumentRelease(d);
  NSMutableString *open = [NSMutableString stringWithString:@"%PDF-1.4\n"];
  for (int i = 10; i < 30000; i++) [open appendFormat:@"%d 0 obj [ (((( \n", i];
  [open appendString:@"1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n3 0 obj << /Type /Page /Parent 2 0 R >> endobj\n"];
  CFAbsoluteTime before = CFAbsoluteTimeGetCurrent();
  d = from_data([open dataUsingEncoding:NSASCIIStringEncoding]);
  NEAR(CGPDFDocumentGetNumberOfPages(d), 1, 0, "a file whose objects do not end");
  CHECK(CFAbsoluteTimeGetCurrent() - before < 4, "a file whose objects do not end", "took %g s", CFAbsoluteTimeGetCurrent() - before);
  CGPDFDocumentRelease(d);
  // What shows itself, many times over
  NSMutableArray *forms = [NSMutableArray array];
  for (int i = 0; i < 23; i++) [forms addObject:[NSString stringWithFormat:@"<< /Type /XObject /Subtype /Form /BBox [0 0 100 100] /Resources << /XObject << /A %d 0 R >> >> /Length 23 >> stream\n/A Do /A Do /A Do /A Do\nendstream", i + 11]];
  c = hostile("forms that show the next four times", @"/XObject << /A 10 0 R >>", @"0 1 0 rg 0 0 50 50 re f /A Do", forms);  // which is not drawn to its end
  PIXEL(at(c, 25, 75), 0, 255, 0, 255, 1, "what is before forms that show the next four times");
  CGContextRelease(c);
  HOSTILE("layers that are said by themselves", @"/Properties << /L 10 0 R >>", @"/OC /L BDC 0 0 10 10 re f EMC", @"<< /Type /OCMD /VE 11 0 R >>", @"[/And 11 0 R 11 0 R 12 0 R 10 0 R 11 0 R]", @"[/Or 11 0 R 11 0 R 12 0 R 10 0 R]");
  HOSTILE("tiles that are far away", @"/Pattern << /T 10 0 R >>", @"/Pattern cs /T scn 0 0 10 10 re f",
          @"<< /PatternType 1 /PaintType 1 /TilingType 1 /XStep 1 /YStep 1 /BBox [90071992547409930 90071992547409930 90071992547409950 90071992547409950] /Resources << >> /Length 0 >> stream\n\nendstream");
  // The mask of a picture is instead of the page's: here all is hidden but the picture, which shows itself whole
  c = hostile("a picture's own mask", @"/ExtGState << /M << /SMask << /S /Luminosity /G 10 0 R >> >> >> /XObject << /P 11 0 R >>", @"q /M gs 0 1 0 rg 0 0 40 40 re f 20 0 0 20 40 40 cm /P Do Q",
              @[@"<< /Type /XObject /Subtype /Form /BBox [0 0 100 100] /Group << /S /Transparency /CS /DeviceGray >> /Length 19 >> stream\n0 g 0 0 100 100 re f\nendstream",
                @"<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB /SMask 12 0 R /Filter /ASCIIHexDecode /Length 7 >> stream\n0000FF>\nendstream",
                @"<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Filter /ASCIIHexDecode /Length 3 >> stream\nFF>\nendstream"]);
  PIXEL(at(c, 50, 50), 0, 0, 255, 255, 1, "a picture with its own mask");
  PIXEL(at(c, 20, 80), 255, 255, 255, 255, 1, "beside it, by the page's mask");
  CGContextRelease(c);
  // A page can be drawn at every frame: that takes no more memory each time
  d = sample(@"plain");
  struct rusage first, last;
  for (int i = 0; i < 400; i++) @autoreleasepool {
    if (i == 100) getrusage(RUSAGE_SELF, &first);
    CGContextRelease(drawn(CGPDFDocumentGetPage(d, 1), 20, 20, .1));
  }
  getrusage(RUSAGE_SELF, &last);
  CHECK(last.ru_maxrss - first.ru_maxrss < 3 << 20, "a page that is drawn 300 times more", "%ld bytes more", (long)(last.ru_maxrss - first.ru_maxrss));
  CGPDFDocumentRelease(d);
  // Without a page a password counts too
  NSMutableData *data = [NSMutableData data];
  CGDataConsumerRef to = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
  c = CGPDFContextCreate(to, NULL, (__bridge CFDictionaryRef)@{(id)kCGPDFContextOwnerPassword: @"o", (id)kCGPDFContextUserPassword: @"u"});
  CGContextFillRect(c, CGRectMake(0, 0, 10, 10));
  CGPDFContextClose(c);
  CGContextRelease(c);
  CGDataConsumerRelease(to);
  d = from_data(data);
  CHECK(!data.length || (CGPDFDocumentIsEncrypted(d) && !CGPDFDocumentIsUnlocked(d)), "a file with a password and no page", "is open to all");
  CGPDFDocumentRelease(d);
}

// ImageIO takes a page for a picture
static void as_images(void) {
  CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSBundle.mainBundle URLForResource:@"plain" withExtension:@"pdf"], NULL);
  SAME((__bridge id)CGImageSourceGetType(s), @"com.adobe.pdf", "its type");
  NEAR(CGImageSourceGetCount(s), 2, 0, "a picture for each page");
  NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 1, NULL));
  CHECK([p[(id)kCGImagePropertyPixelWidth] isEqual:@200] && [p[(id)kCGImagePropertyPixelHeight] isEqual:@100], "a turned page's size", "%s", p.description.UTF8String);
  CGImageRef one = CGImageSourceCreateImageAtIndex(s, 0, NULL), large = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @400});
  CHECK(!CGImageSourceCreateImageAtIndex(s, 2, NULL), "a page that is not there", "is a picture");
  NEAR(CGImageGetWidth(one), 200, 0, "a page's width");
  NEAR(CGImageGetWidth(large), 400, 0, "a thumbnail's width");
  CGContextRef c = bitmap(200, 200);
  CGContextDrawImage(c, CGRectMake(0, 0, 200, 200), one);
  PIXEL(at(c, 25, 25), 255, 0, 0, 255, 2, "a page as a picture");
  CGContextRelease(c);
  c = bitmap(400, 400);
  CGContextDrawImage(c, CGRectMake(0, 0, 400, 400), large);
  PIXEL(at(c, 50, 50), 255, 0, 0, 255, 2, "a thumbnail of a page");
  CGContextRelease(c);
  CGImageRelease(one);
  CGImageRelease(large);
  CFRelease(s);
}

@interface PageView : UIView
@end
@implementation PageView
- (void)drawRect:(CGRect)rect {
  CGPDFDocumentRef d = sample(@"plain");
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextTranslateCTM(c, 0, self.bounds.size.height);
  CGContextScaleCTM(c, 1, -1);
  CGContextDrawPDFPage(c, CGPDFDocumentGetPage(d, 1));
  CGPDFDocumentRelease(d);
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  PageView *v = [[PageView alloc] initWithFrame:CGRectMake(20, 100, 200, 200)];
  v.backgroundColor = UIColor.whiteColor;
  v.isAccessibilityElement = YES;
  v.accessibilityLabel = @"Page";
  [self.window.rootViewController.view addSubview:v];
  [self.window makeKeyAndVisible];
  void (*const all[])(void) = {page_one, same_as_plain, codecs, objects, scanner, written, finished, shared_forms, hostile_files, as_images};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) @autoreleasepool { all[i](); }
  printf("CheckPDF: %d checks, %d failed\n", checks, failures);
  fflush(stdout);
  return YES;
}
@end

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc > 3 && !strcmp(argv[1], "render")) return render(argc, argv);
    return UIApplicationMain(argc, argv, nil, @"AppDelegate");
  }
}
