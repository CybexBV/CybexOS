"""The count's digits: Space Grotesk Bold's own tabular figures, as the font's only figures (Slint can't ask for them)."""
import sys
from fontTools import subset
from fontTools.ttLib import TTFont
f=TTFont(sys.argv[1]); cmap=f.getBestCmap(); g=f['GSUB'].table
sub={}
for r in g.FeatureList.FeatureRecord:
    if r.FeatureTag=='tnum':
        for i in r.Feature.LookupListIndex:
            for t in g.LookupList.Lookup[i].SubTable: sub.update(getattr(t,'ExtSubTable',t).mapping)
print({chr(c):(cmap[c],sub.get(cmap[c]),f['hmtx'][sub.get(cmap[c],cmap[c])][0]) for c in map(ord,'0123456789,. ')})
for t in f['cmap'].tables:
    for c in map(ord,'0123456789'):
        if c in t.cmap: t.cmap[c]=sub.get(t.cmap[c],t.cmap[c])
o=subset.Options(); o.layout_features=[]; o.name_IDs=['*']; o.notdef_outline=True
s=subset.Subsetter(o); s.populate(unicodes=[ord(c) for c in "0123456789,. \u00a0\u202f'’"]); s.subset(f)
for n in f['name'].names:
    if n.nameID in (1,16): n.string='Cybex Count'
    elif n.nameID in (4,): n.string='Cybex Count Bold'
    elif n.nameID==6: n.string='CybexCount-Bold'
    elif n.nameID==3: n.string='CybexCount-Bold;from Space Grotesk'
f.save(sys.argv[2]); print([str(n) for n in f['name'].names if n.nameID in (0,13)][:2])
