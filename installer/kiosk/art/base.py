"""The two base systems on Astra's stage. Front faces are the official logos: exact outline and colours, parallel to
the picture (a shift lens), so nothing is distorted. Only the metal body behind them, light and floor are added.
./render.sh THREADS OUT base.py x.py mark.svg arch-linux.svg -- reed 0 front 960 24 NAME nix|arch|none"""
import sys; from pathlib import Path
ARGS=sys.argv[sys.argv.index('--')+1:]; ON=ARGS[6]
src=Path('x.py').read_text(); exec(src[:src.index("lights={(red,on)")])       # Astra's tools, metals and renderer settings
_delta=delta
def delta(p):                                                                    # keep needle-sharp corners from flying off
    d=_delta(p); n=np.linalg.norm(d,axis=1,keepdims=True); return d*np.minimum(1,2.2/n)
lin=lambda h:np.array([(c/12.92 if c<=.04045 else ((c+.055)/1.055)**2.4) for c in (int(h[i:i+2],16)/255 for i in (1,3,5))])
area=lambda p:np.sum(p[:,0]*np.roll(p[:,1],-1)-np.roll(p[:,0],-1)*p[:,1])
SIGN=np.sign(area(whitepath)); orient=lambda p:p if np.sign(area(p))==SIGN else p[::-1]
K=120/1280; SIZE,FOOT=210,410; H=SIZE*K; X=lambda css:(css-518)*K
# NixOS: one lambda, six times, in the file's own two gradients
lam=np.cumsum([(309.54892,-710.38827),(122.19683,211.67512),(-56.15706,.5268),(-32.6236,-56.8692),(-32.85645,56.5653),(-27.90237,-.011),(-14.29086,-24.6896),(46.81047,-80.4901),(-33.22946,-57.8257)],axis=0)
def rot(p,deg,c): a=radians(deg); R=np.array([[cos(a),-sin(a)],[sin(a),cos(a)]]); return (np.asarray(p)-c)@R.T+c
light=([(271.247,-703.740),(360.737,-548.963)],[(0,'#699ad7'),(.2434,'#7eb1dd'),(1,'#7ebae4')]); dark=([(280.497,-709.005),(368.399,-553.626)],[(0,'#415e9a'),(.2317,'#4a6baf'),(1,'#5277c3')])
parts=[(rot(lam,d,c),rot(g[0],d,c),g[1]) for d,c,g in [(60,(407.11155,-715.78724),light),(-60,(407.31177,-715.70016),light),(180,(407.41868,-715.7565),light),(0,(0,0),dark),(120,(407.33916,-716.08356),dark),(-120,(407.28823,-715.86995),dark)]]
allp=np.vstack([p for p,_,_ in parts]); lo,hi=allp.min(0),allp.max(0); s=H/(hi[1]-lo[1]); nix=lambda p:(np.asarray(p)-[lo[0],hi[1]])*[s,-s]+[X(56),0]
def path(d):                                                                     # M/L/C, absolute and relative
    tok=re.findall(r'[A-Za-z]|-?(?:\d+\.?\d*|\.\d+)',d); i=0; p=np.zeros(2); pts=[]; cmd=''
    def pair():
        nonlocal i; v=np.array([float(tok[i]),float(tok[i+1])]); i+=2; return v
    while i<len(tok):
        if tok[i].isalpha(): cmd=tok[i]; i+=1
        if cmd in 'zZ': break
        o=p if cmd.islower() else np.zeros(2)
        if cmd in 'mMlL': p=o+pair(); pts.append(p); cmd={'m':'l','M':'L'}.get(cmd,cmd)
        else:
            a,b,c=o+pair(),o+pair(),o+pair()
            pts+=[(1-f)**3*p+3*(1-f)**2*f*a+3*(1-f)*f*f*b+f**3*c for f in np.linspace(0,1,17)[1:]]; p=c
    q=[pts[0]]
    for v in pts[1:]:
        if np.linalg.norm(v-q[-1])>.12: q.append(v)
    while np.linalg.norm(q[-1]-q[0])<.12: q.pop()
    return np.array(q)*[1,-1]
arch=path(re.search(r' d="([^"]+)',Path('arch-linux.svg').read_text()).group(1)); lo2,hi2=arch.min(0),arch.max(0); arch=(arch-[lo2[0],lo2[1]])*(H/(hi2[1]-lo2[1]))+[X(640),0]
def face(name,on,grad=None,flat=None):
    m=material(name); pos=node('SeparateXYZ',node('NewGeometry').outputs['Position']).outputs; ny=node('SeparateXYZ',node('NewGeometry').outputs['Normal']).outputs[1]
    if grad:
        a,b=grad[0]; d=b-a; t=add(mul(mathop('SUBTRACT',pos[0],a[0]),d[0]/(d@d)),mul(mathop('SUBTRACT',pos[2],a[1]),d[1]/(d@d))); col=ramp(t,[(f,tuple(lin(h))) for f,h in grad[1]])
    else: col=color(tuple(lin(flat)))
    front=mathop('LESS_THAN',ny,-.9); power=mul(1.0 if on else .16,add(.55,mul(.45,front)))
    output(plus(glossy(mul(mathop('SUBTRACT',1,front),.10),.18),node('Emission',col,power).outputs[0])); m.cycles.emission_sampling='AUTO'; return m
def slot(name,on,c):
    m=material(name); output(plus(glossy(.056,.2),emit(tuple(c),1.1 if on else .02))); m.cycles.emission_sampling='AUTO'; return m
def body(tag,p,fm,sm):
    p=orient(p); slab(tag+' face',p,-.3,1.05,.03,fm); q=p
    slab(tag+' trap',inset(q,.16),1.0,1.45,.03,gasket); slab(tag+' shoulder',q,1.4,2.9,.07,side); slab(tag+' rib',q,2.9,3.1,.04,silver)
    slab(tag+' guide',inset(q,.10),3.1,3.55,.05,sm); slab(tag+' cut',q,3.55,3.75,.04,silver); slab(tag+' armour',q,3.75,6.6,.09,side); slab(tag+' heel',q,6.75,7.3,.08,side)
for i,(p,g,stops) in enumerate(parts): body('nix%d'%i,nix(p),face('nixface%d'%i,ON=='nix',(nix(g),stops)),slot('nixslot%d'%i,ON=='nix',lin(stops[-1][1])))
body('arch',arch,face('archface',ON=='arch',flat='#1793d1'),slot('archslot',ON=='arch',lin('#1793d1')))

for ob in list(sc.collection.objects): ob.scale.y=.8
view='front'; exec(src[src.index("def panel(name"):src.index("def bounce")].replace('add(.048,mul(.952,','add(.0,mul(1.,').replace('output(emit(power,mul(mul(gate,visible),mul(feather(uv[0]),feather(uv[1])))))',"output(node('MixShader',mul(gate,visible),node('BsdfTransparent').outputs[0],emit(power,mul(feather(uv[0]),feather(uv[1])))).outputs[0])")); sc.cycles.transparent_max_bounces=24
def stage():
    mat=material('Blackened granite'); sep=node('SeparateXYZ',node('NewGeometry').outputs['Position']).outputs; f=ramp(add(.5,mul(sep[1],1/70)),[(0,.0),(.22,.02),(.44,.10),(.56,.11),(.8,.012),(1,0)],'EASE')
    output(plus(glossy(node('CombineXYZ',f,f,f).outputs[0],.30),emit(.0004))); ob=mesh('Stage',[(-260,-160,-.002),(260,-160,-.002),(260,260,-.002),(-260,260,-.002)],[(0,1,2,3)],mat); ob.visible_glossy=False
stage()
D=95.; W=120.; cx,cz=X(461),27.; ix,iz=X(640),(FOOT-400)*K
data=bpy.data.cameras.new('Camera'); cam=bpy.data.objects.new('Camera',data); sc.collection.objects.link(cam); sc.camera=cam; cam.location=(cx,-D-.3,cz); cam.rotation_euler=(pi/2,0,0); data.lens=36*D/W; data.shift_x=(ix-cx)/W; data.shift_y=(iz-cz)/W; data.clip_end=2000
exec(src[src.index("def soften(im,r)"):])
