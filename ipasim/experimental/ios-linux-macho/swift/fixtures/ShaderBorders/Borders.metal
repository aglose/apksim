// The samplers with a border, by themselves, as not every system has them (see ShaderSamplers).
#include <metal_stdlib>
using namespace metal;
#define S(name, ...) kernel void s_##name(texture2d<float> t [[texture(0)]], device const float2 *in [[buffer(0)]], device float4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { \
    constexpr sampler s(__VA_ARGS__); out[i] = t.sample(s, in[i], level(0.5f)); }
S(s_border, s_address::clamp_to_border)
S(black, address::clamp_to_border, border_color::opaque_black)
S(white, address::clamp_to_border, border_color::opaque_white)
S(clear, address::clamp_to_border, border_color::transparent_black)
