#include <metal_stdlib>
using namespace metal;

// SwiftUI asks which source point should be sampled at this destination point.
[[ stitchable ]] float2 flickTopWave(
    float2 position, float2 origin, float crestRadius, float amplitude
) {
    float2 radial = position - origin;
    float distance = length(radial);
    float fromCrest = distance - crestRadius;
    float band = fromCrest / 24.0;
    float envelope = exp(-band * band);
    float displacement = sin(fromCrest * 0.14) * envelope * amplitude;
    return position + radial * (displacement / max(distance, 1.0));
}
