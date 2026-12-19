#include <metal_stdlib>
using namespace metal;
struct Out { float4 position [[position]]; float4 color; };
vertex Out lineVertex(uint id [[vertex_id]], const device float4 *points [[buffer(0)]],
                      constant float4 *camera [[buffer(1)]]) {
    float4 point = points[id];
    float3 p = point.xyz;
    float4 r = camera[1];
    float x = p.x*r.x - p.y*r.y;
    float y = (p.x*r.y + p.y*r.x)*r.z - p.z*r.w;
    Out o;
    float z = (p.x*r.y + p.y*r.x)*r.w + p.z*r.z;
    float depth = 0.5 - 0.5*z - (point.w >= 0 ? 0.0001 : 0);
    o.position = float4(float2(x,y)*camera[0].xy + camera[0].zw,depth,1);
    uint tag = as_type<uint>(point.w);
    if ((tag & 0x7f000000u) == 0x41000000u) {
        o.color = float4(float((tag >> 16) & 255u),float((tag >> 8) & 255u),float(tag & 255u),255.0f) / 255.0f;
        return o;
    }
    o.color = point.w < 0
        ? mix(float4(0.09,0.16,0.25,1),float4(0.19,0.47,0.57,1),-point.w-1)
        : mix(float4(0.87,0.91,0.96,1),float4(0.25,0.84,0.78,1),point.w);
    return o;
}
fragment float4 lineFragment(Out in [[stage_in]]) { return in.color; }
