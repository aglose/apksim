// What a stage is given and what it gives, each attribute of the language once.
#include <metal_stdlib>
using namespace metal;
struct AllOut {
    float4 position [[position]];
    float size [[point_size]];
    float clip [[clip_distance]] [2];
    float plain;
    float2 center [[center_perspective]];
    float2 noPerspective [[center_no_perspective]];
    float2 centroid [[centroid_perspective]];
    float2 centroidLinear [[centroid_no_perspective]];
    float2 atSample [[sample_perspective]];
    float2 atSampleLinear [[sample_no_perspective]];
    int whole [[flat]];
    half4 named [[user(tint)]];
};
struct AllIn { packed_float3 place; float2 other; uchar4 color; };
vertex AllOut allVertex(device const AllIn *in [[buffer(0)]], constant float4x4 *m [[buffer(1)]], uint id [[vertex_id]], uint instance [[instance_id]], uint firstVertex [[base_vertex]], uint firstInstance [[base_instance]]) {
    AllOut o;
    o.position = m[instance] * float4(in[id].place, 1.0f);
    o.size = 3.0f; o.clip[0] = in[id].other.x; o.clip[1] = 1.0f;
    o.plain = in[id].other.y;
    o.center = in[id].other; o.noPerspective = in[id].other; o.centroid = in[id].other; o.centroidLinear = in[id].other; o.atSample = in[id].other; o.atSampleLinear = in[id].other;
    o.whole = int(firstVertex + firstInstance * 100);
    o.named = half4(in[id].color) / 255.0h;
    return o;
}
struct Got {
    float4 position [[position]];
    float plain;
    float2 center [[center_perspective]];
    float2 noPerspective [[center_no_perspective]];
    float2 centroid [[centroid_perspective]];
    float2 centroidLinear [[centroid_no_perspective]];
    int whole [[flat]];
    half4 named [[user(tint)]];
};
fragment float4 allFragment(Got in [[stage_in]], bool front [[front_facing]]) {
    return float4(in.position.xy + in.center + in.noPerspective + in.centroid + in.centroidLinear, in.plain + float(in.whole), front ? 1.0f : 0.0f) + float4(in.named);
}
fragment half4 blendedByHand(Got in [[stage_in]], half4 now [[color(0)]]) { return now * 0.5h + in.named; }
fragment float4 onPoint(float4 at [[position]], float2 place [[point_coord]]) { return float4(place, at.xy); }
fragment float4 perSample(float4 at [[position]], uint sample [[sample_id]], uint covered [[sample_mask]]) { return float4(float(sample), float(covered), at.zw); }
fragment float4 primitive(float4 at [[position]], uint number [[primitive_id]]) { return float4(float(number), at.xyz); }
struct ManyOut { float4 a [[color(0)]]; half4 b [[color(1)]]; uint4 c [[color(2)]]; int2 d [[color(3)]]; float z [[depth(greater)]]; uint covered [[sample_mask]]; };
fragment ManyOut manyOut(float4 at [[position]]) { ManyOut o; o.a = at; o.b = half4(at); o.c = uint4(at); o.d = int2(at.xy); o.z = 0.5f; o.covered = 1; return o; }
struct LessOut { float4 a [[color(0)]]; float z [[depth(less)]]; };
fragment LessOut lessOut(float4 at [[position]]) { LessOut o; o.a = at; o.z = 0.25f; return o; }
struct StencilOut { float4 a [[color(0)]]; uint s [[stencil]]; };
fragment StencilOut stencilOut(float4 at [[position]]) { StencilOut o; o.a = at; o.s = 7; return o; }
[[early_fragment_tests]] fragment float4 early(float4 at [[position]], device atomic_uint *n [[buffer(0)]]) { atomic_fetch_add_explicit(n, 1, memory_order_relaxed); return at; }
fragment void nothing(float4 at [[position]], device float4 *out [[buffer(0)]]) { out[0] = at; }
vertex void onlyWrites(device float4 *out [[buffer(0)]], uint id [[vertex_id]]) { out[id] = float4(float(id)); }
struct Layered { float4 position [[position]]; uint layer [[render_target_array_index]]; };
vertex Layered layered(uint id [[vertex_id]], uint instance [[instance_id]]) { Layered o; o.position = float4(float(id), 0.0f, 0.0f, 1.0f); o.layer = instance; return o; }
struct Viewed { float4 position [[position]]; uint view [[viewport_array_index]]; };
vertex Viewed viewed(uint id [[vertex_id]], uint instance [[instance_id]]) { Viewed o; o.position = float4(float(id), 0.0f, 0.0f, 1.0f); o.view = instance; return o; }
struct Fields { float4 a [[attribute(0)]]; float3 b [[attribute(1)]]; float2 c [[attribute(2)]]; float d [[attribute(3)]]; half4 e [[attribute(4)]]; uint4 f [[attribute(5)]]; int2 g [[attribute(6)]]; ushort2 h [[attribute(7)]]; };
struct Simple { float4 position [[position, invariant]]; };
vertex Simple fields(Fields in [[stage_in]]) { Simple o; o.position = in.a + float4(in.b, in.d) + float4(in.c, float2(in.g)) + float4(in.e) + float4(in.f) + float4(float2(in.h), 0.0f, 0.0f); return o; }

kernel void threads(device uint4 *out [[buffer(0)]], uint3 grid [[thread_position_in_grid]], uint3 local [[thread_position_in_threadgroup]], uint index [[thread_index_in_threadgroup]],
                    uint3 group [[threadgroup_position_in_grid]], uint3 size [[threads_per_grid]], uint3 perGroup [[threads_per_threadgroup]], uint3 groups [[threadgroups_per_grid]]) {
    uint k = (grid.x + grid.y * size.x + grid.z * size.x * size.y) * 3;
    out[k] = uint4(grid, index); out[k + 1] = uint4(local, perGroup.x); out[k + 2] = uint4(group, groups.x);
}
kernel void shortThreads(device ushort4 *out [[buffer(0)]], ushort2 grid [[thread_position_in_grid]], ushort local [[thread_index_in_threadgroup]], ushort2 size [[threads_per_grid]]) {
    out[grid.x + grid.y * size.x] = ushort4(grid, local, size.x);
}
[[max_total_threads_per_threadgroup(64)]] kernel void limited(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i; }
constant float big [[function_constant(0)]];
constant int4 many [[function_constant(1)]];
constant bool there [[function_constant(2)]];
constant bool hasBig = is_function_constant_defined(big);
constant float chosen = hasBig ? big : 7.0f;
kernel void chosenConstants(device float *out [[buffer(0)]], device const float *extra [[buffer(1), function_constant(there)]], uint i [[thread_position_in_grid]]) {
    out[i] = chosen + float(many.y) + (there ? extra[i] : 0.0f);
}
constant float3 table[4] = {float3(1.0f, 2.0f, 3.0f), float3(4.0f, 5.0f, 6.0f), float3(7.0f, 8.0f, 9.0f), float3(10.0f, 11.0f, 12.0f)};
struct Inner { half2 a; uchar b; float3 c; };
struct Outer { Inner list[2]; bool flag; packed_half3 small; ulong wide; };
static float outOfLine(device const Outer &o, thread float &sum) __attribute__((noinline));
static float outOfLine(device const Outer &o, thread float &sum) { sum += float(o.list[1].a.y); return o.list[0].c.z; }
kernel void structures(device const Outer *in [[buffer(0)]], device float *out [[buffer(1)]], threadgroup float4 *room [[threadgroup(0)]], uint i [[thread_position_in_grid]], uint local [[thread_index_in_threadgroup]]) {
    threadgroup float shared[8];
    shared[local & 7] = 1.0f;
    room[local] = float4(table[i & 3], 1.0f);
    float sum = in[i].flag ? 1.0f : 2.0f;
    float far = outOfLine(in[i], sum);
    sum += far + float(in[i].small.z) + float(in[i].wide & 255) + float(in[i].list[1].b);
    out[i] = sum + room[local].y + shared[local & 7];
}
