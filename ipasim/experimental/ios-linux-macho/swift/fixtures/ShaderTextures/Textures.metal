// Each method of each kind of texture by itself.
#include <metal_stdlib>
using namespace metal;
#define AT device const float4 *in [[buffer(0)]], device float4 *out [[buffer(1)]], sampler s [[sampler(0)]], uint i [[thread_position_in_grid]]
#define ALL(T, W) \
kernel void sample1d_##T(texture1d<T> t [[texture(0)]], AT) { out[i] = W(t.sample(s, in[i].x)); } \
kernel void sample2d_##T(texture2d<T> t [[texture(0)]], AT) { \
    out[i * 5] = W(t.sample(s, in[i].xy)); out[i * 5 + 1] = W(t.sample(s, in[i].xy, int2(1, -1))); out[i * 5 + 2] = W(t.sample(s, in[i].xy, level(in[i].z))); \
    out[i * 5 + 3] = W(t.sample(s, in[i].xy, level(1), int2(2, 3))); out[i * 5 + 4] = W(t.sample(s, in[i].xy, gradient2d(in[i].zw, in[i].wz), int2(-1, 2))); } \
kernel void sample2dArray_##T(texture2d_array<T> t [[texture(0)]], AT) { out[i * 2] = W(t.sample(s, in[i].xy, uint(in[i].z))); out[i * 2 + 1] = W(t.sample(s, in[i].xy, uint(in[i].z), level(1), int2(1, 0))); } \
kernel void sample3d_##T(texture3d<T> t [[texture(0)]], AT) { out[i * 2] = W(t.sample(s, in[i].xyz)); out[i * 2 + 1] = W(t.sample(s, in[i].xyz, level(1), int3(1, 0, -1))); } \
kernel void sampleCube_##T(texturecube<T> t [[texture(0)]], AT) { out[i * 2] = W(t.sample(s, in[i].xyz)); out[i * 2 + 1] = W(t.sample(s, in[i].xyz, level(1))); } \
kernel void gather_##T(texture2d<T> t [[texture(0)]], AT) { out[i * 3] = W(t.gather(s, in[i].xy)); out[i * 3 + 1] = W(t.gather(s, in[i].xy, int2(1, 2), component::y)); out[i * 3 + 2] = W(t.gather(s, in[i].xy, int2(0), component::w)); }
ALL(float, float4) ALL(half, float4) ALL(int, float4) ALL(uint, float4)

#define READS(T, W) \
kernel void read1d_##T(texture1d<T, access::read> t [[texture(0)]], AT) { out[i] = W(t.read(uint(in[i].x))); } \
kernel void read2d_##T(texture2d<T, access::read> t [[texture(0)]], AT) { out[i * 2] = W(t.read(uint2(in[i].xy))); out[i * 2 + 1] = W(t.read(uint2(in[i].xy), 1)); } \
kernel void read2dArray_##T(texture2d_array<T, access::read> t [[texture(0)]], AT) { out[i] = W(t.read(uint2(in[i].xy), uint(in[i].z), 1)); } \
kernel void read3d_##T(texture3d<T, access::read> t [[texture(0)]], AT) { out[i] = W(t.read(uint3(in[i].xyz), 1)); } \
kernel void readCube_##T(texturecube<T, access::read> t [[texture(0)]], AT) { out[i] = W(t.read(uint2(in[i].xy), uint(in[i].z), 1)); } \
kernel void readMs_##T(texture2d_ms<T, access::read> t [[texture(0)]], AT) { out[i] = W(t.read(uint2(in[i].xy), uint(in[i].z))); } \
kernel void readBuffer_##T(texture_buffer<T, access::read> t [[texture(0)]], AT) { out[i] = W(t.read(uint(in[i].x))); } \
kernel void readSampled_##T(texture2d<T> t [[texture(0)]], AT) { out[i] = W(t.read(uint2(in[i].xy))); } \
kernel void write1d_##T(texture1d<T, access::write> t [[texture(0)]], AT) { t.write(vec<T, 4>(in[i]), i); } \
kernel void write2d_##T(texture2d<T, access::write> t [[texture(0)]], AT) { t.write(vec<T, 4>(in[i]), uint2(i, 1)); } \
kernel void write2dArray_##T(texture2d_array<T, access::write> t [[texture(0)]], AT) { t.write(vec<T, 4>(in[i]), uint2(i, 1), 1); } \
kernel void write3d_##T(texture3d<T, access::write> t [[texture(0)]], AT) { t.write(vec<T, 4>(in[i]), uint3(i, 1, 1)); }
READS(float, float4) READS(half, float4) READS(int, float4) READS(uint, float4)
kernel void readShort(texture2d<short, access::read> t [[texture(0)]], AT) { out[i] = float4(t.read(uint2(in[i].xy))); }
kernel void readUshort(texture2d<ushort, access::read> t [[texture(0)]], AT) { out[i] = float4(t.read(uint2(in[i].xy))); }

kernel void sizes(texture1d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d_array<float> c [[texture(2)]], texture3d<float> d [[texture(3)]], texturecube<float> e [[texture(4)]],
                  texture2d_ms<float, access::read> f [[texture(5)]], depth2d<float> g [[texture(6)]], texture_buffer<float, access::read> h [[texture(7)]], device uint *o [[buffer(0)]]) {
    o[0] = a.get_width();
    o[1] = b.get_width(); o[2] = b.get_height(); o[3] = b.get_width(1); o[4] = b.get_height(1); o[5] = b.get_num_mip_levels();
    o[6] = c.get_width(); o[7] = c.get_height(1); o[8] = c.get_array_size(); o[9] = c.get_num_mip_levels();
    o[10] = d.get_width(); o[11] = d.get_height(); o[12] = d.get_depth(); o[13] = d.get_depth(1); o[14] = d.get_num_mip_levels();
    o[15] = e.get_width(); o[16] = e.get_height(1); o[17] = e.get_num_mip_levels();
    o[18] = f.get_width(); o[19] = f.get_height(); o[20] = f.get_num_samples();
    o[21] = g.get_width(); o[22] = g.get_height(1); o[23] = g.get_num_mip_levels();
    o[24] = h.get_width();
}
kernel void depths(depth2d<float> t [[texture(0)]], depth2d_array<float> a [[texture(1)]], depthcube<float> c [[texture(2)]], AT) {
    device float4 *o = out + i * 5;
    float3 p = in[i].xyz;
    o[0] = float4(t.sample(s, p.xy), t.sample(s, p.xy, level(1)), t.read(uint2(p.xy)), t.read(uint2(p.xy), 1));
    o[1] = float4(a.sample(s, p.xy, 1), a.sample(s, p.xy, 1, level(1)), a.read(uint2(p.xy), 1), a.sample_compare(s, p.xy, 1, 0.5f, level(0)));
    o[2] = float4(t.sample_compare(s, p.xy, 0.5f, level(0)), t.sample_compare(s, p.xy, 0.25f, level(0), int2(1, 1)), c.sample(s, p), c.sample_compare(s, p, 0.5f, level(0)));
    o[3] = t.gather(s, p.xy);
    o[4] = t.gather_compare(s, p.xy, 0.5f);
}
struct Held { array<texture2d<float>, 2> pictures [[id(0)]]; sampler how [[id(2)]]; device const float4 *more [[id(3)]]; };
kernel void inBuffer(constant Held &h [[buffer(2)]], AT) { out[i] = h.pictures[i & 1].sample(h.how, in[i].xy) + h.more[i]; }
kernel void inArray(array<texture2d<float>, 3> all [[texture(1)]], AT) { out[i] = all[i % 3].sample(s, in[i].xy); }

struct Corner { float4 position [[position]]; float2 place; };
fragment float4 biased(Corner c [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, c.place, bias(1.0f)) + t.sample(s, c.place); }
fragment float4 clampedLevel(Corner c [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, c.place, min_lod_clamp(1.0f)); }
fragment float4 sampledDepth(Corner c [[stage_in]], depth2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return float4(t.sample(s, c.place), t.sample_compare(s, c.place, 0.5f), t.sample(s, c.place, bias(1.0f)), 1.0f); }
