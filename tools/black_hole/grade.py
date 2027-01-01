import numpy as np,cv2,sys
W,H=2040,1148;im=np.fromfile('final.f32',np.float32).reshape(H,W,3)
s=W/1920
b=sum(k*cv2.GaussianBlur(im,(0,0),r*s) for k,r in ((.10,5),(.09,22),(.09,80)))
x=1-np.exp(-(im*.95+b)*1.7);x=np.clip(x,0,1)**(1/1.55);g=x.mean(2,keepdims=True);x=np.clip(g+(x-g)*1.15,0,1)
# deep blue haze and a little far cloud, so that nothing is plain black
rng=np.random.default_rng(5);n=np.zeros((H,W),np.float32)
for k,a in ((3,1),(6,.6),(12,.35),(24,.2)):
    n+=a*cv2.resize(rng.random((k*2,k*3)).astype(np.float32),(W,H),interpolation=cv2.INTER_CUBIC)
n=(n-n.min())/(n.max()-n.min());y,xx=np.mgrid[0:H,0:W].astype(np.float32);d=np.hypot((xx-.768*W)/W,(y-.43*H)/H*.8)
h=np.exp(-d*2.3)[...,None]*np.array([.030,.062,.135],np.float32)+(np.clip(n-.42,0,1)**1.4)[...,None]*np.array([.085,.075,.15],np.float32)
hole=np.hypot(xx-.76824*W,y-.4294*H)<.0979*W*.985
h[hole]*=.0
x=1-(1-x)*(1-h)
cv2.imwrite('final.png',np.clip(x[...,::-1]*255+rng.random((H,W,1))-.5,0,255).astype(np.uint8))
