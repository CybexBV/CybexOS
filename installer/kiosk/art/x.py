"""Instrument study for the Cybex OS X. Blender 5, input values in mark.svg units.
./render.sh 26 study x.py mark.svg -- reed 64 front 960 8
"""
import os, math, sys, re
from math import sin, cos, pi, sqrt, radians
from pathlib import Path
import numpy as np
import bpy
from mathutils import Vector

args=sys.argv[sys.argv.index('--')+1:]
design,level,view,width,samples=args[:5]
level=float(level)
ruby=level==0 or (level==100 and view not in ('close','macro','detail')) or view in ('show','hero','slice','edge','float','slash','tilt','rise','sweep')
width=int(width)
height=width*5//8
out=Path(os.environ['OUT'])
bpy.ops.wm.read_factory_settings(use_empty=True)
sc=bpy.context.scene
sc.render.engine='CYCLES'
sc.cycles.device='CPU'
sc.cycles.samples=int(samples)
sc.cycles.use_denoising=True
sc.cycles.use_adaptive_sampling=False
sc.cycles.max_bounces=4
sc.cycles.diffuse_bounces=0
sc.cycles.glossy_bounces=3
sc.cycles.blur_glossy=0
sc.render.threads_mode='FIXED'
sc.render.threads=int(os.environ['THREADS'])
sc.render.resolution_x=width
sc.render.resolution_y=height
sc.render.resolution_percentage=100
sc.view_settings.view_transform='Standard'
sc.render.image_settings.file_format='PNG'
sc.render.image_settings.color_depth='8'
sc.render.image_settings.color_mode='RGB'
sc.world=bpy.data.worlds.new("Ink")
sc.world.use_nodes=True
sc.world.node_tree.nodes.get('Background').inputs[0].default_value=(.00065,.0007,.0008,1)

# SVG path expansion. The small final closepath seams in the source are
# within 0.015 units of their starting points. Join these for clean bevels.
def outline(path):
    p=np.array([0.,0.])
    pts=[]
    for op,t in re.findall(r'([a-z])([^a-zZ]+)',path):
        n={'m':2,'l':2,'h':1,'c':6}[op]
        for a in np.asarray(re.findall(r'-?(?:\d*\.\d+|\d+)',t),float).reshape(-1,n):
            if op=='c':
                u,v,w=a.reshape(3,2)
                for f in np.linspace(0,1,25)[1:]:
                    pts.append(p+3*(1-f)**2*f*u+3*(1-f)*f*f*v+f**3*w)
                p=p+w
            else:
                p=p+([a[0],0] if op=='h' else a)
                pts.append(p)
    return (np.array(pts[:-1])-[168.69,35.99])*[1,-1]
redpath,whitepath=map(outline,re.findall(r' d="([^"]+)',Path('mark.svg').read_text()))
def unit(v):
    return v/np.linalg.norm(v,axis=-1,keepdims=True)
def delta(p):
    t=unit(np.roll(p,-1,axis=0)-p)
    norm=np.column_stack([t[:,1],-t[:,0]])
    a=norm+np.roll(norm,1,axis=0)
    return a/(a*norm).sum(axis=1,keepdims=True)
def inset(p,d):
    # Clip any convex radius which becomes smaller than the tool radius.
    if d==0: return p
    while True:
        t=np.roll(p,-1,axis=0)-p
        q=p+d*delta(p)
        lengths=((np.roll(q,-1,axis=0)-q)*unit(t)).sum(axis=1)
        if min(lengths)>1.e-5: return q
        k=lengths.argmin()
        p=np.roll(p,-k,axis=0)
        a,b=p[0],p[1]
        l,r=a-p[-1],p[2]-b
        p[1]=a+l*np.linalg.solve(np.stack([l,-r],axis=1),b-a)[0]
        p=p[1:]
def mesh(name,verts,faces,mat,smooth=False):
    me=bpy.data.meshes.new(name)
    me.from_pydata(verts,[],faces)
    me.update()
    ob=bpy.data.objects.new(name,me)
    sc.collection.objects.link(ob)
    me.materials.append(mat)
    if smooth:
        for poly in me.polygons: poly.use_smooth=True
    return ob
def sweep(name,p,profile,mat,cap=False):
    # Start on front, travel around the outside to the back, then in again.
    n=len(p)
    offsets=delta(p)
    v=[(x,y,z) for d,y in profile for x,z in p+d*offsets]
    faces=[]
    for i in range(len(profile)-int(cap)):
        a=i*n; b=(a+n)%len(v)
        for k in range(n):
            l=(k+1)%n
            faces.append((a+k,a+l,b+l,b+k))
    if cap:
        faces.extend([tuple(reversed(range(n))),tuple(range(len(v)-n,len(v)))])
    ob=mesh(name,v,faces,mat,True)
    me=ob.data
    if cap:
        me.polygons[-2].use_smooth=False
        me.polygons[-1].use_smooth=False
    for edge in me.edges:
        i,j=edge.vertices
        if i%n==j%n and np.linalg.norm(offsets[i%n])>1.025:
            edge.use_edge_sharp=True
    return ob
def arc(d,y,r,a,b,count=8):
    return [(d+r*cos(t),y+r*sin(t)) for t in np.linspace(radians(a),radians(b),count+1)]
def slab(name,p,front,back,r,mat):
    return sweep(name,p,arc(r,front+r,r,-90,-180)+arc(r,back-r,r,180,90),mat,True)
def rim(name,p,front,back,w,r,mat):
    return sweep(name,p,arc(r,front+r,r,-90,-180)+arc(r,back-r,r,180,90)+
                 arc(w-r,back-r,r,90,0)+arc(w-r,front+r,r,0,-90),mat)

def material(name):
    global tree
    m=bpy.data.materials.new(name)
    m.use_nodes=True
    tree=m.node_tree
    tree.nodes.clear()
    return m
def setin(node,i,value):
    if isinstance(value,bpy.types.NodeSocket): tree.links.new(value,node.inputs[i])
    else: node.inputs[i].default_value=value
def node(typ,*ins):
    n=tree.nodes.new('ShaderNode'+typ)
    for i,val in enumerate(ins):setin(n,i,val)
    return n
def output(s):
    node("OutputMaterial",s)
def color(v):
    return (*v,1) if type(v) in (tuple,list) else (v,v,v,1)
def emit(c,power=1):
    return node('Emission',c if isinstance(c,bpy.types.NodeSocket) else color(c),power).outputs[0]
def mathop(op,*v):
    n=node("Math",*v);n.operation=op
    return n.outputs[0]
def add(x,y): return mathop('ADD',x,y)
def mul(x,y): return mathop('MULTIPLY',x,y)
def ramp(x,points,mode='LINEAR'):
    n=node('ValToRGB',x)
    r=n.color_ramp
    r.interpolation=mode
    r.elements.remove(r.elements[1])
    for i,(f,c) in enumerate(points):
        e=r.elements[0] if not i else r.elements.new(f)
        e.position=f
        e.color=color(c)
    return n.outputs[0]
def glossy(tint,rough):
    n=node('BsdfAnisotropic')
    setin(n,'Color',tint if isinstance(tint,bpy.types.NodeSocket) else color(tint))
    setin(n,'Roughness',rough)
    return n.outputs[0]
def plus(a,b):return node('AddShader',a,b).outputs[0]
def metal(name,tint,rough,base=0):
    m=material(name)
    output(plus(glossy(tint,rough),emit(base)))
    return m
silver=metal('Palladium cut edge',(.42,.435,.46),.133,.008)
side=metal('Vapour blasted titanium',(.113,.12,.134),.228,.006)
coal=metal('Black DLC',(.052,.055,.06),.16,.002)
enamel=metal('Vitreous carbon',(.12,.125,.14),.08,.005)
gasket=metal('Shadow gap',.01,.26,.001)
def guide(red):
    m=material('Light return')
    pos=node('SeparateXYZ',node('NewGeometry').outputs['Position']).outputs
    if red:
        c=(.684,.011,.033) if ruby else (.044,.0009,.0025)
        power=1.
    else:
        c=(.874,.866,.824)
        power=add(.006,mul(.67,mathop('LESS_THAN',pos[2],.39+round(N*level/100)*pitch)))
    if view in ('edge','slice','show'):
        power=mul(power,add(.46,mul(.48,node('Fresnel',1.45).outputs[0])))
    output(plus(glossy(.056,.2),emit(c,power)))
    m.cycles.emission_sampling='NONE'
    return m
def glass(red,on):
    m=material(('Garnet' if red else 'Ivory')+(' lit' if on else ' idle'))
    pos=node('SeparateXYZ',node('NewGeometry').outputs['Position']).outputs
    height=mul(pos[2],1/26.35)
    x=add(.5,mul(pos[0],1/37))
    f=node('Fresnel',1.45).outputs[0]
    c=(.692,.0119,.0362) if red else (.907,.896,.842)
    power=ramp(x,[(0,.81),(.26,1.03),(.60,.82),(.78,1.09),(1,.88)],'EASE')
    if design=='reed':
        # The polished edges of each lens carry less light than the crown.
        nz=node('SeparateXYZ',node('NewGeometry').outputs['Normal']).outputs[2]
        falloff=ramp(mathop('ABSOLUTE',nz),[(0,1.04),(.24,.995),(.6,.861),(.94,.58),(1,.54)],'EASE')
        power=mul(power,falloff)
    base=emit(c,mul(power,add(1,mul(f,-.56))))
    dark=emit((.054,.00065,.0025) if red else (.0025,.0029,.0036))
    if on and not red and level<100 and design=='monolith':
        cut=mathop('LESS_THAN',height,level/100)
        base=node('MixShader',cut,dark,base).outputs[0]
    if not on:base=dark
    tint=(.052,.008,.012) if red else (.051,.055,.061) if not on else .042
    output(plus(glossy(tint,.165),base))
    m.cycles.emission_sampling='NONE'
    return m
lights={(red,on):glass(red,on) for red in [False,True] for on in [False,True]}
# The rods have a shallow, crowned viewing face. Slice the centre line of each
# light guide directly against the SVG inset. All silhouette changes, even
# the split at the two feet, are junctions of the same sweep.
N=50
pitch=(26.345-.78)/N
def reeds(p,red):
    for i in range(N):
        mid=.39+pitch*(i+.5)
        radius=pitch*.47
        if mid+radius<=min(p[:,1]) or mid-radius>=max(p[:,1]):continue
        on=(ruby) if red else (i+.5)/N<=level/100
        # A noncircular lens, flatter across the centre than a semicylinder.
        zs=np.unique(np.r_[mid+radius*np.sin(np.linspace(-pi/2,pi/2,35)),
                           p[(p[:,1]>mid-radius)&(p[:,1]<mid+radius),1]])
        zmin=mid-radius
        zmax=mid+radius
        def depth(z):
            k=(z-mid)/radius
            return -.108-.093*max(0,1-k**4)**.55
        def at(a,b,z):
            return a[0]+(b[0]-a[0])*((z-a[1])/(b[1]-a[1]))
        v=[];faces=[];lookup={}
        def vert(x,y,z):
            key=(round(x,7),round(y,7),round(z,7))
            if key not in lookup:
                lookup[key]=len(v);v.append((x,y,z))
            return lookup[key]
        def face(*args):
            f=tuple(dict.fromkeys(args))
            if len(f)>2:faces.append(f)
        rear=.144
        for l,h in zip(zs,zs[1:]):
            z=(l+h)*.5
            if h-l<1e-7: continue
            cut=sorted((at(a,b,z),at(a,b,l),at(a,b,h)) for a,b in zip(np.roll(p,1,axis=0),p)
                       if (a[1]>z)!=(b[1]>z))
            for (_,x0,x1),(_,x2,x3) in zip(cut[::2],cut[1::2]):
                ll,lr,tl,tr=vert(x0,depth(l),l),vert(x2,depth(l),l),vert(x1,depth(h),h),vert(x3,depth(h),h)
                bl,br,sl,sr=vert(x0,rear,l),vert(x2,rear,l),vert(x1,rear,h),vert(x3,rear,h)
                face(ll,lr,tr,tl)
                face(ll,tl,sl,bl)
                face(lr,br,sr,tr)
                if abs(l-zmin)<1.e-6:face(ll,bl,br,lr)
                if abs(h-zmax)<1.e-6:face(tl,tr,sr,sl)
        if not faces:continue
        ob=mesh('Light vane %03d'%i,v,faces,lights[red,on])
        for f in ob.data.polygons:
            if all(v[j][1]<0 for j in f.vertices):f.use_smooth=True
def object_part(p,red):
    lit=ruby if red else level>0
    if view in ('edge','slice','show'):
        # The return of the backing plate, cut for the guide.
        rim('Armour reveal',inset(p,.205),2.002,2.25,.075,.026,silver)
        rim('Armour inner lip',inset(p,.34),2.028,2.19,.12,.028,coal)
    if design=='reed':
        # precision metal spine with a light-return slot
        slab('Heel',p,3.10,3.80,.155,side)
        slab('Compression seal',inset(p,.1),2.85,3.19,.065,gasket)
        slab('Cut edge',p,2.77,2.94,.054,silver)
        slab('Armour',p,2.1,2.79,.084,side)
        slab('Inner',inset(p,.19),1.25,2.34,.12,coal)
        slab('Guide',inset(p,.10),1.55,1.97,.09,guide(red))
        slab('Rib',p,1.28,1.47,.065,silver)
        slab('Shoulder',p,.17,1.34,.14,side)
        slab('Light trap',inset(p,.16),.145,.42,.09,gasket)
        rim('Mirror bezel',p,-.157,.32,.235,.066,silver)
        rim('Reveal',inset(p,.235),-.125,.26,.131,.042,coal)
        reeds(inset(p,.405),red)
    else:
        slab('Heel',p,3.0,4.35,.17,side)
        slab('Cradle',inset(p,.18),.4,3.1,.12,coal)
        for y in [1.35,2.04,2.73]:
            rim('Shim',p,y,y+.16,.32,.05,silver)
        slab('Opal',p,-.3,1.17,.23,lights[red,lit])
for p,r in [(redpath,True),(whitepath,False)]:object_part(p,r)

if view not in ('show','slice','edge','side'):
    for ob in sc.collection.objects:ob.scale.y=.835

if view in ('slice','edge','show'):
    for ob in sc.collection.objects:
        if ob.name.startswith(('Heel','Cut edge','Compression seal')):ob.location.y=4.2
        elif ob.name.startswith(('Armour',)):ob.location.y=3.0
        elif ob.name.startswith(('Guide',)):ob.location.y=1.5
        elif ob.name.startswith(('Inner',)):ob.hide_render=True
def panel(name,yaw,alt,w,h,power,tilt=0,dist=56,edge=.35):
    a,e=radians(yaw),radians(alt)
    v=Vector((sin(a)*cos(e),-cos(a)*cos(e),sin(e)))
    u=Vector((cos(a),sin(a),0))
    t=v.cross(u)
    u,t=u*cos(tilt)+t*sin(tilt),t*cos(tilt)-u*sin(tilt)
    cen=Vector((0,1.8,13.2))+v*dist
    points=[cen+(x-.5)*w*u+(y-.5)*h*t for x,y in [(0,0),(1,0),(1,1),(0,1)]]
    mat=material(name)
    uv=node('SeparateXYZ',node('TexCoord').outputs['UV']).outputs
    def feather(f):
        return ramp(f,[(0,0),(edge,1),(1-edge,1),(1,0)],'EASE')
    ray=node('LightPath')
    visible=mathop('LESS_THAN',ray.outputs['Ray Depth'],1.5)
    port=node('NewGeometry').outputs['Position']
    path=ray.outputs['Ray Length']
    def zz(p):return node('SeparateXYZ',p).outputs['Z']
    source=add(zz(port),mul(path,zz(node('NewGeometry').outputs['Incoming'])))
    gate=add(.048,mul(.952,mathop('GREATER_THAN',source,-.001)))
    output(emit(power,mul(mul(gate,visible),mul(feather(uv[0]),feather(uv[1])))))
    mat.cycles.emission_sampling='NONE'
    ob=mesh(name,points,[(0,1,2,3)],mat)
    layer=ob.data.uv_layers.new()
    for j,c in enumerate([(0,0),(1,0),(1,1),(0,1)]):layer.data[j].uv=c
    ob.visible_camera=False
    ob.visible_shadow=False
panel("Main",-51,16,42,75,1.14,-.94,40,.48)
panel("Knife",-46,-4,6.6,52,1.71,.41,28,.46)
panel("Left",-19,1,16,75,1.7,-.72)
panel("Vertical box",-75,-8,12,72,2.8,-.25)
panel("Edge",125,15,32,115,3.0,-.28)
panel("Glint",80,5,8,99,2.4)
panel("Accent",64,34,11,45,2.8,.77,36)
panel("Front",-31,-14,8,66,2.34,-.5,35)
panel("Back",-128,22,36,95,2.9)
panel("Top",175,76,108,32,3.2,.37)
panel("Bottom",-135,-52,76,22,1.15,.4)
panel("Strip",18,-40,70,19,1.78,-.32)
panel("Horizon",0,38,116,7,3.4,.15)

# Additional studio scrims reflected in the milled shoulders
panel('Shoulder soft box',176,42,25,60,1.42,.96,31,.455)
panel('Lower edge',-159,-47,56,18,1.36,-.69,39,.32)
panel('Left soft box',-151,39,12,64,2.1,-.8,40,.43)
# Red return behind the end of the body reflects into the inside of the joint
def bounce():
    mat=material("Return from the garnet end")
    uv=node('SeparateXYZ',node('TexCoord').outputs['UV']).outputs
    def feather(f):
        return ramp(f,[(0,0),(.495,1),(.505,1),(1,0)],'EASE')
    output(emit((1,.012,.026),mul(1.52 if ruby else .14,mul(feather(uv[0]),feather(uv[1])))))
    mat.cycles.emission_sampling='NONE'
    points=[(x,y,z) for x,z,y in [(.35,21.32,2.0),(6.98,15.22,2.0),(6.98,15.22,8.75),(.35,21.32,8.75)]]
    ob=mesh('Bounce',points,[(0,1,2,3)],mat)
    layer=ob.data.uv_layers.new()
    for j,c in enumerate([(0,0),(1,0),(1,1),(0,1)]):layer.data[j].uv=c
    ob.visible_camera=False
    ob.visible_shadow=False
bounce()

def plinth():
    mat=material("Blackened granite")
    coords=node('NewGeometry').outputs['Position']
    sep=node('SeparateXYZ',coords).outputs
    y=add(.5,mul(sep[1],1/58))
    factor=ramp(y,[(0,0),(.16,.0004),(.36,.023),(.53,.047),(.77,.002),(1,0)],'EASE')
    # Fresnel deliberately restrained so only a trace of the feet remains
    output(plus(glossy(node('CombineXYZ',factor,factor,factor).outputs[0],.345),emit(.00063)))
    ob=mesh('Stage',[(-200,-160,-.002),(200,-160,-.002),(200,230,-.002),(-200,230,-.002)],[(0,1,2,3)],mat)
    ob.visible_glossy=False
if view not in ('close','macro','detail','show','slice','edge','side','float','slash','tilt','rise','sweep'):plinth()

def camera(yaw,alt,field,lens,target,xshift=0,yshift=0,roll=0):
    data=bpy.data.cameras.new('Camera')
    cam=bpy.data.objects.new('Camera',data)
    sc.collection.objects.link(cam);sc.camera=cam
    a,e=radians(yaw),radians(alt)
    v=Vector((sin(a)*cos(e),-cos(a)*cos(e),sin(e)))
    cam.location=Vector(target)+v*(field*lens/36)
    cam.rotation_euler=(-v).to_track_quat('-Z','Y').to_euler()
    cam.rotation_euler.rotate_axis('Z',radians(roll))
    if view in ('float','slash','hero','tilt','rise','sweep'):
        data.dof.use_dof=True
        data.dof.focus_distance=(cam.location-Vector((1,-.12,15.3))).length
        data.dof.aperture_fstop=.057 if view=='sweep' else .115
    data.lens=lens;data.shift_x=xshift;data.shift_y=yshift
if view=='front':camera(45.65,3.15,55.35,150,(0,1.48,13.1),-.187,-.034)
elif view=='left':camera(-45,4,56,150,(0,1.8,13.1),-.21,-.035)
elif view=='close':camera(36,17,23,82,(2,.6,15.4),0,0,4)
elif view=='side':camera(66,10,60,130,(0,1.5,13.1),-.302,-.026)
elif view=='hero':camera(36,5,58,47,(0,1.6,13.2),-.04,-.006,0)
elif view=='detail':camera(47,-9,18.0,96,(3.47,1.3,15.6),0,0,-12)
elif view=='show':camera(44,14,57,120,(0,2,13.2),0,0,-2)
elif view=='slice':camera(64,9,65,136,(0,3.8,13.2),-.305,-.015,0)
elif view=='edge':camera(-68,10,64.5,125,(0,3.7,13.1),-.330,-.022)
elif view=='tilt':camera(34,24,51.75,78,(0,1.8,13),.011,-.008,-10.5)
elif view=='rise':camera(28,-14,54,66,(0,1.75,13.2),-.016,.011,-5)
elif view=='sweep':camera(39,30,34,72,(0,1.7,14),0,0,-12)
elif view=='float':camera(-31,-22,54,64,(0,1.6,13.3),0,0,-13)
elif view=='slash':camera(25,27,51,70,(0,1.6,13.3),0,0,9)
elif view=='macro':camera(-39,-17,23,85,(3,1.8,14.4),0,0,-12)
# Record a linear negative and integrate a short optical spread in scene
# light. The box filters are integral-image sums, not a resampling of edges.
def soften(im,r):
    n=max(1,int(round(r)))
    for i in [0,1]*3:
        t=np.pad(im,[(n+1,n) if ax==i else (0,0) for ax in range(3)],mode='edge')
        s=np.cumsum(t,axis=i,dtype=np.float64)
        im=((s[2*n+1:]-s[:-2*n-1]) if i==0 else (s[:,2*n+1:]-s[:,:-2*n-1]))/(2*n+1)
    return im.astype('f')
def develop():
    import struct,zlib
    neg=Path('scene.exr').resolve()
    sc.render.filepath=str(neg)
    sc.render.image_settings.file_format='OPEN_EXR'
    sc.render.image_settings.color_depth='32'
    bpy.ops.render.render(write_still=True)
    im=bpy.data.images.load(str(neg))
    rgb=np.empty((height,width,4),'f')
    im.pixels.foreach_get(rgb.ravel())
    rgb=rgb[::-1,:,:3].copy()
    light=np.maximum(rgb-.045,0)
    # Spatial scatter, no tint added
    r=width/1920
    rgb=rgb*.979+soften(light,2*r)*.036+soften(light,10*r)*.032+soften(light,36*r)*.019+soften(light,100*r)*.009
    # Roll highlight peaks off slowly
    over=np.maximum(rgb-.82,0)
    rgb=rgb-over+.18*(1-np.exp(-over/.18))
    # A true black point for seamless placement over the installer.
    rgb=np.maximum(0,rgb-.0008)
    srgb=np.where(rgb<.0031308,12.92*rgb,1.055*np.maximum(rgb,0)**(1/2.4)-.055)
    rng=np.random.default_rng(9453)
    dither=rng.random((height,width,1),dtype='f')
    pix=np.clip(srgb*255+dither,0,255).astype('uint8')
    def word(n):return struct.pack('>I',n)
    def chunk(tag,body):
        return word(len(body))+tag+body+word(zlib.crc32(tag+body))
    filtered=pix.copy()
    filtered[:,1:]-=pix[:,:-1]
    raw=b''.join(b'\x01'+line.tobytes() for line in filtered)
    fn=out/((args[5] if len(args)>5 else design+'_'+view+'_'+str(int(level)))+'.png')
    fn.write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',word(width)+word(height)+bytes([8,2,0,0,0]))+
                   chunk(b'sRGB',bytes([0]))+chunk(b'IDAT',zlib.compress(raw,5))+chunk(b'IEND',b''))
    print('Wrote',fn,flush=True)
develop()
