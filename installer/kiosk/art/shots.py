"""Every picture of Astra's X the installer shows, from one table of poses. x.py stays Astra's: this file only
patches what a pose or a move between two poses changes (camera, spread of the layers, lit rows, the red arm, floor).
./render.sh THREADS OUT shots.py x.py mark.svg jobs.json"""
import json, os, sys, math, numpy as np
from pathlib import Path
SRC=Path('x.py').read_text()
# yaw, alt, field, lens, target, xshift, yshift, then the layout's scale and anchor (1920x1200), spread, level, red, floor
P=dict(
 start  =dict(cam=(45.65,3.15,55.35,150,(0,1.48,13.1),-.187,-.034),fit=(.88,1850,1075),spread=0,level=0,red=1,floor=1),
 disk   =dict(cam=(-68,10,64.5,125,(0,3.7,13.1),-.330,-.022),fit=(.86,1900,1130),spread=1,level=100,red=1,floor=0),
 you    =dict(cam=(66,10,60,130,(0,1.5,13.1),-.302,-.026),fit=(.62,1870,945),spread=0,level=0,red=1,floor=0),
 review =dict(cam=(36,17,23,82,(2,.6,15.4),0,0),fit=(1,0,0),roll=4,spread=0,level=0,red=1,floor=0),
 # off the picture: where the X waits while Base and Apps have the stage to themselves
 right  =dict(cam=(20,6,58,140,(0,1.5,13.1),-.77,-.03),fit=(.88,1850,1075),spread=0,level=0,red=1,floor=0),
 left   =dict(cam=(-88,8,62,125,(0,3.,13.1),-.73,-.02),fit=(.86,1900,1130),spread=.6,level=100,red=1,floor=0),
 up     =dict(cam=(58,-22,58,120,(0,1.5,13.1),-.30,-.74),fit=(.7,1870,945),spread=0,level=0,red=1,floor=0),
 above  =dict(cam=(42,30,34,90,(1,.8,14.6),-.10,-.80),fit=(1,0,0),roll=2,spread=0,level=0,red=1,floor=0))
P['install']=dict(P['start'],red=0); P['offline']=P['install']; P['done']=dict(P['start'],level=100); P['doneoff']=dict(P['done'],red=0)
def flat(p):
    yaw,alt,field,lens,t,sx,sy=p['cam']; k,ax,ay=p['fit']      # the layout's scale becomes a longer or shorter lens
    return np.array([yaw,alt,field*lens/36,math.log(lens*k),*t,sx*k-(ax-960)*(1-k)/1920,sy*k+(ay-600)*(1-k)/1920,p.get('roll',0),p['spread'],p['level'],p['red'],p['floor']],float)
ease=lambda x:(lambda x:x*x*x*(x*(6*x-15)+10))(min(1.,max(0.,x)))
def between(a,b,u): return flat(P[a])*(1-u)+flat(P[b])*u
def render(job):
    if 'move' in job:
        a,b=job['move']; i,n=job['i'],job['n']; x=i/(n+1); h=.5/(n+1); v=between(a,b,ease(x)); ends=[between(a,b,ease(x-h)),between(a,b,ease(x+h))]
    else: v=flat(P[job['pose']]); ends=None
    if 'level' in job: v[11]=job['level']
    s=SRC; e,level,red,floor=v[10],float(v[11]),float(v[12]),float(v[13])
    def r(a,b):
        nonlocal s; assert s.count(a)==1,(s.count(a),a); s=s.replace(a,b)
    r("ruby=level==0 or (level==100 and view not in ('close','macro','detail')) or view in ('show','hero','slice','edge','float','slash','tilt','rise','sweep')","ruby=RED>0")
    r("height=width*5//8","height=width*5//8")
    r("if view in ('slice','edge','show'):\n    for ob","if True:\n    for ob"); r("ob.location.y=4.2","ob.location.y=4.2*SPREAD"); r("ob.location.y=3.0","ob.location.y=3.0*SPREAD"); r("ob.location.y=1.5","ob.location.y=1.5*SPREAD"); r("ob.hide_render=True","ob.hide_render=SPREAD>.02")
    r("if view not in ('show','slice','edge','side'):\n    for ob in sc.collection.objects:ob.scale.y=.835","for ob in sc.collection.objects:ob.scale.y=DEPTH")
    r("if view not in ('close','macro','detail','show','slice','edge','side','float','slash','tilt','rise','sweep'):plinth()","if FLOOR>.01:plinth()")
    r("factor=ramp(y,[(0,0),(.16,.0004),(.36,.023),(.53,.047),(.77,.002),(1,0)],'EASE')","factor=mul(FLOOR,ramp(y,[(0,0),(.16,.0004),(.36,.023),(.53,.047),(.77,.002),(1,0)],'EASE'))"); r("emit(.00063)","emit(.00063*FLOOR)")
    # the red arm dims in between, not only on and off
    r("    if not on:base=dark\n","    if red and on and RED<1: base=node('MixShader',RED,dark,base).outputs[0]\n    if not on:base=dark\n")
    r("c=(.684,.011,.033) if ruby else (.044,.0009,.0025)","c=tuple(q+(p-q)*RED for p,q in zip((.684,.011,.033),(.044,.0009,.0025)))"); r("1.52 if ruby else .14","(.14+1.38*RED)")
    i,k=s.index("if view=='front':camera("),s.index("# Record a linear negative"); s=s[:i]+"SHOOT()\n"+s[k:]
    g={'__name__':'x','RED':red,'SPREAD':float(e),'DEPTH':.835+.165*float(min(1,max(e,job.get('deep',0)))),'FLOOR':floor}
    def shoot():
        import bpy; from mathutils import Vector; sc=g['sc']; data=bpy.data.cameras.new('Camera'); cam=bpy.data.objects.new('Camera',data); sc.collection.objects.link(cam); sc.camera=cam; cam.rotation_mode='QUATERNION'; last=None
        def put(v,f=None):
            nonlocal last
            a,al=math.radians(v[0]),math.radians(v[1]); d=Vector((math.sin(a)*math.cos(al),-math.cos(a)*math.cos(al),math.sin(al))); cam.location=Vector(v[4:7])+d*v[2]
            q=(-d).to_track_quat('-Z','Y')@__import__('mathutils').Quaternion((0,0,1),math.radians(v[9])); q=q if last is None or last.dot(q)>0 else -q; last=q; cam.rotation_quaternion=q; data.lens=math.exp(v[3]); data.shift_x,data.shift_y=v[7],v[8]
            if f is not None:
                for p in ('location','rotation_quaternion'): cam.keyframe_insert(p,frame=f)
                for p in ('lens','shift_x','shift_y'): data.keyframe_insert(p,frame=f)
        data.clip_end=5000
        if ends:
            bpy.context.preferences.edit.keyframe_new_interpolation_type='LINEAR'; put(ends[0],0); put(ends[1],2); sc.frame_set(1); sc.render.use_motion_blur=True; sc.render.motion_blur_shutter=.9
        else: put(v)
        if job.get('sharp') is None and ends: sc.cycles.use_adaptive_sampling=True; sc.cycles.adaptive_threshold=.03
    g['SHOOT']=shoot
    view='edge' if e>.02 else 'front'
    sys.argv=['blender','--','reed',str(level),view,str(job.get('width',2880)),str(job.get('spp',96)),job['name']]
    exec(compile(s,'x.py','exec'),g); print('SHOT',job['name'],flush=True)
if __name__=='__main__':
    for job in json.load(open(sys.argv[sys.argv.index('--')+1])): render(job)
