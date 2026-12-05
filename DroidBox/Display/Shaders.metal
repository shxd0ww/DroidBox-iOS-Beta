#include <metal_stdlib>
using namespace metal;

struct VOut { float4 position [[position]]; float2 uv; };

// Triangle strip quad, scaled for aspect-fit (letterbox/pillarbox).
vertex VOut db_vertex(uint vid [[vertex_id]], constant float2 &scale [[buffer(0)]])
{
    float2 p = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
    VOut o;
    o.position = float4(p * scale, 0.0, 1.0);
    o.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
    return o;
}

// The guest framebuffer is BGRA8 with an unreliable alpha byte (XRGB formats) — force opaque.
fragment float4 db_fragment(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]])
{
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return float4(tex.sample(s, in.uv).rgb, 1.0);
}
