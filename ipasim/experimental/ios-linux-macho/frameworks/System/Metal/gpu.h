// The processor of graphics in software: pixel formats, textures, programs of shaders and their executor, and the drawing of triangles, lines
// and points. Plain C without a framework, so that it is tested on Linux itself (tests/metal). DESIGN.md says how it works.
#ifndef APX_GPU_H
#define APX_GPU_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#pragma GCC visibility push(hidden)

// ---- Pixel formats (gpu_format.c). Their numbers are MTLPixelFormat's. ----
typedef enum { GX_FLOAT, GX_UINT, GX_SINT } GxClass;  // what a shader sees of a format
typedef union { float f[4]; uint32_t u[4]; int32_t i[4]; } GxColor;
typedef struct {
  uint16_t number;
  uint8_t bytes;          // of a pixel, or of a block
  uint8_t comps, kind;    // GxKind in gpu_format.c
  uint8_t cls;            // GxClass
  uint8_t block_w, block_h;  // more than 1: compressed, which can be stored and copied; shaders read ASTC and PVRTC from a copy as RGBA8 (MTLDevice.m)
  bool srgb, bgra, depth, stencil;
} GxFormat;
bool apxg_fixed(const GxFormat *f);  // holds 0...1
const GxFormat *apxg_format(int number);  // NULL: unknown
void apxg_load(const GxFormat *f, const uint8_t *at, GxColor *out);   // missing colours are 0, a missing alpha 1
void apxg_store(const GxFormat *f, uint8_t *at, const GxColor *in);
float apxg_load_depth(const GxFormat *f, const uint8_t *at);
void apxg_store_depth(const GxFormat *f, uint8_t *at, float z);
uint8_t *apxg_stencil_at(const GxFormat *f, uint8_t *at);  // where the byte of the stencil is in a pixel, NULL without one
float apxg_half_to_float(uint16_t h);
uint16_t apxg_float_to_half(float f);
float apxg_from_srgb(float c);
float apxg_to_srgb(float c);
// A vertex attribute (MTLVertexFormat): its size in bytes, 0 for an unknown one; and its value, 0, 0, 0, 1 where it has less.
int apxg_attribute_size(int format);
int apxg_attribute_comps(int format);
GxClass apxg_attribute_load(int format, const uint8_t *at, GxColor *out);

// What a byte of a pixel stands for, 0...1: (float)b * (1 / 255.0f).
#define GX_B1(b) ((float)(b) * (1 / 255.0f))
#define GX_B4(b) GX_B1(b), GX_B1(b + 1), GX_B1(b + 2), GX_B1(b + 3)
#define GX_B16(b) GX_B4(b), GX_B4(b + 4), GX_B4(b + 8), GX_B4(b + 12)
#define GX_B64(b) GX_B16(b), GX_B16(b + 16), GX_B16(b + 32), GX_B16(b + 48)
static const float gx_byte[256] = {GX_B64(0), GX_B64(64), GX_B64(128), GX_B64(192)};

// ---- Textures ----
enum { GX_MAX_LEVELS = 16 };
typedef enum { GX_1D, GX_1D_ARRAY, GX_2D, GX_2D_ARRAY, GX_2D_MS, GX_CUBE, GX_CUBE_ARRAY, GX_3D, GX_2D_MS_ARRAY, GX_BUFFER } GxTextureType;  // MTLTextureType's numbers
// A texture or a view of one: `slices` are array elements, six for each cube. The samples of a pixel stand side by side.
typedef struct {
  const GxFormat *format;
  uint8_t type, levels, samples;
  uint8_t swizzle[4];  // MTLTextureSwizzle: 0 zero, 1 one, 2..5 red, green, blue, alpha
  bool swizzled;
  uint32_t width, height, depth, slices;
  struct { uint8_t *data; size_t row, image; } level[GX_MAX_LEVELS];  // image: from one slice or plane to the next
} GxTexture;
static inline uint32_t apxg_mip(uint32_t n, unsigned level) { return n >> level ? n >> level : 1; }
static inline uint8_t *apxg_texel(const GxTexture *t, unsigned level, uint32_t x, uint32_t y, uint32_t z, unsigned sample) {
  return t->level[level].data + t->level[level].image * z + t->level[level].row * y + (size_t)t->format->bytes * (x * (size_t)t->samples + sample);
}
typedef struct {
  uint8_t min, mag, mip;  // 0 nearest, 1 linear; mip: 0 none, 1 nearest, 2 linear
  uint8_t wrap[3];        // MTLSamplerAddressMode, s, t, r
  uint8_t border, compare;  // MTLSamplerBorderColor, MTLCompareFunction
  bool pixels;            // coordinates in pixels, not 0...1
  float lod_min, lod_max, lod_bias;
} GxSampler;
// What one sample asks for. lod: the level itself; coordinates as the type of the texture wants them.
void apxg_sample(const GxTexture *t, const GxSampler *s, const float at[3], uint32_t slice, float lod, const int offset[3], GxColor *out);
bool apxg_sample_row(const GxTexture *t, const GxSampler *s, int n, const uint8_t *mask, const float *x, const float *y, float *const out[4]);  // false: not of the kind that it knows
float apxg_sample_compare(const GxTexture *t, const GxSampler *s, const float at[3], uint32_t slice, float lod, const int offset[3], float reference);
void apxg_gather(const GxTexture *t, const GxSampler *s, const float at[3], uint32_t slice, const int offset[3], int component, const float *reference, GxColor *out);
// The level that goes with coordinates which change by dx and dy from pixel to pixel.
float apxg_lod(const GxTexture *t, const GxSampler *s, const float dx[3], const float dy[3]);
void apxg_read(const GxTexture *t, uint32_t x, uint32_t y, uint32_t z, uint32_t slice, unsigned level, unsigned sample, GxColor *out);  // outside: 0
void apxg_write(const GxTexture *t, uint32_t x, uint32_t y, uint32_t z, uint32_t slice, unsigned level, const GxColor *in);
void apxg_swizzle(const GxTexture *t, GxColor *c);
bool apxg_compare(int function, float a, float b);

// ---- Programs (gpu_run.c) ----
// A shader is a list of simple operations on registers. A register is a column of one 32-bit value for every lane (every thread, vertex or
// pixel of a batch), and an operation does the same to all lanes at once, so that its loop becomes vector instructions. 64-bit values
// (addresses, long) fill two columns. A float and a half are both kept as a float; the integers of 8 and 16 bits are kept extended to 32.
// D, A, B, C are the columns of the result and of the operands; I is a number in the operation.
#define GX_F1(X) X(FNEG, -a) X(FABS, fabsf(a)) X(FSQRT, sqrtf(a)) X(FRSQRT, 1 / sqrtf(a)) X(FFLOOR, floorf(a)) X(FCEIL, ceilf(a)) X(FTRUNC, truncf(a)) \
  X(FRINT, rintf(a)) X(FROUND, roundf(a)) X(FFRACT, fminf(a - floorf(a), 0x1.fffffep-1f)) X(FSAT, a > 0 ? a < 1 ? a : 1 : 0) X(FSIGN, a > 0 ? 1.0f : a < 0 ? -1.0f : a == a ? a : 0)
#define GX_F1_SLOW(X) X(SIN, sinf(a)) X(COS, cosf(a)) X(TAN, tanf(a)) X(ASIN, asinf(a)) X(ACOS, acosf(a)) X(ATAN, atanf(a)) X(SINH, sinhf(a)) X(COSH, coshf(a)) \
  X(TANH, tanhf(a)) X(ASINH, asinhf(a)) X(ACOSH, acoshf(a)) X(ATANH, atanhf(a)) X(EXP, expf(a)) X(EXP2, exp2f(a)) X(EXP10, powf(10, a)) X(LOG, logf(a)) X(LOG2, log2f(a)) X(LOG10, log10f(a))
#define GX_F2(X) X(FADD, a + b) X(FSUB, a - b) X(FMUL, a * b) X(FDIV, a / b) X(FMIN, a < b || b != b ? a : b) X(FMAX, a > b || b != b ? a : b) X(FSTEP, b < a ? 0.0f : 1.0f)
#define GX_F2_SLOW(X) X(POW, powf(a, b)) X(ATAN2, atan2f(a, b)) X(FMOD, fmodf(a, b)) X(COPYSIGN, copysignf(a, b)) X(NEXTAFTER, nextafterf(a, b)) X(LDEXP, ldexpf(a, (int)b)) X(FDIM, fdimf(a, b))
#define GX_I1(X) X(INOT, ~a) X(INEG, -a) X(IABS, a >> 31 ? -a : a) X(CLZ, a ? (uint32_t)__builtin_clz(a) : 32) X(CTZ, a ? (uint32_t)__builtin_ctz(a) : 32) \
  X(POPCOUNT, (uint32_t)__builtin_popcount(a)) X(REVERSE, reversed(a)) X(SEXT8, (uint32_t)(int8_t)a) X(SEXT16, (uint32_t)(int16_t)a) X(NOT, !a)
#define GX_I2(X) X(IADD, a + b) X(ISUB, a - b) X(IMUL, a * b) X(SDIV, sdiv(a, b)) X(UDIV, b ? a / b : 0) X(SREM, srem(a, b)) X(UREM, b ? a % b : 0) X(IAND, a & b) X(IOR, a | b) \
  X(IXOR, a ^ b) X(SHL, a << (b & 31)) X(LSHR, a >> (b & 31)) X(ASHR, (uint32_t)((int32_t)a >> (b & 31))) X(SMIN, (int32_t)a < (int32_t)b ? a : b) X(SMAX, (int32_t)a > (int32_t)b ? a : b) \
  X(UMIN, a < b ? a : b) X(UMAX, a > b ? a : b) X(SMULHI, (uint32_t)((int64_t)(int32_t)a * (int32_t)b >> 32)) X(UMULHI, (uint32_t)((uint64_t)a * b >> 32)) \
  X(IEQ, a == b) X(INE, a != b) X(SLT, (int32_t)a < (int32_t)b) X(SLE, (int32_t)a <= (int32_t)b) X(ULT, a < b) X(ULE, a <= b)
#define GX_FCMP(X) X(FEQ, a == b) X(FNE, a != b) X(FLT, a < b) X(FLE, a <= b) X(FUNO, a != a || b != b)
#define GX_L2(X) X(LADD, a + b) X(LSUB, a - b) X(LMUL, a * b) X(LAND, a & b) X(LOR, a | b) X(LXOR, a ^ b) X(LSHL, a << (b & 63)) X(LLSHR, a >> (b & 63)) \
  X(LASHR, (uint64_t)((int64_t)a >> (b & 63))) X(LUDIV, b ? a / b : 0) X(LUREM, b ? a % b : 0) X(LSDIV, !b ? 0 : b == ~0ull ? -a : (uint64_t)((int64_t)a / (int64_t)b)) \
  X(LSREM, !b || b == ~0ull ? 0 : (uint64_t)((int64_t)a % (int64_t)b))
#define GX_LCMP(X) X(LEQ, a == b) X(LNE, a != b) X(LSLT, (int64_t)a < (int64_t)b) X(LSLE, (int64_t)a <= (int64_t)b) X(LULT, a < b) X(LULE, a <= b)
typedef enum {
#define X(name, ...) GX_##name,
  GX_F1(X) GX_F1_SLOW(X) GX_F2(X) GX_F2_SLOW(X) GX_I1(X) GX_I2(X) GX_FCMP(X) GX_L2(X) GX_LCMP(X)
#undef X
  GX_FMA, GX_MOV, GX_LMOV, GX_SELECT, GX_LSELECT,     // SELECT: D = A ? B : C
  GX_F2S, GX_F2U, GX_S2F, GX_U2F,                     // I: the bits of the integer; what does not fit becomes the nearest that does
  GX_F2H, GX_H2F,                                     // to and from the bits of a half
  GX_ZEXT64, GX_SEXT64, GX_TRUNC64, GX_L2F, GX_UL2F, GX_F2L, GX_F2UL,
  GX_ADDR,                                            // D (64) = A (64) + (int32) B * I + (int32) C, where C is a number too
  GX_LD8U, GX_LD8S, GX_LD16U, GX_LD16S, GX_LD32, GX_LD64, GX_LDH,  // D = what is at A + I
  GX_ST8, GX_ST16, GX_ST32, GX_ST64, GX_STH,          // B to A + I
  GX_ATOMIC,                                          // I: GxAtomic; D = what was at A; B the operand, C the one to compare with
  GX_COPY,                                            // B (address) to A, I bytes
  GX_DFDX, GX_DFDY,                                   // the difference to the neighbour in the quad
  GX_TEX,                                             // I: the number of the GxTexOp
  GX_LANE, GX_PRIVATE,                                // the number of the lane; the address of this lane's own memory, plus I
  GX_KILL,                                            // the pixel is not drawn; it goes on for its neighbours' sake
  GX_HELPER,                                          // whether the pixel is only there for its neighbours
  GX_GAP,                                             // I: a text of the program: what could not be done, said once
  // At the end of a block:
  GX_JUMP,                                            // to block I
  GX_BRANCH,                                          // A ? block I : block B
  GX_BARRIER,                                         // to block I when all lanes that still run are here
  GX_RETURN,
} GxOp;
typedef enum { GX_ATOMIC_LOAD, GX_ATOMIC_STORE, GX_ATOMIC_XCHG, GX_ATOMIC_CAS, GX_ATOMIC_ADD, GX_ATOMIC_SUB, GX_ATOMIC_AND, GX_ATOMIC_OR, GX_ATOMIC_XOR, GX_ATOMIC_SMIN, GX_ATOMIC_SMAX,
               GX_ATOMIC_UMIN, GX_ATOMIC_UMAX, GX_ATOMIC_FADD } GxAtomic;
typedef struct { uint16_t op; int32_t d, a, b, c, i; } GxInst;
typedef enum { GX_TEX_SAMPLE, GX_TEX_COMPARE, GX_TEX_GATHER, GX_TEX_GATHER_COMPARE, GX_TEX_READ, GX_TEX_WRITE, GX_TEX_SIZE } GxTexKind;
typedef struct {       // columns, or -1 for what is not given
  uint8_t kind, component;
  int32_t texture, sampler;
  int32_t at[3], slice, level, bias, sample, reference;
  int32_t dx[3], dy[3];
  int32_t offset[3];
  int32_t value[4];    // the result, or what is written; of SIZE: width, height, depth, slices, and `level` for which
  int32_t levels, samples;  // of SIZE
  float lod_min, lod_max;
} GxTexOp;
// Where a program gets its inputs from and what it leaves behind.
typedef enum {
  GX_IN_BUFFER, GX_IN_TEXTURE, GX_IN_SAMPLER, GX_IN_THREADGROUP,  // index: of the table; the addresses are 64-bit columns, and so are the handles
  GX_IN_ATTRIBUTE, GX_IN_VERTEX_ID, GX_IN_INSTANCE_ID, GX_IN_BASE_VERTEX, GX_IN_BASE_INSTANCE,
  GX_IN_VARYING, GX_IN_POSITION, GX_IN_FRONT_FACING, GX_IN_POINT_COORD, GX_IN_SAMPLE_ID, GX_IN_SAMPLE_MASK, GX_IN_PRIMITIVE_ID, GX_IN_COLOR, GX_IN_LAYER, GX_IN_VIEWPORT,
  GX_IN_THREAD_POSITION, GX_IN_THREAD_IN_GROUP, GX_IN_THREAD_INDEX, GX_IN_GROUP_POSITION, GX_IN_GRID_SIZE, GX_IN_GROUP_SIZE, GX_IN_GROUP_COUNT,
  GX_IN_SAMPLER_CONSTANT,  // index: one of the program's own samplers
  GX_IN_ARGUMENT, GX_OUT_RESULT,  // index: which number of a function that is called by itself, not in a stage
  GX_OUT_POSITION, GX_OUT_POINT_SIZE, GX_OUT_CLIP, GX_OUT_VARYING, GX_OUT_COLOR, GX_OUT_DEPTH, GX_OUT_STENCIL, GX_OUT_SAMPLE_MASK, GX_OUT_LAYER, GX_OUT_VIEWPORT,
} GxRole;
typedef enum { GX_PERSPECTIVE, GX_LINEAR, GX_FLAT } GxInterpolation;
typedef struct {
  uint8_t role, comp, cls, interpolation, at;  // cls: GxClass of the number; at: 0 centre, 1 centroid, 2 sample
  int32_t slot;
  uint32_t index;
  char name[48];  // of a varying: what the two stages are matched by
} GxBinding;
typedef struct { int32_t first, count; } GxBlock;
typedef struct { int32_t slot; uint32_t bits; } GxConstant;
typedef struct { void *bytes; size_t size; } GxData;
typedef struct GxProgram {
  GxInst *insts;
  GxBlock *blocks;
  GxConstant *constants;
  GxBinding *bindings;
  GxTexOp *texops;
  GxSampler *samplers;
  uint64_t *sampler_handles;
  char **texts;
  GxData *data;          // constant memory of the program itself
  int ninsts, nblocks, nconstants, nbindings, ntexops, nsamplers, ntexts, ndata, slots;
  int cap_insts, cap_blocks, cap_constants, cap_bindings, cap_texops, cap_samplers, cap_texts, cap_data;
  uint32_t private_bytes, threadgroup_bytes;
  bool kills, early_tests, writes_depth, writes_memory;
  int32_t *buckets; int nbuckets;  // constants by their bits
  const char *wrong;     // why it cannot be run, when something did not fit while it was made
} GxProgram;
GxProgram *apxg_program(void);
void apxg_program_free(GxProgram *p);
int apxg_emit(GxProgram *p, GxInst i);          // into the last block
int apxg_block(GxProgram *p);                   // starts the next block and gives its number; what falls into it jumps to it
int apxg_slots(GxProgram *p, int n);            // new columns
int apxg_constant(GxProgram *p, uint32_t bits);
int apxg_constant64(GxProgram *p, uint64_t bits);
bool apxg_known(const GxProgram *p, int slot, uint32_t *bits);  // whether the column is that of a constant; before apxg_finish
GxBinding *apxg_bind(GxProgram *p, GxRole role, uint32_t index, int comp, GxClass cls, int slot);
int apxg_text(GxProgram *p, const char *text);
int apxg_texop(GxProgram *p, GxTexOp o);         // the number of the new one, which must be there before the operation that names it
int apxg_sampler(GxProgram *p, GxSampler s);
const void *apxg_data(GxProgram *p, const void *bytes, size_t n);  // a copy that the program may read
bool apxg_fold(int op, uint32_t a, uint32_t b, uint32_t c, int i, uint32_t *out);  // false: not one that can be done ahead
// After the last block: checks that every column, block, text, texture operation and sampler that the program names is there, whoever made it, joins
// blocks and drops what nobody uses. What is wrong with it, or NULL: only then may it run.
const char *apxg_finish(GxProgram *p);
enum { GX_MAX_BLOCKS = 0x7ffe, GX_MAX_SLOTS = 1 << 20, GX_MAX_INSTS = 1 << 21, GX_MAX_LANES = 1 << 16, GX_MAX_OWN = 1 << 20 };  // GX_MAX_OWN: bytes of variables, of a thread or a group
char *apxg_dump(const GxProgram *p);            // for tests and for DESIGN.md; malloc'd

// Lanes that run a program together. Not for two threads at once.
typedef struct GxMachine {
  const GxProgram *program;
  int lanes, stride;       // stride: columns are this many values apart
  uint32_t *columns;
  uint8_t *live, *killed, *mask;  // of every lane; `live` is what apxg_run starts with; `killed` holds helpers from the start, and what KILL adds
  uint16_t *pc;
  uint8_t *private_memory;
  uintptr_t range[4][2];   // where the last accesses were allowed
  int ranges;
  const char *failed;      // why it was stopped
  uint64_t work;           // since somebody last looked at the clock
  double begun, took;      // when that was first; the seconds of the last run, or 0 when it was too short to look
} GxMachine;
GxMachine *apxg_machine(const GxProgram *p, int lanes);  // NULL: there is not enough memory for so many lanes
void apxg_machine_free(GxMachine *m);
static inline uint32_t *apxg_column(const GxMachine *m, int slot) { return m->columns + (size_t)slot * (size_t)m->stride; }
static inline float *apxg_floats(const GxMachine *m, int slot) { return (float *)apxg_column(m, slot); }
static inline uint64_t *apxg_longs(const GxMachine *m, int slot) { return (uint64_t *)(void *)apxg_column(m, slot); }
void apxg_run(GxMachine *m);
// Memory that programs may reach. Everything else reads as 0 and is not written, as on a processor that checks its accesses.
void apxg_memory_add(const void *at, size_t bytes);
void apxg_memory_remove(const void *at, size_t bytes);  // as it was added: another may start at the same place
bool apxg_reachable(uintptr_t at, size_t bytes);
extern double apxg_patience;                // 5 seconds: for one batch of lanes, and for the work of translating one program. Tests have less
void apxg_machine_allow(GxMachine *m, const void *at, size_t bytes);  // for this machine only: one of its first two
// Textures and samplers go through programs and argument buffers as numbers. A shader can make any number, so that each knows of which kind it is.
typedef enum { GX_A_TEXTURE = 1, GX_A_SAMPLER } GxKindOf;
uint64_t apxg_handle_of(const void *object, GxKindOf kind);
#define apxg_handle(object) apxg_handle_of(object, _Generic((object), GxTexture *: GX_A_TEXTURE, const GxTexture *: GX_A_TEXTURE, GxSampler *: GX_A_SAMPLER, const GxSampler *: GX_A_SAMPLER))
void apxg_handle_free(uint64_t handle);
const void *apxg_object(uint64_t handle, GxKindOf kind);  // NULL for a number that nothing of this kind has
// Texts from files and shaders that go into messages. The length of the character of UTF-8 at `s`, of which `n` bytes are there; 0: it is none.
int apxg_utf8(const char *s, size_t n);
char *apxg_message(const char *text);  // a copy in which what is not UTF-8 is written as \x and its number, without half a character at the end; malloc'd
void apxg_gap(const char *what);           // given by whoever uses this: apx_gap, or a test

// ---- Drawing and computing (gpu_draw.c) ----
typedef struct {   // what an encoder has set for one stage; 64-bit addresses and handles
  uint64_t buffers[31], textures[128], samplers[16], threadgroup[31];
} GxTable;
typedef struct { const GxTexture *texture; uint8_t level; uint32_t slice; } GxTarget;  // slice: also the plane of a 3D texture
typedef struct { uint8_t fail, depth_fail, pass, compare; uint32_t read, write, reference; } GxStencil;
typedef struct {
  bool blend;
  uint8_t mask, rgb_op, alpha_op, src_rgb, src_alpha, dst_rgb, dst_alpha;  // MTLColorWriteMask, MTLBlendOperation, MTLBlendFactor
} GxBlend;
typedef struct { uint8_t format, buffer; uint32_t offset; } GxAttribute;
typedef struct { uint32_t stride, rate; uint8_t step; } GxLayout;          // step: MTLVertexStepFunction
typedef struct { double x, y, width, height, near, far; } GxViewport;
typedef struct { uint32_t x, y, width, height; } GxScissor;
typedef struct GxLink GxLink;
GxLink *apxg_link(const GxProgram *vertex, const GxProgram *fragment, char **why);  // NULL: what the fragment stage wants, the vertex stage does not give
void apxg_link_free(GxLink *l);
typedef struct {
  const GxProgram *vertex, *fragment;  // fragment may be NULL: depths only
  const GxLink *link;
  GxAttribute attributes[31];
  GxLayout layouts[31];
  GxBlend blend[8];
  float blend_color[4];
  bool alpha_to_coverage, alpha_to_one, rasterize;
  GxTable vertex_table, fragment_table;
  GxTarget color[8], depth, stencil;
  uint32_t width, height, layers;      // of the targets
  int samples;
  const float (*sample_at)[2];         // NULL: the usual ones
  GxViewport viewports[16];
  GxScissor scissors[16];
  int nviewports, nscissors;
  bool front_clockwise, clamp_depth, lines;
  uint8_t cull;                        // MTLCullMode
  uint8_t depth_compare;
  bool depth_write, stencil_test;
  GxStencil front, back;
  float bias, bias_slope, bias_clamp;
  uint64_t *visible;                   // counts the samples that pass, or NULL
  int primitive;                       // MTLPrimitiveType
  uint32_t start, count, instances, base_instance;
  int32_t base_vertex;
  const void *indices;                 // NULL: start, start + 1, ...
  int index_bytes;
} GxDraw;
const char *apxg_draw(const GxDraw *d);   // what went wrong, or NULL
typedef struct {
  const GxProgram *program;
  GxTable table;
  uint32_t threadgroup_lengths[31];
  uint32_t groups[3], group[3], grid[3];  // grid: threads, when it is not groups times group
  uint32_t stage_in[3];                   // what a thread's place is added to for its [[stage_in]]
  GxAttribute attributes[31];
  GxLayout layouts[31];
} GxDispatch;
const char *apxg_dispatch(const GxDispatch *d);
void apxg_clear(const GxTarget *t, uint32_t layers, const GxColor *color, double depth, uint32_t stencil, int what);  // what: 1 colour, 2 depth, 4 stencil
void apxg_resolve(const GxTarget *from, const GxTarget *to, uint32_t layers, int filter, int what);  // filter: 0 the first sample or the mean of a colour, 1 the least, 2 the greatest
void apxg_mipmaps(const GxTexture *t);
// BC1 to BC7, ETC2 and EAC (gpu_blocks.c): the format of the pixels that a block becomes, 0 for others; and rows of blocks, `row` bytes apart, as such pixels.
int apxg_block_plain(int number);
void apxg_unblock(const GxFormat *f, const uint8_t *blocks, size_t row, int width, int height, uint8_t *to, size_t stride);
const float (*apxg_sample_positions(int samples))[2];
void apxg_forget(const GxProgram *p);       // before a program is freed
extern void (*apxg_parallel)(int n, void (*work)(void *, int), void *context);  // set by whoever has threads; else one after the other
#pragma GCC visibility pop
#endif
