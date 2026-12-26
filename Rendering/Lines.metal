#include <metal_stdlib>
using namespace metal;
struct GradientVertex { float4 mapping; float4 colors; };
struct Out {
    float4 position [[position]];
    float4 color;
    float4 mapping;
    float3 other;
};
static float3 rgb(uint tag) {
    return float3(float((tag >> 16) & 255u),float((tag >> 8) & 255u),float(tag & 255u))/255.0f;
}
vertex Out lineVertex(uint id [[vertex_id]], const device float4 *points [[buffer(0)]],
                      constant float4 *camera [[buffer(1)]],
                      const device GradientVertex *gradients [[buffer(2)]]) {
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
    o.mapping = float4(0);
    o.other = float3(0);
    if ((tag & 0xff000000u) == 0xc2000000u) {
        const GradientVertex g = gradients[tag & 0x00ffffffu];
        o.mapping = g.mapping;
        o.color = float4(rgb(uint(g.colors.x)),1);
        o.other = rgb(uint(g.colors.y));
        return o;
    }
    if ((tag & 0x7f000000u) == 0x41000000u) {
        o.color = float4(float((tag >> 16) & 255u),float((tag >> 8) & 255u),float(tag & 255u),255.0f) / 255.0f;
        return o;
    }
    o.color = point.w < 0
        ? mix(float4(0.09,0.16,0.25,1),float4(0.19,0.47,0.57,1),-point.w-1)
        : mix(float4(0.87,0.91,0.96,1),float4(0.25,0.84,0.78,1),point.w);
    return o;
}
// Evaluate the profile after interpolation: sampling only the corners
// of a rectangle loses the center highlight of radial and cylindrical fills.
fragment float4 lineFragment(Out in [[stage_in]]) {
    int profile = int(round(in.mapping.z));
    if (profile == 0) return in.color;
    float2 uv = saturate(in.mapping.xy);
    float shift = saturate(in.mapping.w);
    float2 p = uv * 2.0f - 1.0f;
    p.x = (p.x + shift) / (1.0f + shift);
    float t;
    switch (abs(profile)) {
        case 2: t = abs(p.x); break;
        case 3: t = length(p); break;
        case 4: t = length(float2(0.5f*(p.x+1.0f),p.y)); break;
        case 5: t = 0.5f*(p.x+1.0f) + 0.5f*p.y*p.y; break;
        default: t = mix(uv.x,abs(2.0f*uv.x-1.0f),shift); break;
    }
    t = saturate(t);
    if (profile < 0) t = 1.0f-t;
    return float4(mix(in.color.rgb,in.other,t),1);
}
