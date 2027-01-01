// GLKTextureLoader: pictures that ImageIO reads, and PVR files (versions 2 and 3 of the container, after their published descriptions) whose
// blocks go to OpenGL as they are. The first row of a picture is the first of the texture unless the options turn it over.
#import <GLKit/GLKTextureLoader.h>
#import <ImageIO/ImageIO.h>
#import <OpenGLES/ES2/glext.h>
#import <UIKit/UIKit.h>
#import "../../OpenGLES/EAGL_Private.h"
#include "apx.h"

// UNDOCUMENTED: the text of these.
NSString *const GLKTextureLoaderApplyPremultiplication = @"GLKTextureLoaderApplyPremultiplication", *const GLKTextureLoaderGenerateMipmaps = @"GLKTextureLoaderGenerateMipmaps",
         *const GLKTextureLoaderOriginBottomLeft = @"GLKTextureLoaderOriginBottomLeft", *const GLKTextureLoaderGrayscaleAsAlpha = @"GLKTextureLoaderGrayscaleAsAlpha",
         *const GLKTextureLoaderSRGB = @"GLKTextureLoaderSRGB", *const GLKTextureLoaderErrorDomain = @"GLKTextureLoaderErrorDomain",
         *const GLKTextureLoaderErrorKey = @"GLKTextureLoaderErrorKey", *const GLKTextureLoaderGLErrorKey = @"GLKTextureLoaderGLErrorKey";

@interface GLKTextureInfo ()
@property GLuint name, width, height, depth, mimapLevelCount, arrayLength;
@property GLenum target;
@property GLKTextureInfoAlphaState alphaState;
@property GLKTextureInfoOrigin textureOrigin;
@end
@implementation GLKTextureInfo
- (BOOL)containsMipmaps { return self.mimapLevelCount > 1; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return self; }  // it never changes
- (NSString *)description {
  return [NSString stringWithFormat:@"<GLKTextureInfo: %p; name = %u; target = 0x%x; %u x %u; levels = %u>", self, self.name, self.target, self.width, self.height, self.mimapLevelCount];
}
@end

static id fail(NSError **error, GLKTextureLoaderError code, NSString *why, GLenum gl) {
  if (error) {
    NSMutableDictionary *info = [@{GLKTextureLoaderErrorKey : why, NSLocalizedDescriptionKey : why} mutableCopy];
    if (gl) info[GLKTextureLoaderGLErrorKey] = @(gl);
    *error = [NSError errorWithDomain:GLKTextureLoaderErrorDomain code:(NSInteger)code userInfo:info];
  }
  return nil;
}
static BOOL wants(NSDictionary *options, NSString *key) { return [options[key] respondsToSelector:@selector(boolValue)] && [options[key] boolValue]; }
enum { LARGEST = 16384 };

// ---- Pictures ----
@interface ApxGLKPicture : NSObject {
 @public
  size_t wide, high, parts;  // parts: bytes of a pixel, 1 gray or alpha, 2 gray and alpha, 4 colours and alpha
  GLenum format;
  GLKTextureInfoAlphaState alpha;
  NSMutableData *bytes;
}
@end
@implementation ApxGLKPicture @end

// The pixels as they lie in the image where that is one of the usual forms: the page says that they are not changed. Others are drawn into one.
static BOOL as_it_lies(CGImageRef image, ApxGLKPicture *into) {
  size_t bits = CGImageGetBitsPerPixel(image), row = CGImageGetBytesPerRow(image), w = into->wide, h = into->high;
  CGColorSpaceRef space = CGImageGetColorSpace(image);
  CGColorSpaceModel model = space ? CGColorSpaceGetModel(space) : kCGColorSpaceModelMonochrome;
  CGBitmapInfo info = CGImageGetBitmapInfo(image), order = info & kCGBitmapByteOrderMask;
  CGImageAlphaInfo alpha = (CGImageAlphaInfo)(info & kCGBitmapAlphaInfoMask);
  if (CGImageGetBitsPerComponent(image) != 8 || CGImageIsMask(image) || CGImageGetDecode(image) || (info & kCGBitmapFloatComponents)) return NO;
  BOOL gray = model == kCGColorSpaceModelMonochrome, first = alpha == kCGImageAlphaFirst || alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaNoneSkipFirst;
  BOOL has = alpha == kCGImageAlphaFirst || alpha == kCGImageAlphaLast || alpha == kCGImageAlphaPremultipliedFirst || alpha == kCGImageAlphaPremultipliedLast, only = alpha == kCGImageAlphaOnly;
  if (!(gray ? bits == 8 && !has : model == kCGColorSpaceModelRGB && !only && ((bits == 32 && alpha != kCGImageAlphaNone) || (bits == 24 && alpha == kCGImageAlphaNone)))) return NO;
  if (order != kCGBitmapByteOrderDefault && order != kCGBitmapByteOrder32Big && !(order == kCGBitmapByteOrder32Little && bits == 32)) return NO;
  NSData *data = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
  size_t each = bits / 8;
  if (row < w * each || data.length < row * (h - 1) + w * each) return NO;
  into->parts = gray ? 1 : 4;
  into->format = only ? GL_ALPHA : gray ? GL_LUMINANCE : GL_RGBA;
  into->alpha = only ? GLKTextureInfoAlphaStatePremultiplied : !has ? GLKTextureInfoAlphaStateNone
              : alpha == kCGImageAlphaFirst || alpha == kCGImageAlphaLast ? GLKTextureInfoAlphaStateNonPremultiplied : GLKTextureInfoAlphaStatePremultiplied;
  into->bytes = [NSMutableData dataWithLength:w * h * into->parts];
  BOOL turned = order == kCGBitmapByteOrder32Little;
  size_t red = turned ? first ? 2 : 3 : bits == 32 && first ? 1 : 0, clear = turned ? first ? 3 : 0 : first ? 0 : 3;
  for (size_t y = 0; y < h; y++) {
    const uint8_t *from = (const uint8_t *)data.bytes + y * row;
    uint8_t *to = (uint8_t *)into->bytes.mutableBytes + y * w * into->parts;
    if (gray) { memcpy(to, from, w); continue; }
    for (size_t x = 0; x < w; x++, from += each, to += 4) {
      to[0] = from[red], to[1] = turned ? from[red - 1] : from[red + 1], to[2] = turned ? from[red - 2] : from[red + 2];
      to[3] = has ? from[clear] : 255;
    }
  }
  return YES;
}
static ApxGLKPicture *picture(CGImageRef image, NSDictionary *options, NSError **error) {
  if (!image) return fail(error, GLKTextureLoaderErrorInvalidCGImage, @"There is no image", 0);
  ApxGLKPicture *p = [ApxGLKPicture new];
  size_t w = p->wide = CGImageGetWidth(image), h = p->high = CGImageGetHeight(image);
  if (!w || !h || w > LARGEST || h > LARGEST * 6 || w * h > (size_t)LARGEST * LARGEST) return fail(error, GLKTextureLoaderErrorInvalidCGImage, @"The image has no size that a texture can have", 0);
  if (!as_it_lies(image, p)) {
    p->parts = 4, p->format = GL_RGBA, p->bytes = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = p->bytes ? CGBitmapContextCreate(p->bytes.mutableBytes, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    CGColorSpaceRelease(rgb);
    if (!c) return fail(error, GLKTextureLoaderErrorDataPreprocessingFailure, @"The image cannot be made into pixels", 0);
    CGContextSetBlendMode(c, kCGBlendModeCopy);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
    CGContextRelease(c);
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image);
    p->alpha = alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipFirst || alpha == kCGImageAlphaNoneSkipLast ? GLKTextureInfoAlphaStateNone : GLKTextureInfoAlphaStatePremultiplied;
    CGColorSpaceRef space = CGImageGetColorSpace(image);
    if (space && CGColorSpaceGetModel(space) == kCGColorSpaceModelMonochrome && !CGImageIsMask(image)) {  // gray again, with its alpha if it has one
      BOOL has = p->alpha != GLKTextureInfoAlphaStateNone;
      uint8_t *to = p->bytes.mutableBytes, *from = to;
      p->parts = has ? 2 : 1, p->format = has ? GL_LUMINANCE_ALPHA : GL_LUMINANCE;
      for (size_t i = 0; i < w * h; i++, from += 4) { *to++ = from[0]; if (has) *to++ = from[3]; }
      p->bytes.length = w * h * p->parts;
    }
  }
  if (p->format == GL_LUMINANCE && wants(options, GLKTextureLoaderGrayscaleAsAlpha)) p->format = GL_ALPHA, p->alpha = GLKTextureInfoAlphaStatePremultiplied;
  if (p->alpha == GLKTextureInfoAlphaStateNonPremultiplied && wants(options, GLKTextureLoaderApplyPremultiplication)) {
    uint8_t *b = p->bytes.mutableBytes;
    for (size_t i = 0; i < w * h; i++, b += p->parts) for (size_t k = 0; k + 1 < p->parts; k++) b[k] = (uint8_t)((b[k] * b[p->parts - 1] + 127) / 255);
    p->alpha = GLKTextureInfoAlphaStatePremultiplied;
  }
  if (wants(options, GLKTextureLoaderSRGB) && p->parts < 4 && p->format != GL_ALPHA) {  // OpenGL ES has no gray in sRGB
    NSMutableData *wide = [NSMutableData dataWithLength:w * h * 4];
    const uint8_t *from = p->bytes.bytes;
    uint8_t *to = wide.mutableBytes;
    for (size_t i = 0; i < w * h; i++, from += p->parts, to += 4) to[0] = to[1] = to[2] = from[0], to[3] = p->parts == 2 ? from[1] : 255;
    p->bytes = wide, p->parts = 4, p->format = GL_RGBA;
  }
  return p;
}
static CGImageRef decoded(NSData *data) CF_RETURNS_RETAINED {
  CGImageSourceRef source = data ? CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL) : NULL;
  CGImageRef image = source && CGImageSourceGetCount(source) ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
  if (source) CFRelease(source);
  return image;
}

// ---- Giving it to OpenGL ----
// The app's bindings and the way it lays out pixels are as they were when this is over.
static GLKTextureInfo *upload(GLenum target, NSError **error, GLKTextureLoaderError code, void (^give)(void)) {
  static const GLenum STATE[] = {GL_UNPACK_ALIGNMENT, GL_UNPACK_ROW_LENGTH, GL_UNPACK_SKIP_ROWS, GL_UNPACK_SKIP_PIXELS, GL_UNPACK_IMAGE_HEIGHT, GL_UNPACK_SKIP_IMAGES};
  GLint state[6] = {0}, bound = 0, buffer = 0;
  for (int i = 0; i < 6; i++) glGetIntegerv(STATE[i], &state[i]), glPixelStorei(STATE[i], i ? 0 : 1);
  glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &buffer);
  if (buffer) glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
  glGetIntegerv(target == GL_TEXTURE_2D ? GL_TEXTURE_BINDING_2D : GL_TEXTURE_BINDING_CUBE_MAP, &bound);
  for (int i = 0; i < 16 && glGetError(); i++) {}
  GLuint name = 0;
  glGenTextures(1, &name);
  glBindTexture(target, name);
  glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(target, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(target, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(target, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  give();
  GLenum wrong = glGetError();
  glBindTexture(target, (GLuint)bound);
  if (buffer) glBindBuffer(GL_PIXEL_UNPACK_BUFFER, (GLuint)buffer);
  for (int i = 0; i < 6; i++) glPixelStorei(STATE[i], state[i]);
  if (wrong || !name) {
    if (name) glDeleteTextures(1, &name);
    return fail(error, code, @"OpenGL ES refused the texture", wrong ?: GL_INVALID_OPERATION);
  }
  GLKTextureInfo *info = [GLKTextureInfo new];
  info.name = name, info.target = target, info.depth = info.arrayLength = info.mimapLevelCount = 1;  // UNDOCUMENTED: 1 where there is one
  return info;
}
static GLuint levels(size_t w, size_t h) {
  GLuint n = 1;
  for (size_t large = MAX(w, h); large > 1; large /= 2) n++;
  return n;
}
// A cube map is six squares, one above the other or side by side, or six pictures.
static GLKTextureInfo *from_pictures(NSArray<ApxGLKPicture *> *all, BOOL cube, NSDictionary *options, NSError **error) {
  ApxGLKPicture *p = all.firstObject;
  size_t w = p->wide, h = p->high, count = all.count;
  BOOL across = NO;
  if (cube) {
    if (count == 1 && h == 6 * w) h = w;
    else if (count == 1 && w == 6 * h) w = h, across = YES;
    else if (count == 1) return fail(error, GLKTextureLoaderErrorUnsupportedCubeMapDimensions, @"The picture of a cube map has to be six squares", 0);
    for (ApxGLKPicture *one in all) if (count > 1 && (one->wide != w || one->high != w)) return fail(error, GLKTextureLoaderErrorUnsupportedCubeMapDimensions, @"The pictures of a cube map have to be squares of one size", 0);
    for (ApxGLKPicture *one in all) if (one->format != p->format) return fail(error, GLKTextureLoaderErrorDataPreprocessingFailure, @"The pictures of a cube map have to be of one kind", 0);
  }
  BOOL over = wants(options, GLKTextureLoaderOriginBottomLeft), linear = !wants(options, GLKTextureLoaderSRGB) || p->format != GL_RGBA, maps = wants(options, GLKTextureLoaderGenerateMipmaps);
  BOOL three = EAGLContext.currentContext.API >= kEAGLRenderingAPIOpenGLES3;
  if (!linear && maps && !three) return fail(error, GLKTextureLoaderErrorMipmapUnsupported, @"OpenGL ES 2 makes no smaller levels of a texture in sRGB", 0);
  GLenum target = cube ? GL_TEXTURE_CUBE_MAP : GL_TEXTURE_2D;
  GLKTextureInfo *info = upload(target, error, GLKTextureLoaderErrorUncompressedTextureUpload, ^{
    NSMutableData *face = [NSMutableData dataWithLength:w * h * p->parts];
    for (size_t f = 0; f < (cube ? 6 : 1); f++) {
      ApxGLKPicture *from = all[count > 1 ? f : 0];
      const uint8_t *start = from->bytes.bytes;
      size_t row = from->wide * from->parts, part = w * from->parts;
      if (count == 1) start += across ? f * part : f * h * row;
      for (size_t y = 0; y < h; y++) memcpy((uint8_t *)face.mutableBytes + (over ? h - 1 - y : y) * part, start + y * row, part);
      glTexImage2D(cube ? GL_TEXTURE_CUBE_MAP_POSITIVE_X + (GLenum)f : GL_TEXTURE_2D, 0, (GLint)(linear ? p->format : three ? GL_SRGB8_ALPHA8 : GL_SRGB_ALPHA_EXT),
                   (GLsizei)w, (GLsizei)h, 0, linear || three ? p->format : GL_SRGB_ALPHA_EXT, GL_UNSIGNED_BYTE, face.bytes);
    }
    if (maps) glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR), glGenerateMipmap(target);
  });
  info.width = (GLuint)w, info.height = (GLuint)h, info.alphaState = p->alpha;
  info.textureOrigin = over ? GLKTextureInfoOriginBottomLeft : GLKTextureInfoOriginTopLeft;
  if (maps) info.mimapLevelCount = levels(w, h);
  return info;
}

// ---- PVR files ----
struct pvr { size_t start, size, wide, high, maps, faces, block, across, down, least; GLenum plain, srgb; BOOL by_level, premultiplied, linear, alpha, upwards; };
static uint32_t word(const uint8_t *b, size_t i) { return (uint32_t)b[i * 4] | (uint32_t)b[i * 4 + 1] << 8 | (uint32_t)b[i * 4 + 2] << 16 | (uint32_t)b[i * 4 + 3] << 24; }
// 0: no such file, 1: understood, otherwise the error with 100 added.
static int read_pvr(NSData *data, struct pvr *p) {
  const uint8_t *b = data.bytes;
  size_t size = data.length;
  enum { TWO, TWO_ALPHA, FOUR, FOUR_ALPHA, ETC, ETC_ALPHA, ETC_CUT, PLAIN, NONE } kind = NONE;
  *p = (struct pvr){.faces = 1, .linear = YES};
  uint64_t surfaces = 1, deep = 1;
  if (size >= 52 && word(b, 0) == 0x03525650) {
    static const struct { uint32_t number; int kind; } KNOWN[] = {{0, TWO}, {1, TWO_ALPHA}, {2, FOUR}, {3, FOUR_ALPHA}, {6, ETC}, {22, ETC}, {23, ETC_ALPHA}, {24, ETC_CUT}};
    if (!word(b, 3)) for (size_t i = 0; i < sizeof KNOWN / sizeof *KNOWN; i++) if (word(b, 2) == KNOWN[i].number) kind = KNOWN[i].kind;
    if (word(b, 2) == 0x61626772 && word(b, 3) == 0x08080808) kind = PLAIN;  // r, g, b, a with 8 bits each
    p->premultiplied = (word(b, 1) & 2) != 0, p->linear = word(b, 4) != 1, p->by_level = YES;
    p->high = word(b, 6), p->wide = word(b, 7), deep = word(b, 8), surfaces = word(b, 9), p->faces = word(b, 10), p->maps = word(b, 11);
    p->start = 52 + (size_t)word(b, 12);
  } else if (size >= 52 && word(b, 11) == 0x21525650) {
    uint32_t flags = word(b, 4);
    switch (flags & 0xff) {
      case 0x0c: case 0x18: kind = flags & 0x8000 || word(b, 10) ? TWO_ALPHA : TWO; break;
      case 0x0d: case 0x19: kind = flags & 0x8000 || word(b, 10) ? FOUR_ALPHA : FOUR; break;
      case 0x12: kind = PLAIN; break;
      case 0x36: kind = ETC; break;
    }
    p->high = word(b, 1), p->wide = word(b, 2), p->maps = (size_t)word(b, 3) + 1, p->start = word(b, 0);
    p->faces = flags & 0x1000 ? 6 : 1, surfaces = MAX(word(b, 12), 1u), p->upwards = (flags & 0x10000) != 0;
    if (p->faces == 6 && surfaces == 6) surfaces = 1;  // some writers count the faces there
  } else return 0;
  if (kind == NONE) return 100 + GLKTextureLoaderErrorUnsupportedPVRFormat;
  if (surfaces != 1) return 100 + GLKTextureLoaderErrorPVRAtlasUnsupported;
  if (deep > 1) return 100 + GLKTextureLoaderErrorUnsupportedTextureTarget;
  static const struct { size_t block, across, down, least; GLenum plain, srgb; } SHAPE[] = {
      [TWO] = {8, 8, 4, 2, GL_COMPRESSED_RGB_PVRTC_2BPPV1_IMG, GL_COMPRESSED_SRGB_PVRTC_2BPPV1_EXT}, [TWO_ALPHA] = {8, 8, 4, 2, GL_COMPRESSED_RGBA_PVRTC_2BPPV1_IMG, GL_COMPRESSED_SRGB_ALPHA_PVRTC_2BPPV1_EXT},
      [FOUR] = {8, 4, 4, 2, GL_COMPRESSED_RGB_PVRTC_4BPPV1_IMG, GL_COMPRESSED_SRGB_PVRTC_4BPPV1_EXT}, [FOUR_ALPHA] = {8, 4, 4, 2, GL_COMPRESSED_RGBA_PVRTC_4BPPV1_IMG, GL_COMPRESSED_SRGB_ALPHA_PVRTC_4BPPV1_EXT},
      [ETC] = {8, 4, 4, 1, GL_COMPRESSED_RGB8_ETC2, GL_COMPRESSED_SRGB8_ETC2}, [ETC_ALPHA] = {16, 4, 4, 1, GL_COMPRESSED_RGBA8_ETC2_EAC, GL_COMPRESSED_SRGB8_ALPHA8_ETC2_EAC},
      [ETC_CUT] = {8, 4, 4, 1, GL_COMPRESSED_RGB8_PUNCHTHROUGH_ALPHA1_ETC2, GL_COMPRESSED_SRGB8_PUNCHTHROUGH_ALPHA1_ETC2}, [PLAIN] = {4, 1, 1, 1, 0, 0}};
  p->block = SHAPE[kind].block, p->across = SHAPE[kind].across, p->down = SHAPE[kind].down, p->least = SHAPE[kind].least, p->plain = SHAPE[kind].plain, p->srgb = SHAPE[kind].srgb;
  p->alpha = kind == TWO_ALPHA || kind == FOUR_ALPHA || kind == ETC_ALPHA || kind == ETC_CUT || kind == PLAIN;
  if (!p->maps) p->maps = 1;
  if (!p->wide || !p->high || p->wide > LARGEST || p->high > LARGEST || p->maps > levels(p->wide, p->high) || (p->faces != 1 && p->faces != 6) || (p->faces == 6 && p->wide != p->high)) return 100 + GLKTextureLoaderErrorDataPreprocessingFailure;
  size_t each = 0;
  for (size_t m = 0; m < p->maps; m++) {
    size_t w = MAX(p->wide >> m, 1u), h = MAX(p->high >> m, 1u);
    each += MAX((w + p->across - 1) / p->across, p->least) * MAX((h + p->down - 1) / p->down, p->least) * p->block;
  }
  p->size = each;
  return p->start > size || each * p->faces > size - p->start ? 100 + GLKTextureLoaderErrorDataPreprocessingFailure : 1;
}
static GLKTextureInfo *from_pvr(NSData *data, const struct pvr *known, BOOL cube, NSDictionary *options, NSError **error) {
  struct pvr p = *known;
  if (cube != (p.faces == 6)) return fail(error, GLKTextureLoaderErrorUnsupportedTextureTarget, cube ? @"The PVR file is no cube map" : @"The PVR file is a cube map", 0);
  if (wants(options, GLKTextureLoaderOriginBottomLeft) && !p.upwards) return fail(error, GLKTextureLoaderErrorReorientationFailure, @"A PVR file is not turned over", 0);
  if (wants(options, GLKTextureLoaderApplyPremultiplication) && p.alpha && !p.premultiplied) return fail(error, GLKTextureLoaderErrorAlphaPremultiplicationFailure, @"The colours of a PVR file are not multiplied", 0);
  BOOL linear = p.linear && !wants(options, GLKTextureLoaderSRGB), maps = p.maps == 1 && wants(options, GLKTextureLoaderGenerateMipmaps), three = EAGLContext.currentContext.API >= kEAGLRenderingAPIOpenGLES3;
  if (maps && (p.plain || (!linear && !three))) return fail(error, GLKTextureLoaderErrorMipmapUnsupported, @"There are no smaller levels in the file, and none are made of this format", 0);
  GLenum target = cube ? GL_TEXTURE_CUBE_MAP : GL_TEXTURE_2D;
  GLKTextureInfo *info = upload(target, error, p.plain ? GLKTextureLoaderErrorCompressedTextureUpload : GLKTextureLoaderErrorUncompressedTextureUpload, ^{
    const uint8_t *at = (const uint8_t *)data.bytes + p.start;
    // Version 3 has all faces of a level, then the next one; version 2 all levels of a face.
    for (size_t i = 0; i < p.maps * p.faces; i++) {
      size_t m = p.by_level ? i / p.faces : i % p.maps, f = p.by_level ? i % p.faces : i / p.maps, w = MAX(p.wide >> m, 1u), h = MAX(p.high >> m, 1u);
      size_t size = MAX((w + p.across - 1) / p.across, p.least) * MAX((h + p.down - 1) / p.down, p.least) * p.block;
      GLenum side = cube ? GL_TEXTURE_CUBE_MAP_POSITIVE_X + (GLenum)f : GL_TEXTURE_2D;
      if (p.plain) glCompressedTexImage2D(side, (GLint)m, linear ? p.plain : p.srgb, (GLsizei)w, (GLsizei)h, 0, (GLsizei)size, at);
      else glTexImage2D(side, (GLint)m, (GLint)(linear ? GL_RGBA : three ? GL_SRGB8_ALPHA8 : GL_SRGB_ALPHA_EXT), (GLsizei)w, (GLsizei)h, 0, linear || three ? GL_RGBA : GL_SRGB_ALPHA_EXT, GL_UNSIGNED_BYTE, at);
      at += size;
    }
    if (p.maps > 1) glTexParameteri(target, GL_TEXTURE_MAX_LEVEL, (GLint)p.maps - 1);
    if (maps) glGenerateMipmap(target);
    if (maps || p.maps > 1) glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR);
  });
  info.width = (GLuint)p.wide, info.height = (GLuint)p.high, info.mimapLevelCount = maps ? levels(p.wide, p.high) : (GLuint)p.maps;
  info.alphaState = !p.alpha ? GLKTextureInfoAlphaStateNone : p.premultiplied ? GLKTextureInfoAlphaStatePremultiplied : GLKTextureInfoAlphaStateNonPremultiplied;
  info.textureOrigin = p.upwards ? GLKTextureInfoOriginBottomLeft : GLKTextureInfoOriginTopLeft;
  return info;
}

// ---- What is asked for ----
static NSData *contents(id where, NSError **error) {
  if ([where isKindOfClass:NSString.class]) where = [NSURL fileURLWithPath:where];
  if (![where isKindOfClass:NSURL.class]) return fail(error, GLKTextureLoaderErrorUnknownPathType, @"This is neither a path nor a URL", 0);
  return [NSData dataWithContentsOfURL:where] ?: fail(error, GLKTextureLoaderErrorFileOrURLNotFound, [NSString stringWithFormat:@"%@ cannot be read", where], 0);
}
static BOOL ready(NSError **error) {
  if (EAGLContext.currentContext) return YES;
  fail(error, GLKTextureLoaderErrorInvalidEAGLContext, @"There is no current EAGLContext", 0);
  return NO;
}
static GLKTextureInfo *from_image(CGImageRef image, BOOL cube, NSDictionary *options, NSError **error) {
  ApxGLKPicture *p = picture(image, options, error);
  return p ? from_pictures(@[p], cube, options, error) : nil;
}
static GLKTextureInfo *from_data(NSData *data, BOOL cube, NSDictionary *options, NSError **error) {
  if (!ready(error)) return nil;
  if (!data.length) return fail(error, GLKTextureLoaderErrorInvalidNSData, @"There is no data", 0);
  struct pvr p;
  int known = read_pvr(data, &p);
  if (known == 1) return from_pvr(data, &p, cube, options, error);
  if (known) return fail(error, (GLKTextureLoaderError)(known - 100), @"The PVR file cannot be loaded", 0);
  CGImageRef image = decoded(data);
  if (!image) return fail(error, GLKTextureLoaderErrorUnknownFileType, @"The data is no picture that is known", 0);
  GLKTextureInfo *info = from_image(image, cube, options, error);
  CGImageRelease(image);
  return info;
}
static GLKTextureInfo *from_place(id where, BOOL cube, NSDictionary *options, NSError **error) {
  if (!ready(error)) return nil;
  NSData *data = contents(where, error);
  return data ? from_data(data, cube, options, error) : nil;
}

@implementation GLKTextureLoader {
  EAGLSharegroup *_group;
  EAGLContext *_context;  // a second one of the group, for the thread that loads
  dispatch_queue_t _line;
}
- (instancetype)initWithSharegroup:(EAGLSharegroup *)group {
  if ((self = [super init])) _group = group, _line = dispatch_queue_create("GLKTextureLoader", DISPATCH_QUEUE_SERIAL);
  return self;
}
- (instancetype)init { return [self initWithSharegroup:EAGLContext.currentContext.sharegroup]; }

+ (GLKTextureInfo *)textureWithContentsOfFile:(NSString *)path options:(NSDictionary *)options error:(NSError **)error { return from_place(path, NO, options, error); }
+ (GLKTextureInfo *)textureWithContentsOfURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error { return from_place(url, NO, options, error); }
+ (GLKTextureInfo *)textureWithContentsOfData:(NSData *)data options:(NSDictionary *)options error:(NSError **)error { return from_data(data, NO, options, error); }
+ (GLKTextureInfo *)textureWithCGImage:(CGImageRef)image options:(NSDictionary *)options error:(NSError **)error { return ready(error) ? from_image(image, NO, options, error) : nil; }
+ (GLKTextureInfo *)cubeMapWithContentsOfFile:(NSString *)path options:(NSDictionary *)options error:(NSError **)error { return from_place(path, YES, options, error); }
+ (GLKTextureInfo *)cubeMapWithContentsOfURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error { return from_place(url, YES, options, error); }
+ (GLKTextureInfo *)cubeMapWithContentsOfFiles:(NSArray *)paths options:(NSDictionary *)options error:(NSError **)error {
  if (!ready(error)) return nil;
  if (paths.count != 6) return fail(error, GLKTextureLoaderErrorCubeMapInvalidNumFiles, @"A cube map needs six files", 0);
  NSMutableArray *all = [NSMutableArray new];
  for (id path in paths) {
    NSData *data = contents(path, error);
    if (!data) return nil;
    CGImageRef image = decoded(data);
    if (!image) return fail(error, GLKTextureLoaderErrorUnknownFileType, [NSString stringWithFormat:@"%@ is no picture that is known", path], 0);
    ApxGLKPicture *p = picture(image, options, error);
    CGImageRelease(image);
    if (!p) return nil;
    [all addObject:p];
  }
  return from_pictures(all, YES, options, error);
}
// An image of the asset catalogue or a file of the bundle, in the scale that is asked for if there is one.
+ (GLKTextureInfo *)textureWithName:(NSString *)name scaleFactor:(CGFloat)scale bundle:(NSBundle *)bundle options:(NSDictionary *)options error:(NSError **)error {
  if (!ready(error)) return nil;
  UIImage *image = name.length ? [UIImage imageNamed:name inBundle:bundle compatibleWithTraitCollection:[UITraitCollection traitCollectionWithDisplayScale:scale]] : nil;
  if (!image.CGImage) return fail(error, GLKTextureLoaderErrorFileOrURLNotFound, [NSString stringWithFormat:@"There is no picture named %@", name], 0);
  return from_image(image.CGImage, NO, options, error);
}

// UNDOCUMENTED: without a queue the answer comes on the main one.
- (void)_apxLoad:(GLKTextureInfo * (^)(NSError **))load queue:(dispatch_queue_t)queue then:(GLKTextureLoaderCallback)block {
  dispatch_async(_line, ^{
    @autoreleasepool {
      NSError *error = nil;
      GLKTextureInfo *info = nil;
      if (!self->_context) self->_context = [self->_group _apxAnother];
      if (self->_context && [EAGLContext setCurrentContext:self->_context]) {
        info = load(&error);
        glFinish();  // the other contexts see the whole texture
        [EAGLContext setCurrentContext:nil];
      } else fail(&error, GLKTextureLoaderErrorInvalidEAGLContext, @"The share group has no context", 0);
      if (block) dispatch_async(queue ?: dispatch_get_main_queue(), ^{ block(info, info ? nil : error); });
    }
  });
}
#define LATER(Load) [self _apxLoad:^GLKTextureInfo *(NSError **error) { return [GLKTextureLoader Load options:options error:error]; } queue:queue then:block]
- (void)textureWithContentsOfFile:(NSString *)path options:(NSDictionary *)options queue:(dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block { LATER(textureWithContentsOfFile:path); }
- (void)textureWithContentsOfURL:(NSURL *)url options:(NSDictionary *)options queue:(dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block { LATER(textureWithContentsOfURL:url); }
- (void)textureWithContentsOfData:(NSData *)data options:(NSDictionary *)options queue:(dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block { LATER(textureWithContentsOfData:data); }
- (void)cubeMapWithContentsOfFile:(NSString *)path options:(NSDictionary *)options queue:(dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block { LATER(cubeMapWithContentsOfFile:path); }
- (void)cubeMapWithContentsOfFiles:(NSArray *)paths options:(NSDictionary *)options queue:(dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block { LATER(cubeMapWithContentsOfFiles:paths); }
- (void)cubeMapWithContentsOfURL:(NSURL *)url options:(NSDictionary *)options queue:(dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block { LATER(cubeMapWithContentsOfURL:url); }
- (void)textureWithName:(NSString *)name scaleFactor:(CGFloat)scaleFactor bundle:(NSBundle *)bundle options:(NSDictionary *)options queue:(dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block {
  LATER(textureWithName:name scaleFactor:scaleFactor bundle:bundle);
}
- (void)textureWithCGImage:(CGImageRef)image options:(NSDictionary *)options queue:(dispatch_queue_t)queue completionHandler:(GLKTextureLoaderCallback)block {
  id kept = (__bridge id)image;
  LATER(textureWithCGImage:(__bridge CGImageRef)kept);
}
@end
