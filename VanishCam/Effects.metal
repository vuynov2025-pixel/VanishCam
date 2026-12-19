#include <metal_stdlib>
using namespace metal;
struct Params {
    float4 stage; // mode, normalized progress, aspect, flashes
    float4 face, leftEye, rightEye;
    float4 info; // returning, width, height, live background
};
struct Screen { float4 position [[position]]; float2 uv; };
constexpr sampler linearS(coord::normalized, address::clamp_to_edge, filter::linear);
float hash2(float2 p) {
    float3 q = fract(float3(p.xyx)*float3(.1031,.1030,.0973));
    q += dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
float noise2(float2 p) {
    float2 x=floor(p), f=fract(p); f=f*f*(3.-2.*f);
    return mix(mix(hash2(x),hash2(x+float2(1,0)),f.x),
               mix(hash2(x+float2(0,1)),hash2(x+1.),f.x),f.y);
}
float smoke(float2 p){
    return .52*noise2(p)+.275*noise2(p*2.15+11.)+.14*noise2(p*4.4)+.065*noise2(p*9.1);
}
float pulse(float t,float a,float b) { return sin(M_PI_F*saturate((t-a)/(b-a))); }
vertex Screen plane(uint id [[vertex_id]]) {
    float2 p=float2((id<<1u)&2u,id&2u);
    return {float4(p*float2(2,-2)+float2(-1,1),.99,1),p};
}
float3 iris(float3 color,float2 uv,float4 eye,float aspect,float t){
    if(eye.w<.5 || eye.z<.0001) return color;
    float2 d=(uv-eye.xy)*float2(aspect,1)/eye.z;
    float r=length(d);
    if(r>4.) return color;
    float a=atan2(d.y,d.x)+t*5., morph=smoothstep(.30,.58,t);
    float petal=saturate((r-.17)/.70);
    float tomoe=0., blades=0.;
    const float tau=2.*M_PI_F;
    float halfWidth=.66*pow(max(0.,sin(M_PI_F*pow(petal,.72))),.85)+.05*(1.-petal);
    for(int k=0;k<3;++k) {
        float ang=float(k)*tau/3.;
        float2 center=.55*float2(cos(ang-t*5.),sin(ang-t*5.));
        float head=1.-smoothstep(.115,.17,length(d-center));
        float da=fract((a-ang+.1*M_PI_F)/tau)*tau;
        float tail=(1.-smoothstep(.0,.02+.10*saturate(1.-da/.9),abs(r-.55-.08*da)))*step(da,.9);
        tomoe=max(tomoe,max(head,tail));
        float sweep=ang+2.3*petal*petal+.35*petal;
        float diff=abs(fract((a-sweep+M_PI_F)/tau)*tau-M_PI_F);
        blades=max(blades,(1.-smoothstep(halfWidth-.048,halfWidth+.048,diff))*
                          smoothstep(.16,.18,r)*(1.-smoothstep(.85,.89,r)));
    }
    float ring=1.-smoothstep(.012,.036,abs(r-.55));
    float base=max(max(tomoe,.85*ring),1.-smoothstep(.17,.21,r));
    float core=max(1.-smoothstep(.075,.105,r),1.-smoothstep(.012,.035,abs(r-.21)));
    float dark=saturate(mix(base,max(blades,core),morph)+smoothstep(.87,.98,r));
    float3 red=mix(float3(.95,.06,.05),float3(.45,.0,.02),smoothstep(.35,1.,r));
    float3 blood=mix(red,float3(.03,.004,.009),dark);
    blood+=.86*(1.-smoothstep(.08,.18,length(d+float2(.33,.31))));
    float strength=smoothstep(.05,.3,t)*(1.-smoothstep(1.33,1.8,t));
    float lid=1.-smoothstep(.52,.96,abs(d.y)+abs(d.x)*.18);
    color=mix(color,blood,(1.-smoothstep(.85,1.06,r))*lid*strength);
    return color+float3(.33,.012,.008)*strength*exp(-r*r*.32);
}
fragment float4 scene(Screen in [[stage_in]],constant Params &p [[buffer(0)]],
    texture2d<float> live [[texture(0)]],texture2d<float> room [[texture(1)]],
    texture2d<float> matte [[texture(2)]],texture2d<float> wood [[texture(3)]]) {
    float2 uv=in.uv;
    float u=p.stage.y, ar=p.stage.z;
    int mode=int(p.stage.x);
    float3 a=live.sample(linearS,uv).rgb;
    if(u<=0.) return float4(a,1);
    float3 b=room.sample(linearS,uv).rgb;
    if(u>=1. && mode!=1) {
        if(p.info.w>.5 && mode==4) {
            // Keep the clean plate under the person, live surroundings elsewhere.
            float obscured=matte.sample(linearS,uv).r;
            for(int i=0;i<8;i++){
                float angle=float(i)*M_PI_F*.25;
                float2 offset=float2(cos(angle)/ar,sin(angle))*.035;
                obscured=max(obscured,matte.sample(linearS,uv+offset).r);
            }
            b=mix(a,b,smoothstep(.02,.35,obscured));
        }
        return float4(b,1);
    }
    float m=smoothstep(.09,.79,matte.sample(linearS,uv).r);
    float2 q=(uv-p.face.xy)*float2(ar,1.);
    float2 xy=uv*float2(ar,1);
    float n=noise2(xy*48.);
    float3 c=a;
    if(p.info.x>.5 && mode<3) return float4(mix(a,b,smoothstep(0.,1.,u)),1.);
    if(mode==0 || mode==2){
        float spread=mode==0 ? .50*smoke(xy*7.)+.33*(1.-uv.y)+.17*n : uv.x*.66+.34*n;
        float front=u*(mode==0?1.36:1.75)-.16-spread;
        float amount=mix(smoothstep(.05,.96,u),smoothstep(-.11,.12,front),m);
        c=mix(a,b,amount);
        c+=m*float3(.22,.15,.095)*exp(-abs(front)*43.)*pulse(u,0.,1.);
    } else if(mode==1){
        float haze=smoothstep(0.,.16,u)*(1.-smoothstep(.27,.75,u));
        float drop=saturate((u-.17)*2.1);
        float y=.45+.32*drop*drop;
        if(drop>=1.) y-=.054*abs(sin((u-.646)*22.))*exp(-9.*(u-.646));
        c=mix(a,b,smoothstep(.085,.20,u));
        float angle=u*1.1-.48;
        float2 delta=(uv-float2(.5,y))*float2(ar,1);
        float2 z=float2x2(float2(cos(angle),sin(angle)),float2(-sin(angle),cos(angle)))*delta;
        float2 sz=float2(wood.get_width(),wood.get_height());
        float2 w=z/(.37*sz/max(sz.x,sz.y))+.5;
        float visible=smoothstep(.1,.18,u);
        c*=1.-.33*visible*exp(-dot(delta*float2(6,23)-float2(0,3.8),delta*float2(6,23)-float2(0,3.8)));
        if(all(w>=0.) && all(w<=1.)){
            float4 logColor=wood.sample(linearS,w);
            c=mix(c,logColor.rgb,logColor.a*visible);
        }
        float2 s=(xy-float2(ar*.5,.55-u*.23))/(.65+u);
        float f=smoke(6.*s+float2(-2.*u,3.*u)+smoke(s*4.+u));
        float cloud=1.-smoothstep(.22,.48,length(s)+.33*(f-.5));
        c=mix(c,float3(.63,.67,.71)+.45*f,haze*max(cloud,m*(1.-smoothstep(.22,.63,u))));
    } else if(mode==3){
        float ink=pulse(u,.03,.94);
        float band=hash2(float2(floor(xy.x*460.),3.));
        float lines=smoothstep(.59,.82,band)*smoothstep(.29,.64,noise2(float2(xy.x*300.,xy.y*4.+u*17.)));
        c=mix(a,b,smoothstep(.38,.47,u));
        c=mix(c,mix(float3(.025,.027,.055),float3(1.,.98,.83),step(.88,band)),lines*m*ink);
        c+=m*float3(.39,.52,.62)*pulse(u,.36,.53)*p.stage.w;
    } else {
        float t=5.*u;
        float front=1.77-clamp(length(q*float2(1.45,.82)),0.,.72)+.4*(smoke(xy*9.)-.5);
        float gap=front-t+(n-.5)*.09;
        float edge=1.-smoothstep(.01,.12,abs(gap));
        float feathers=1.-smoothstep(.08,.43,gap);
        float2 cell=xy*float2(58.,39.);
        cell.x+=.5*floor(cell.y);
        float vane=length((fract(cell)-.5)*float2(1.,.63));
        float3 ink=float3(.024,.022,.048)+.09*(1.-smoothstep(.03,.11,abs(vane-.39)));
        c=mix(a,ink,m*feathers);
        c=mix(c,b,mix(smoothstep(.84,1.65,t),1.-smoothstep(-.05,.05,gap),m));
        c=mix(c,b,smoothstep(1.79,2.01,t));
        float mist=smoke(q*6.+float2(.46*t,2.8*t)+smoke(q*8.+t));
        float plume=smoothstep(.28,.78,mist)*exp(-dot(q,q)*4.)*pulse(t,.67,2.74);
        c=mix(c,float3(.021,.017,.041),saturate(plume+.48*m*edge));
        float grade=smoothstep(.0,.56,t)*(1.-smoothstep(1.7,4.6,t));
        float rim=smoothstep(.25,.78,length(uv-.5));
        float3 cool=mix(c,float3(dot(c,float3(.2126,.7152,.0722))),.72)*float3(.94,.94,1.02);
        c=mix(c,cool*(1.-rim*.66)+rim*float3(.17,.015,.045),grade);
        c=iris(iris(c,uv,p.leftEye,ar,t),uv,p.rightEye,ar,t);
        float flash=(pulse(t,.6,.66)+.75*pulse(t,.72,.755))*p.stage.w;
        c=mix(c,float3(.95,.025,.04),.53*flash);
    }
    return float4(saturate(c),1);
}

struct Flake { float4 position [[position]]; float4 tint; float2 uv; };
vertex Flake shards(uint id [[vertex_id]],uint k [[instance_id]],constant Params &p [[buffer(0)]],
    texture2d<float> photo [[texture(0)]],texture2d<float> mask [[texture(1)]]){
    float2 grid=float2(120,120);
    float2 seed=float2(k%120u,k/120u);
    float r=hash2(seed),s=hash2(seed+3.);
    float2 uv=(seed+float2(r,s))/grid;
    float age=(p.stage.y*1.75-.16-uv.x*.66-.34*noise2(uv*float2(p.stage.z,1)*48.));
    float4 tint=photo.sample(linearS,uv,level(0));
    tint.a=mask.sample(linearS,uv,level(0)).r*smoothstep(-.06,.08,age)*(1.-smoothstep(.2,.74,age));
    float2 corner=float2(id&1u,(id>>1u)&1u)*2.-1.;
    float spin=age*11.*s;
    float2 q=float2(cos(spin)*corner.x-sin(spin)*corner.y,sin(spin)*corner.x+cos(spin)*corner.y);
    float2 pos=uv+(q*(.001+.006*r)+age*float2(.2+r*.66,s*.41-.31)+float2(0,.026*sin(14.*age+4.*r)))/float2(p.stage.z,1.);
    return {float4(pos*float2(2,-2)+float2(-1,1),.4,1),tint,corner};
}
fragment float4 fleck(Flake in [[stage_in]]) {
    return float4(in.tint.rgb,in.tint.a*(1.-smoothstep(.62,1.32,length(in.uv))));
}
struct WingVertex { packed_float3 xyz, normal; packed_float2 st; packed_float3 info; };
struct WingOut {
    float4 position [[position]];
    float3 normal; float2 st; float material [[flat]]; float alpha;
};
float3 turnZ(float3 p,float a){return float3(p.x*cos(a)-p.y*sin(a),p.x*sin(a)+p.y*cos(a),p.z);}
float3 turnY(float3 p,float a){return float3(p.x*cos(a)+p.z*sin(a),p.y,p.z*cos(a)-p.x*sin(a));}
float3 turnX(float3 p,float a){return float3(p.x,p.y*cos(a)-p.z*sin(a),p.y*sin(a)+p.z*cos(a));}
vertex WingOut wings(uint id [[vertex_id]],uint instance [[instance_id]],
                      constant Params &p [[buffer(0)]],device const WingVertex *mesh [[buffer(1)]],
                      constant float2 &passInfo [[buffer(2)]]) {
    WingVertex v=mesh[id];
    bool loose=passInfo.x>.5;
    float3 pt=float3(v.xyz), n=float3(v.normal);
    int bone=int(v.info.x);
    float k=float(instance)+1.;
    float r=hash2(float2(k,7)),s=hash2(float2(k,19)),z=hash2(float2(k,24));
    float t=p.stage.y*5., reverse=p.info.x>.5 ? -1. : 1.;
    float trail=passInfo.y;
    t-=trail*.013*reverse;
    float angle=k*2.399963;
    float2 dir=float2(cos(angle),sin(angle));
    float start=.85+.85*r;
    float age=max(0.,t-start);
    float u=age/(1.05+1.15*z);
    float beat=reverse*age*(24.+11.*s)+k;
    float alpha=smoothstep(0.,.14,age)*(1.-smoothstep(.72,1.,u));
    float2 origin=(p.face.xy-.5)*float2(p.stage.z,1.);
    float2 anchor=origin+float2((s-.5)*.37,(z-.23)*.53);
    float2 pos=anchor+dir*(u*.32+u*u*1.1)-float2(0,u*.43);
    pos+=float2(.055*sin(6.*u+k),.014*sin(beat));
    float scale=(.105+.14*z)*(.59+u*(.5+1.7*s))*smoothstep(0.,.2,age);
    if(loose){
        u=age/(2.2+1.08*r);
        alpha=smoothstep(0.,.18,age)*(1.-smoothstep(.62,1.,u));
        pos=anchor+dir*(u*.69)+float2(.078*sin(14.*u+k),u*u*.82-.34*sin(u*3.1));
        scale=(.078+.26*s);
        pt=turnZ(turnX(pt,u*17.+angle),u*8.+k);
        n=turnZ(turnX(n,u*17.+angle),u*8.+k);
    } else {
        float side=v.info.z<0.?-1.:1.;
        float3 mirror=float3(side,1,1);
        if(bone==1 || bone==2){
            pt*=mirror; n*=mirror;
            float3 shoulder=float3(.034,.028,.035),wrist=float3(.235,.030,.030);
            float sweep=.21*sin(beat-.8),w=.72*sin(beat-1.23)-.16,a=.92*sin(beat)+.14;
            if(bone==2){
                pt=wrist+turnZ(turnY(pt-wrist,sweep),w);
                n=turnZ(turnY(n,sweep),w);
            }
            pt=(shoulder+turnZ(turnY(pt-shoulder,sweep*.35),a))*mirror;
            n=turnZ(turnY(n,sweep*.35),a)*mirror;
        }else if(bone==5){
            float3 pivot=float3(0,.006,-.125);
            pt=pivot+turnX(pt-pivot,.17*sin(beat));
        }
        float2 heading=reverse*(dir*(.32+u*2.2)-float2(0,.43));
        float yaw=atan2(-heading.y,heading.x)-1.570796;
        float pitch=-.55-1.2*z+.17*cos(u*5.);
        float roll=.42*sin(4.*u+k);
        pt=turnZ(turnX(turnZ(pt,roll),pitch),yaw);
        n=turnZ(turnX(turnZ(n,roll),pitch),yaw);
    }
    float persp=1./max(.45,1.-pt.z*scale);
    float2 co=pos+pt.xy*float2(1,-1)*scale*persp;
    float depth=clamp(.75-.45*z-.19*pt.z,.02,.94);
    if(alpha<.001) co=float2(6.);
    return {float4(co*float2(2./p.stage.z,-2.),depth,1),n,float2(v.st),v.info.y,alpha*(trail > 0. ? .14 : 1.)};
}
fragment float4 plumage(WingOut in [[stage_in]],bool front [[front_facing]]) {
    int mat=int(in.material+.5);
    float alpha=in.alpha;
    float shaft=0.;
    if(mat==1 || mat==2) {
        float u=in.st.x,s=in.st.y;
        float tip=saturate((u-.52)/.48);
        float w=mix(.18,1.,smoothstep(0.,.22,u))*sqrt(max(0.,1.-tip*tip));
        if(mat==2)w*=mix(1.,s < 0. ? .42 : .78,smoothstep(.42,.62,u));
        w*=1.-.14*hash2(float2(floor(u*38.),sign(s)))*smoothstep(.2,.9,u);
        float aa=max(.0001,fwidth(s));
        alpha*=smoothstep(-aa,aa,w-abs(s));
        shaft=1.-smoothstep(.015,.07,abs(s));
    }
    if(alpha<.025) discard_fragment();
    float3 n=normalize(in.normal)*(front?1.:-1.);
    float rim=pow(saturate(1.-abs(n.z)),3.);
    float sun=saturate(dot(n,normalize(float3(-.6,.8,.42))));
    float3 c=float3(.016,.014,.026)+float3(.074,.085,.12)*sun+float3(.12,.14,.21)*rim+.038*shaft;
    if(mat==4)c=float3(.91,.047,.03);
    return float4(c,alpha);
}
