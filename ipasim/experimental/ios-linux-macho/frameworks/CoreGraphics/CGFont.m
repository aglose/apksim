// CGFont: a face without a size. APX_NO_ARC
#import "ApxFonts.h"
#import "CGInternal.h"
#include <math.h>
#include <stdlib.h>

@implementation ApxCGFont
- (void)dealloc {
  [face release];
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGFontGetTypeID(); }
@end

CFTypeID CGFontGetTypeID(void) { return (CFTypeID)[ApxCGFont class]; }
CGFontRef ApxCGFontCreateWithFace(ApxFontFace *face) {
  if (!face) return NULL;
  ApxCGFont *f = [[ApxCGFont alloc] init];
  f->face = [face retain];
  f->font = face->font;
  return (CGFontRef)f;
}
ApxFontFace *ApxCGFontGetFace(CGFontRef f) { return f ? ((ApxCGFont *)f)->face : nil; }

CGFontRef CGFontCreateWithFontName(CFStringRef name) {
  return ApxCGFontCreateWithFace([ApxFontFace faceNamed:(NSString *)name]);
}

// The host opens fonts by path: bytes go through a file in the app's tmp. The font is known by name from here on, a
// little earlier than on iOS, where CTFontManagerRegisterGraphicsFont does that.
CGFontRef CGFontCreateWithDataProvider(CGDataProviderRef provider) {
  NSData *data = (NSData *)CGDataProviderCopyData(provider);
  CGFontRef font = NULL;
  if ([data length]) {
    NSUInteger h = [data length];
    const uint8_t *p = [data bytes];
    for (NSUInteger i = 0; i < [data length]; i++) h = h * 1099511628211u ^ p[i];
    NSString *path = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:@"apx-font-%lx.ttf", (unsigned long)h]];
    if ([data writeToFile:path atomically:YES])
      font = ApxCGFontCreateWithFace([[ApxFontFace registerFile:path] firstObject]);
  }
  [data release];
  return font;
}
CGFontRef CGFontRetain(CGFontRef f) { return (CGFontRef)[(id)f retain]; }
void CGFontRelease(CGFontRef f) { [(id)f release]; }
#define FACE(f) ((ApxCGFont *)f)->face
int CGFontGetUnitsPerEm(CGFontRef f) {
  int units = 0;
  if (f) apx_font_glyph_count(FACE(f)->font, &units);
  return units;
}
size_t CGFontGetNumberOfGlyphs(CGFontRef f) { return f ? (size_t)apx_font_glyph_count(FACE(f)->font, NULL) : 0; }
int CGFontGetAscent(CGFontRef f) { return f ? (int)lround(FACE(f)->ascent * CGFontGetUnitsPerEm(f)) : 0; }
int CGFontGetDescent(CGFontRef f) { return f ? -(int)lround(FACE(f)->descent * CGFontGetUnitsPerEm(f)) : 0; }
int CGFontGetLeading(CGFontRef f) { return f ? (int)lround(FACE(f)->leading * CGFontGetUnitsPerEm(f)) : 0; }
int CGFontGetCapHeight(CGFontRef f) { return f ? (int)lround(FACE(f)->capHeight * CGFontGetUnitsPerEm(f)) : 0; }
int CGFontGetXHeight(CGFontRef f) { return f ? (int)lround(FACE(f)->xHeight * CGFontGetUnitsPerEm(f)) : 0; }
CFStringRef CGFontCopyPostScriptName(CGFontRef f) { return f ? (CFStringRef)[[FACE(f) postScriptName] copy] : NULL; }
CFArrayRef CGFontCopyTableTags(CGFontRef f) {
  size_t size = 0;
  uint32_t *tags = f ? apx_font_table(FACE(f)->font, 0, &size) : NULL;
  if (!tags) return NULL;
  CFMutableArrayRef all = CFArrayCreateMutable(NULL, 0, NULL);
  for (size_t i = 0; i < size / 4; i++) CFArrayAppendValue(all, (const void *)(uintptr_t)tags[i]);
  free(tags);
  return all;
}
CFDataRef CGFontCopyTableForTag(CGFontRef f, uint32_t tag) {
  size_t size = 0;
  void *bytes = f && tag ? apx_font_table(FACE(f)->font, tag, &size) : NULL;
  return bytes ? (CFDataRef)[[NSData alloc] initWithBytesNoCopy:bytes length:size freeWhenDone:YES] : NULL;
}
CFStringRef CGFontCopyFullName(CGFontRef f) {
  return f ? (CFStringRef)[[NSString alloc] initWithFormat:@"%@ %@", [FACE(f) familyName], [FACE(f) styleName]] : NULL;
}
