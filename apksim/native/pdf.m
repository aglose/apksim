// android.graphics.pdf.PdfRenderer's documents on macOS (dev.apksim.ShadowSimPdfDocument and the ART engine's dev.apksim.art.PdfPages): the system's PDFKit reads and
// draws them, where a device has its pdfium, so nothing is linked or shipped for it. Loaded when an app opens its first
// PDF. The framework calls one function at a time (PdfProcessor's lock), from whichever thread the app renders on.
#import <AppKit/AppKit.h>
#import <PDFKit/PDFKit.h>
#include <errno.h>
#include <jni.h>
#include <sys/stat.h>
#include <unistd.h>

// android.graphics.pdf.models.jni.PdfStatus.
enum { REQUIRES_PASSWORD = 1, LOADED = 2, PDF_ERROR = 3, FILE_ERROR = 4 };
// RenderParams' flags and render modes.
enum { FLAG_TEXT = 1 << 1, FLAG_HIGHLIGHT = 1 << 2, FLAG_STAMP = 1 << 3, FLAG_FREETEXT = 1 << 4 };
enum { RENDER_MODE_FOR_PRINT = 2 };
// PdfProcessor.PDF_FORM_TYPE_*.
enum { FORM_NONE = 0, FORM_ACRO = 1, FORM_XFA_FULL = 2, FORM_XFA_FOREGROUND = 3 };

static PDFDocument *document(jlong handle) { return (__bridge PDFDocument *)(void *)handle; }

static PDFPage *page(jlong handle, jint index) {
  PDFDocument *d = document(handle);
  return index >= 0 && (NSUInteger)index < d.pageCount ? [d pageAtIndex:(NSUInteger)index] : nil;
}

typedef struct {
  CGRect box;  // what is shown of the page: its crop box inside its media box
  int turned;  // clockwise: 0, 90, 180 or 270
  PDFDisplayBox kind;  // PDFKit's name for the box
  CGPDFPageRef bare;  // the page to draw without PDFKit, or NULL
} Shown;

// A page's /Rotate in whole quarter turns, the rest cut off as pdfium does: 45 is 0, where PDFKit takes it for 90.
static int quarters(CGPDFPageRef p) { return (CGPDFPageGetRotationAngle(p) / 90 * 90 % 360 + 360) % 360; }

// pdfium takes US Letter for an empty media box. PDFKit has a page of no size there, not turned, and draws nothing on it,
// so such a page is read and drawn with Core Graphics, without annotations. An empty crop box counts as none: the page is its
// media box. One beside the media box leaves nothing.
static Shown shown(PDFPage *p, jlong handle, jint index) {
  CGPDFPageRef bare = CGPDFDocumentGetPage(document(handle).documentRef, (size_t)index + 1);
  if (!CGRectIsEmpty([p boundsForBox:kPDFDisplayBoxMediaBox])) {
    if (bare && p.rotation != quarters(bare)) p.rotation = quarters(bare);  // only in memory: nothing here saves a document
    PDFDisplayBox kind = bare && CGRectIsEmpty(CGPDFPageGetBoxRect(bare, kCGPDFCropBox)) ? kPDFDisplayBoxMediaBox
                                                                                         : kPDFDisplayBoxCropBox;
    return (Shown){[p boundsForBox:kind], (int)p.rotation, kind, NULL};
  }
  CGRect letter = CGRectMake(0, 0, 612, 792);
  if (!bare) return (Shown){letter, 0, kPDFDisplayBoxMediaBox, NULL};
  CGRect crop = CGPDFPageGetBoxRect(bare, kCGPDFCropBox);
  return (Shown){CGRectIsEmpty(crop) ? letter : CGRectIntersection(crop, letter),
                 quarters(bare), kPDFDisplayBoxCropBox, bare};
}

// Its size as it is seen, in points. The framework is told whole ones, cut off as pdfium's are (an A4 page is 595 by 841),
// and its transform is for those. The edges are floats in pdfium, so their difference is too: a box from 18.72 to 518.72
// is 499 wide.
static CGSize seen(Shown s) {
  float w = (float)CGRectGetMaxX(s.box) - (float)CGRectGetMinX(s.box);
  float h = (float)CGRectGetMaxY(s.box) - (float)CGRectGetMinY(s.box);
  if (CGRectIsEmpty(s.box)) w = h = 0;  // (a crop box beside the media box: their intersection is the null rectangle)
  return s.turned % 180 ? CGSizeMake(h, w) : CGSizeMake(w, h);
}

// From the page's own space to what is seen of it, both from the bottom left.
static void drawBare(CGContextRef ctx, Shown s) {
  double left = CGRectGetMinX(s.box), bottom = CGRectGetMinY(s.box), right = CGRectGetMaxX(s.box), top = CGRectGetMaxY(s.box);
  CGContextConcatCTM(ctx, s.turned == 90 ? CGAffineTransformMake(0, -1, 1, 0, -bottom, right)
                          : s.turned == 180 ? CGAffineTransformMake(-1, 0, 0, -1, right, top)
                          : s.turned == 270 ? CGAffineTransformMake(0, 1, -1, 0, top, -left)
                                            : CGAffineTransformMake(1, 0, 0, 1, -left, -bottom));
  CGContextClipToRect(ctx, s.box);
  CGContextDrawPDFPage(ctx, s.bare);
}

// The file from its start, wherever its offset is. Nil when it cannot be read.
static NSData *readAll(int fd) {
  struct stat st;
  if (fstat(fd, &st) || st.st_size < 0) return nil;
  NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)st.st_size];
  if (!data) return nil;
  size_t at = 0;
  while (at < data.length) {
    ssize_t n = pread(fd, (char *)data.mutableBytes + at, MIN(data.length - at, (size_t)1 << 30), (off_t)at);
    if (n < 0 && errno == EINTR) continue;
    if (n < 0) return nil;
    if (n == 0) break;
    at += (size_t)n;
  }
  data.length = at;
  return data;
}

// Whether the file says it is linearized, for its own length: one changed since by appending no longer is.
static BOOL linearized(NSData *data) {
  NSString *head = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, 1024u))]
                                         encoding:NSISOLatin1StringEncoding];
  NSRange mark = [head rangeOfString:@"/Linearized"];
  if (mark.location == NSNotFound) return NO;
  NSRange end = [head rangeOfString:@">>" options:0 range:NSMakeRange(mark.location, head.length - mark.location)];
  NSString *dict = [head substringToIndex:end.location == NSNotFound ? head.length : end.location];
  NSRegularExpression *length = [NSRegularExpression regularExpressionWithPattern:@"/L\\s+(\\d+)" options:0 error:nil];
  NSTextCheckingResult *m = [length firstMatchInString:dict options:0 range:NSMakeRange(0, dict.length)];
  return m && [dict substringWithRange:[m rangeAtIndex:1]].longLongValue == (long long)data.length;
}

// out: the document's handle (0 unless LOADED), its pages, its size in bytes, whether it is linearized.
static jint openData(JNIEnv *env, NSData *data, jstring password, jlongArray out) {
  if (!data) return FILE_ERROR;
  jlong facts[4] = {0, 0, (jlong)data.length, 0};
  (*env)->SetLongArrayRegion(env, out, 0, 4, facts);
  PDFDocument *d = data.length ? [[PDFDocument alloc] initWithData:data] : nil;
  if (!d) return PDF_ERROR;
  if (d.isLocked && password) {
    const jchar *chars = (*env)->GetStringChars(env, password, NULL);
    if (!chars) return PDF_ERROR;  // OutOfMemoryError is pending
    NSString *text = [NSString stringWithCharacters:chars length:(NSUInteger)(*env)->GetStringLength(env, password)];
    (*env)->ReleaseStringChars(env, password, chars);
    [d unlockWithPassword:text];
  }
  if (d.isLocked) return REQUIRES_PASSWORD;
  facts[0] = (jlong)CFBridgingRetain(d);
  facts[1] = (jlong)d.pageCount;
  facts[3] = linearized(data);
  (*env)->SetLongArrayRegion(env, out, 0, 4, facts);
  return LOADED;
}

// Takes the descriptor, as PdfDocumentProxy.createFromFd does.
JNIEXPORT jint JNICALL Java_dev_apksim_ShadowSimPdfDocument_nativeOpen(JNIEnv *env, jclass c, jint fd, jstring password,
                                                                       jlongArray out) {
  @autoreleasepool {
    NSData *data = readAll(fd);
    close(fd);
    return openData(env, data, password, out);
  }
}

// A guest's file is no file of this process.
JNIEXPORT jint JNICALL Java_dev_apksim_art_PdfPages_nativeOpen(JNIEnv *env, jclass c, jbyteArray file, jstring password,
                                                               jlongArray out) {
  @autoreleasepool {
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)(*env)->GetArrayLength(env, file)];
    if (data) (*env)->GetByteArrayRegion(env, file, 0, (jsize)data.length, data.mutableBytes);
    return openData(env, data, password, out);
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_ShadowSimPdfDocument_nativeClose(JNIEnv *env, jclass c, jlong handle) {
  @autoreleasepool {
    CFRelease((CFTypeRef)(void *)handle);
  }
}

// The page's width << 32 | height, in whole points.
JNIEXPORT jlong JNICALL Java_dev_apksim_ShadowSimPdfDocument_nativePageSize(JNIEnv *env, jclass c, jlong handle, jint index) {
  @autoreleasepool {
    PDFPage *p = page(handle, index);
    if (!p) return 0;
    CGSize s = seen(shown(p, handle, index));
    return (jlong)(jint)s.width << 32 | (jlong)(jint)s.height;
  }
}

// Which annotations a device draws: the kinds RenderParams names, and a form's fields; no others (links, shapes, ink),
// and none but the fields for print.
static BOOL drawn(PDFAnnotation *a, jint mode, jint flags, BOOL fields) {
  NSString *type = a.type;
  if ([type isEqualToString:@"Widget"]) return fields;
  if (mode == RENDER_MODE_FOR_PRINT) return NO;
  if ([type isEqualToString:@"Text"]) return (flags & FLAG_TEXT) != 0;
  if ([type isEqualToString:@"FreeText"]) return (flags & (FLAG_TEXT | FLAG_FREETEXT)) != 0;
  if ([type isEqualToString:@"Highlight"]) return (flags & FLAG_HIGHLIGHT) != 0;
  if ([type isEqualToString:@"Stamp"]) return (flags & FLAG_STAMP) != 0;
  return NO;
}

// Draws the page over what pixels (premultiplied, blue first when bgra) hold, inside the clip. matrix: scale x, skew x,
// translate x, skew y, scale y, translate y, as android.graphics.Matrix orders them, from the page in whole points with
// its origin at the top left to the bitmap.
static jboolean render(jlong handle, jint index, void *bits, jint width, jint height, jint stride, jboolean bgra, jint left,
                       jint top, jint right, jint bottom, const jfloat m[6], jint mode, jint flags, jboolean fields) {
  @autoreleasepool {
    PDFPage *p = page(handle, index);
    if (!p || !bits) return JNI_FALSE;
    Shown s = shown(p, handle, index);
    CGSize size = seen(s);
    jint w = (jint)size.width, h = (jint)size.height;
    if (w <= 0 || h <= 0) return JNI_FALSE;
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGBitmapInfo info = bgra ? (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little
                             : (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big;
    CGContextRef ctx = CGBitmapContextCreate(bits, (size_t)width, (size_t)height, 8, (size_t)stride, srgb, info);
    CGColorSpaceRelease(srgb);
    if (!ctx) return JNI_FALSE;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    // The bitmap from its top left, then the app's transform, then the page from its bottom left, to its exact size.
    CGContextTranslateCTM(ctx, 0, height);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextClipToRect(ctx, CGRectMake(left, top, right - left, bottom - top));
    CGContextConcatCTM(ctx, CGAffineTransformMake(m[0], m[3], m[1], m[4], m[2], m[5]));
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, w / size.width, -h / size.height);
    if (s.bare) {
      drawBare(ctx, s);
      CGContextRelease(ctx);
      return JNI_TRUE;
    }
    NSMutableArray<PDFAnnotation *> *hidden = [NSMutableArray array];
    for (PDFAnnotation *a in p.annotations) {
      if (a.shouldDisplay && !drawn(a, mode, flags, fields)) {
        a.shouldDisplay = NO;
        [hidden addObject:a];
      }
    }
    [p drawWithBox:s.kind toContext:ctx];
    for (PDFAnnotation *a in hidden) a.shouldDisplay = YES;
    CGContextRelease(ctx);
    return JNI_TRUE;
  }
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_ShadowSimPdfDocument_nativeRender(JNIEnv *env, jclass c, jlong handle, jint index,
    jobject pixels, jint width, jint height, jint stride, jboolean bgra, jint left, jint top, jint right, jint bottom,
    jfloatArray matrix, jint mode, jint flags, jboolean fields) {
  jfloat m[6];
  (*env)->GetFloatArrayRegion(env, matrix, 0, 6, m);
  if ((*env)->ExceptionCheck(env)) return JNI_FALSE;
  return render(handle, index, (*env)->GetDirectBufferAddress(env, pixels), width, height, stride, bgra, left, top, right,
                bottom, m, mode, flags, fields);
}

// Over an ART bitmap's own pixels, whose rows have no gaps. The array is copied out and back, so that no garbage
// collection waits for a page.
JNIEXPORT jboolean JNICALL Java_dev_apksim_art_PdfPages_nativeRender(JNIEnv *env, jclass c, jlong handle, jint index,
    jintArray pixels, jint width, jint height, jint left, jint top, jint right, jint bottom, jfloatArray matrix, jint mode,
    jint flags, jboolean fields) {
  jfloat m[6];
  (*env)->GetFloatArrayRegion(env, matrix, 0, 6, m);
  if ((*env)->ExceptionCheck(env) || width <= 0 || height <= 0 || (*env)->GetArrayLength(env, pixels) / width < height) return JNI_FALSE;
  jint *bits = (*env)->GetIntArrayElements(env, pixels, NULL);
  if (!bits) return JNI_FALSE;
  jboolean done = render(handle, index, bits, width, height, width * 4, JNI_TRUE, left, top, right, bottom, m, mode, flags, fields);
  (*env)->ReleaseIntArrayElements(env, pixels, bits, done ? 0 : JNI_ABORT);
  return done;
}

// Whether the document asks to be scaled for printing: unless its viewer preferences say PrintScaling None.
JNIEXPORT jboolean JNICALL Java_dev_apksim_ShadowSimPdfDocument_nativeScaleForPrinting(JNIEnv *env, jclass c, jlong handle) {
  @autoreleasepool {
    CGPDFDictionaryRef catalog = CGPDFDocumentGetCatalog(document(handle).documentRef), preferences = NULL;
    const char *scaling = NULL;
    return !(catalog && CGPDFDictionaryGetDictionary(catalog, "ViewerPreferences", &preferences)
             && CGPDFDictionaryGetName(preferences, "PrintScaling", &scaling) && !strcmp(scaling, "None"));
  }
}

JNIEXPORT jint JNICALL Java_dev_apksim_ShadowSimPdfDocument_nativeFormType(JNIEnv *env, jclass c, jlong handle) {
  @autoreleasepool {
    CGPDFDictionaryRef catalog = CGPDFDocumentGetCatalog(document(handle).documentRef), form = NULL;
    CGPDFObjectRef xfa = NULL;
    CGPDFBoolean needsRendering = 0;
    if (!catalog || !CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form)) return FORM_NONE;
    if (!CGPDFDictionaryGetObject(form, "XFA", &xfa)) return FORM_ACRO;
    CGPDFDictionaryGetBoolean(catalog, "NeedsRendering", &needsRendering);
    return needsRendering ? FORM_XFA_FULL : FORM_XFA_FOREGROUND;
  }
}

// The same for the ART engine.
JNIEXPORT void JNICALL Java_dev_apksim_art_PdfPages_nativeClose(JNIEnv *env, jclass c, jlong handle) {
  Java_dev_apksim_ShadowSimPdfDocument_nativeClose(env, c, handle);
}
JNIEXPORT jlong JNICALL Java_dev_apksim_art_PdfPages_nativePageSize(JNIEnv *env, jclass c, jlong handle, jint index) {
  return Java_dev_apksim_ShadowSimPdfDocument_nativePageSize(env, c, handle, index);
}
JNIEXPORT jboolean JNICALL Java_dev_apksim_art_PdfPages_nativeScaleForPrinting(JNIEnv *env, jclass c, jlong handle) {
  return Java_dev_apksim_ShadowSimPdfDocument_nativeScaleForPrinting(env, c, handle);
}
JNIEXPORT jint JNICALL Java_dev_apksim_art_PdfPages_nativeFormType(JNIEnv *env, jclass c, jlong handle) {
  return Java_dev_apksim_ShadowSimPdfDocument_nativeFormType(env, c, handle);
}
