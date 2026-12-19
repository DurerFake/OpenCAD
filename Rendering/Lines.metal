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
    o.position = float4(float2(x,y)*camera[0].xy + camera[0].zw,0,1);
    o.color = mix(float4(0.87,0.91,0.96,1),float4(0.25,0.84,0.78,1),point.w);
    return o;
}
fragment float4 lineFragment(Out in [[stage_in]]) { return in.color; }
