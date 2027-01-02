// Shaders of ours, small ones that each use one part of the language, so that what Xcode makes of each can be read and run by itself.
// The app compares what they compute with the same sums in Swift.
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4x4 transform;
    float4 tint;
    packed_float3 light;
    float scale;
    uint2 size;
};

// ---- Compute: every kernel reads `in` and writes `out`, one thread for each element ----
kernel void addFloats(device const float *in [[buffer(0)]], device float *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    out[i] = in[i] * 2.0f + 1.0f;
}
kernel void vectors(device const float4 *in [[buffer(0)]], device float4 *out [[buffer(1)]], constant Uniforms &u [[buffer(2)]],
                    uint i [[thread_position_in_grid]]) {
    float4 v = u.transform * in[i];
    v.xyz += float3(u.light) * u.scale;
    out[i] = float4(v.zyx, dot(in[i], u.tint));
}
kernel void mathFunctions(device const float *in [[buffer(0)]], device float *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    float x = in[i];
    device float *o = out + i * 24;
    o[0] = sin(x);        o[1] = cos(x);         o[2] = tan(x);           o[3] = exp(x);
    o[4] = log(x + 4.0f); o[5] = sqrt(abs(x));   o[6] = pow(abs(x), 1.5f); o[7] = floor(x);
    o[8] = ceil(x);       o[9] = fract(x);       o[10] = round(x);        o[11] = trunc(x);
    o[12] = min(x, 0.5f); o[13] = max(x, 0.5f);  o[14] = clamp(x, -1.0f, 1.0f); o[15] = mix(1.0f, 3.0f, x);
    o[16] = step(0.0f, x); o[17] = smoothstep(-2.0f, 2.0f, x); o[18] = sign(x); o[19] = fmod(x, 0.75f);
    o[20] = atan2(x, 2.0f); o[21] = saturate(x); o[22] = rsqrt(abs(x) + 1.0f); o[23] = exp2(x);
}
kernel void geometry(device const float4 *in [[buffer(0)]], device float4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    float3 a = in[i].xyz, b = float3(0.0f, 1.0f, 2.0f);
    device float4 *o = out + i * 4;
    o[0] = float4(cross(a, b), dot(a, b));
    o[1] = float4(normalize(a), length(a));
    o[2] = float4(reflect(a, normalize(b)), distance(a, b));
    o[3] = float4(any(a > b) ? 1.0f : 0.0f, all(a > b) ? 1.0f : 0.0f, select(a.x, b.y, a.x < b.y), length_squared(b));
}
kernel void integers(device const int *in [[buffer(0)]], device int *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    int x = in[i];
    uint u = as_type<uint>(x);
    device int *o = out + i * 12;
    o[0] = x / 3;           o[1] = x % 3;               o[2] = x >> 2;           o[3] = int(u >> 2);
    o[4] = x << 3;          o[5] = x & 0xff;            o[6] = x ^ 0x55;         o[7] = int(popcount(u));
    o[8] = abs(x);          o[9] = int(clz(u));         o[10] = clamp(x, -5, 5); o[11] = int(short(x)) + int(uchar(x));
}
kernel void halves(device const half4 *in [[buffer(0)]], device half4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    half4 v = in[i];
    out[i] = half4(v.rgb * v.a + 0.25h, max(v.r, max(v.g, v.b)));
}
kernel void loops(device const uint *in [[buffer(0)]], device uint *out [[buffer(1)]], constant uint &limit [[buffer(2)]],
                  uint i [[thread_position_in_grid]]) {
    uint n = in[i], steps = 0;
    while (n != 1 && steps < limit) {   // each thread goes round another number of times
        n = (n & 1) ? 3 * n + 1 : n / 2;
        steps++;
    }
    uint sum = 0;
    for (uint k = 0; k < in[i]; k++) {
        if (k % 3 == 0) continue;
        if (k > 20) break;
        sum += k;
    }
    switch (in[i] % 4) {
        case 0: sum += 1000; break;
        case 1: sum += 2000;  // goes on
        case 2: sum += 3000; break;
        default: sum += 4000;
    }
    out[i * 2] = steps;
    out[i * 2 + 1] = sum;
}
kernel void sumOfGroup(device const uint *in [[buffer(0)]], device atomic_uint *total [[buffer(1)]], device uint *out [[buffer(2)]],
                       threadgroup uint *shared [[threadgroup(0)]], uint i [[thread_position_in_grid]],
                       uint local [[thread_index_in_threadgroup]], uint group [[threadgroup_position_in_grid]],
                       uint count [[threads_per_threadgroup]]) {
    shared[local] = in[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint sum = 0;
    for (uint k = 0; k < count; k++) sum += shared[k];
    out[i] = sum * 100 + group;
    atomic_fetch_add_explicit(total, in[i], memory_order_relaxed);
}
constant bool useOffset [[function_constant(0)]];
constant float factor [[function_constant(1)]];
kernel void constants(device const float *in [[buffer(0)]], device float *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    out[i] = useOffset ? in[i] * factor + 10.0f : in[i];
}
kernel void readWrite(texture2d<float, access::read> from [[texture(0)]], texture2d<float, access::write> to [[texture(1)]],
                      uint2 at [[thread_position_in_grid]]) {
    float4 c = from.read(at);
    to.write(float4(1.0f - c.rgb, c.a), uint2(to.get_width() - 1 - at.x, at.y));
}
kernel void samples(texture2d<float> from [[texture(0)]], sampler given [[sampler(0)]], device const float2 *in [[buffer(0)]],
                    device float4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    constexpr sampler nearest(coord::normalized, address::repeat, filter::nearest);
    constexpr sampler linear(coord::normalized, address::clamp_to_edge, filter::linear);
    out[i * 3] = from.sample(nearest, in[i]);
    out[i * 3 + 1] = from.sample(linear, in[i], level(0));
    out[i * 3 + 2] = from.sample(given, in[i]);
}
constant float weights[5] = {0.1f, 0.2f, 0.4f, 0.2f, 0.1f};
static float blurred(device const float *in, int at, int count) {
    float sum = 0;
    for (int k = -2; k <= 2; k++) sum += in[clamp(at + k, 0, count - 1)] * weights[k + 2];
    return sum;
}
kernel void blur(device const float *in [[buffer(0)]], device float *out [[buffer(1)]], constant int &count [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    float kept[4];
    for (int k = 0; k < 4; k++) kept[k] = blurred(in, int(i) + k, count);
    out[i] = kept[i & 3];
}
struct Scene {   // an argument buffer
    device const float *values [[id(0)]];
    texture2d<float> picture [[id(1)]];
    float gain [[id(2)]];
};
kernel void argumentBuffer(constant Scene &scene [[buffer(0)]], device float *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    out[i] = scene.values[i] * scene.gain + scene.picture.read(uint2(0, 0)).r;
}

// ---- Drawing ----
struct Corner {
    float4 position [[position]];
    float4 color;
    float2 place;
    uint side [[flat]];
};
struct VertexIn {
    float2 position [[attribute(0)]];
    float4 color [[attribute(1)]];
};
vertex Corner plainVertex(VertexIn in [[stage_in]], constant Uniforms &u [[buffer(1)]], uint id [[vertex_id]], uint instance [[instance_id]]) {
    Corner out;
    out.position = u.transform * float4(in.position + float2(instance) * 0.5f, 0.0f, 1.0f);
    out.color = in.color;
    out.place = in.position * 0.5f + 0.5f;
    out.side = id;
    return out;
}
fragment float4 plainFragment(Corner in [[stage_in]]) { return in.color; }

vertex Corner screenVertex(uint id [[vertex_id]], constant float &depth [[buffer(0)]]) {   // a triangle over the whole target
    float2 p = float2((id << 1) & 2, id & 2);
    Corner out;
    out.position = float4(p * 2.0f - 1.0f, depth, 1.0f);
    out.position.y = -out.position.y;
    out.color = float4(1.0f);
    out.place = p;
    out.side = 0;
    return out;
}
fragment float4 textured(Corner in [[stage_in]], texture2d<float> picture [[texture(0)]], sampler s [[sampler(0)]], constant float4 &tint [[buffer(0)]]) {
    return picture.sample(s, in.place) * tint;
}
fragment float4 disc(float4 at [[position]], constant float2 &size [[buffer(0)]]) {
    float d = distance(at.xy, size * 0.5f) - size.x * 0.4f;
    if (d > 1.0f) discard_fragment();
    return float4(1.0f, 0.5f, 0.0f, 1.0f) * (1.0f - smoothstep(0.0f, 1.0f, d));
}
fragment float4 slopes(Corner in [[stage_in]]) { return float4(dfdx(in.place.x) * 32.0f, dfdy(in.place.y) * 32.0f, fwidth(in.place.x + in.place.y) * 16.0f, 1.0f); }
struct TwoColors {
    float4 first [[color(0)]];
    float4 second [[color(1)]];
};
fragment TwoColors twoTargets(Corner in [[stage_in]]) {
    TwoColors out;
    out.first = float4(in.place, 0.0f, 1.0f);
    out.second = float4(0.0f, in.place.yx, 1.0f);
    return out;
}
struct DepthOut {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
};
fragment DepthOut ownDepth(Corner in [[stage_in]]) {
    DepthOut out;
    out.color = float4(0.0f, 1.0f, 0.0f, 1.0f);
    out.depth = in.place.x;
    return out;
}
fragment half4 shadowed(Corner in [[stage_in]], depth2d<float> depths [[texture(0)]]) {
    constexpr sampler compare(filter::nearest, compare_func::less_equal);
    return half4(half3(depths.sample_compare(compare, in.place, 0.5f)), 1.0h);
}
fragment float4 facing(Corner in [[stage_in]], bool front [[front_facing]]) { return front ? float4(0, 1, 0, 1) : float4(1, 0, 0, 1); }
