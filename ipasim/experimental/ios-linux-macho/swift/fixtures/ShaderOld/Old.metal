// What an old version of the language has: an engine may ask for one, so that its shaders run on old systems (build.py: METAL_FLAGS).
#include <metal_stdlib>
using namespace metal;
#define AT device const float4 *in [[buffer(0)]], device float4 *out [[buffer(1)]], sampler s [[sampler(0)]], uint i [[thread_position_in_grid]]
#define ALL(T) \
kernel void sample1d_##T(texture1d<T> t [[texture(0)]], AT) { out[i] = float4(t.sample(s, in[i].x)); } \
kernel void sample2d_##T(texture2d<T> t [[texture(0)]], AT) { out[i] = float4(t.sample(s, in[i].xy)); } \
kernel void sampleLevel_##T(texture2d<T> t [[texture(0)]], AT) { out[i * 2] = float4(t.sample(s, in[i].xy, level(in[i].z))); out[i * 2 + 1] = float4(t.sample(s, in[i].xy, level(1), int2(2, 3))); } \
kernel void sampleGradient_##T(texture2d<T> t [[texture(0)]], AT) { out[i] = float4(t.sample(s, in[i].xy, gradient2d(in[i].zw, in[i].wz), int2(-1, 2))); } \
kernel void sampleArray_##T(texture2d_array<T> t [[texture(0)]], AT) { out[i * 2] = float4(t.sample(s, in[i].xy, uint(in[i].z))); out[i * 2 + 1] = float4(t.sample(s, in[i].xy, uint(in[i].z), level(1))); } \
kernel void sample3d_##T(texture3d<T> t [[texture(0)]], AT) { out[i * 2] = float4(t.sample(s, in[i].xyz)); out[i * 2 + 1] = float4(t.sample(s, in[i].xyz, level(1))); } \
kernel void sampleCube_##T(texturecube<T> t [[texture(0)]], AT) { out[i * 2] = float4(t.sample(s, in[i].xyz)); out[i * 2 + 1] = float4(t.sample(s, in[i].xyz, level(1))); } \
kernel void gather_##T(texture2d<T> t [[texture(0)]], AT) { out[i * 2] = float4(t.gather(s, in[i].xy)); out[i * 2 + 1] = float4(t.gather(s, in[i].xy, int2(1, 2), component::y)); } \
kernel void read_##T(texture2d<T, access::read> t [[texture(0)]], AT) { out[i * 2] = float4(t.read(uint2(in[i].xy))); out[i * 2 + 1] = float4(t.read(uint2(in[i].xy), 1)); } \
kernel void write_##T(texture2d<T, access::write> t [[texture(0)]], AT) { t.write(vec<T, 4>(in[i]), uint2(i, 1)); }
ALL(float) ALL(half)
kernel void depths(depth2d<float> t [[texture(0)]], AT) {
    out[i] = float4(t.sample(s, in[i].xy), t.sample(s, in[i].xy, level(1)), t.read(uint2(in[i].xy)), t.sample_compare(s, in[i].xy, 0.5f, level(0)));
}
kernel void sizes(texture2d<float> b [[texture(0)]], texture2d_array<float> c [[texture(1)]], device uint *o [[buffer(0)]]) {
    o[0] = b.get_width(); o[1] = b.get_height(1); o[2] = b.get_num_mip_levels(); o[3] = c.get_width(); o[4] = c.get_array_size();
}
kernel void maths(device const float4 *in [[buffer(0)]], device float4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    float4 a = in[i]; half4 h = half4(a); float c; float n = sincos(a.x, c); uint u = as_type<uint>(a.x);
    out[i * 6] = float4(n, c, pow(abs(a.x), a.y), exp2(a.z)); out[i * 6 + 1] = mix(a, a.wzyx, clamp(a.x, 0.0f, 1.0f)); out[i * 6 + 2] = float4(float3(normalize(h.xyz)), length(h));
    out[i * 6 + 3] = float4(popcount(u), clz(u), reverse_bits(u) & 255, extract_bits(u, 3, 5)); out[i * 6 + 4] = float4(fract(a.xy), smoothstep(0.0f, 1.0f, a.zw)); out[i * 6 + 5] = float4(max(a.x, max(a.y, a.z)), min(a.x, a.y), floor(a.z), rint(a.w));
}
kernel void counts(device atomic_uint *n [[buffer(0)]], device atomic_int *m [[buffer(1)]], threadgroup atomic_uint *g [[threadgroup(0)]], device uint *out [[buffer(2)]],
                   uint at [[thread_index_in_threadgroup]], uint group [[threadgroup_position_in_grid]]) {
    if (at == 0) atomic_store_explicit(g, 0, memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    atomic_fetch_add_explicit(g, at, memory_order_relaxed);
    atomic_fetch_max_explicit(n, at, memory_order_relaxed);
    atomic_fetch_min_explicit(m, -int(at), memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (at == 0) out[group] = atomic_load_explicit(g, memory_order_relaxed);
}
constant bool wide [[function_constant(0)]];
constant float by [[function_constant(1)]];
constant float factor = is_function_constant_defined(by) ? by : 2.0f;
kernel void chosen(device const float4 *in [[buffer(0)]], device float4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = wide ? in[i] * factor : in[i].xxxx; }
struct In { float2 place [[attribute(0)]]; half4 color [[attribute(1)]]; };
struct Between { float4 position [[position]]; float2 at; half4 color; half2 small [[flat]]; };
struct Frame { float4x4 matrix; float2 size; };
vertex Between corner(In v [[stage_in]], constant Frame &f [[buffer(1)]], uint n [[vertex_id]]) {
    Between o; o.position = f.matrix * float4(v.place, 0, 1); o.at = v.place / f.size; o.color = v.color; o.small = half2(n & 1, n >> 1); return o;
}
fragment half4 plain(Between v [[stage_in]]) { return v.color; }
fragment half4 pictured(Between v [[stage_in]], texture2d<half> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.at) * v.color; }
fragment float4 picturedFloat(Between v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.at) * float4(v.color); }
fragment half4 biased(Between v [[stage_in]], texture2d<half> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.at, bias(-0.475f)) + t.sample(s, v.at, bias(v.at.x), int2(1, 0)); }
fragment float4 biasedFloat(Between v [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, v.at, bias(-0.475f)); }
fragment half4 fixedSampler(Between v [[stage_in]], texture2d<half> t [[texture(0)]]) { constexpr sampler s(filter::linear, address::repeat); return t.sample(s, v.at); }
fragment half4 over(half4 below [[color(0)]], Between v [[stage_in]]) { return v.color + below * (1.0h - v.color.a); }
fragment float4 slopes(Between v [[stage_in]]) { if (v.at.x < 0.1f) discard_fragment(); return float4(dfdx(v.at.x), dfdy(v.at.y), fwidth(v.at)); }
