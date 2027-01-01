// Shader effects for SwiftUI views, one of each kind, and a style.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 swapped(float2 position, half4 color) { return color.bgra; }
[[ stitchable ]] half4 striped(float2 position, half4 color, float width, half4 other) {
    return fmod(position.y, width * 2.0f) < width ? color : other * color.a;
}
[[ stitchable ]] float2 shifted(float2 position, float4 box, float amount) { return position + float2(sin(position.y / box.w * M_PI_F) * amount, 0.0f); }
[[ stitchable ]] half4 mosaic(float2 position, SwiftUI::Layer layer, float size) { return layer.sample((floor(position / size) + 0.5f) * size); }
[[ stitchable ]] half4 ramp(float2 position, float4 box, device const float *stops, int count) {
    float t = (position.x - box.x) / box.z * float(count - 1);
    int k = clamp(int(t), 0, count - 2);
    return half4(half3(mix(stops[k], stops[k + 1], t - float(k))), 1.0h);
}
