#include <metal_stdlib>
using namespace metal;

struct Vertex {
    float4 position [[position]];
    float2 uv;
    float2 screen;
};
constexpr sampler linearSample(coord::normalized, address::clamp_to_edge, filter::linear);
vertex Vertex sceneQuad(uint i [[vertex_id]], constant float4 *p [[buffer(0)]]) {
    float2 point = (i & 1) ? p[i>>1].zw : p[i>>1].xy;
    float2 st = float2(i & 1, i >> 1);
    Vertex v;
    v.position = float4(point.x*2.-1.,1.-point.y*2.,0.,1.);
    v.uv = p[2].xy+st*p[2].zw;
    v.screen = point;
    return v;
}

float maskAlpha(float value, float p, float s) {
    if (s == 0.) return p == 0. ? 1. : 0.;
    float hi = min(2.,p/128.), lo = max(-1.,p/128.-s/256.);
    return smoothstep(lo,hi,value);
}
float3 palette(float3 color, int mode, float3 solid, float brightness, float contrast, texture2d<float> lut) {
    if (mode == 0 && brightness == 0. && contrast == 0.) return color;
    float gray = floor(dot(color,float3(322.,1096.,112.))*255./1530.+0.5)/255.;
    if (mode == 1) color = solid;
    else if (mode == 2) color = float3(gray);
    else if (mode == 4) color = 1.-color;
    else if (mode == 5) color = float3(0,0,gray);
    else if (mode == 6) color = float3(0,gray,0);
    else if (mode == 7) color = float3(gray,0,0);
    else if (mode == 3 || (mode >= 8 && mode <= 82)) {
        uint3 at = uint3((mode == 3 ? float3(gray) : color)*255.+0.5);
        color = float3(lut.read(uint2(at.r,mode)).r,lut.read(uint2(at.g,mode)).g,lut.read(uint2(at.b,mode)).b);
    }
    float3 bytes = clamp(color*255.+brightness,0.,255.);
    return saturate((bytes-contrast)/max(1.,255.-2.*contrast));
}
float3 blendRGB(int mode,float3 d,float3 s) {
    switch (mode) {
        case 1: case 11: return saturate(d+s);
        case 4: case 13: return min(d,s);
        case 5: case 16: case 17: return saturate(d/max(1.-s,float3(0.000001)));
        case 6: case 20: return max(d,s);
        case 7: return d*s;
        case 9: case 23: return 1.-(1.-d)*(1.-s);
        case 25: return max(float3(0.),d+s-1.);
        case 12: return saturate(1.-(1.-d)*1.00392157/(s+.00392157));
        case 14: case 15: return abs(d-s);
        case 18: return d+s-2.*d*s;
        case 19: return mix(2.*d*s,1.-2.*(1.-d)*(1.-s),step(float3(.5),s));
        case 22: return mix(2.*d*s,1.-2.*(1.-d)*(1.-s),step(float3(.5),d));
        case 24: return pow(max(d,float3(.00001)),mix(2.*(1.-s),1.01275/(2.*s+.0001),step(float3(.5),s)));
        default: return s;
    }
}
fragment float4 sprite(Vertex v [[stage_in]],constant float4 *p [[buffer(0)]],
                       texture2d<float> source [[texture(0)]], texture2d<float> lut [[texture(1)]],
                       texture2d<float> mask [[texture(2)]], texture2d<float> under [[texture(3)]]) {
    float2 uv = v.uv;
    if (p[8].z != 0.) uv.x += sin(v.screen.y*27.+p[8].w)*p[8].z;
    float2 texel = .5 / float2(source.get_width(),source.get_height());
    float2 corner = p[2].xy + p[2].zw;
    // A cropped tile includes a texel of real neighbors for bilinear filtering.
    if (p[8].y==0.) uv = clamp(uv,min(p[2].xy,corner)+texel,max(p[2].xy,corner)-texel);
    float4 c = source.sample(linearSample,uv);
    // The offscreen group is already tinted and premultiplied.
    if (p[8].x>0.) c.rgb = c.a>0. ? c.rgb/c.a : float3(0.);
    else c.rgb = palette(c.rgb,int(p[3].y),p[4].xyz,p[3].z,p[3].w,lut);
    float2 pos=(v.screen-p[5].xy)/p[5].zw;
    if (p[6].z>0.) {
        float2 edge=min(pos-p[6].xy,p[6].xy+p[6].zw-pos);
        if (any(edge<0.)) discard_fragment();
        if(p[7].x>0.) {
            float fade = smoothstep(0.,p[7].x,min(p[6].z<1920.?edge.x:4096.,p[6].w<1080.?edge.y:4096.));
            int back=int(p[7].y);
            if(back==0) c.a*=fade;
            else {
                float3 fill=back==1?float3(0.):back==2?float3(1.):back==3?float3(1.,0.,0.):back==4?float3(.176,.075,0.):float3(.965,.957,.91);
                c.rgb=mix(fill,c.rgb,fade);
            }
        }
    }
    if(p[7].z>=0.) c.a*=maskAlpha(mask.sample(linearSample,pos/float2(1920,1080)).r,p[7].z,p[7].w);
    int blend=int(p[4].w);
    float opacity=p[3].x;
    float a=saturate(c.a*opacity);
    // With destinationColor as source factor, mode 21 computes
    // dst*src*a + dst*(1-a) directly in the render pass.
    if(blend==0 || blend==3 || blend==21) return float4(c.rgb*a,a);
    // Mode 10 is max(dst - (1 - src) * opacity, 0). The render target
    // performs the subtraction and clamps to unorm without a frame copy.
    if(blend==10) return float4((1.-c.rgb)*opacity,0.);
    float3 d=under.sample(linearSample,v.screen).rgb;
    if(blend==1) return float4(saturate(d+c.rgb*opacity),1.);
    if(blend==2) return float4(saturate(d*(1.-a)+c.rgb*opacity),1.);
    if(blend==15) return float4(abs(d-c.rgb*a),1.);
    if(blend==17) return float4(blendRGB(17,d,c.rgb*a),1.);
    return float4(mix(d,blendRGB(blend,d,c.rgb),a),1.);
}

// Repeated bilinear area reduction followed by the same 9-tap Gaussian
// in each direction as AmbientBlur.java. The first pass extends the edge.
constant float weights[5]={.22702703,.19459459,.12162162,.05405405,.01621622};
float4 ambientTap(texture2d<float> img,float2 point,float4 edge) {
    return img.sample(linearSample,clamp(point,edge.xy,edge.zw));
}
fragment float4 ambient(Vertex v [[stage_in]],constant float4 *p [[buffer(0)]],
                        texture2d<float> img [[texture(0)]]) {
    float2 delta=p[4].xy;
    float4 edge=p[3];
    if(p[4].z>0.) {
        float2 other=float2(delta.x,-delta.y);
        return .25*(ambientTap(img,v.uv+delta,edge)+ambientTap(img,v.uv-delta,edge)+
                    ambientTap(img,v.uv+other,edge)+ambientTap(img,v.uv-other,edge));
    }
    float4 value=ambientTap(img,v.uv,edge)*weights[0];
    for(int i=1;i<=4;++i) {
        value+=(ambientTap(img,v.uv+float(i)*delta,edge)+ambientTap(img,v.uv-float(i)*delta,edge))*weights[i];
    }
    return value;
}
float3 colorAt(texture2d<float> img,texture2d<float> blurred,Vertex v,float4 bounds,float enabled,float brightness) {
    if(all(v.uv>=bounds.xy) && all(v.uv<=bounds.zw)) return img.sample(linearSample,v.uv).rgb;
    if(brightness<=0.) return float3(0.);
    if(enabled>0.) return blurred.sample(linearSample,v.screen).rgb*brightness;
    float2 size=float2(img.get_width(),img.get_height());
    float2 lo=(floor(bounds.xy*size+.501)+.5)/size;
    float2 hi=(ceil(bounds.zw*size-.501)-.5)/size;
    return img.sample(linearSample,clamp(v.uv,lo,hi)).rgb*brightness;
}
fragment float4 compose(Vertex v [[stage_in]],constant float4 *p [[buffer(0)]],
                       texture2d<float> current [[texture(0)]],texture2d<float> previous [[texture(1)]],
                       texture2d<float> rule [[texture(2)]],texture2d<float> blurred [[texture(3)]],
                       texture2d<float> oldBlurred [[texture(4)]]) {
    float3 c=colorAt(current,blurred,v,p[3],p[5].x,p[5].y);
    float alpha=p[5].z;
    if(p[5].w>0.) alpha=maskAlpha(rule.sample(linearSample,v.uv).r,p[6].x,p[6].y);
    if(alpha>0.) c=mix(c,colorAt(previous,oldBlurred,v,p[4],p[6].z,p[5].y),alpha);
    return float4(c,1.);
}
