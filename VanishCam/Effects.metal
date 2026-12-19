#include <metal_stdlib>
using namespace metal;
struct Params {
    float4 stage; // mode, normalized progress, aspect, flashes
    float4 face, leftEye, rightEye;
    float4 info, leftLid, rightLid, leftArc, rightArc, body; // returning, width, height, live background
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
float3 iris(float3 color,float2 uv,float4 eye,float4 lids,float4 arc,float aspect,float t){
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
    float2 v=(uv-lids.xy)*float2(aspect,1.);
    float x=dot(v,float2(lids.w,arc.x))/max(.00001,lids.z);
    float y=dot(v,float2(-arc.x,lids.w));
    float shape=saturate(1.-x*x);
    float soft=max(fwidth(y),.00045);
    float lid=smoothstep(-soft,soft,min(arc.y*shape+y,arc.z*shape-y))*(1.-smoothstep(.93,1.,abs(x)));
    color=mix(color,blood,(1.-smoothstep(.85,1.06,r))*lid*strength);
    return color+float3(.33,.012,.008)*strength*exp(-r*r*.32)*(.05+.95*lid);
}
fragment float4 scene(Screen in [[stage_in]],constant Params &p [[buffer(0)]],
    texture2d<float> live [[texture(0)]],texture2d<float> room [[texture(1)]],
    texture2d<float> matte [[texture(2)]],texture2d<float> wood [[texture(3)]],
    texture2d<float> atlas [[texture(4)]],texture2d<float> orderMap [[texture(5)]]) {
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
    if(mode==0){
        float eased=u<.5 ? 4.*u*u*u : 1.-4.*(1.-u)*(1.-u)*(1.-u);
        float fine=hash2(floor(uv*p.info.yz));
        float field=saturate(.72*(1.-uv.y)+.17*noise2(uv*p.info.yz*.1)+.08*fine+.025*sin(uv.x*18.));
        float survival=smoothstep(eased-.055,eased+.055,field);
        float glow=exp(-abs(field-eased)*41.)*(.44+.56*step(.54,fine));
        c=mix(b,a,m*survival);
        c=mix(c,float3(.36,.894,1.),.8*glow*m);
    } else if(mode==2){
        float x=(uv.x-p.body.x)/max(.03,p.body.z);
        float d=x+.13*(n-.5)-u*2.;
        c=mix(b,a,m*saturate(d*13.+.5));
        c+=m*float3(.047,.125,.176)*(1.-smoothstep(.0,.025,abs(d)));
    } else if(mode==1){
        float age=1.45*u;
        float sz=clamp(p.body.w*.58,.24,.70);
        float2 center=p.body.xy+p.body.zw*float2(.5,.52);
        center=clamp(center,sz/3./float2(ar,1.),1.-sz/3./float2(ar,1.));
        float floorY=max(center.y,1.-sz*.48);
        float drop=max(0.,age-.18);
        float y=min(floorY,center.y+1.6*drop*drop);
        float after=drop-sqrt(max(0.,(floorY-center.y)/1.6));
        if(after>0.) y-=sz*.075*exp(-5.*after)*abs(sin(11.*after));
        c=mix(b,a,m*saturate(1.-age/.13));
        float2 spot=(uv-center)*float2(ar,1.)/(sz*256./95.)+.5;
        float3 puff=float3(0.);
        if(all(spot>=0.) && all(spot<=1.)){
            uint idx=uint(round(u*47.));
            puff=atlas.sample(linearS,(float2(idx%8u,idx/8u)+clamp(spot,.002,.998))/float2(8,6)).rgb;
        }
        c=mix(c,float3(.65,.635,.596),puff.g);
        float2 w=(uv-float2(center.x,y))*float2(ar,1.)/(sz*(1.15-min(age,.25)*.6)*float2(float(wood.get_width())/float(wood.get_height()),1.))+.5;
        if(all(w>=0.) && all(w<=1.)){
            float4 logColor=wood.sample(linearS,w);
            c=mix(c,logColor.rgb,logColor.a*saturate((age-.05)/.15));
        }
        c=c*(1.-puff.r)+puff.b*float3(1.,1.,.98);
    } else if(mode==3){
        bool back=p.info.x>.5;
        float age=(back?1.-u:u)*.25;
        float strength=age<.045 ? .72+.28*age/.045 : saturate((.25-age)/.205);
        float2 px=1./p.info.yz;
        float border=abs(m-matte.sample(linearS,uv-float2(5.*px.x,0.)).r);
        bool show=back ? age>=.045 : age<.045;
        c=show ? mix(b,a,m)+float3(.08,.14,.18)*border : b+float3(.16,.26,.31)*border;
        float2 coord=(uv-p.body.xy)/max(p.body.zw,float2(.025));
        float col=floor(coord.x*235.);
        float rand=hash2(float2(col,3.));
        float start=hash2(float2(col,21.))*.94+(back?-1.:1.)*age*.16;
        float line=step(.51,rand)*step(start,coord.y)*step(coord.y,start+.27*rand);
        if(coord.x>=0. && coord.x<=1.) c=mix(c,rand>.87?float3(.2,.18,.165):float3(1.,.965,.93),line*strength);
    } else {
        float t=5.*u;
        float release=.86+.94*orderMap.sample(linearS,uv).r;
        float gap=release-t+(smoke(xy*6.)-.5)*.1;
        float ink=saturate(1.-gap/.42);
        float spread=smoothstep(.0,.25,ink*1.35-n*.9);
        float2 cell=xy/float2(.026,.036);
        cell.x+=.5*floor(cell.y);
        float vane=length((fract(cell)-float2(.5,.1))*float2(1.,.7));
        float sheen=pow(1.-saturate(vane),2.5)*(.4+.6*hash2(floor(cell)));
        float3 plumage=(float3(.01,.011,.016)+a*.05+float3(.04,.052,.12)*sheen)*(1.-.35*smoothstep(.42,.66,vane));
        float3 body=mix(a,plumage,.96*spread);
        float keep=smoothstep(0.,.05,gap);
        body*=1.-.60*(1.-smoothstep(0.,.05,abs(gap-.02)));
        c=mix(b,body,m*keep);
        float3 eyes=iris(iris(c,uv,p.leftEye,p.leftLid,p.leftArc,ar,t),uv,p.rightEye,p.rightLid,p.rightArc,ar,t);
        c=mix(c,eyes,keep*m);
        float grade=smoothstep(.05,.6,t)*(1.-smoothstep(3.,4.6,t));
        float rim=smoothstep(.25,.85,length((uv-.5)*float2(1.,1./ar)*1.6));
        float3 cool=mix(c,float3(dot(c,float3(.2126,.7152,.0722)))*float3(.92,.97,1.06),.55*grade);
        c=mix(cool,pow(max(cool,float3(0.)),float3(1.35))*1.12,grade);
        c=c*(1.-rim*.55*grade)+float3(.07,.0,.006)*rim*grade;
        float flash=(pulse(t,.6,.66)+.75*pulse(t,.72,.755))*p.stage.w;
        c=mix(c,float3(.72,.02,.04)*(1.-smoothstep(.08,.55,dot(c,float3(.21,.72,.07)))),flash);
    }

    return float4(saturate(c),1);
}

struct Flake { float4 position [[position]]; float4 tint; float2 uv; };
vertex Flake shards(uint id [[vertex_id]],uint k [[instance_id]],constant Params &p [[buffer(0)]],
    texture2d<float> photo [[texture(0)]],texture2d<float> mask [[texture(1)]]){
    float2 seed=float2(k%60u,k/60u);
    float r=hash2(seed),s=hash2(seed+3.);
    float2 relative=(seed+float2(r,s))/60.;
    float2 uv=p.body.xy+relative*p.body.zw;
    float secs=p.stage.y*2.1;
    float age=secs-clamp(relative.x*1.05+(r-.5)*.23,0.,1.05);
    float4 tint=photo.sample(linearS,uv,level(0));
    if(hash2(seed+6.)>.8)tint.rgb=mix(tint.rgb,float3(.65,.898,1.),.45);
    float life=.65+hash2(seed+9.)*.5;
    tint.a=step(0.,age)*mask.sample(linearS,uv,level(0)).r*saturate((life-age)/.28)*saturate((2.1-secs)/.35);
    float2 corner=float2(id&1u,(id>>1u)&1u)*2.-1.;
    float radius=(r<.48?1.:(r<.90?2.:3.))/540.;
    float vx=mix(200.,420.,r)/960.;
    float ax=mix(70.,180.,s)/960.;
    float vy=-mix(15.,115.,s)/540.;
    float sway=(3.+15.*r)*sin(s*6.28+9.*age)/540.;
    float2 pos=uv+corner*radius/float2(p.stage.z,1.)+age*float2(vx+.5*ax*age,vy+sway);
    return {float4(pos*float2(2,-2)+float2(-1,1),.4,1),tint,corner};
}
fragment float4 fleck(Flake in [[stage_in]]) {
    return float4(in.tint.rgb,in.tint.a*(1.-smoothstep(.62,1.32,length(in.uv))));
}
// The PC exporter writes 28 float32 values per active instance, column-major.
struct FlightPose { float4x4 model; float4 flap,tint,extra; };
struct WingOut {
    float4 position [[position]];
    float3 normal; float2 st; float material [[flat]]; float alpha;
    float3 viewPos; float4 tint; float hero;
};
float3 turnZ(float3 p,float a){return float3(p.x*cos(a)-p.y*sin(a),p.x*sin(a)+p.y*cos(a),p.z);}
float3 turnY(float3 p,float a){return float3(p.x*cos(a)+p.z*sin(a),p.y,p.z*cos(a)-p.x*sin(a));}
float3 turnX(float3 p,float a){return float3(p.x,p.y*cos(a)-p.z*sin(a),p.y*sin(a)+p.z*cos(a));}
vertex WingOut wings(uint id [[vertex_id]],uint instance [[instance_id]],
                      constant Params &p [[buffer(0)]],device const float *mesh [[buffer(1)]],
                      constant float2 &passInfo [[buffer(2)]],device const FlightPose *poses [[buffer(3)]]) {
    uint i=id*11u;
    float3 pt=float3(mesh[i],mesh[i+1],mesh[i+2]);
    float3 n=float3(mesh[i+3],mesh[i+4],mesh[i+5]);
    float2 st=float2(mesh[i+6],mesh[i+7]);
    int bone=int(mesh[i+8]+.5);
    float side=mesh[i+10]<0. ? -1. : 1.;
    FlightPose pose=poses[instance];
    float4 flap=pose.flap;
    if(bone==1 || bone==2){
        float3 mirror=float3(side,1,1);
        pt*=mirror; n*=mirror;
        float3 shoulder=float3(.034,.028,.035),wrist=float3(.235,.030,.030);
        if(bone==2){
            pt=wrist+turnZ(turnY(pt-wrist,flap.z),flap.y);
            n=turnZ(turnY(n,flap.z),flap.y);
        }
        pt=(shoulder+turnZ(turnY(pt-shoulder,flap.z*.35),flap.x))*mirror;
        n=turnZ(turnY(n,flap.z*.35),flap.x)*mirror;
    }else if(bone==5){
        float3 pivot=float3(0,.006,-.125);
        pt=pivot+turnX(pt-pivot,flap.w);
        n=turnX(n,flap.w);
    }
    float3 pos=(pose.model*float4(pt,1.)).xyz;
    n=normalize((pose.model*float4(n,0.)).xyz);
    float z=-pos.z, nearZ=.03, farZ=60.;
    float2 shift=(p.face.xy-float2(.5,.33))*float2(2.,-2.);
    float magnification=p.face.w>.05 ? clamp(p.face.w/(p.stage.z<1. ? .25 : .32),.70,1.24) : 1.;
    float2 clip=pos.xy/(.42447482*float2(p.stage.z,1.));
    float attachment=1.-smoothstep(1.7,3.35,p.stage.y*5.);
    clip+=attachment*((clip-float2(0,.34)*z)*(magnification-1.)+shift*z);
    float4 screen=float4(clip,farZ*(z-nearZ)/(farZ-nearZ),z);
    return {screen,n,st,mesh[i+9],pose.extra.y*passInfo.y,pos,pose.tint,pose.extra.x};
}
fragment float4 plumage(WingOut in [[stage_in]],constant Params &p [[buffer(0)]],
                        texture2d<float> room [[texture(1)]]) {
    int mat=int(in.material+.5);
    float alpha=in.alpha;
    float3 N=normalize(in.normal), V=normalize(-in.viewPos);
    if(dot(N,V)<0.) N=-N;
    float3 albedo=float3(.016,.017,.022);
    float gloss=.85, shine=36.;
    if(mat==1 || mat==2) {
        float u=in.st.x,s=in.st.y;
        float tip=saturate((u-.52)/.48);
        float w=mix(.18,1.,smoothstep(0.,.22,u))*sqrt(max(0.,1.-tip*tip));
        if(mat==2)w*=mix(1.,s < 0. ? .42 : .78,smoothstep(.42,.62,u));
        w*=1.-(.12*hash2(float2(floor(u*38.),sign(s)))+.05*sin(u*90.))*smoothstep(.2,.9,u);
        float aa=max(.0001,1.2*fwidth(s));
        alpha*=smoothstep(-aa,aa,w-abs(s));
        float shaft=1.-smoothstep(.0,.07,abs(s));
        float barbs=sin((u*70.+abs(s)*26.)*M_PI_F);
        albedo=mix(albedo,float3(.055,.056,.062),shaft*.8);
        N=normalize(N+barbs*.11*cross(N,float3(0,0,1)));
        gloss=.75;shine=22.;
    } else if(mat==3){gloss=1.;shine=70.;albedo=float3(.028,.027,.03);}
    else if(mat==4){gloss=1.6;shine=140.;albedo=float3(.004);}
    else albedo*=.8+.45*hash2(floor(in.st*float2(46,30)));
    if(alpha<.012) discard_fragment();
    float3 L=normalize(float3(-.35,.85,.45));
    float diffuse=saturate(dot(N,L)*.6+.4);
    float spec=pow(saturate(dot(N,normalize(L+V))),shine)*gloss;
    float fres=pow(1.-saturate(dot(N,V)),3.);
    float3 irid=mix(float3(.22,.30,.78),float3(.36,.22,.70),fres);
    irid=mix(irid,float3(.15,.42,.55),(N.x*.5+.5)*.35);
    float3 env=room.sample(linearS,in.position.xy/p.info.yz+N.xy*float2(.18,-.18)).rgb;
    float3 c=albedo*(diffuse+.28+.12*N.y)+spec*irid*.32;
    c+=env*fres*gloss*.16*mix(float3(1.),irid*1.4,.5);
    if(mat==4)c+=float3(1.,.04,.02)*in.hero*3.;
    c=mix(c,in.tint.rgb*(.55+.45*diffuse),in.tint.a);
    return float4(c,alpha);
}
