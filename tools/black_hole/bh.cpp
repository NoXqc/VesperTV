#define EM 1.5f
// Offline renderer: gas round a Schwarzschild hole (rs = 1), volumetric.
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <cstdint>
#include <algorithm>
#include <omp.h>
using std::max; using std::min; typedef float f;
struct V{f x,y,z;}; static inline V operator+(V a,V b){return{a.x+b.x,a.y+b.y,a.z+b.z};} static inline V operator*(V a,f s){return{a.x*s,a.y*s,a.z*s};}
static inline f dot(V a,V b){return a.x*b.x+a.y*b.y+a.z*b.z;} static inline V cross(V a,V b){return{a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x};}
static inline f sst(f a,f b,f x){x=(x-a)/(b-a);x=x<0?0:x>1?1:x;return x*x*(3-2*x);} static inline f mix(f a,f b,f t){return a+(b-a)*t;}
static inline uint32_t H(int x,int y,int z){uint32_t h=x*374761393u+y*668265263u+z*2147483647u*0+z*1274126177u;h=(h^(h>>13))*1274126177u;h^=h>>16;h*=2246822519u;return h^(h>>13);}
static inline f R01(int x,int y,int z){return (H(x,y,z)&0xffffff)/16777216.f;}
// value noise, periodic in y with period py
static inline f N(f x,f y,f z,int py,int seed){int ix=(int)floorf(x),iy=(int)floorf(y),iz=(int)floorf(z);f a=x-ix,b=y-iy,c=z-iz;a=a*a*a*(a*(a*6-15)+10);b=b*b*b*(b*(b*6-15)+10);c=c*c*(3-2*c);
 int y0=((iy%py)+py)%py,y1=(y0+1)%py;ix+=seed*57;iz+=seed*131;
 f p=mix(mix(R01(ix,y0,iz),R01(ix+1,y0,iz),a),mix(R01(ix,y1,iz),R01(ix+1,y1,iz),a),b),q=mix(mix(R01(ix,y0,iz+1),R01(ix+1,y0,iz+1),a),mix(R01(ix,y1,iz+1),R01(ix+1,y1,iz+1),a),b);return mix(p,q,c);}
static f fbm(f x,f y,f z,int py,int seed,int oct,f gx=2.03f){f s=0,a=.5,t=0;for(int i=0;i<oct;i++){s+=a*N(x,y,z,py,seed+i*7);t+=a;a*=.55f;x*=gx;y*=2;z*=2;py*=2;}return s/t;}
int main(int c,char**v){int W=atoi(v[1]),Hh=atoi(v[2]),spp=atoi(v[3]);f cxp=atof(v[4]),cyp=atof(v[5]),unit=atof(v[6]),elev=atof(v[7])*3.14159265f/180,roll=atof(v[8])*3.14159265f/180;
 // cxp,cyp: hole in the picture (0..1), unit: pixels of the shadow's radius / W
 std::vector<f> img(W*Hh*3),aux(W*Hh*4);
 const f D=34; V cam={0,D*sinf(elev),-D*cosf(elev)}; V fw=cam*(-1/D),right={1,0,0},up=cross(fw,right);
 const f bc=2.598f,scale=bc/(unit*W); // plane coordinates per pixel at the hole's distance
 f cr=cosf(roll),sr=sinf(roll);
 #pragma omp parallel for schedule(dynamic,4)
 for(int py=0;py<Hh;py++)for(int px=0;px<W;px++){f cr3[3]={0,0,0};f best=0;f bx[4]={0,0,0,0};
  for(int s=0;s<spp*spp;s++){f sx=px+((s%spp)+.5f)/spp,sy=py+((s/spp)+.5f)/spp;f dx=(sx-cxp*W)*scale,dy=-(sy-cyp*Hh)*scale;f X=dx*cr-dy*sr,Y=dx*sr+dy*cr; // roll
   V d=fw+right*(X/D)+up*(Y/D);d=d*(1/sqrtf(dot(d,d)));V p=cam;V h=cross(p,d);f h2=dot(h,h);f T=1;f col[3]={0,0,0};int cross_n=0;f lasty=p.y;bool in=false;
   f jit=R01(px,py,s+991);
   for(int i=0;i<900;i++){f r2=dot(p,p),r=sqrtf(r2);if(r<1.0f){in=true;break;}if(r>D*1.15f&&dot(p,d)>0)break;
    f rho=sqrtf(p.x*p.x+p.z*p.z);f th=.055f+.034f*max(0.f,rho-2.f);f ay=fabsf(p.y);
    f dt=min(.10f*r,.9f);if(rho<21&&rho>1.6f){f dist=max(0.f,ay-3.2f*th);dt=min(dt,max(.22f*th,.6f*dist+.05f*th));}dt=max(dt,.012f);if(i==0)dt*=jit;
    V a=p*(-1.5f*h2/(r2*r2*r));V dm=d+a*(dt*.5f);V pn=p+dm*dt;f rn2=dot(pn,pn),rn=sqrtf(rn2);V a2=pn*(-1.5f*h2/(rn2*rn2*rn));d=dm+a2*(dt*.5f);
    if((lasty>0)!=(pn.y>0)&&rho<22)cross_n++;lasty=pn.y;p=pn;
    if(ay<3.2f*th&&rho>1.9f&&rho<20&&T>.004f){f ph=atan2f(p.z,p.x);f u=ph/6.2831853f+.5f+.33f*logf(rho);f y=p.y/th;
      // churning: strongest near the feet
      f yy=y*.22f;
      f wa=fbm(rho*1.0f,u*15,yy,15,3,4)-.5f,wb=fbm(rho*1.2f+7,u*21,yy,21,5,4)-.5f;f R2=rho+wa*(.9f+.16f*rho),u2=u+wb*.06f;
      f clump=fbm(R2*.8f,u2*17,yy,17,11,5);
      // threads: three windings, so that they cross
      f lr=logf(rho);
      f t1=fbm(R2*3.4f,u2*26,yy,26,23,5,2.1f),t2=fbm(R2*6.5f+3,(u2+.22f*lr)*22,yy,22,29,5,2.1f),t3=fbm(R2*12.f+9,(u2-.20f*lr)*34,yy,34,37,4,2.1f);
      f r1=1-fabsf(2*t1-1)*2.6f,r2_=1-fabsf(2*t2-1)*2.6f,r3=1-fabsf(2*t3-1)*2.4f;r1=max(0.f,r1);r2_=max(0.f,r2_);r3=max(0.f,r3);
      f thread=.40f*r1*r1+.34f*r2_*r2_+.26f*r3*r3; // bright thin lines
      f dark=sst(.36f,.60f,.4f*t1+.35f*t2+.25f*t3);
      f fib=t1,ridge=r1,fine=t3;f t4=fbm(R2*27.f+5,(u2+.30f*lr)*30,yy,30,43,3,2.1f),t5=fbm(R2*24.f+2,(u2-.34f*lr)*27,yy,27,47,3,2.1f);f hair=max(0.f,1-fabsf(2*t4-1)*3.2f)*.5f+max(0.f,1-fabsf(2*t5-1)*3.2f)*.5f;
      f body=sst(2.1f,3.5f,rho)*expf(-max(0.f,rho-3.6f)/6.0f)*(1-sst(13.f,19.5f,rho));
      f rough=(clump-.5f)*1.5f+(t2-.5f)*.9f;f yd=y-rough*.55f;f vert=expf(-yd*yd*(.9f+2.6f*(1-clump)));
      f outer=sst(4.6f,11,rho);
      f holes=sst(.30f,.66f,clump*.6f+t1*.4f);
      f fluff=mix(.55f+.45f*holes,holes*(.25f+1.1f*thread),outer);
      f stroke=mix(dark,.25f*dark+.95f*thread,.35f+.55f*outer);
      stroke*=.62f+.95f*hair;f dens=body*vert*fluff*(.28f+1.0f*stroke);
      // colours by distance: teal, cream white, grey violet, rust
      f k1=sst(2.2f,3.6f,rho),k2=sst(4.6f,8.2f,rho+(clump-.5f)*3),k3=sst(7.5f,13.f,rho+(ridge-.5f)*4);
      f cR=mix(.16f,.93f,k1),cG=mix(.55f,1.0f,k1),cB=mix(.78f,1.02f,k1);cR=mix(cR,.52f,k2);cG=mix(cG,.56f,k2);cB=mix(cB,.70f,k2);cR=mix(cR,.40f,k3);cG=mix(cG,.31f,k3);cB=mix(cB,.37f,k3);
      // the near side in front: dust, less light of its own
      f nearS=sst(1.0f,6.f,-p.z)*(cross_n<=1?1:0);f dusty=nearS*sst(3.4f,6.8f,rho+(clump-.5f)*2.4f);
      cR=mix(cR,.62f,dusty);cG=mix(cG,.23f,dusty);cB=mix(cB,.17f,dusty);
      f e=(EM*expf(-(rho-3.f)/2.7f)+.62f)*(1-.45f*dusty);e*=(.16f+1.15f*stroke*stroke+.25f*thread);
      if(dusty>.01f){f d1=fbm(R2*2.2f,(u2+.10f*lr)*20,y*.5f,20,71,5,2.1f),d2=fbm(R2*5.f,(u2-.12f*lr)*30,y*.6f,30,79,4,2.1f);f dt_=sst(.34f,.70f,d1*.6f+d2*.4f);f thin=expf(-max(0.f,rho-6.f)/3.6f);dens*=mix(1.f,(.10f+1.5f*dt_*dt_)*thin,dusty);}
      f beam=1-.22f*p.x/rho;f ord=cross_n>=2?.42f:1;e*=beam*ord;
      f kap=(1.0f+2.2f*dusty+.5f*outer)*(1.5f-1.0f*stroke);
      f dl=dt/ (th*5.2f)*mix(1.f,1.6f,k1);f w=T*dens*e*dl*2.1f;col[0]+=w*cR;col[1]+=w*cG;col[2]+=w*cB;
      if(w>best){best=w;bx[0]=rho;bx[1]=p.x;bx[2]=p.z;bx[3]=(f)cross_n;}
      T*=expf(-kap*dens*dl*1.35f);} }
   if(in){col[0]+=T*.006f;col[1]+=T*.016f;col[2]+=T*.05f;}
   for(int k=0;k<3;k++)cr3[k]+=col[k];
   aux[(py*W+px)*4]=0;}
  for(int k=0;k<3;k++)img[(py*W+px)*3+k]=cr3[k]/(spp*spp);for(int k=0;k<4;k++)aux[(py*W+px)*4+k]=bx[k];}
 FILE*o=fopen(v[9],"wb");fwrite(img.data(),4,img.size(),o);fclose(o);o=fopen(v[10],"wb");fwrite(aux.data(),4,aux.size(),o);fclose(o);}
