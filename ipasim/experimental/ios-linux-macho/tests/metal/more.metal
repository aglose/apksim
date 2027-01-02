// More of the language than the fixture has. A kernel writes pairs: what came out, and what it should be.
#include <metal_stdlib>
#include <simd/simd.h>
using namespace metal;
#define PAIR(got, want) do { o[n * 2] = float(got); o[n * 2 + 1] = float(want); n++; } while (0)
#define JOIN(a, b) a##b
#define COUNT 3
#ifdef __METAL_VERSION__
#  if COUNT > 2 && defined(COUNT)
constant int three = COUNT;
#  else
#    error wrong branch
#  endif
#else
wrong
#endif
typedef float2 Pair;
using Whole = uint;
enum class Kind : uint { first, second = 5, third };
enum { plain = 9 };
struct Inner { float a; float3 b; };
struct Outer { Inner in[2]; half h; bool on; packed_float3 p; float last; };
constant float3x3 turn = float3x3(float3(0, 1, 0), float3(-1, 0, 0), float3(0, 0, 1));
constant Pair table[] = {Pair(1, 2), {3, 4}, Pair(5)};
constexpr constant int size = three * 2 + 1;

static float add(float a, float b) { return a + b; }
static float add(float3 a, float b) { return a.x + a.y + a.z + b; }
static int early(int x) {
    if (x < 1) return -1;
    for (int k = 0; k < 10; k++) { if (k == x) return k * 10; }
    return 99;
}
static void change(thread float &x, thread float *y, float3 z) { x += 1; *y = z.y; z.x = 9; }
static void fillArray(thread float (&a)[4], float v) { for (int k = 0; k < 4; k++) a[k] = v * k; }

kernel void expressions(device float *results [[buffer(0)]], constant uint *in [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    device float *o = results + i * 128;
    int n = 0;
    int t = int(i);
    PAIR(three, 3); PAIR(size, 7); PAIR(plain, 9); PAIR(uint(Kind::third), 6); PAIR(JOIN(thr, ee), 3);
    PAIR(add(1, 2), 3); PAIR(add(float3(1, 2, 3), 4), 10);
    PAIR(early(t), t == 0 ? -1 : t * 10); PAIR(early(50), 99);
    float x = 1, y = 0; float3 z = float3(1, 2, 3);
    change(x, &y, z);
    PAIR(x, 2); PAIR(y, 2); PAIR(z.x, 1);
    float a[4]; fillArray(a, 2); PAIR(a[t], 2 * t);
    PAIR(table[t % 3].y, t % 3 == 0 ? 2 : t % 3 == 1 ? 4 : 5);
    float3 v = turn * float3(1, 2, 3);
    PAIR(v.x, -2); PAIR(v.y, 1); PAIR(v[t % 3], t % 3 == 0 ? -2 : t % 3 == 1 ? 1 : 3);
    v[t % 3] = 50; PAIR(v[t % 3], 50); PAIR(dot(v, float3(1)), 50 + 2 - (t % 3 == 0 ? -2 : t % 3 == 1 ? 1 : 3));
    v.zx = v.xz; v.yz *= 2.0;
    PAIR(int(7) / 2, 3); PAIR(-7 / 2, -3); PAIR(-7 % 3, -1); PAIR(1 << 4 | 3, 19); PAIR(in[2] >> 28, 15); PAIR(int(in[2]) >> 2, -4);
    int k = 5; PAIR(k++ + ++k, 12); PAIR(k, 7); k -= 2; k <<= 2; PAIR(k, 20); k >>= 1; PAIR(k, 10); k ^= 3; PAIR(k, 9);
    int calls = 0; bool b = (t > 1) && (calls++ == 0); PAIR(calls, t > 1 ? 1 : 0); PAIR(b, t > 1);
    b = (t > 1) || (calls++ > 5); PAIR(calls, 1);
    int c = t == 0 ? (calls = 7) : t == 1 ? 8 : 9; PAIR(c, t == 0 ? 7 : t == 1 ? 8 : 9); PAIR(calls, t == 0 ? 7 : 1);
    uchar small = 250; small += 10; PAIR(small, 4); short s = 32767; s++; PAIR(s, -32768); uchar4 bytes = uchar4(200) + uchar4(100); PAIR(bytes.y, 44);
    ulong big = ulong(in[0]) << 33; PAIR(uint(big >> 33), 7); long neg = -5; PAIR(neg / 2, -2); PAIR(neg < 0, 1); PAIR(size_t(3) * 4, 12);
    PAIR(as_type<float>(0x3f800000), 1); PAIR(as_type<uint>(2.0f) == 0x40000000, 1); PAIR(as_type<uchar4>(0x04030201).z, 3); PAIR(as_type<uint>(half2(1.0h, 0.0h)), 0x3c00);
}
kernel void statements(device float *results [[buffer(0)]], constant uint *in [[buffer(1)]], uint i [[thread_position_in_grid]], uint2 local [[thread_position_in_threadgroup]]) {
    device float *o = results + i * 128;
    int n = 0, t = i;
    int sum = 0, k = 0;
    do { k++; if (k == 3) continue; sum += k; } while (k < 5 + t);
    PAIR(sum, (5 + t) * (6 + t) / 2 - 3);
    sum = 0;
    for (int a = 0; a < 4; a++) for (int b = 0; b < 4; b++) { if (b > a) break; if ((a + b) % 2 == t % 2) continue; sum++; }
    PAIR(sum, t % 2 == 0 ? 4 : 6);
    switch (t) { case 0: sum = 1; break; case 1: { sum = 2; switch (k) { case 0: sum = 100; break; default: sum += 1; } break; } case 2: case 3: sum = 4; }
    PAIR(sum, t == 0 ? 1 : t == 1 ? 3 : 4);
    Outer s = {};
    PAIR(s.last, 0); s.in[t % 2].b.y = 6; s.h = 1.5h; s.on = true; s.p = packed_float3(1, 2, 3); s.last = 8;
    Outer copy = s; copy.in[0].b.y = 1;
    PAIR(s.in[t % 2].b.y, 6); PAIR(copy.in[1].b.y, t % 2 ? 6 : 0); PAIR(copy.h, 1.5); PAIR(copy.on, 1); PAIR(float3(copy.p).z + copy.p.x, 4); PAIR(sizeof(Outer), 88 + 8);
    thread Inner *p = &s.in[0]; p->a = 3; (*p).b = float3(4); PAIR(s.in[0].a + s.in[0].b.z, 7); PAIR((++p)->a, 0);
    Inner q{2, float3(1)}; Inner r = {.a = 5}; PAIR(q.a + q.b.x + r.a + r.b.x, 8);
    float4x4 m = float4x4(2); m[3] = float4(1, 2, 3, 1); PAIR((m * float4(1, 1, 1, 1)).y, 4); PAIR(m[3][2], 3); PAIR(determinant(m), 8); PAIR(transpose(m)[2][3], 3); PAIR((float4(1) * m).w, 7);
    PAIR(determinant(float3x3(float3(2, 0, 1), float3(1, 3, 2), float3(1, 1, 1))), 0);
    auto mixed = mix(float2(0), float2(4, 8), 0.25); PAIR(mixed.y, 2); PAIR(clamp(t, 1, 2), t < 1 ? 1 : t > 2 ? 2 : t); PAIR(max3(1, t, 2), max(t, 2)); PAIR(median3(5, t, 2), t < 2 ? 2 : t);
    PAIR(extract_bits(0xabcdu, 4u, 8u), 0xbc); PAIR(insert_bits(0u, 5u, 4u, 4u), 0x50); PAIR(rotate(1u, 33u), 2); PAIR(reverse_bits(1u) >> 31, 1);
    PAIR(pack_float_to_unorm4x8(float4(1, 0, 0, 1)) == 0xff0000ff, 1); PAIR(unpack_unorm4x8_to_float(0x000000ff).x, 1); PAIR(isnan(sqrt(-1.0f)), 1); PAIR(isinf(1.0f / 0.0f), 1);
    float whole; PAIR(modf(2.75f, whole), 0.75); PAIR(whole, 2); PAIR(refract(float3(0, -1, 0), float3(0, 1, 0), 1.5f).y, -1); PAIR(faceforward(float3(1), float3(0, 0, 1), float3(0, 0, 1)).x, -1);
    bool2 flags = float2(1, 2) > 1.5; PAIR(any(flags) && !all(flags), 1); PAIR(select(1.0, 2.0, flags.y), 2); PAIR(local.x, t);
}
struct Out { float4 position [[position]]; float shade; float size [[point_size]]; };
vertex Out deep(uint id [[vertex_id]]) {   // left at 1, right three times as far
    float w = id & 1 ? 3 : 1;
    Out o;
    o.position = float4((id & 1 ? 1.0 : -1.0) * w, (id & 2 ? 1.0 : -1.0) * w, 0.5 * w, w);
    o.shade = id & 1 ? 1 : 0;
    o.size = 1;
    return o;
}
struct In { float shade; };
fragment float4 shade(In in [[stage_in]]) { return float4(in.shade); }
vertex Out corners(uint id [[vertex_id]]) {
    constexpr float2 p[6] = {float2(-0.5, 0.03), float2(0.5, 0.03), float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1)};
    return {.position = float4(p[id], 0, 1), .shade = 0, .size = 8};
}
fragment float4 white(In in [[stage_in]]) { return 1; }
fragment float4 spot(In in [[stage_in]], float2 at [[point_coord]]) { return float4(at.x > 0 && at.x < 1 && at.y > 0 && at.y < 1); }
fragment float4 darker(In in [[stage_in]], float4 before [[color(0)]]) { return before * 0.5; }

typedef struct { uchar tag; uint value; ushort end; } __attribute__((packed)) Compact;
struct __attribute__((packed)) Header { ushort version; Compact record; };
kernel void packedRecords(device float *results [[buffer(0)]], device Compact *records [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    device float *o = results + i * 128;
    int n = 0;
    PAIR(sizeof(Compact), 7);
    PAIR(sizeof(Header), 9);
    Header h = {1, {2, 3, 4}};
    PAIR(h.record.value, 3);
    PAIR(h.record.end, 4);
    // The host checks every byte, including unaligned members and the stride between records.
    records[i].tag ^= 0x01;
    records[i].value ^= 0x10080402u;
    records[i].end ^= 0x4020;
}

// One helper called with two index widths, including a nested specialization.
template<class T> T increment(T value) { return T(value + 1); }
__attribute__((always_inline)) static inline float increment(float value) { return value + 8; }
template<typename T> void resetIndex(device T& index) { index = T(0); }
template<typename T>
static inline __attribute__((__always_inline__)) void copyIndex(device T *dst, constant T *src, uint offset) {
    T v = src[offset];
    uint step = increment(1u);
    dst[0] = T(increment(v) + step);
}
typedef struct alignas(8) { uint value; } AlignedCount;
static void setFirst(thread void *data, uint value) { ((thread uint*)data)[0] = value; }
kernel void indirectIndices(device float *results [[buffer(0)]], constant uint *indices [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    device float *o = results + i * 128;
    int n = 0;
    device auto* words = reinterpret_cast<device uint*>(o + 32);
    copyIndex(&((device ushort*)words)[0], (constant ushort*)indices, 2);
    PAIR(((device ushort*)words)[0], 6);
    copyIndex(words, indices, 0);
    PAIR(words[0], 10);
    const device auto& value = words[0];
    device auto& dst = *(device MTLDrawIndexedPrimitivesIndirectArguments*)words;
    dst.baseVertex = -int(value);
    PAIR(((device int*)words)[3], -10);
    PAIR(sizeof(MTLDrawIndexedPrimitivesIndirectArguments), 20);
    PAIR(sizeof(MTLDrawPrimitivesIndirectArguments), 16);
    PAIR(sizeof(MTLDispatchThreadgroupsIndirectArguments), 12);
    PAIR(sizeof(MTLDrawPatchIndirectArguments), 16);
    PAIR(sizeof(AlignedCount), 8);
    uint scratch[2] = {0};
    indices += 1;
    setFirst(scratch, indices[0]);
    PAIR(scratch[0], 3);
    PAIR(increment(3.0f), 11);
    resetIndex(words[0]);
    words[3] = 0;
}

// What generated shaders (Skia's, for one) use: values of parameters, and attributes without a comma between them.
struct Twin { float2 at; float2 by; };
constant float often = 3;
float weigh(float x, float by = -0.5, float2 plus = float2(often, 2)) { return x * by + plus.x * plus.y; }
float weigh(Twin p, float by = -0.5) { return p.at.x * by; }
float later(float x, float y = 4);
float later(float x, float y) { return x * y; }
template <typename T> T twice(T x, float by = 2) { return x * T(by); }
float inner(float x = weigh(2)) { float often = 1; return x + often; }
float wide(float x, float2 p = vec<float, 2>(3, 4), float z = 1) { return x * p.x + p.y * z; }
kernel void parameterValues(device float *results [[buffer(0)]], uint i [[thread_position_in_grid]]) {
    device float *o = results + i * 128;
    int n = 0;
    float by = 100, x = 7, often = 50;  // not what the values above mean
    PAIR(weigh(2), 5); PAIR(weigh(2, 1), 8); PAIR(weigh(2, 1, float2(1)), 3); PAIR(weigh(Twin{float2(i), 0}), i * -0.5); PAIR(weigh(Twin{float2(3), 0}, 2), 6);
    PAIR(later(2), 8); PAIR(later(2, 3), 6); PAIR(twice(3.0f), 6); PAIR(twice(int2(4), 3).y, 12); PAIR(inner(), 6); PAIR(inner(1), 2); PAIR(by + x + often, 157); PAIR(wide(2), 10);
}
struct Marked { float4 position [[position]]; float bent [[user(one)]]; float level [[user(two) flat]]; float even [[center_no_perspective user(three)]]; };
vertex Marked marked(uint id [[vertex_id]]) {  // the first corner says 1, the others 0
    return {float4(id & 1 ? 3 : -1, id & 2 ? 3 : -1, 0, 1), id == 0 ? 1.0 : 0.0, id == 0 ? 1.0 : 0.0, id == 0 ? 1.0 : 0.0};
}
struct Seen { float bent [[user(one)]]; float level [[user(two) flat]]; float even [[center_no_perspective user(three)]]; };
fragment float4 seen(Seen in [[stage_in]]) { return float4(in.bent, in.level, in.even, 1); }
