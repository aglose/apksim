// Runs translated AGSL shaders on ARM64 NEON CPU dylibs (zero Metal driver memory) or Metal compute kernels fallback.
//
// Using 4-wide NEON SIMD compiled dylibs for eligible shaders avoids Apple Silicon's ~76 MB per-process AGX GPU driver
// allocation entirely. For shaders that fall back to Metal, MTLComputeCommandEncoder writes packed BGRA directly into a
// shared MTLBuffer (no TBDR render pass parameter buffer) and nativeTrimPools() drops the command queue on idle.
#import <Metal/Metal.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <jni.h>
#include <math.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static atomic_int inFlight;

static id<MTLCommandQueue> ensureQueue(void) {
  if (!device) device = MTLCreateSystemDefaultDevice();
  if (!queue && device) queue = [device newCommandQueueWithMaxCommandBufferCount:8];
  return queue;
}

static NSString *jstr(JNIEnv *env, jstring s) {
  const char *c = (*env)->GetStringUTFChars(env, s, NULL);
  NSString *r = [NSString stringWithUTF8String:c];
  (*env)->ReleaseStringUTFChars(env, s, c);
  return r;
}

// ------------------------------------------------------------------ CPU NEON pipeline & pooled malloc targets

typedef struct {
  const uint8_t *pixels;
  int w;
  int h;
  int stride;
} ApksimCpuInput;

typedef void (*CpuRenderFn)(const void *uniforms, const float *transform6, const ApksimCpuInput *inputs,
                            uint32_t childClamp, uint32_t *out, int w, int h);

typedef struct {
  void *dl;
  CpuRenderFn fn;
} CpuPipeline;

typedef struct CpuTarget {
  uint8_t *buf;
  size_t bytes;
} CpuTarget;

#define CPU_POOL_MAX 2
static CpuTarget *cpuPool[CPU_POOL_MAX];
static int cpuPoolCount;
static dispatch_queue_t cpuExecQueue;

static CpuTarget *takeCpuTarget(size_t need) {
  @synchronized([NSObject class]) {
    for (int i = 0; i < cpuPoolCount; i++) {
      if (cpuPool[i]->bytes >= need && cpuPool[i]->bytes <= need + need / 2) {
        CpuTarget *t = cpuPool[i];
        cpuPool[i] = cpuPool[--cpuPoolCount];
        return t;
      }
    }
  }
  CpuTarget *t = calloc(1, sizeof(CpuTarget));
  if (!t) return NULL;
  t->buf = malloc(need);
  if (!t->buf) { free(t); return NULL; }
  t->bytes = need;
  return t;
}

static void giveCpuTarget(CpuTarget *t) {
  if (!t) return;
  @synchronized([NSObject class]) {
    if (cpuPoolCount < CPU_POOL_MAX) {
      cpuPool[cpuPoolCount++] = t;
      return;
    }
  }
  free(t->buf);
  free(t);
}

JNIEXPORT jlong JNICALL Java_dev_apksim_gpu_GpuNative_loadCpuPipeline(JNIEnv *env, jclass c, jstring dylibPath) {
  if (!dylibPath) return 0;
  const char *path = (*env)->GetStringUTFChars(env, dylibPath, NULL);
  void *dl = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  (*env)->ReleaseStringUTFChars(env, dylibPath, path);
  if (!dl) return 0;
  CpuRenderFn fn = (CpuRenderFn)dlsym(dl, "apksim_cpu_render");
  if (!fn) {
    dlclose(dl);
    return 0;
  }
  CpuPipeline *cp = calloc(1, sizeof(CpuPipeline));
  if (!cp) {
    dlclose(dl);
    return 0;
  }
  cp->dl = dl;
  cp->fn = fn;
  // LSB=1 distinguishes CPU pipeline pointers from 16-byte-aligned ObjC MTLComputePipelineState pointers.
  return (jlong)((uintptr_t)cp | 1u);
}

// ------------------------------------------------------------------ Unified input image (CPU malloc + lazy Metal texture)

@interface ApksimInput : NSObject
@property(nonatomic) uint8_t *pixels;
@property(nonatomic) int w;
@property(nonatomic) int h;
@property(nonatomic) int stride;
@property(nonatomic, strong) id<MTLTexture> tex;
@property(nonatomic) BOOL texDirty;
@end

@implementation ApksimInput
- (void)dealloc {
  if (_pixels) {
    free(_pixels);
    _pixels = NULL;
  }
}
@end

static id<MTLTexture> ensureInputTexture(ApksimInput *inp) {
  if (!inp || !inp.pixels) return nil;
  if (!device) device = MTLCreateSystemDefaultDevice();
  if (!inp.tex) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                 width:(NSUInteger)inp.w
                                                                                height:(NSUInteger)inp.h
                                                                             mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead;
    d.storageMode = MTLStorageModeShared;
    inp.tex = [device newTextureWithDescriptor:d];
    inp.texDirty = YES;
  }
  if (inp.tex && inp.texDirty) {
    [inp.tex replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)inp.w, (NSUInteger)inp.h)
               mipmapLevel:0
                 withBytes:inp.pixels
               bytesPerRow:(NSUInteger)inp.stride];
    inp.texDirty = NO;
  }
  return inp.tex;
}

// ------------------------------------------------------------------ Metal pipeline & pooled targets

JNIEXPORT jlong JNICALL Java_dev_apksim_gpu_GpuNative_compile(JNIEnv *env, jclass c, jstring source, jobjectArray errorOut) {
  @autoreleasepool {
    if (!device) device = MTLCreateSystemDefaultDevice();
    NSError *error = nil;
    MTLCompileOptions *options = [MTLCompileOptions new];
    options.mathMode = MTLMathModeFast;
    id<MTLLibrary> lib = [device newLibraryWithSource:jstr(env, source) options:options error:&error];
    if (!lib) {
      (*env)->SetObjectArrayElement(env, errorOut, 0, (*env)->NewStringUTF(env, error.localizedDescription.UTF8String));
      return 0;
    }
    id<MTLFunction> fn = [lib newFunctionWithName:@"apksim_kernel"];
    if (!fn) {
      (*env)->SetObjectArrayElement(env, errorOut, 0, (*env)->NewStringUTF(env, "missing apksim_kernel"));
      return 0;
    }
    id<MTLComputePipelineState> p = [device newComputePipelineStateWithFunction:fn error:&error];
    if (!p) {
      (*env)->SetObjectArrayElement(env, errorOut, 0, (*env)->NewStringUTF(env, error.localizedDescription.UTF8String));
      return 0;
    }
    return (jlong)CFBridgingRetain(p);
  }
}

@interface ApksimTarget : NSObject
@property(nonatomic, strong) id<MTLBuffer> buffer;
@property(nonatomic) size_t bytes;
@end
@implementation ApksimTarget
@end

#define POOL_MAX 4
static NSMutableArray<ApksimTarget *> *freeTargets;

static ApksimTarget *takeTarget(int w, int h) {
  size_t need = (size_t)w * (size_t)h * 4;
  @synchronized([ApksimTarget class]) {
    if (!freeTargets) freeTargets = [NSMutableArray new];
    NSInteger best = -1;
    size_t bestBytes = SIZE_MAX;
    for (NSUInteger i = 0; i < freeTargets.count; i++) {
      ApksimTarget *t = freeTargets[i];
      if (t.bytes == need) {
        [freeTargets removeObjectAtIndex:i];
        return t;
      }
      if (t.bytes >= need && t.bytes <= need + need / 2 && t.bytes < bestBytes) {
        best = (NSInteger)i;
        bestBytes = t.bytes;
      }
    }
    if (best >= 0) {
      ApksimTarget *t = freeTargets[(NSUInteger)best];
      [freeTargets removeObjectAtIndex:(NSUInteger)best];
      return t;
    }
  }
  if (!device) device = MTLCreateSystemDefaultDevice();
  ApksimTarget *t = [ApksimTarget new];
  t.bytes = need;
  t.buffer = [device newBufferWithLength:need options:MTLResourceStorageModeShared];
  return t.buffer ? t : nil;
}

static void giveTarget(ApksimTarget *t) {
  if (!t) return;
  @synchronized([ApksimTarget class]) {
    if (!freeTargets) freeTargets = [NSMutableArray new];
    [freeTargets addObject:t];
    if (freeTargets.count > POOL_MAX) [freeTargets removeObjectAtIndex:0];
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_gpu_GpuNative_nativeTrimPools(JNIEnv *env, jclass c) {
  @autoreleasepool {
    @synchronized([ApksimTarget class]) {
      [freeTargets removeAllObjects];
    }
    @synchronized([NSObject class]) {
      for (int i = 0; i < cpuPoolCount; i++) {
        free(cpuPool[i]->buf);
        free(cpuPool[i]);
      }
      cpuPoolCount = 0;
    }
    if (atomic_load(&inFlight) == 0) {
      queue = nil;
    }
  }
}

// ------------------------------------------------------------------ Pipelined submit / collect (CPU NEON or Metal)

typedef struct {
  int isCpu;
  // Metal fields
  id<MTLCommandBuffer> cb;
  ApksimTarget *target;
  // CPU NEON fields
  dispatch_semaphore_t done;
  CpuTarget *cpuTarget;
  void *cpuUniforms;
  ApksimInput *cpuInputs[8];
  int cpuInputCount;
  size_t bytes;
} Pending;

static jlong encodeCpu(JNIEnv *env, CpuPipeline *cp, jobject uniforms, jint uniformBytes, jfloatArray transform, jint w, jint h,
                       const jlong *inputs, int inputCount, uint32_t clampMask) {
  size_t bytes = (size_t)w * (size_t)h * 4;
  CpuTarget *target = takeCpuTarget(bytes);
  if (!target) return 0;
  Pending *pending = calloc(1, sizeof(Pending));
  if (!pending) { giveCpuTarget(target); return 0; }
  pending->isCpu = 1;
  pending->cpuTarget = target;
  pending->bytes = bytes;
  pending->done = dispatch_semaphore_create(0);

  size_t uLen = uniformBytes > 0 ? (size_t)uniformBytes : 16;
  void *uCopy = calloc(1, uLen);
  if (uniformBytes > 0 && uniforms) {
    memcpy(uCopy, (*env)->GetDirectBufferAddress(env, uniforms), (size_t)uniformBytes);
  }
  pending->cpuUniforms = uCopy;

  float m[6];
  (*env)->GetFloatArrayRegion(env, transform, 0, 6, m);

  ApksimCpuInput inDesc[8];
  memset(inDesc, 0, sizeof inDesc);
  pending->cpuInputCount = inputCount;
  for (int i = 0; i < inputCount; i++) {
    if (inputs[i]) {
      ApksimInput *inp = (__bridge ApksimInput *)(void *)inputs[i];
      pending->cpuInputs[i] = inp;  // ARC retains until freePending
      inDesc[i].pixels = inp.pixels;
      inDesc[i].w = inp.w;
      inDesc[i].h = inp.h;
      inDesc[i].stride = inp.stride;
    }
  }

  static dispatch_once_t once;
  dispatch_once(&once, ^{
    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    cpuExecQueue = dispatch_queue_create("dev.apksim.agsl.cpu", attr);
  });

  // Copy small fixed arrays by value into the block.
  float m0 = m[0], m1 = m[1], m2 = m[2], m3 = m[3], m4 = m[4], m5 = m[5];
  ApksimCpuInput d0 = inDesc[0], d1 = inDesc[1], d2 = inDesc[2], d3 = inDesc[3];
  ApksimCpuInput d4 = inDesc[4], d5 = inDesc[5], d6 = inDesc[6], d7 = inDesc[7];
  CpuRenderFn fn = cp->fn;
  dispatch_semaphore_t sem = pending->done;
  uint32_t *outBuf = (uint32_t *)target->buf;

  dispatch_async(cpuExecQueue, ^{
    float tm[6] = {m0, m1, m2, m3, m4, m5};
    ApksimCpuInput ds[8] = {d0, d1, d2, d3, d4, d5, d6, d7};
    fn(uCopy, tm, ds, clampMask, outBuf, w, h);
    dispatch_semaphore_signal(sem);
  });

  return (jlong)(void *)CFBridgingRetain((__bridge id)(__bridge void *)[NSValue valueWithPointer:pending]);
}

static jlong encode(JNIEnv *env, jlong pipeline, jobject uniforms, jint uniformBytes, jfloatArray transform, jint w, jint h,
                    const jlong *inputs, int inputCount, uint32_t clampMask) {
  if ((pipeline & 1L) != 0) {
    CpuPipeline *cp = (CpuPipeline *)(uintptr_t)(pipeline & ~1L);
    return encodeCpu(env, cp, uniforms, uniformBytes, transform, w, h, inputs, inputCount, clampMask);
  }
  id<MTLCommandQueue> q = ensureQueue();
  if (!q) return 0;
  id<MTLComputePipelineState> p = (__bridge id<MTLComputePipelineState>)(void *)pipeline;
  ApksimTarget *target = takeTarget(w, h);
  if (!target) return 0;
  id<MTLCommandBuffer> cb = [q commandBuffer];
  id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
  [e setComputePipelineState:p];
  jfloat m[6];
  (*env)->GetFloatArrayRegion(env, transform, 0, 6, m);
  float rows[8] = {m[0], m[1], m[2], 0, m[3], m[4], m[5], 0};
  char empty[16] = {0};
  if (uniformBytes > 0) {
    [e setBytes:(*env)->GetDirectBufferAddress(env, uniforms) length:uniformBytes atIndex:0];
  } else {
    [e setBytes:empty length:sizeof empty atIndex:0];
  }
  [e setBytes:rows length:sizeof rows atIndex:1];
  [e setBytes:&clampMask length:sizeof clampMask atIndex:2];
  [e setBuffer:target.buffer offset:0 atIndex:3];
  uint32_t size[2] = {(uint32_t)w, (uint32_t)h};
  [e setBytes:size length:sizeof size atIndex:4];
  for (int i = 0; i < inputCount; i++) {
    if (inputs[i]) {
      ApksimInput *inp = (__bridge ApksimInput *)(void *)inputs[i];
      id<MTLTexture> t = ensureInputTexture(inp);
      if (t) [e setTexture:t atIndex:i];
    }
  }
  [e dispatchThreads:MTLSizeMake((NSUInteger)w, (NSUInteger)h, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
  [e endEncoding];
  [cb commit];
  atomic_fetch_add(&inFlight, 1);
  Pending *pending = calloc(1, sizeof(Pending));
  pending->cb = cb;
  pending->target = target;
  pending->bytes = (size_t)w * (size_t)h * 4;
  return (jlong)(void *)CFBridgingRetain((__bridge id)(__bridge void *)[NSValue valueWithPointer:pending]);
}

JNIEXPORT jlong JNICALL Java_dev_apksim_gpu_GpuNative_submit(JNIEnv *env, jclass c, jlong pipeline, jobject uniforms, jint uniformBytes,
                                                             jfloatArray transform, jint w, jint h) {
  @autoreleasepool {
    return encode(env, pipeline, uniforms, uniformBytes, transform, w, h, NULL, 0, 0);
  }
}

JNIEXPORT jlong JNICALL Java_dev_apksim_gpu_GpuNative_newInput(JNIEnv *env, jclass c, jint w, jint h) {
  if (w <= 0 || h <= 0) return 0;
  @autoreleasepool {
    ApksimInput *inp = [ApksimInput new];
    inp.w = w;
    inp.h = h;
    inp.stride = w * 4;
    inp.pixels = calloc(1, (size_t)w * (size_t)h * 4);
    if (!inp.pixels) return 0;
    return (jlong)CFBridgingRetain(inp);
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_gpu_GpuNative_upload(JNIEnv *env, jclass c, jlong input, jobject pixels, jint stride) {
  if (!input || !pixels) return;
  @autoreleasepool {
    ApksimInput *inp = (__bridge ApksimInput *)(void *)input;
    const uint8_t *src = (const uint8_t *)(*env)->GetDirectBufferAddress(env, pixels);
    if (!src || !inp.pixels) return;
    size_t rowBytes = (size_t)inp.w * 4;
    if ((size_t)stride == rowBytes) {
      memcpy(inp.pixels, src, rowBytes * (size_t)inp.h);
    } else {
      for (int y = 0; y < inp.h; y++) {
        memcpy(inp.pixels + (size_t)y * rowBytes, src + (size_t)y * (size_t)stride, rowBytes);
      }
    }
    inp.texDirty = YES;
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_gpu_GpuNative_releaseInput(JNIEnv *env, jclass c, jlong input) {
  if (input) CFBridgingRelease((void *)input);
}

JNIEXPORT jlong JNICALL Java_dev_apksim_gpu_GpuNative_submitEffect(JNIEnv *env, jclass c, jlong pipeline, jobject uniforms, jint uniformBytes,
                                                                   jfloatArray transform, jint w, jint h, jlong input) {
  @autoreleasepool {
    return encode(env, pipeline, uniforms, uniformBytes, transform, w, h, &input, 1, 0);
  }
}

JNIEXPORT jlong JNICALL Java_dev_apksim_gpu_GpuNative_submitInputs(JNIEnv *env, jclass c, jlong pipeline, jobject uniforms, jint uniformBytes,
                                                                   jfloatArray transform, jint w, jint h, jlongArray inputs, jint clampMask) {
  @autoreleasepool {
    jsize n = (*env)->GetArrayLength(env, inputs);
    if (n > 8) return 0;
    jlong handles[8];
    (*env)->GetLongArrayRegion(env, inputs, 0, n, handles);
    return encode(env, pipeline, uniforms, uniformBytes, transform, w, h, handles, n, (uint32_t)clampMask);
  }
}

static void freePending(Pending *p) {
  if (p->isCpu) {
    if (p->done) {
      dispatch_semaphore_wait(p->done, DISPATCH_TIME_FOREVER);
      p->done = nil;
    }
    giveCpuTarget(p->cpuTarget);
    free(p->cpuUniforms);
    for (int i = 0; i < p->cpuInputCount; i++) p->cpuInputs[i] = nil;
    free(p);
    return;
  }
  giveTarget(p->target);
  p->cb = nil;
  p->target = nil;
  free(p);
  atomic_fetch_sub(&inFlight, 1);
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_gpu_GpuNative_collect(JNIEnv *env, jclass c, jlong handle, jobject out) {
  if (!handle) return JNI_FALSE;
  @autoreleasepool {
    NSValue *v = CFBridgingRelease((void *)handle);
    Pending *p = v.pointerValue;
    if (p->isCpu) {
      if (p->done) {
        dispatch_semaphore_wait(p->done, DISPATCH_TIME_FOREVER);
        p->done = nil;
      }
      if (out) {
        char *dst = (*env)->GetDirectBufferAddress(env, out);
        memcpy(dst, p->cpuTarget->buf, p->bytes);
      }
      freePending(p);
      return JNI_TRUE;
    }
    [p->cb waitUntilCompleted];
    jboolean ok = p->cb.status == MTLCommandBufferStatusCompleted;
    if (ok && out) {
      char *dst = (*env)->GetDirectBufferAddress(env, out);
      memcpy(dst, p->target.buffer.contents, p->bytes);
    }
    freePending(p);
    return ok;
  }
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_gpu_GpuNative_render(JNIEnv *env, jclass c, jlong pipeline, jobject uniforms, jint uniformBytes,
                                                                jfloatArray transform, jint w, jint h, jobject out) {
  jlong hdl = Java_dev_apksim_gpu_GpuNative_submit(env, c, pipeline, uniforms, uniformBytes, transform, w, h);
  return hdl ? Java_dev_apksim_gpu_GpuNative_collect(env, c, hdl, out) : JNI_FALSE;
}

JNIEXPORT jobject JNICALL Java_dev_apksim_gpu_GpuNative_collectView(JNIEnv *env, jclass c, jlong handle) {
  if (!handle) return NULL;
  @autoreleasepool {
    NSValue *v = (__bridge NSValue *)(void *)handle;
    Pending *p = v.pointerValue;
    if (p->isCpu) {
      if (p->done) {
        dispatch_semaphore_wait(p->done, DISPATCH_TIME_FOREVER);
        p->done = nil;
      }
      return (*env)->NewDirectByteBuffer(env, p->cpuTarget->buf, (jlong)p->bytes);
    }
    [p->cb waitUntilCompleted];
    if (p->cb.status != MTLCommandBufferStatusCompleted) return NULL;
    return (*env)->NewDirectByteBuffer(env, p->target.buffer.contents, (jlong)p->bytes);
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_gpu_GpuNative_releaseHandle(JNIEnv *env, jclass c, jlong handle) {
  if (!handle) return;
  @autoreleasepool {
    NSValue *v = CFBridgingRelease((void *)handle);
    Pending *p = v.pointerValue;
    freePending(p);
  }
}

// Legacy Metal resample fallback (unused when GpuBitmaps uses resampleCpu).
static id<MTLComputePipelineState> resamplePipeline;

static const char *RESAMPLE_MSL =
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "kernel void rs_kernel(constant float4& map [[buffer(0)]], device uchar4* out [[buffer(1)]], constant uint2& size [[buffer(2)]],\n"
    "    texture2d<float> t [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {\n"
    "  if (gid.x >= size.x || gid.y >= size.y) return;\n"
    "  float2 p = map.xy + (float2(gid) + 0.5) * map.zw - 0.5;\n"
    "  float2 f = floor(p);\n"
    "  float2 w = p - f;\n"
    "  int2 hi = int2(t.get_width(), t.get_height()) - 1;\n"
    "  int2 a = clamp(int2(f), int2(0), hi);\n"
    "  int2 b = clamp(int2(f) + 1, int2(0), hi);\n"
    "  float4 top = mix(t.read(uint2(a.x, a.y)), t.read(uint2(b.x, a.y)), w.x);\n"
    "  float4 bottom = mix(t.read(uint2(a.x, b.y)), t.read(uint2(b.x, b.y)), w.x);\n"
    "  float4 c = saturate(mix(top, bottom, w.y));\n"
    "  out[gid.y * size.x + gid.x] = uchar4(c.bgra * 255.0 + 0.5);\n"
    "}\n";

static BOOL ensureResample(void) {
  if (resamplePipeline) return YES;
  if (!device) device = MTLCreateSystemDefaultDevice();
  NSError *error = nil;
  id<MTLLibrary> lib = [device newLibraryWithSource:@(RESAMPLE_MSL) options:nil error:&error];
  if (!lib) {
    NSLog(@"[apksim] resample shader: %@", error);
    return NO;
  }
  resamplePipeline = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"rs_kernel"] error:&error];
  return resamplePipeline != nil;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_gpu_GpuNative_resample(JNIEnv *env, jclass c, jlong input, jfloat u0, jfloat v0, jfloat du,
                                                                 jfloat dv, jint w, jint h, jobject out) {
  @autoreleasepool {
    id<MTLCommandQueue> q = ensureQueue();
    if (!input || !q || !ensureResample()) return JNI_FALSE;
    ApksimInput *inp = (__bridge ApksimInput *)(void *)input;
    id<MTLTexture> t = ensureInputTexture(inp);
    if (!t) return JNI_FALSE;
    ApksimTarget *target = takeTarget(w, h);
    if (!target) return JNI_FALSE;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:resamplePipeline];
    float map[4] = {u0, v0, du, dv};
    uint32_t size[2] = {(uint32_t)w, (uint32_t)h};
    [e setBytes:map length:sizeof map atIndex:0];
    [e setBuffer:target.buffer offset:0 atIndex:1];
    [e setBytes:size length:sizeof size atIndex:2];
    [e setTexture:t atIndex:0];
    [e dispatchThreads:MTLSizeMake((NSUInteger)w, (NSUInteger)h, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
    [e endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    jboolean ok = cb.status == MTLCommandBufferStatusCompleted;
    if (ok) {
      memcpy((*env)->GetDirectBufferAddress(env, out), target.buffer.contents, (size_t)w * (size_t)h * 4);
    }
    giveTarget(target);
    return ok;
  }
}

// CPU bilinear resample matching Skia/Metal texel centers (u0 + (x + 0.5) * du - 0.5, edge-clamped).
// Avoids initializing Metal's ~76 MB AGX GPU driver context on screens that only draw scaled bitmaps.
JNIEXPORT jboolean JNICALL Java_dev_apksim_gpu_GpuNative_resampleCpu(JNIEnv *env, jclass c, jobject srcBuf, jint srcW, jint srcH,
                                                                     jint srcRowBytes, jfloat u0, jfloat v0, jfloat du, jfloat dv,
                                                                     jint w, jint h, jobject outBuf) {
  if (!srcBuf || !outBuf || srcW <= 0 || srcH <= 0 || w <= 0 || h <= 0 || srcRowBytes < srcW * 4) return JNI_FALSE;
  const uint8_t *src = (const uint8_t *)(*env)->GetDirectBufferAddress(env, srcBuf);
  uint8_t *out = (uint8_t *)(*env)->GetDirectBufferAddress(env, outBuf);
  if (!src || !out) return JNI_FALSE;

  int stackX0[2048], stackX1[2048];
  uint16_t stackWx[2048];
  int *colX0 = w <= 2048 ? stackX0 : malloc((size_t)w * sizeof(int));
  int *colX1 = w <= 2048 ? stackX1 : malloc((size_t)w * sizeof(int));
  uint16_t *colWx = w <= 2048 ? stackWx : malloc((size_t)w * sizeof(uint16_t));
  if (!colX0 || !colX1 || !colWx) {
    if (colX0 != stackX0) free(colX0);
    if (colX1 != stackX1) free(colX1);
    if (colWx != stackWx) free(colWx);
    return JNI_FALSE;
  }

  int maxX = srcW - 1;
  int maxY = srcH - 1;
  for (int x = 0; x < w; x++) {
    float px = u0 + ((float)x + 0.5f) * du - 0.5f;
    float fx = floorf(px);
    int x0 = (int)fx;
    int x1 = x0 + 1;
    if (x0 < 0) x0 = 0; else if (x0 > maxX) x0 = maxX;
    if (x1 < 0) x1 = 0; else if (x1 > maxX) x1 = maxX;
    colX0[x] = x0 * 4;
    colX1[x] = x1 * 4;
    colWx[x] = (uint16_t)((px - fx) * 256.0f + 0.5f);
  }

  for (int y = 0; y < h; y++) {
    float py = v0 + ((float)y + 0.5f) * dv - 0.5f;
    float fy = floorf(py);
    int y0 = (int)fy;
    int y1 = y0 + 1;
    if (y0 < 0) y0 = 0; else if (y0 > maxY) y0 = maxY;
    if (y1 < 0) y1 = 0; else if (y1 > maxY) y1 = maxY;
    uint32_t wy1 = (uint32_t)((py - fy) * 256.0f + 0.5f);
    uint32_t wy0 = 256u - wy1;
    const uint8_t *r0 = src + (size_t)y0 * (size_t)srcRowBytes;
    const uint8_t *r1 = src + (size_t)y1 * (size_t)srcRowBytes;
    uint8_t *dst = out + (size_t)y * (size_t)w * 4;
    for (int x = 0; x < w; x++) {
      const uint8_t *p00 = r0 + colX0[x];
      const uint8_t *p10 = r0 + colX1[x];
      const uint8_t *p01 = r1 + colX0[x];
      const uint8_t *p11 = r1 + colX1[x];
      uint32_t wx1 = colWx[x];
      uint32_t wx0 = 256u - wx1;
      for (int ch = 0; ch < 4; ch++) {
        uint32_t top = (uint32_t)p00[ch] * wx0 + (uint32_t)p10[ch] * wx1;
        uint32_t bot = (uint32_t)p01[ch] * wx0 + (uint32_t)p11[ch] * wx1;
        dst[x * 4 + ch] = (uint8_t)((top * wy0 + bot * wy1 + 32768u) >> 16);
      }
    }
  }

  if (colX0 != stackX0) free(colX0);
  if (colX1 != stackX1) free(colX1);
  if (colWx != stackWx) free(colWx);
  return JNI_TRUE;
}
