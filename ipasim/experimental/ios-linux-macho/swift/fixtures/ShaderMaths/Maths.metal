// Each function of the language's library by itself, so that a compiled shader shows what the compiler makes of it.
#include <metal_stdlib>
using namespace metal;

#define FLOATS device const float4 *in [[buffer(0)]], device float4 *out [[buffer(1)]], device const half4 *hin [[buffer(2)]], device half4 *hout [[buffer(3)]], uint i [[thread_position_in_grid]]
#define ONE(f) kernel void m_##f(FLOATS) { float4 x = in[i] * 0.125f; out[i] = float4(f(x.x), f(x.yz), f(x.w)); hout[i] = f(hin[i]); }
#define TWO(f) kernel void m_##f(FLOATS) { float4 x = in[i], y = in[i].yzwx + 0.5f; out[i] = float4(f(x.x, y.x), f(x.yzw, y.yzw)); hout[i] = f(hin[i], hin[i].yzwx); }
#define THREE(f) kernel void m_##f(FLOATS) { float4 x = in[i], y = in[i].yzwx, z = in[i].zwxy; out[i] = float4(f(x.x, y.x, z.x), f(x.yzw, y.yzw, z.yzw)); hout[i] = f(hin[i], hin[i].yzwx, hin[i].zwxy); }
#define PRECISE(f) kernel void p_##f(FLOATS) { out[i] = precise::f(in[i]); }
#define PRECISE2(f) kernel void p_##f(FLOATS) { out[i] = precise::f(in[i], in[i].yzwx); }
ONE(sin) ONE(cos) ONE(tan) ONE(asin) ONE(acos) ONE(atan) ONE(sinh) ONE(cosh) ONE(tanh) ONE(asinh) ONE(acosh) ONE(atanh) ONE(exp) ONE(exp2) ONE(exp10) ONE(log) ONE(log2) ONE(log10)
ONE(sqrt) ONE(rsqrt) ONE(floor) ONE(ceil) ONE(trunc) ONE(rint) ONE(round) ONE(fract) ONE(fabs) ONE(saturate) ONE(sign) ONE(sinpi) ONE(cospi) ONE(tanpi)
TWO(pow) TWO(powr) TWO(atan2) TWO(fmod) TWO(copysign) TWO(fdim) TWO(step) TWO(fmin) TWO(fmax) TWO(min) TWO(max)
THREE(fma) THREE(clamp) THREE(mix) THREE(smoothstep) THREE(min3) THREE(max3) THREE(median3)
PRECISE(sin) PRECISE(cos) PRECISE(exp) PRECISE(log) PRECISE(sqrt) PRECISE(rsqrt) PRECISE(floor) PRECISE(fract) PRECISE(round) PRECISE(tan) PRECISE(atan)
PRECISE2(pow) PRECISE2(atan2) PRECISE2(fmod) PRECISE2(fmin) PRECISE2(fmax)
kernel void m_ldexp(FLOATS) { out[i] = ldexp(in[i], int4(1, -2, 3, 0)); hout[i] = ldexp(hin[i], int4(1, -2, 3, 0)); }
kernel void m_sincos(FLOATS) { float4 c; float4 s = sincos(in[i], c); out[i * 2] = s; out[i * 2 + 1] = c; }
kernel void m_modf(FLOATS) { float4 w; float4 f = modf(in[i], w); out[i * 2] = f; out[i * 2 + 1] = w; }
kernel void m_frexp(FLOATS) { int4 e; float4 f = frexp(in[i], e); out[i * 2] = f; out[i * 2 + 1] = float4(e); }

kernel void geometric(FLOATS) {
    float3 a = in[i].xyz, b = in[i].yzw;
    half3 c = hin[i].xyz, d = hin[i].yzw;
    out[i * 5] = float4(cross(a, b), dot(a, b));
    out[i * 5 + 1] = float4(normalize(a), length(a));
    out[i * 5 + 2] = float4(reflect(a, b), distance(a, b));
    out[i * 5 + 3] = float4(refract(normalize(a), normalize(b), 0.75f), length_squared(b));
    out[i * 5 + 4] = float4(faceforward(a, b, a.zxy), distance_squared(a, b));
    hout[i * 5] = half4(cross(c, d), dot(c, d));
    hout[i * 5 + 1] = half4(normalize(c), length(c));
    hout[i * 5 + 2] = half4(reflect(c, d), distance(c, d));
    hout[i * 5 + 3] = half4(dot(c.xy, d.xy), length(c.xy), dot(hin[i], hin[i]), length(hin[i]));
    hout[i * 5 + 4] = half4(faceforward(c, d, c.zxy), distance_squared(c, d));
}
kernel void matrices(FLOATS, constant float4x4 &m [[buffer(4)]], constant float3x3 &n [[buffer(5)]]) {
    out[i * 4] = m * in[i];
    out[i * 4 + 1] = in[i] * m;
    out[i * 4 + 2] = float4(transpose(n) * in[i].xyz, determinant(m));
    out[i * 4 + 3] = float4((n * n) * in[i].xyz, determinant(n));
}
kernel void relations(device const float4 *in [[buffer(0)]], device int4 *out [[buffer(1)]], device const int4 *ints [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    float4 x = in[i], y = in[i].wzyx;
    out[i * 8] = int4(x < y);
    out[i * 8 + 1] = int4(isnan(x));
    out[i * 8 + 2] = int4(isinf(x));
    out[i * 8 + 3] = int4(isfinite(x));
    out[i * 8 + 4] = int4(isnormal(x));
    out[i * 8 + 5] = int4(signbit(x));
    out[i * 8 + 6] = int4(int(all(x > y)), int(any(x > y)), int(all(x.xy == y.xy)), int(any(x.xyz != y.xyz)));
    out[i * 8 + 7] = select(ints[i], ints[i].wzyx, x >= y);
}

#define INTS(type) device const type##4 *in [[buffer(0)]], device type##4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]
#define WHOLE(type) \
    kernel void i_abs_##type(INTS(type)) { out[i] = abs(in[i]); } \
    kernel void i_min_##type(INTS(type)) { out[i] = min(in[i], in[i].yzwx); } \
    kernel void i_max_##type(INTS(type)) { out[i] = max(in[i], in[i].yzwx); } \
    kernel void i_clamp_##type(INTS(type)) { out[i] = clamp(in[i], min(in[i].yzwx, in[i].zwxy), max(in[i].yzwx, in[i].zwxy)); } \
    kernel void i_min3_##type(INTS(type)) { out[i] = min3(in[i], in[i].yzwx, in[i].zwxy); } \
    kernel void i_max3_##type(INTS(type)) { out[i] = max3(in[i], in[i].yzwx, in[i].zwxy); } \
    kernel void i_median3_##type(INTS(type)) { out[i] = median3(in[i], in[i].yzwx, in[i].zwxy); } \
    kernel void i_clz_##type(INTS(type)) { out[i] = clz(in[i]); } \
    kernel void i_ctz_##type(INTS(type)) { out[i] = ctz(in[i]); } \
    kernel void i_popcount_##type(INTS(type)) { out[i] = popcount(in[i]); } \
    kernel void i_reverse_##type(INTS(type)) { out[i] = reverse_bits(in[i]); } \
    kernel void i_rotate_##type(INTS(type)) { out[i] = rotate(in[i], in[i].yzwx & type##4(7)); } \
    kernel void i_mulhi_##type(INTS(type)) { out[i] = mulhi(in[i], in[i].yzwx); } \
    kernel void i_addsat_##type(INTS(type)) { out[i] = addsat(in[i], in[i].yzwx); } \
    kernel void i_subsat_##type(INTS(type)) { out[i] = subsat(in[i], in[i].yzwx); } \
    kernel void i_hadd_##type(INTS(type)) { out[i] = hadd(in[i], in[i].yzwx); } \
    kernel void i_rhadd_##type(INTS(type)) { out[i] = rhadd(in[i], in[i].yzwx); } \
    kernel void i_absdiff_##type(INTS(type)) { out[i] = type##4(absdiff(in[i], in[i].yzwx)); } \
    kernel void i_extract_##type(INTS(type)) { out[i] = extract_bits(in[i], 2, 4); } \
    kernel void i_insert_##type(INTS(type)) { out[i] = insert_bits(in[i], in[i].yzwx, 2, 4); } \
    kernel void i_divide_##type(INTS(type)) { out[i * 2] = in[i] / (in[i].yzwx | type##4(1)); out[i * 2 + 1] = in[i] % (in[i].yzwx | type##4(1)); }
WHOLE(int) WHOLE(uint) WHOLE(short) WHOLE(ushort) WHOLE(char) WHOLE(uchar)
kernel void i_mul24(INTS(int)) { out[i * 2] = mul24(in[i] >> 8, in[i].yzwx >> 8); out[i * 2 + 1] = mad24(in[i] >> 8, in[i].yzwx >> 8, in[i]); }
kernel void i_one(INTS(int)) { out[i] = int4(abs(in[i].x), popcount(in[i].y), clamp(in[i].z, -5, 5), max(in[i].w, 3)); }

kernel void convertFloat(device const float4 *in [[buffer(0)]], device int4 *a [[buffer(1)]], device uint4 *b [[buffer(2)]], device short4 *c [[buffer(3)]], device ushort4 *d [[buffer(4)]],
                         device char4 *e [[buffer(5)]], device uchar4 *f [[buffer(6)]], device half4 *g [[buffer(7)]], uint i [[thread_position_in_grid]]) {
    float4 x = in[i];
    a[i] = int4(x); b[i] = uint4(abs(x)); c[i] = short4(x); d[i] = ushort4(abs(x)); e[i] = char4(x); f[i] = uchar4(abs(x)); g[i] = half4(x);
}
kernel void convertHalf(device const half4 *in [[buffer(0)]], device int4 *a [[buffer(1)]], device uint4 *b [[buffer(2)]], device short4 *c [[buffer(3)]], device ushort4 *d [[buffer(4)]],
                        device char4 *e [[buffer(5)]], device uchar4 *f [[buffer(6)]], device float4 *g [[buffer(7)]], uint i [[thread_position_in_grid]]) {
    half4 x = in[i];
    a[i] = int4(x); b[i] = uint4(abs(x)); c[i] = short4(x); d[i] = ushort4(abs(x)); e[i] = char4(x); f[i] = uchar4(abs(x)); g[i] = float4(x);
}
#define FROM(type) kernel void from_##type(device const type##4 *in [[buffer(0)]], device float4 *a [[buffer(1)]], device half4 *b [[buffer(2)]], device int4 *c [[buffer(3)]], uint i [[thread_position_in_grid]]) { \
    a[i * 2] = float4(in[i]); a[i * 2 + 1] = float4(float(in[i].x), float3(in[i].yzw)); b[i] = half4(in[i]); c[i] = int4(in[i]); }
FROM(int) FROM(uint) FROM(short) FROM(ushort) FROM(char) FROM(uchar)
kernel void convertLong(device const int *in [[buffer(0)]], device long *a [[buffer(1)]], device ulong *b [[buffer(2)]], device float *c [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    long x = long(in[i]) * 100000L;
    a[i] = x; b[i] = ulong(uint(in[i])) << 3; c[i] = float(x) + float(b[i]);
}
kernel void convertBool(device const float4 *in [[buffer(0)]], device float4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    bool4 b = in[i] > 0.0f;
    out[i] = float4(b) + float4(float(b.x), half(b.y), int(b.z), 0.0f);
}
kernel void sameBits(device const float4 *in [[buffer(0)]], device uint4 *out [[buffer(1)]], device half2 *halves [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    out[i] = as_type<uint4>(in[i]) ^ 1u;
    halves[i] = as_type<half2>(as_type<uint>(in[i].x));
}
kernel void packing(device const float4 *in [[buffer(0)]], device uint *out [[buffer(1)]], device const half4 *hin [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    float4 x = in[i] * 0.125f;
    half4 h = hin[i];
    device uint *o = out + i * 16;
    o[0] = pack_float_to_unorm4x8(x); o[1] = pack_float_to_snorm4x8(x); o[2] = pack_float_to_unorm2x16(x.xy); o[3] = pack_float_to_snorm2x16(x.xy);
    o[4] = pack_float_to_srgb_unorm4x8(x); o[5] = pack_float_to_unorm10a2(x); o[6] = pack_float_to_unorm565(x.xyz); o[7] = 0;
    o[8] = pack_half_to_unorm4x8(h); o[9] = pack_half_to_snorm4x8(h); o[10] = pack_half_to_unorm2x16(h.xy); o[11] = pack_half_to_snorm2x16(h.xy);
    o[12] = pack_half_to_srgb_unorm4x8(h); o[13] = pack_half_to_unorm10a2(h); o[14] = pack_half_to_unorm565(h.xyz); o[15] = 0;
}
kernel void unpacking(device const uint *in [[buffer(0)]], device float4 *out [[buffer(1)]], device half4 *hout [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    uint x = in[i];
    device float4 *o = out + i * 7;
    device half4 *h = hout + i * 7;
    o[0] = unpack_unorm4x8_to_float(x); o[1] = unpack_snorm4x8_to_float(x); o[2] = float4(unpack_unorm2x16_to_float(x), unpack_snorm2x16_to_float(x));
    o[3] = unpack_unorm4x8_srgb_to_float(x); o[4] = unpack_unorm10a2_to_float(x); o[5] = float4(unpack_unorm565_to_float(ushort(x)), 0.0f); o[6] = 0.0f;
    h[0] = unpack_unorm4x8_to_half(x); h[1] = unpack_snorm4x8_to_half(x); h[2] = half4(unpack_unorm2x16_to_half(x), unpack_snorm2x16_to_half(x));
    h[3] = unpack_unorm4x8_srgb_to_half(x); h[4] = unpack_unorm10a2_to_half(x); h[5] = half4(unpack_unorm565_to_half(ushort(x)), 0.0h); h[6] = 0.0h;
}

#define ATOMICS(space, type, name) kernel void name(space atomic_##type *a [[SLOT]], device type *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { \
    type x = type(i) * 7 + 1; \
    device type *o = out + i * 12; \
    atomic_store_explicit(&a[i * 2], x, memory_order_relaxed); \
    o[0] = atomic_load_explicit(&a[i * 2], memory_order_relaxed); \
    o[1] = atomic_exchange_explicit(&a[i * 2], x + 5, memory_order_relaxed); \
    o[2] = atomic_fetch_add_explicit(&a[i * 2], 3, memory_order_relaxed); \
    o[3] = atomic_fetch_sub_explicit(&a[i * 2], 1, memory_order_relaxed); \
    o[4] = atomic_fetch_and_explicit(&a[i * 2], 0xFFF7, memory_order_relaxed); \
    o[5] = atomic_fetch_or_explicit(&a[i * 2], 64, memory_order_relaxed); \
    o[6] = atomic_fetch_xor_explicit(&a[i * 2], 9, memory_order_relaxed); \
    o[7] = atomic_fetch_min_explicit(&a[i * 2], 50, memory_order_relaxed); \
    o[8] = atomic_fetch_max_explicit(&a[i * 2], 20, memory_order_relaxed); \
    type wanted = 20; \
    o[9] = atomic_compare_exchange_weak_explicit(&a[i * 2], &wanted, 77, memory_order_relaxed, memory_order_relaxed); \
    o[10] = wanted; \
    o[11] = atomic_load_explicit(&a[i * 2], memory_order_relaxed); }
#define SLOT buffer(0)
ATOMICS(device, int, atomicInt) ATOMICS(device, uint, atomicUint)
#undef SLOT
#define SLOT threadgroup(0)
ATOMICS(threadgroup, int, sharedInt) ATOMICS(threadgroup, uint, sharedUint)
kernel void barriers(device uint *out [[buffer(0)]], threadgroup uint *shared [[threadgroup(0)]], uint i [[thread_position_in_grid]], uint local [[thread_index_in_threadgroup]]) {
    shared[local] = i;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    out[i * 2] = shared[local ^ 1];
    threadgroup_barrier(mem_flags::mem_device);
    out[i * 2 + 1] = shared[local] + 1;
    threadgroup_barrier(mem_flags::mem_none);
}
