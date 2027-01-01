// Samplers that a shader itself names, each unlike the first in one property, so that a compiled shader shows where the property is kept.
#include <metal_stdlib>
using namespace metal;
#define S(name, ...) kernel void s_##name(texture2d<float> t [[texture(0)]], device const float2 *in [[buffer(0)]], device float4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { \
    constexpr sampler s(__VA_ARGS__); out[i] = t.sample(s, in[i], level(0.5f)); }
S(plain, coord::normalized)
S(pixel, coord::pixel)
S(s_repeat, s_address::repeat)
S(s_mirrored, s_address::mirrored_repeat)
S(s_zero, s_address::clamp_to_zero)
S(s_edge, s_address::clamp_to_edge)
S(t_repeat, t_address::repeat)
S(t_mirrored, t_address::mirrored_repeat)
S(r_repeat, r_address::repeat)
S(r_mirrored, r_address::mirrored_repeat)
S(all_repeat, address::repeat)
S(min_linear, min_filter::linear)
S(mag_linear, mag_filter::linear)
S(both_linear, filter::linear)
S(mip_nearest, mip_filter::nearest)
S(mip_linear, mip_filter::linear)
S(anisotropy2, max_anisotropy(2))
S(anisotropy16, max_anisotropy(16))
S(lod_1_2, mip_filter::linear, lod_clamp(1.0f, 2.0f))
S(lod_0_4, mip_filter::linear, lod_clamp(0.0f, 4.0f))
S(lod_half, mip_filter::linear, lod_clamp(0.5f, 1.5f))
S(everything, coord::normalized, address::mirrored_repeat, filter::linear, mip_filter::linear, max_anisotropy(4), lod_clamp(0.25f, 3.0f))
#define C(name) kernel void c_##name(depth2d<float> t [[texture(0)]], device const float2 *in [[buffer(0)]], device float *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { \
    constexpr sampler s(compare_func::name); out[i] = t.sample_compare(s, in[i], 0.5f, level(0)); }
C(never) C(less) C(less_equal) C(greater) C(greater_equal) C(equal) C(not_equal) C(always)
