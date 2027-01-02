// The ART engine's renderer on Metal (art/ffm/dev/apksim/art/Metal.java calls these through java.lang.foreign, no JNI).
//
// Everything is a buffer in shared memory: uniforms, coverage masks, images, layers and frames. A frame or a layer is
// drawn through a linear texture over its buffer, so what one pass drew the next one samples as plain 0xAARRGGBB words,
// and Java reads a finished frame without a copy on the GPU's side. The caller writes a list of commands and submits it.
//
// Buffers are named by small numbers that are checked here: a wrong one fails the submit, never the process.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <os/lock.h>
#include <string.h>

#define EXPORT __attribute__((visibility("default")))
enum { MAX_BUFFERS = 4096, MAX_PIPELINES = 2048, MAX_BOUND = 30 };
enum { TARGET = 1, DRAW = 2, COMPUTE = 3 };

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLFunction> corners;
static id<MTLBuffer> buffers[MAX_BUFFERS];
static id<MTLRenderPipelineState> drawing[MAX_PIPELINES];
static id<MTLComputePipelineState> computing[MAX_PIPELINES];
static int pipelines;
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;

static void say(char *out, int size, NSString *text) {
  if (out && size > 0) strlcpy(out, text ? text.UTF8String : "unknown", (size_t)size);
}

static id<MTLLibrary> library(NSString *source, bool fast, NSError **error) {
  MTLCompileOptions *options = [MTLCompileOptions new];
  // Exact arithmetic: the blending is integer, and its few float formulas should round as the CPU's do.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  options.fastMathEnabled = fast;
#pragma clang diagnostic pop
  return [device newLibraryWithSource:source options:options error:error];
}

/** 0, or -1 with the reason. The text is the device's name on success. */
EXPORT int am_open(char *text, int size) {
  @autoreleasepool {
    os_unfair_lock_lock(&lock);
    bool ready = corners != nil;
    os_unfair_lock_unlock(&lock);
    if (!ready) {
      id<MTLDevice> d = MTLCreateSystemDefaultDevice();
      if (!d) { say(text, size, @"no Metal device"); return -1; }
      // Blending reads the pixel under it in the shader, which Apple's own GPUs can do.
      if (![d supportsFamily:MTLGPUFamilyApple7]) { say(text, size, @"not an Apple GPU"); return -1; }
      NSError *error = nil;
      device = d;
      id<MTLLibrary> lib = library(@"#include <metal_stdlib>\nusing namespace metal;\n"
          "struct V { float4 p [[position]]; };\n"
          // x, y, right, bottom in pixels, then the target's size
          "vertex V corners(uint i [[vertex_id]], constant float *r [[buffer(0)]]) {\n"
          "  float2 at = float2(i & 1 ? r[2] : r[0], i & 2 ? r[3] : r[1]);\n"
          "  return {float4(at.x / r[4] * 2 - 1, 1 - at.y / r[5] * 2, 0, 1)};\n"
          "}\n", false, &error);
      id<MTLFunction> f = [lib newFunctionWithName:@"corners"];
      if (!f) { say(text, size, error.localizedDescription); return -1; }
      os_unfair_lock_lock(&lock);
      if (!queue) queue = [d newCommandQueue];
      corners = f;
      os_unfair_lock_unlock(&lock);
    }
    say(text, size, device.name);
    return 0;
  }
}

/** A fragment function "f", or a kernel "k", as a pipeline: its number, or -1 with the compiler's message. */
EXPORT int am_compile(const char *source, int kernel, int fast, char *text, int size) {
  @autoreleasepool {
    NSError *error = nil;
    NSString *code = [NSString stringWithUTF8String:source];
    id<MTLLibrary> lib = code ? library(code, fast, &error) : nil;
    id<MTLFunction> f = [lib newFunctionWithName:kernel ? @"k" : @"f"];
    id<MTLRenderPipelineState> r = nil;
    id<MTLComputePipelineState> c = nil;
    if (f && kernel) c = [device newComputePipelineStateWithFunction:f error:&error];
    else if (f) {
      MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
      d.vertexFunction = corners;
      d.fragmentFunction = f;
      d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
      r = [device newRenderPipelineStateWithDescriptor:d error:&error];
    }
    if (!r && !c) { say(text, size, error.localizedDescription); return -1; }
    os_unfair_lock_lock(&lock);
    int id = pipelines < MAX_PIPELINES ? pipelines++ : -1;
    if (id >= 0) { drawing[id] = r; computing[id] = c; }
    os_unfair_lock_unlock(&lock);
    if (id < 0) say(text, size, @"too many pipelines");
    return id;
  }
}

/** Shared memory of this many bytes, zeroed: its number, or -1. */
EXPORT int am_alloc(int64_t bytes) {
  @autoreleasepool {
    if (bytes <= 0 || (uint64_t)bytes > device.maxBufferLength) return -1;
    id<MTLBuffer> b = [device newBufferWithLength:(NSUInteger)bytes options:MTLResourceStorageModeShared];
    if (!b) return -1;
    int found = -1;
    os_unfair_lock_lock(&lock);
    for (int i = 1; i < MAX_BUFFERS; i++) if (!buffers[i]) { buffers[i] = b; found = i; break; }
    os_unfair_lock_unlock(&lock);
    return found;
  }
}

static id<MTLBuffer> buffer(int id) {
  if (id <= 0 || id >= MAX_BUFFERS) return nil;
  os_unfair_lock_lock(&lock);
  __typeof__(buffers[0]) b = buffers[id];
  os_unfair_lock_unlock(&lock);
  return b;
}

EXPORT void *am_memory(int id) { return buffer(id).contents; }

/** A command buffer that still uses it keeps it until it is done. */
EXPORT void am_free(int id) {
  @autoreleasepool {
    if (id <= 0 || id >= MAX_BUFFERS) return;
    os_unfair_lock_lock(&lock);
    __typeof__(buffers[0]) b = buffers[id];
    buffers[id] = nil;
    os_unfair_lock_unlock(&lock);
    (void)b;
  }
}

/** Bytes that a row of a target has to be a multiple of. */
EXPORT int am_alignment(void) {
  return (int)[device minimumLinearTextureAlignmentForPixelFormat:MTLPixelFormatBGRA8Unorm];
}

/**
 * Draws a list of commands and waits for the GPU:
 *   TARGET buffer width height rowBytes clear     draw into this buffer from here on
 *   DRAW pipeline x y right bottom n (buffer offset)*n
 *   COMPUTE pipeline width height n (buffer offset)*n
 * The first buffer of each has the uniforms. Answers 0 and the GPU's milliseconds, or -1 with the reason.
 */
EXPORT int am_submit(const int *c, int words, double *gpu, char *text, int size) {
  @autoreleasepool {
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLRenderCommandEncoder> render = nil;
    id<MTLComputeCommandEncoder> compute = nil;
    NSString *wrong = commands ? nil : @"no command buffer";
    float width = 0, height = 0;
    int bound[MAX_BOUND], last = -1;
    int at = 0;
#define NEED(n) if (words - at < (n)) { wrong = @"short command"; break; }
    while (!wrong && at < words) {
      int op = c[at++];
      if (op == TARGET) {
        NEED(5);
        id<MTLBuffer> b = buffer(c[at]);
        int64_t w = c[at + 1], h = c[at + 2], row = c[at + 3];
        if (!b || w <= 0 || h <= 0 || row < w * 4 || row * h > (int64_t)b.length) { wrong = @"bad target"; break; }
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                    width:(NSUInteger)w height:(NSUInteger)h mipmapped:NO];
        d.storageMode = MTLStorageModeShared;
        d.usage = MTLTextureUsageRenderTarget;
        id<MTLTexture> t = [b newTextureWithDescriptor:d offset:0 bytesPerRow:(NSUInteger)row];
        if (!t) { wrong = @"no texture for a target"; break; }
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = t;
        pass.colorAttachments[0].loadAction = c[at + 4] ? MTLLoadActionClear : MTLLoadActionLoad;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        [render endEncoding];
        [compute endEncoding];
        compute = nil;
        render = [commands renderCommandEncoderWithDescriptor:pass];
        width = w;
        height = h;
        last = -1;
        memset(bound, 0, sizeof bound);
        at += 5;
      } else if (op == DRAW || op == COMPUTE) {
        bool draws = op == DRAW;
        int head = draws ? 6 : 4;
        NEED(head);
        int pipeline = c[at], n = c[at + head - 1];
        if (n < 1 || n > MAX_BOUND) { wrong = @"bad buffer count"; break; }
        const int *use = c + at + head;
        NEED(head + 2 * n);
        os_unfair_lock_lock(&lock);
        bool known = pipeline >= 0 && pipeline < pipelines;
        id<MTLRenderPipelineState> r = known ? drawing[pipeline] : nil;
        id<MTLComputePipelineState> k = known ? computing[pipeline] : nil;
        os_unfair_lock_unlock(&lock);
        if (draws ? !r || !render : !k) { wrong = @"bad pipeline"; break; }
        if (!draws && !compute) {
          [render endEncoding];
          render = nil;
          compute = [commands computeCommandEncoder];
        }
        for (int i = 0; i < n && !wrong; i++) {
          int name = use[2 * i];
          id<MTLBuffer> b = buffer(name);
          int64_t offset = use[2 * i + 1];
          if (!b || offset < 0 || offset >= (int64_t)b.length) wrong = @"bad buffer";
          else if (!draws) [compute setBuffer:b offset:(NSUInteger)offset atIndex:(NSUInteger)i];
          else if (bound[i] == name) [render setFragmentBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)i];
          else { [render setFragmentBuffer:b offset:(NSUInteger)offset atIndex:(NSUInteger)i]; bound[i] = name; }
        }
        if (wrong) break;
        if (draws) {
          float r6[6] = {c[at + 1], c[at + 2], c[at + 3], c[at + 4], width, height};
          if (last != pipeline) [render setRenderPipelineState:r];
          last = pipeline;
          [render setVertexBytes:r6 length:sizeof r6 atIndex:0];
          [render drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
        } else {
          int w = c[at + 1], h = c[at + 2];
          if (w <= 0 || h <= 0) { wrong = @"bad grid"; break; }
          [compute setComputePipelineState:k];
          [compute dispatchThreads:MTLSizeMake((NSUInteger)w, (NSUInteger)h, 1)
             threadsPerThreadgroup:MTLSizeMake(MIN((NSUInteger)w, k.threadExecutionWidth), h == 1 ? 1 : MIN((NSUInteger)h, k.maxTotalThreadsPerThreadgroup / k.threadExecutionWidth), 1)];
        }
        at += head + 2 * n;
      } else wrong = @"unknown command";
    }
    [render endEncoding];
    [compute endEncoding];
    if (!wrong) {
      [commands commit];
      [commands waitUntilCompleted];
      if (commands.status != MTLCommandBufferStatusCompleted) wrong = commands.error.localizedDescription ?: @"the GPU did not finish";
      else if (gpu) *gpu = (commands.GPUEndTime - commands.GPUStartTime) * 1000;
    }
    if (wrong) say(text, size, wrong);
    return wrong ? -1 : 0;
  }
}
