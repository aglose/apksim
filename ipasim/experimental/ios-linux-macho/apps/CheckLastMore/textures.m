// Textures in ASTC and PVRTC, made by hand here from their specification, in Metal and, where the plugin is, in OpenGL ES.
#import <Metal/Metal.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES3/gl.h>
#import <OpenGLES/ES3/glext.h>
#import "check.h"

typedef struct { uint8_t b[16]; } Block;
static void put(Block *k, int at, int n, uint32_t v) { for (int i = 0; i < n; i++) if (v >> i & 1) k->b[(at + i) / 8] |= (uint8_t)(1 << (at + i) % 8); }
static void weight(Block *k, int i, int n, uint32_t v) { for (int j = 0; j < n; j++) if (v >> j & 1) k->b[15 - (i * n + j) / 8] |= (uint8_t)(0x80 >> (i * n + j) % 8); }  // from the top down
// 4 x 4, each column a weight of two bits, from one colour (mode 12) to another: 17 bits of settings, eight values of six bits.
static Block ramp(void) {
  Block k = {{0}};
  put(&k, 0, 11, 0x042), put(&k, 13, 4, 12);  // a grid of 4 x 4, weights 0...3
  // 79 bits for eight numbers: of eight bits, so 64 of them are used
  static const uint8_t v[] = {0, 255, 0, 255, 0, 255, 255, 0};
  for (int i = 0; i < 8; i++) put(&k, 17 + 8 * i, 8, v[i]);
  for (int i = 0; i < 16; i++) weight(&k, i, 2, (uint32_t)i % 4);
  return k;
}
static Block one(uint8_t r, uint8_t g, uint8_t b, uint8_t a) {  // a block of one colour
  Block k = {{0xFC, 0xFD, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, r, r, g, g, b, b, a, a}};
  return k;
}
// PVRTC with four bits: four words, all with the colours A = opaque red and B = opaque blue; the weights of the first are 0, 3, 5 and 8 eighths along each row.
static void words(uint8_t to[32]) {
  for (int k = 0; k < 4; k++) {
    uint32_t color = (0x8000u | 31) << 16 | (0x8000u | 31 << 10), way = k ? 0 : 0xE4E4E4E4;
    memcpy(to + 8 * k, &way, 4), memcpy(to + 8 * k + 4, &color, 4);
  }
}
static const int STEPS[4] = {0, 84, 171, 255};  // of 65535 the parts 0, 21, 43 and 64 of 64, the upper eight bits
static void looks(const uint8_t *p, const char *what) {  // 8 x 4: a ramp beside one colour
  for (int x = 0; x < 4; x++) PIXEL(((Px){p[4 * x], p[4 * x + 1], p[4 * x + 2], p[4 * x + 3]}), STEPS[x], STEPS[x], STEPS[x], 255 - STEPS[x], x == 1 || x == 2 ? 1 : 0, what);
  PIXEL(((Px){p[20], p[21], p[22], p[23]}), 10, 200, 30, 128, 0, what);
}
// All of a red that is clear, which a format without alpha does not know.
static void clear_words(uint8_t to[32]) {
  const uint32_t word[2] = {0, 0x0F000F00};
  for (int k = 0; k < 4; k++) memcpy(to + 8 * k, word, 8);
}
static void mixed(const uint8_t *p, const char *what) {  // the first row of 8 x 8
  for (int x = 0; x < 4; x++) { int w = (int[]){0, 3, 5, 8}[x]; PIXEL(((Px){p[4 * x], p[4 * x + 1], p[4 * x + 2], p[4 * x + 3]}), 255 * (8 - w) / 8, 0, 255 * w / 8, 255, 0, what); }
  PIXEL(((Px){p[20], p[21], p[22], p[23]}), 255, 0, 0, 255, 0, what);
}

static void metal(void) {
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  NSError *error = nil;
  id<MTLLibrary> library = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
      "kernel void look(texture2d<float> t [[texture(0)]], device uchar4 *to [[buffer(0)]], constant uint &wide [[buffer(1)]], uint2 at [[thread_position_in_grid]])"
      " { to[at.y * wide + at.x] = uchar4(round(t.read(at) * 255)); }" options:nil error:&error];
  id<MTLComputePipelineState> look = [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"look"] error:&error];
  CHECK(look, "a kernel", "%s", error.description.UTF8String);
  id<MTLCommandQueue> queue = [device newCommandQueue];
  uint8_t *(^read)(id<MTLTexture>, uint32_t, uint32_t) = ^(id<MTLTexture> t, uint32_t w, uint32_t h) {
    static id<MTLBuffer> to;
    to = [device newBufferWithLength:w * h * 4 options:0];
    id<MTLCommandBuffer> b = [queue commandBuffer];
    id<MTLComputeCommandEncoder> e = [b computeCommandEncoder];
    [e setComputePipelineState:look];
    [e setTexture:t atIndex:0];
    [e setBuffer:to offset:0 atIndex:0];
    [e setBytes:&w length:4 atIndex:1];
    [e dispatchThreadgroups:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    [e endEncoding];
    [b commit];
    [b waitUntilCompleted];
    return (uint8_t *)to.contents;
  };
  Block blocks[2] = {ramp(), one(10, 200, 30, 128)};
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatASTC_4x4_LDR width:8 height:4 mipmapped:NO];
  id<MTLTexture> t = [device newTextureWithDescriptor:d];
  [t replaceRegion:MTLRegionMake2D(0, 0, 8, 4) mipmapLevel:0 withBytes:blocks bytesPerRow:32];
  looks(read(t, 8, 4), "Metal: ASTC");
  // One block alone, copied out of a buffer
  Block white = one(255, 255, 255, 255);
  id<MTLBuffer> from = [device newBufferWithBytes:&white length:16 options:0];
  id<MTLCommandBuffer> b = [queue commandBuffer];
  id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
  [e copyFromBuffer:from sourceOffset:0 sourceBytesPerRow:16 sourceBytesPerImage:0 sourceSize:MTLSizeMake(4, 4, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(4, 0, 0)];
  [e endEncoding];
  [b commit];
  [b waitUntilCompleted];
  uint8_t *p = read([t newTextureViewWithPixelFormat:MTLPixelFormatASTC_4x4_LDR], 8, 4);
  PIXEL(((Px){p[20], p[21], p[22], p[23]}), 255, 255, 255, 255, 0, "Metal: a block of ASTC through a view");
  PIXEL(((Px){p[12], p[13], p[14], p[15]}), 255, 255, 255, 0, 0, "Metal: the one beside it");

  uint8_t some[32];
  words(some);
  d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatPVRTC_RGBA_4BPP width:8 height:8 mipmapped:YES];
  t = [device newTextureWithDescriptor:d];
  for (NSUInteger l = 0; l < 4; l++) [t replaceRegion:MTLRegionMake2D(0, 0, 8 >> l, 8 >> l) mipmapLevel:l withBytes:some bytesPerRow:0];
  mixed(read(t, 8, 8), "Metal: PVRTC");
  clear_words(some);
  for (int rgb = 0; rgb < 2; rgb++) {
    d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:rgb ? MTLPixelFormatPVRTC_RGB_4BPP : MTLPixelFormatPVRTC_RGBA_4BPP width:8 height:8 mipmapped:NO];
    t = [device newTextureWithDescriptor:d];
    [t replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:some bytesPerRow:0];
    p = read(t, 8, 8);
    PIXEL(((Px){p[0], p[1], p[2], p[3]}), 255, 0, 0, rgb ? 255 : 0, 0, rgb ? "Metal: PVRTC without alpha" : "Metal: PVRTC with alpha");
  }
}

static void opengl(void) {
  EAGLContext *context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
  if (!context) { puts("no OpenGL ES"); return; }
  [EAGLContext setCurrentContext:context];
  const char *all = (const char *)glGetString(GL_EXTENSIONS);
  CHECK(strstr(all, "GL_KHR_texture_compression_astc_ldr") && strstr(all, "GL_IMG_texture_compression_pvrtc"), "extensions", "%s", all);
  static uint8_t out[8 * 8 * 4];
  GLuint frame, t[4];
  glGenFramebuffers(1, &frame);
  glGenTextures(4, t);
  glBindFramebuffer(GL_FRAMEBUFFER, frame);
  void (^read)(GLuint, int) = ^(GLuint name, int h) {
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, name, 0);
    CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE, "framebuffer", "%x", glCheckFramebufferStatus(GL_FRAMEBUFFER));
    glReadPixels(0, 0, 8, h, GL_RGBA, GL_UNSIGNED_BYTE, out);
  };
  Block blocks[2] = {ramp(), one(10, 200, 30, 128)};
  glPixelStorei(GL_UNPACK_ROW_LENGTH, 100);  // means nothing for these
  glBindTexture(GL_TEXTURE_2D, t[0]);
  glCompressedTexImage2D(GL_TEXTURE_2D, 0, GL_COMPRESSED_RGBA_ASTC_4x4_KHR, 8, 4, 0, 32, blocks);
  read(t[0], 4);
  looks(out, "OpenGL ES: ASTC");
  GLint kept = 0;
  glGetIntegerv(GL_UNPACK_ROW_LENGTH, &kept);
  CHECK(kept == 100, "the state", "%d", kept);
  // Into storage, a block after the other, the second one from a buffer
  GLuint buffer;
  glGenBuffers(1, &buffer);
  glBindBuffer(GL_PIXEL_UNPACK_BUFFER, buffer);
  glBufferData(GL_PIXEL_UNPACK_BUFFER, 32, blocks, GL_STATIC_DRAW);
  glBindTexture(GL_TEXTURE_2D, t[1]);
  glTexStorage2D(GL_TEXTURE_2D, 1, GL_COMPRESSED_RGBA_ASTC_4x4_KHR, 8, 4);
  glCompressedTexSubImage2D(GL_TEXTURE_2D, 0, 4, 0, 4, 4, GL_COMPRESSED_RGBA_ASTC_4x4_KHR, 16, (void *)16);
  glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
  glCompressedTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 4, 4, GL_COMPRESSED_RGBA_ASTC_4x4_KHR, 16, blocks);
  read(t[1], 4);
  looks(out, "OpenGL ES: parts of ASTC");
  uint8_t some[32];
  words(some);
  glBindTexture(GL_TEXTURE_2D, t[2]);
  glCompressedTexImage2D(GL_TEXTURE_2D, 0, GL_COMPRESSED_RGBA_PVRTC_4BPPV1_IMG, 8, 8, 0, 32, some);
  read(t[2], 8);
  mixed(out, "OpenGL ES: PVRTC");
  uint8_t red[32];
  clear_words(red);
  static const GLenum kinds[] = {GL_COMPRESSED_RGBA_PVRTC_4BPPV1_IMG, GL_COMPRESSED_RGB_PVRTC_4BPPV1_IMG};
  for (int rgb = 0; rgb < 2; rgb++) {
    glCompressedTexImage2D(GL_TEXTURE_2D, 0, kinds[rgb], 8, 8, 0, 32, red);
    read(t[2], 8);
    PIXEL(((Px){out[0], out[1], out[2], out[3]}), 255, 0, 0, rgb ? 255 : 0, 0, rgb ? "OpenGL ES: PVRTC without alpha" : "OpenGL ES: PVRTC with alpha");
  }
  GLenum e = glGetError();
  CHECK(!e, "no error", "%x", e);
  glCompressedTexImage2D(GL_TEXTURE_2D, 0, GL_COMPRESSED_RGBA_PVRTC_4BPPV1_IMG, 8, 8, 0, 31, some);
  e = glGetError();
  CHECK(e == GL_INVALID_VALUE, "too little data", "%x", e);
  [EAGLContext setCurrentContext:nil];
}
void textures(void) {
  metal();
  opengl();
}
