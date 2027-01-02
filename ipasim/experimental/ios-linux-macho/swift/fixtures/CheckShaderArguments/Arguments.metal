// A shader for each kind of argument that SwiftUI can give, which shows in its colour what came.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 fromFloat2(float2 position, float2 a) { return half4(half2(a), 0.0h, 1.0h); }
[[ stitchable ]] half4 fromFloat3(float2 position, float3 a) { return half4(half3(a), 1.0h); }
[[ stitchable ]] half4 fromFloat4(float2 position, float4 a) { return half4(a); }
[[ stitchable ]] half4 fromColors(float2 position, float4 box, device const half4 *colors, int count) {
    return colors[clamp(int((position.x - box.x) / box.z * float(count)), 0, count - 1)];
}
[[ stitchable ]] half4 fromData(float2 position, device const void *data, int size) {
    device const uchar *bytes = (device const uchar *)data;
    return half4(half(bytes[0]) / 255.0h, half(bytes[1]) / 255.0h, half(size) / 255.0h, 1.0h);
}
[[ stitchable ]] half4 fromImage(float2 position, float4 box, texture2d<half> image) {
    constexpr sampler s(filter::nearest, address::clamp_to_edge);
    return image.sample(s, (position - box.xy) / box.zw);
}
[[ stitchable ]] half4 fromPlace(float2 position, half4 color, float2 size) { return half4(half2(position / size), 0.0h, 1.0h) * color.a; }
[[ stitchable ]] half4 blurred(float2 position, SwiftUI::Layer layer, float by) {
    return (layer.sample(position - float2(by, 0.0f)) + layer.sample(position + float2(by, 0.0f))) * 0.5h;
}
