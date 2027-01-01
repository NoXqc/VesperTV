# Copyright (C) 2026 VesperTV contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# The Hero theme's four grounds (assets/heroes): run it here with a name
# (ink, armour, thunder, rage) and copy the .jpg it writes. No picture of
# anybody's goes in: everything is computed.
# The four grounds, each one still picture painted once.
import numpy as np, sys
from scipy.ndimage import gaussian_filter as gf, zoom
from PIL import Image
W,H=1920,1080
yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
sm=lambda a,b,v:(lambda t:t*t*(3-2*t))(np.clip((v-a)/(b-a),0,1))
def fbm(seed,base,oct=6,gain=.5,ax=1.):
    r=np.random.default_rng(seed); o=np.zeros((H,W),np.float32); a=1;s=0
    for i in range(oct):
        n=max(2,int(base*2**i)); g=r.random((int(n*H/W*ax)+4,n+4)).astype(np.float32)
        z=zoom(g,(H/(g.shape[0]-3),W/(g.shape[1]-3)),order=3)[:H,:W]; o+=a*z; s+=a; a*=gain
    return o/s
def warp(f,dx,dy):
    from scipy.ndimage import map_coordinates
    return map_coordinates(f,[np.clip(yy+dy,0,H-1),np.clip(xx+dx,0,W-1)],order=1)
def bloom(img,ks):
    b=np.zeros_like(img); q=img[::4,::4]
    for s,k in ks:
        g=np.stack([gf(q[...,i],s/4) for i in range(3)],-1); b+=zoom(g,(4,4,1),order=1)[:H,:W]*k
    return img+b
def save(n,img,ex=1.):
    img=1-np.exp(-np.clip(img,0,None)*ex); img+=np.random.default_rng(1).normal(0,.003,img.shape)
    Image.fromarray((np.clip(img,0,1)**(1/1.1)*255).astype(np.uint8)).save(f'{n}.png')
    Image.open(f'{n}.png').save(f'{n}.jpg',quality=90,subsampling=0)
C=lambda *a:np.array(a,np.float32)

def web(cx,cy,R,a0,a1,n,rings,seed,wd=1.5):
    from PIL import ImageDraw
    r=np.random.default_rng(seed); im=Image.new('L',(W*2,H*2),0); D=ImageDraw.Draw(im); full=abs(a1-a0)>6.2
    A=[a0+(a1-a0)*(i+(r.normal(0,.16) if 0<i<n or full else 0))/n for i in range(n if full else n+1)]
    L=[R*r.uniform(.80,1.12) for _ in A]; P=lambda a,q:np.array([cx+np.cos(a)*q,cy+np.sin(a)*q])*2
    for a,l in zip(A,L): D.line([tuple(P(a,l*k/24)+np.array([0,1])*np.sin(np.pi*k/24)*l*.02) for k in range(25)],fill=255,width=int(round(wd*2)))
    m=len(A)
    for j in range(1,rings+1):
        q=(j/rings)**1.25*.96
        for i in range(m if full else m-1):
            b=(i+1)%m; u=P(A[i],L[i]*q*(1+r.normal(0,.012))); v=P(A[b],L[b]*q*(1+r.normal(0,.012)))
            if r.random()<.035: continue
            c=(u+v)/2; o=np.array([cx,cy])*2; c=c+(o-c)*.17
            D.line([tuple((1-t)**2*u+2*t*(1-t)*c+t*t*v) for t in np.linspace(0,1,11)],fill=200,width=int(round(wd*1.5)))
    return np.asarray(im.resize((W,H),Image.BOX),np.float32)/255

def ink():
    w,h=W//2,H//2; P=np.zeros((h,w),np.float32); r=np.random.default_rng(41)
    def blob(x,y,rad,k=.5):
        R=rad*2.0; x0,x1=int(max(0,x-R)),int(min(w,x+R+1)); y0,y1=int(max(0,y-R)),int(min(h,y+R+1))
        if x0>=x1 or y0>=y1: return
        Y,X=np.mgrid[y0:y1,x0:x1]; P[y0:y1,x0:x1]+=k*np.clip(1-((X-x)**2+(Y-y)**2)/R**2,0,1)**2
    def tendril(x,y,a,L,rad,depth=0):
        s=0;c=r.normal(0,.006)
        while s<L:
            k=s/L; q=rad*((1-k)**1.15)+.9+rad*.18*np.sin(s*.07+x)*(1-k); st=max(.8,q*.30); blob(x,y,max(q,1.3),.27)
            c=c*.96+r.normal(0,.0022)*(1+depth*.7); a+=c*st; x+=np.cos(a)*st; y+=np.sin(a)*st; s+=st
            if depth<3 and s>20 and r.random()<.0065*st**.7: tendril(x,y,a+r.choice([-1,1])*r.uniform(.3,.9),L*(1-k)*r.uniform(.35,.75),q*.6,depth+1)
        blob(x,y,1.7+rad*.10,1.)
    for i in range(12): blob(w+16,h*(i+.5)/12,r.uniform(40,74),.9)
    for i in range(15): tendril(w-r.uniform(0,30),h*(i+.5+r.normal(0,.25))/15,np.pi+r.normal(0,.30)+(.5-(i/15))*-.5,r.uniform(130,400),r.uniform(12,30))
    for i in range(7): tendril(w*r.uniform(.66,1.),-6,np.pi/2+r.uniform(-.1,.7),r.uniform(80,210),r.uniform(9,20))
    for i in range(9): tendril(-6,h*r.uniform(.60,1.05),r.normal(-.15,.35),r.uniform(60,190),r.uniform(8,19))
    for i in range(4): tendril(w*r.uniform(.0,.30),h+6,-np.pi/2+r.normal(.1,.4),r.uniform(50,130),r.uniform(7,15))
    P=gf(zoom(gf(P,1.1),2,order=3)[:H,:W],1.6); T=.24
    gy,gx=np.gradient(P); m=np.clip((P-T)/(np.hypot(gx,gy)+2e-3)+.5,0,1)
    Q=np.clip(P-T,0,None); f=fbm(6,4,4,.45); f=1-np.abs(f*2-1)*1.6
    hh=40*(1-np.exp(-Q*.80))**.62+46*f*np.clip(Q/2.,0,1); hh=gf(hh,2.4)
    hy,hx=np.gradient(hh); n=np.sqrt(hx*hx+hy*hy+.62); nx,ny,nz=-hx/n,-hy/n,.787/n
    box=lambda a,b,s,t=None:np.exp(-((nx-a)/s)**2-((ny-b)/(t or s))**2)
    spec=box(-.40,-.52,.17,.13)*1.7+box(.46,-.46,.11,.20)*1.0+box(.0,-.86,.6,.10)*.9+box(.66,.30,.12,.22)*.45+box(-.72,.25,.10,.25)*.30
    rim=np.clip(1-nz,0,1)**2.2; x=xx/W
    v=.35+.65*sm(.45,.95,x)
    back=C(.058,.060,.082)*(.30+1.9*np.exp(-(((x-.72)/.34)**2+((yy/H-.26)/.40)**2)))[...,None]*(.55+.8*fbm(3,3,5))[...,None]
    sh=np.roll(np.roll(m,16,0),-8,1); sh[:16]=0; sh=gf(sh,14); back=back*(1-.70*sh)[...,None]
    f2=.45+.75*fbm(17,5,4)
    w1=web(1590,300,760,0,2*np.pi,17,15,4,1.5)*np.exp(-(np.hypot(xx-1590,yy-300)/470)**2.2)
    w2=web(-6,-6,350,0,np.pi/2,6,8,9,1.4)*np.exp(-(np.hypot(xx,yy)/330)**3)*.85
    w3=web(-4,560,330,-1.15,1.25,8,9,3,1.3)*np.exp(-(np.hypot(xx,yy-560)/280)**2.6)*.60
    wb=np.clip(w1+w2+w3,0,1)*f2; ws=gf(np.roll(np.roll(wb,9,0),-5,1),3); back=back*(1-.55*np.clip(ws*2,0,1))[...,None]
    back=back+wb[...,None]*C(.62,.66,.80)*.80
    body=C(.003,.003,.005)+(spec*v)[...,None]*C(.92,.95,1.0)*1.5+(rim*v)[...,None]*C(.13,.14,.24)
    img=back*(1-m)[...,None]+body*m[...,None]; img=bloom(img,((4,.12),(22,.12)))
    img*=(1-.60*sm(.46,.92,yy/H))[...,None]; save('ink',img,1.5)

def armour():
    img=np.zeros((H,W,3),np.float32)+C(.006,.004,.005); glow=np.zeros((H,W),np.float32)
    grain=gf(np.random.default_rng(5).normal(0,1,(H,W)).astype(np.float32),(.5,14)); grain/=grain.std()
    big=fbm(8,2,4)
    def env(t,k):
        t=t%1.; return .16+.9*np.exp(-((t-.30)/.075)**2)+.42*np.exp(-((t-.55)/.16)**2)+k*np.exp(-((t-.335)/.016)**2)
    MAT=dict(red=(C(.40,.012,.018),C(1.,.34,.25)),deep=(C(.15,.006,.010),C(.75,.14,.12)),gold=(C(.66,.36,.065),C(1.,.86,.52)),iron=(C(.055,.055,.065),C(.55,.6,.7)))
    def plate(pts,mat,bev=9,ang=.6,sc=760,ph=0.,rad=16,lit=0,gap=5):
        p=np.array(pts,np.float32); c=p.mean(0); n=len(p)
        x0,x1=int(max(0,p[:,0].min()-8)),int(min(W,p[:,0].max()+8)); y0,y1=int(max(0,p[:,1].min()-8)),int(min(H,p[:,1].max()+8))
        if x0>=x1 or y0>=y1: return
        X,Y=xx[y0:y1,x0:x1],yy[y0:y1,x0:x1]; ds=[];ns=[]
        for i in range(n):
            a,b=p[i],p[(i+1)%n]; e=(b-a)/np.hypot(*(b-a)); q=np.array([e[1],-e[0]]);
            if np.dot(c-a,q)>0:q=-q
            ds.append((X-a[0])*q[0]+(Y-a[1])*q[1]); ns.append(q)
        D=np.stack(ds); k=1/rad*3.2; M=D.max(0); E=np.exp(np.clip((D-M)*k,-40,0)); d=M+np.log(E.sum(0))/k; wt=E/E.sum(0)
        nx=(wt*np.array([q[0] for q in ns])[:,None,None]).sum(0); ny=(wt*np.array([q[1] for q in ns])[:,None,None]).sum(0)
        s=img[y0:y1,x0:x1]
        sh=np.clip(1-(d-gap)/22,0,1)*(d>gap-1); s*=(1-.7*sh)[...,None]
        inside=-(d+gap); a=np.clip(inside+.5,0,1); bv=np.clip(1-inside/bev,0,1)*(inside>0)
        t=((X*np.cos(ang)+Y*np.sin(ang))/sc+ph+big[y0:y1,x0:x1]*.35)
        base,hi=MAT[mat]; e=env(t,.55)
        lamb=(-nx*.55-ny*.83)
        L=e*(1-bv*.55)+np.clip(lamb,0,1)*bv*1.5+.03*grain[y0:y1,x0:x1]*e
        L*=1-.72*np.clip(-lamb,0,1)*bv
        sp=np.clip(L-.62,0,None)
        col=base*np.clip(L,0,None)[...,None]*1.15+hi*(sp**1.5)[...,None]*.55
        s[...]=s*(1-a)[...,None]+col*a[...,None]
        if lit: glow[y0:y1,x0:x1]+=np.exp(-(np.clip(np.abs(d+1),0,99)/2.0)**2)*lit*np.clip((X-lit*0-900)/500,.0,1)
    # under-layer
    plate([(820,-60),(2000,-60),(2000,1140),(1120,1140)],'iron',14,1.2,900,.2,10)
    # long left sweep of the chest, deep red, mostly in the dark
    plate([(-40,-40),(860,-40),(1010,250),(930,520),(-40,430)],'deep',16,.35,1500,.62,26)
    plate([(-40,446),(926,536),(1060,760),(980,1120),(-40,1120)],'deep',16,.5,1500,.72,26)
    # middle: gold spine
    plate([(884,-40),(1000,-40),(1086,190),(1024,250)],'gold',9,1.3,620,.10,14)
    plate([(1030,266),(1092,206),(1150,372),(1014,520),(948,520)],'gold',9,1.1,620,.30,14)
    plate([(950,536),(1016,536),(1134,724),(1078,756)],'gold',9,1.3,620,.05,14)
    # right: big red plates
    plate([(1018,-40),(1500,-40),(1420,210),(1106,190)],'red',15,.9,820,.05,24,1)
    plate([(1516,-40),(1980,-40),(1980,170),(1640,300),(1436,214)],'red',15,.55,900,.42,24)
    plate([(1108,206),(1420,226),(1560,330),(1470,470),(1164,376)],'red',15,1.0,760,.55,24,1)
    plate([(1654,312),(1980,186),(1980,520),(1760,560),(1572,430)],'red',15,.7,820,.80,24,1)
    plate([(1572,340),(1640,312),(1562,426),(1490,470)],'gold',7,.9,420,.25,9)
    plate([(1160,392),(1462,486),(1420,700),(1148,716),(1030,528)],'red',15,.85,860,.18,24)
    plate([(1478,484),(1562,444),(1752,574),(1700,760),(1436,706)],'red',15,1.1,900,.66,24,1)
    plate([(1770,574),(1980,536),(1980,900),(1716,770)],'gold',11,.8,700,.52,18)
    plate([(1140,732),(1424,716),(1690,772),(1600,1120),(996,1120)],'red',15,.75,900,.36,24)
    plate([(1706,786),(1980,914),(1980,1120),(1618,1120)],'red',15,.9,860,.12,24)
    # vents
    for i in range(5): plate([(1236+i*34,604),(1254+i*34,604),(1240+i*34,664),(1222+i*34,664)],'iron',4,1.2,200,.1*i,5,0,1)
    L=C(.62,.93,1.0); img+=np.clip(glow,0,1.6)[...,None]*L*1.5
    f=.10+.90*sm(.36,.80,xx/W+.10*(1-yy/H)); img*=f[...,None]*(1-.55*sm(.42,.95,yy/H))[...,None]*.80
    img=bloom(img,((6,.30),(30,.34),(110,.22))); save('armour',img,1.35)

def bolt(r,a,b,jag,out,w=1.,depth=0):
    p=[np.array(a,float),np.array(b,float)]
    for _ in range(7):
        q=[p[0]]
        for u,v in zip(p[:-1],p[1:]):
            d=v-u; q+= [(u+v)/2+np.array([-d[1],d[0]])*r.normal(0,jag),v]
        p=q
    out.append((p,w))
    if depth<3:
        for i in range(r.integers(3,6)):
            k=r.integers(len(p)//8,len(p)*3//4); d=np.array(b,float)-np.array(a,float); L=np.hypot(*d)*r.uniform(.18,.42); an=np.arctan2(d[1],d[0])+r.choice([-1,1])*r.uniform(.35,.9)
            bolt(r,p[k],p[k]+L*np.array([np.cos(an),np.sin(an)]),jag,out,w*.5,depth+1)

def thunder():
    from PIL import ImageDraw
    r=np.random.default_rng(12)
    a,b=fbm(1,3,5),fbm(2,3,5); f=fbm(4,3.2,7,.55); f=warp(f,(a-.5)*420,(b-.5)*300); f=warp(f,(b-.5)*180,(a-.5)*160)
    g=fbm(9,5,6,.55); g=warp(g,(a-.5)*300,(b-.5)*260)
    d=np.clip((f*.7+g*.3-.36)/.30,0,1)
    gy,gx=np.gradient(gf(d,2.2)); lit=np.clip(.5+(-gx*.35-gy*1.0)*46,0,1.6)
    y=yy/H; x=xx/W
    img=(C(.020,.034,.058)*(.5+1.2*(1-y))[...,None])*(.35+.9*d*lit)[...,None]*1.7
    img+=C(.10,.13,.17)*(d*lit*np.exp(-((y-.12)/.35)**2))[...,None]*.55
    # low red under the storm
    img+=C(.42,.030,.045)*(np.exp(-((y-.47)/.085)**2)*sm(.30,.95,x)*(.30+.9*d*lit))[...,None]*.62
    B=[]; bolt(r,(1585,-20),(1430,500),.075,B); bolt(r,(1775,40),(1850,470),.07,B,.62)
    ln=Image.new('F',(W,H),0.); S=[]
    lay=np.zeros((H,W),np.float32)
    for p,w in B:
        im=Image.new('L',(W*2,H*2),0); ImageDraw.Draw(im).line([tuple(q*2) for q in p],fill=255,width=max(1,int(round(6*w))),joint='curve')
        lay+=np.asarray(im.resize((W,H),Image.BOX),np.float32)/255*(.45+.55*w)
    lay=np.clip(lay,0,1.3)
    near=gf(lay[::4,::4],22); near=zoom(near/near.max(),4,order=1)[:H,:W]; wide=gf(lay[::4,::4],70); wide=zoom(wide/wide.max(),4,order=1)[:H,:W]
    img+=C(.30,.52,.95)*(near*(.12+1.0*d*lit))[...,None]*1.0+C(.16,.30,.60)*(wide*(.08+.95*d*lit))[...,None]*.95
    L=lay[...,None]*C(.80,.92,1.)*3.2; L=bloom(L,((3,.55),(10,.38),(34,.22)))
    img+=L
    # rain
    n=r.random((H//2,W)).astype(np.float32); n=(n>.9988)*1.; n=np.repeat(n,2,0); k=np.zeros((60,1)); rain=gf(n,(15,.5)); rain=warp(rain,(yy-H/2)*.16,0*yy)
    img+=C(.5,.65,.9)*np.clip(rain*7,0,.10)[...,None]*(.25+wide)[...,None]
    img*=(1-.70*sm(.46,.98,y))[...,None]*(1-.45*(1-sm(.0,.55,x)))[...,None]
    save('thunder',img,1.55)

def rage():
    # a slab of dark rock, hit once: broken plates round the blow, green light coming up between them
    from scipy.spatial import cKDTree
    r=np.random.default_rng(14); CX,CY=1570.,285.
    w1,w2=fbm(41,7,5,.55)-.5,fbm(42,7,5,.55)-.5
    X=xx+w1*78; Y=yy+w2*78
    P=[]; R=0; ring=[(46,7),(112,11),(212,15),(372,19),(640,21),(1040,23),(1600,24)]
    for i,(q,n) in enumerate(ring):
        o=r.uniform(0,6.28)
        for k in range(n):
            A=o+2*np.pi*(k+r.normal(0,.23))/n; Q=q*(1+r.normal(0,.15)); P.append((CX+np.cos(A)*Q*1.12,CY+np.sin(A)*Q))
    P=np.array([(CX+6,CY-4)]+P,np.float32); d,ix=cKDTree(P).query(np.stack([X.ravel(),Y.ravel()],1),k=3,workers=-1)
    i0,i1=ix[:,0].reshape(H,W),ix[:,1].reshape(H,W); p0,p1=P[i0],P[i1]
    D=np.hypot(*(p1-p0).transpose(2,0,1)); e=((d[:,1]**2-d[:,0]**2).reshape(H,W)/(2*D)).astype(np.float32)      # px to the crack
    Rr=np.hypot((xx-CX)/1.12,yy-CY); Rc=np.hypot((P[:,0]-CX)/1.12,P[:,1]-CY)
    near=np.exp(-Rr/520.); nc=np.exp(-Rc/430.)
    wd=(1.1+9*np.exp(-Rr/190.)+3.2*np.exp(-Rr/600.))*(.55+.9*fbm(43,9,3))
    # every plate leans its own way
    an=r.uniform(0,6.28,len(P)); k=(.10+.62*nc)*r.uniform(.5,1.2,len(P)); lift=r.uniform(-1,1,len(P))*30*nc
    px,py=xx-P[i0][...,0],yy-P[i0][...,1]
    out=np.arctan2(P[:,1]-CY,P[:,0]-CX); lx=np.cos(out)*.42*nc+np.cos(an)*k*.5; ly=np.sin(out)*.42*nc+np.sin(an)*k*.5
    base=lx[i0]*px+ly[i0]*py+lift[i0]
    rock=fbm(44,14,7,.62); big=fbm(45,4,4); grit=np.random.default_rng(3).normal(0,1,(H,W)).astype(np.float32); grit=gf(grit,.8)
    bev=np.clip((e-wd)/(9+10*near),0,1)**.6
    hh=base+rock*46+big*60+grit*.35+bev*(12+12*near)
    gy,gx=np.gradient(gf(hh,.8)); n=np.sqrt(gx*gx+gy*gy+.85); nx,ny,nz=-gx/n,-gy/n,.92/n
    lam=np.clip(-nx*.52-ny*.60+nz*.52,0,1); sp=np.clip(-nx*.42-ny*.56+nz*.71,0,1)**18
    v=np.clip((xx/W-.02)/.85,0,1)
    st=C(.092,.128,.082)*(.45+1.05*rock)[...,None]+C(.050,.020,.085)*(1-big)[...,None]
    img=st*(.07+1.9*lam**1.7)[...,None]+C(.55,.75,.45)*(sp*.055*(.4+rock))[...,None]
    # purple light low on the other side
    img+=C(.36,.10,.78)*(np.clip(nx*.62+ny*.40+nz*.04,0,1)**1.4*(.12+.75*sm(.35,1.,xx/W)))[...,None]*.95
    # light from the cracks: on the walls, on the edges, in the air
    c=np.clip((wd-e)/2.2+.5,0,1); pw=(.95*np.exp(-(Rr/215.)**1.25)+.10*np.exp(-Rr/420.))*(.30+1.3*fbm(46,5,3))
    img*=(1-c)[...,None]
    hot=np.clip(1-e/np.maximum(wd,1.),0,1)
    img+=c[...,None]*(C(.12,.62,.03)*(pw*1.5)[...,None]+C(.85,1.,.45)*(pw*2.5*hot**1.4)[...,None])
    img+=C(.16,.70,.05)*(np.exp(-np.clip(e-wd,0,None)/(5+13*near))*pw*(1-c)*(.35+1.1*np.clip(nz,0,1)*(1-.5*lam)))[...,None]*.75
    blow=np.exp(-(Rr/70.)**1.6); img+=C(.62,1.,.26)*(blow*c)[...,None]*.8
    # dust in the light, and splinters
    img+=C(.10,.42,.04)*(np.exp(-Rr/260.)*(.25+.9*fbm(47,4,5)))[...,None]*.13
    img=bloom(img,((7,.16),(28,.16),(110,.12)))
    img*=(.34+.66*sm(.20,.62,xx/W))[...,None]*(1-.66*sm(.42,.92,yy/H))[...,None]
    save('rage',img,1.6)
if __name__=='__main__': globals()[sys.argv[1]]()
