"""rows.png: between which of the fifty rows each pixel of the X turns from dark to lit (grey: the first, alpha: the
last), from the renders at every second percent. A pixel of a row turns at once, one in the glow bit by bit."""
import sys, numpy as np
from concurrent.futures import ThreadPoolExecutor
from PIL import Image, ImageFilter
A=sys.argv[1]; L=lambda n: np.asarray(Image.open(f'{A}/{n}.png').convert('L'),np.int16)
off,on=L('offline'),L('doneoff'); diff=np.maximum(on-off,1)
lo=np.full(off.shape,50,np.uint8); hi=lo.copy(); flo=np.zeros(off.shape,bool); fhi=flo.copy()
soft=lambda a,r: np.asarray(Image.fromarray(a.clip(0,255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(r)),np.int16)
glow=(diff<60)                                  # beside the X: smooth away the grain first
def level(n):
    p=L(f'l{2*n:03}'); return p, soft(p,4)
soff,son=soft(off,4),soft(on,4); sd=np.maximum(son-soff,1)
with ThreadPoolExecutor(6) as pool:
    for n,(p,s) in enumerate(pool.map(level,range(1,50)),1):
        x=np.where(glow,(s-soff)/sd,(p-off)/diff)
        a=(x>=np.where(glow,.08,.5))&~flo; lo[a]=n; flo|=a
        b=(x>=np.where(glow,.92,.5))&~fhi; hi[b]=n; fhi|=b
hi=np.maximum(lo,hi)
def tidy(m):
    im=Image.fromarray(m); hard=np.asarray(im.filter(ImageFilter.MedianFilter(3))); g=np.asarray(im.filter(ImageFilter.MedianFilter(9)).filter(ImageFilter.GaussianBlur(10)))
    return np.where(glow,g,hard)
lo,hi=tidy(lo),tidy(hi); hi=np.maximum(lo,hi)
none=np.asarray(Image.fromarray((np.abs(on-off)<1).astype(np.uint8)*255).filter(ImageFilter.MinFilter(3)))>0
lo[none]=0; hi[none]=0
Image.merge('LA',[Image.fromarray(lo),Image.fromarray(hi)]).save(sys.argv[2],optimize=True)
for n in (7,32,45):
    real=L(f'l{2*n:03}'); k=np.clip((n-lo.astype(float)+1)/(hi.astype(float)-lo+1),0,1); mine=off+(on-off)*k; e=np.abs(real-mine)
    print(n,'mean error',round(float(e.mean()),3),'over 24:',int((e>24).sum()))
