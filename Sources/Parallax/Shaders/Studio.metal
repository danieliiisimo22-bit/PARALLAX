#include <metal_stdlib>
using namespace metal;
struct Params { float4 fx, view, lens, camera, farColor, midColor, nearColor, layers, travel; };
constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler nearS(coord::normalized, address::clamp_to_edge, filter::nearest);
float hash(float2 p){
    float3 q=fract(float3(p.xyx)*float3(.1031,.1030,.0973));
    q+=dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
void oval(float2 p,float2 center,float2 r,float angle,float z,float3 albedo,thread float4 &hit){
    float c=cos(angle),s=sin(angle);
    float2 q=float2x2(c,s,-s,c)*(p-center)/r;
    float f=1-dot(q,q);
    if(f<=0)return;
    float3 n=float3(q,sqrt(f));
    z-=min(r.x,r.y)*n.z;
    if(z>=hit.a)return;
    float light=.09+.86*saturate(dot(n,float3(-.5,.58,.64)));
    hit=float4(albedo*light+pow(1-n.z,3.f)*float3(.18,.5,.75),z);
}
kernel void source(texture2d<float,access::write> out [[texture(0)]],
    texture2d<float> rgb [[texture(1)]], texture2d<float> depth [[texture(2)]],
    constant Params &u [[buffer(0)]], uint2 i [[thread_position_in_grid]]){
    float2 uv=(float2(i)+.5)/u.view.xy;
    float t=u.fx.w;
    int mode=int(u.fx.x);
    if(mode<0){
        float z=depth.sample(nearS,uv).r;
        out.write(float4(rgb.sample(lin,uv).rgb,isfinite(z)&&z>0?z:0),i);
        return;
    }
    float2 p=(uv-.5)*float2(3.55556,-2);
    float grain=hash(float2(i)+floor(t*30));
    float3 wall=float3(.09,.14,.21)*(.65+.3*sin(5*p.x+t)+.3*p.y);
    wall+=.065*step(.982,fract(p.x*4));
    wall+=float3(.3,.46,.5)*smoothstep(.988,1.f,cos(p.x*5.4))*(.55+.45*sin(t));
    float4 h=float4(wall,5.6+p.y);
    if(mode!=2){
        for(int j=0;j<5;j++){
            float x=float(j)*.78-1.56;
            float radius=.14+.04*j;
            oval(p,float2(x,.52*sin(t+x*3)),float2(radius),0,4.8-.5*j,float3(.9,.33+.1*j,.17),h);
        }
    }
    if(mode==0){
        float2 q=p-float2(.29*sin(.83*t),.03*cos(1.9*t));
        float3 skin=float3(1,.65,.43), suit=float3(.26,.44,.62);
        for(int k=-1;k<=1;k+=2){
            float a=.56+.34*sin(t*1.3+k);
            float2 elbow=float2(k*(.34+.56*sin(a)),.16-.56*cos(a));
            oval(q, (float2(k*.34,.16)+elbow)*.5,float2(.127,.38),-k*a,1.96,suit,h);
            float2 hand=elbow+float2(.34*k,.48*sin(t+k));
            float2 d=hand-elbow;
            oval(q, (hand+elbow)*.5,float2(.086,length(d)*.5+.06),atan2(d.x,-d.y)*-1,1.92,skin,h);
            oval(q,hand,float2(.09,.115),0,1.85,skin,h);
            oval(q,float2(k*.19,-.93),float2(.19,.57),k*.08,2,suit*.7,h);
        }
        oval(q,float2(0,-.26),float2(.38,.62),0,1.98,suit,h);
        oval(q,float2(0,.12),float2(.46,.18),0,1.96,suit,h);
        oval(q,float2(0,.32),float2(.112,.21),0,1.88,skin*.72,h);
        q.x-=.052*sin(t*1.4);
        oval(q,float2(0,.592),float2(.213,.28),0,1.84,skin,h);
        oval(q,float2(0,.73),float2(.218,.16),.13,1.82,float3(.13,.12,.16),h);
        oval(q,float2(0,.58),float2(.20,.066),0,1.65,float3(.04,.15,.22),h);
        oval(q,float2(.04*sin(t),.51),float2(.035,.054),0,1.64,skin,h);
    }
    if(mode==2) h.a=3.2+p.x;
    h.rgb+=.034*(grain-.5);
    h.a+=.012*(grain-.5);
    if(hash(floor(float2(i)/3)+floor(t*5))<.007)h.a=0;
    out.write(h,i);
}
float3 ramp(float x,constant Params &u){
    int palette=int(u.view.z);
    if(palette==4){
        return x<.5 ? mix(u.farColor.rgb,u.midColor.rgb,smoothstep(0.f,.5f,x))
                    : mix(u.midColor.rgb,u.nearColor.rgb,smoothstep(.5f,1.f,x));
    }
    const float3 stops[]={
        { .012,.016,.065},{.12,.075,.48},{.64,.04,.56},{1,.19,.055},{1,.73,.09},{1,.99,.85},
        {.01,.02,.06},{.06,.15,.4},{.025,.51,.79},{.24,.95,.84},{.87,.99,.83},{1,1,1},
        {0,0,0},{.13,.13,.13},{.33,.33,.33},{.6,.6,.6},{.85,.85,.85},{1,1,1},
        {.02,.04,.08},{.035,.22,.28},{.14,.46,.51},{.92,.46,.28},{1,.77,.57},{1,.97,.84}};
    float f=saturate(x)*4.999;
    int j=palette*6+int(f);
    return mix(stops[j],stops[j+1],smoothstep(0.f,1.f,fract(f)));
}
kernel void grade(texture2d<float> src [[texture(0)]],texture2d<float> raw [[texture(1)]],
 texture2d<float,access::write> dst [[texture(2)]],
 constant Params &u [[buffer(0)]],uint2 i [[thread_position_in_grid]]){
    float a=u.fx.y,b=u.fx.z,z=raw.read(i).a;
    float3 c=src.read(i).rgb;
    int op=int(u.fx.x);
    if(op==0)c=(c-.5)*(.2+1.6*b)+.5+(a-.5);
    if(op==1)c=z>0?ramp(pow(saturate(1-z/(.5+9*a)),.25+1.5*b),u):float3(0);
    if(op==2)c=float3(z>0?1:0);
    dst.write(float4(c,z),i);
}
struct Dot { float4 pos [[position]]; float size [[point_size]]; float3 color; };
vertex Dot particles(uint id [[vertex_id]],texture2d<float> src [[texture(0)]],
 texture2d<float> raw [[texture(1)]],constant Params &u [[buffer(0)]],device const float4 *room [[buffer(1)]]){
    float count=u.view.w;
    float cols=ceil(sqrt(count*u.view.x/u.view.y));
    float2 uv=(float2(id%uint(cols),id/uint(cols))+.5)/float2(cols,count/cols);
    bool mapped=u.layers.w>0;
    float4 stored=0;
    if(mapped){
        uint j=min(uint(u.layers.w)-1,uint(float(id)*u.layers.w/count));
        stored=room[j];
        uv=float2(.5);
    }
    float z=mapped?stored.z:raw.sample(nearS,uv).a;
    float pitch=u.view.x/cols;
    float size=pitch*(.44+.66*u.fx.z);
    float2 xy=uv;
    float3 color;
    float depth;
    if(z>0){
        // Back-project each sample in metres, then move the virtual camera
        // around a point on the optical axis. The depth buffer uses view Z.
        float3 p=mapped?stored.xyz:float3((uv-u.lens.zw)*z/u.lens.xy,z);
        // Integrate positive slopes along each camera ray, preserving depth order.
        if(u.camera.x!=2){
            float3 spans=float3(min(z,.45f),clamp(z-.45f,0.f,.55f),max(z-1.f,0.f));
            p*=dot(spans,u.layers.xyz)/z;
        }
        float3 scene=p;
        float cameraZ=z;
        if(u.camera.x==0){
            float yaw=(u.fx.y-.5)*1.84;
            float tilt=u.camera.y*.73;
            float pivot=u.camera.z;
            p.z-=pivot;
            p.xz=float2(p.x*cos(yaw)+p.z*sin(yaw),p.z*cos(yaw)-p.x*sin(yaw));
            p.yz=float2(p.y*cos(tilt)-p.z*sin(tilt),p.z*cos(tilt)+p.y*sin(tilt));
            // Pull back as the angle grows to keep the foreground in view.
            p.z+=pivot+length(float2(sin(yaw),sin(tilt)))*pivot*.80;
            cameraZ=p.z;
            xy=u.lens.zw+u.lens.xy*p.xy/max(.02f,p.z)*u.camera.w;
            size*=clamp(sqrt(z/max(.02f,p.z)),.72f,1.4f);
        }else if(u.camera.x==1){
            // Orthographic floor plan. Camera at bottom, forward toward top.
            float scale=u.camera.w/4.5;
            xy=float2(.5+p.x*scale*u.view.y/u.view.x,.95-z*scale);
            cameraZ=exp2(clamp(p.y,-12.f,12.f));
        }else if(u.camera.x==3){
            p-=u.travel.xyz*float3(1,-1,1);
            float yaw=(u.fx.y-.5)*6.2831853;
            float tilt=u.camera.y*1.48;
            p.xz=float2(p.x*cos(yaw)-p.z*sin(yaw),p.z*cos(yaw)+p.x*sin(yaw));
            p.yz=float2(p.y*cos(tilt)-p.z*sin(tilt),p.z*cos(tilt)+p.y*sin(tilt));
            cameraZ=p.z;
            xy=u.lens.zw+u.lens.xy*p.xy/max(.02f,p.z)*u.camera.w;
            size*=clamp(sqrt(z/max(.02f,p.z)),.62f,2.f);
        }
        float nearWeight=exp2(-1.45*z);
        float3 tint=ramp(.22+.78*exp2(-.80*z),u);
        float3 rgb=mapped?float3(stored.w):src.sample(lin,uv).rgb;
        float luma=dot(rgb,float3(.2126,.7152,.0722));
        color=(tint+nearWeight*.12)*(.40+1.15*saturate(luma)) + .13*rgb;
        size*=.82+.54*nearWeight;
        if(u.travel.w>=0){
            // A movable light sheet crosses the cloud in 3D, fixed in scene space.
            float d=abs(dot(scene,float3(.91,-.34,.23))-mix(-1.25f,1.55f,u.travel.w));
            float beam=exp(-d*18);
            color=mix(color*.59,float3(.72,.98,1),beam*.68)+float3(.17,.28,.3)*exp(-d*100);
            size*=.90+beam*.67;
        }
        depth=cameraZ>.015?cameraZ/(cameraZ+1):-1.f;
    }else{
        // Only the frontal diagnostic can display unmeasured pixels.
        float luma=dot(raw.sample(lin,uv).rgb,float3(.2126,.7152,.0722));
        color=float3(.17,.76,1)*(.35+.91*sqrt(saturate(luma)));
        depth=u.fx.x>0?.999999f:-1.f;
        size*=.91;
    }
    return {float4((xy-.5)*float2(2,-2),uv.y<1?depth:-1,1),max(size,1.25f),color};
}
fragment float4 dots(Dot in [[stage_in]],float2 coord [[point_coord]]){
    float radius=distance(coord,float2(.5));
    if(radius>.5)discard_fragment();
    return float4(in.color*(1-.40*smoothstep(.27f,.5f,radius)),1);
}
kernel void present(texture2d<float> src [[texture(0)]],texture2d<float,access::write> dst [[texture(1)]],uint2 i [[thread_position_in_grid]]){
    float2 uv=(float2(i)+.5)/float2(dst.get_width(),dst.get_height());
    dst.write(float4(src.sample(lin,uv).rgb,1),i);
}
kernel void blendLayers(texture2d<float,access::read> base [[texture(0)]],
 texture2d<float,access::read> layer [[texture(1)]], texture2d<float,access::write> out [[texture(2)]],
 constant Params &u [[buffer(0)]],uint2 i [[thread_position_in_grid]]){
    float3 a=base.read(i).rgb,b=layer.read(i).rgb;
    float3 result = u.fx.y<=0 ? a : (u.fx.y>=1 ? b : sqrt(mix(a*a,b*b,u.fx.y)));
    out.write(float4(result,1),i);
}
