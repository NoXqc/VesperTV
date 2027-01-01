import numpy as np,cv2,struct,sys
from scipy.interpolate import LinearNDInterpolator,CubicSpline
W,H=2040,1148; cx,cy,u=.76824*W,.4294*H,.0979*W; el=np.radians(6.2); ro=np.radians(-4.5); bc=1.5*3**.5; px=u/bc; D=34
def sweep(b,r,out):
    h=.02;g=1/r;U=0.;v=1/b;ph=0.;passed=False;f=lambda x:-x+1.5*x*x
    while ph<7.5:
        k1u,k1v=v,f(U);k2u,k2v=v+h/2*k1v,f(U+h/2*k1u);k3u,k3v=v+h/2*k2v,f(U+h/2*k2u);k4u,k4v=v+h*k3v,f(U+h*k3u)
        nu=U+h/6*(k1u+2*k2u+2*k3u+k4u);nv=v+h/6*(k1v+2*k2v+2*k3v+k4v)
        if not out and U<g<=nu:return ph+h*(g-U)/(nu-U)
        if v>0>=nv:passed=True
        if out and passed and U>=g>nu:return ph+h*(U-g)/(U-nu)
        if nu>1.2:return None
        U,v,ph=nu,nv,ph+h
def bend(r):
    top=r/np.sqrt(1-1/r);A=[0.];B=[0.];n=24
    for k in range(1,n):
        b=top*(1-(1-k/n)**2);a=sweep(b,r,False)
        if a:A.append(a);B.append(b)
    for k in range(1,2*n+1):
        f=k/(2*n);b=bc+(top-bc)*(1-f*f)**3+1e-5;a=sweep(b,r,True)
        if a is None or a<=A[-1]:continue
        A.append(a);B.append(b)
        if a>6.5:break
    return np.array(A),np.array(B)
R=2.05+(19-2.05)*np.linspace(0,1,26)**1.4; T=np.linspace(0,2*np.pi,241)[:-1]
def place(r,tab,th,second):
    x=r*np.sin(th);y=-r*np.cos(th)*np.sin(el);l=np.hypot(x,y)+1e-9;psi=np.arccos(np.clip(np.cos(el)*np.cos(th),-1,1))
    b=np.interp(2*np.pi-psi if second else psi,*tab)
    if second:b=-b
    else:b=b*D/(D-np.maximum(0,r*np.cos(th))*.95)
    X,Y=x/l*b,y/l*b
    dx=X*np.cos(ro)+Y*np.sin(ro);dy=-X*np.sin(ro)+Y*np.cos(ro)
    return np.stack([cx+dx*px,cy-dy*px],-1)
pts=[[],[]];val=[[],[]]
for r in R:
    tab=bend(r);w=2*np.pi/72*(3.4/r)**1.5*np.clip((r-2.0)/.5,0,1)
    for s in (0,1):
        p=place(r,tab,T,s);q=place(r,tab,T+w*.25,s);v=(q-p)/.25
        d=np.clip(r*np.cos(T)/11,-1,1) if not s else np.full(len(T),-.55)
        pts[s].append(p);val[s].append(np.column_stack([v,d]))
# nothing moves inside the hole, over the band
rng=np.random.default_rng(1);a=rng.uniform(-2.45,2.45,(2600,2));a=a[(np.hypot(*a.T)<2.42)&(a[:,1]>-.12)]
dx=a[:,0]*np.cos(ro)+a[:,1]*np.sin(ro);dy=-a[:,0]*np.sin(ro)+a[:,1]*np.cos(ro)
pts[0].append(np.column_stack([cx+dx*px,cy-dy*px]));val[0].append(np.zeros((len(a),3)))
C,Rw=171,97;gx=np.linspace(0,W,C);gy=np.linspace(0,H,Rw);G=np.stack(np.meshgrid(gx,gy),-1)
F=[]
for s in (0,1):
    f=LinearNDInterpolator(np.concatenate(pts[s]),np.concatenate(val[s]),fill_value=0)(G.reshape(-1,2)).reshape(Rw,C,3);F.append(np.nan_to_num(f))
aux=np.fromfile('final.aux',np.float32).reshape(H,W,4)
im=cv2.imread('final.png').astype(np.float32);lum=im.max(2)
yy,xx=np.mgrid[0:H,0:W].astype(np.float32);band=cy+(cx-xx)*np.tan(np.radians(4.5))
rr=np.hypot(xx-cx,yy-cy)/u;ss=lambda a,b,v:(lambda t:t*t*(3-2*t))(np.clip((v-a)/(b-a),0,1))
q=(yy-band)/u
under=ss(.20,.30,q);above=1-ss(-.10,.0,q);off_=np.maximum(under,above)
mf=under*(1-ss(1.85,2.25,rr))
rim=1-off_*(1-ss(1.05,1.12,rr))  # the dark and the bright line round it stay put
m=cv2.resize(mf,(C,Rw),interpolation=cv2.INTER_AREA)[...,None];rim=cv2.resize(rim,(C,Rw),interpolation=cv2.INTER_AREA)[...,None]
f=F[0]*(1-m)+F[1]*m;f[...,:2]*=rim
sp=np.hypot(f[...,0],f[...,1]);print('speed px/s: max',sp.max().round(1),'median of gas',np.median(sp[sp>1]).round(1))
f[...,:2]*=np.minimum(1,34/np.maximum(sp,1e-6))[...,None]
for k in range(3):f[...,k]=cv2.GaussianBlur(f[...,k].astype(np.float32),(0,0),.5)
fl=f[...,:2].astype(np.float32)
def vel(p):
    a=(p[...,0]/W*(C-1)).astype(np.float32);b=(p[...,1]/H*(Rw-1)).astype(np.float32)
    return cv2.remap(fl,a,b,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
K=9;half=4.0;keys=[None]*K;keys[4]=G.copy()
for sgn in (1,-1):
    p=G.copy()
    for k in range(1,5):
        for _ in range(8):
            h=half/4/8*sgn;v1=vel(p);v2=vel(p-v1*h/2);p=p-v2*h
        keys[4+sgn*k]=p.copy()
off=np.stack(keys,2)-G[:,:,None]
print('furthest look-up',np.abs(off).max().round(1),'px')
# stars where no gas is
soft=cv2.GaussianBlur(lum,(0,0),6);st=[]
while len(st)<230:
    x,y=rng.uniform(0,W),rng.uniform(0,H)
    if soft[int(y),int(x)]<30 and np.hypot(x-cx,y-cy)>u*1.7:st.append((x,y,rng.random()**3,rng.random()))
with open('hole.bin','wb') as o:
    o.write(struct.pack('<6i',W,H,C,Rw,K,len(st)));o.write((off*16).round().astype('<i2').tobytes());o.write((f[...,2]*127).round().astype('i1').tobytes());o.write(np.array(st,'<f4').tobytes())
import os;print('field',os.path.getsize('hole.bin')//1024,'KB')
