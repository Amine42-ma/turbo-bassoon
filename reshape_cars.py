"""Sportier car bodies: wedge nose, wide haunches, low cabin. Run ONCE on fresh models."""
import json,struct,numpy as np
def ss(a,b,v):
    t=np.clip((v-a)/(b-a),0,1); return t*t*(3-2*t)
for name,fy,ry in (("striker",1.25,1.22),("volt",1.38,1.30),("titan",1.18,1.12)):
    path=f"car_{name}.glb"; d=bytearray(open(path,'rb').read())
    n=struct.unpack_from('<I',d,12)[0]; j=json.loads(d[20:20+n]); base=28+n
    def view(i):
        a=j['accessors'][i]; v=j['bufferViews'][a['bufferView']]
        assert a['componentType']==5126 and v.get('byteStride',12)==12
        return np.frombuffer(d,'<f4',a['count']*3,base+v.get('byteOffset',0)+a.get('byteOffset',0)).reshape(-1,3),a
    def warp(p):
        x,y,z=p.T.astype(float)
        flare=np.exp(-((z-ry)/.45)**2)*.13+np.exp(-((z+fy)/.42)**2)*.08
        x2=x*(1+flare*ss(.4,.9,np.abs(x)))
        y2=np.where(y>0,y*(1-.24*ss(.5,2,-z)),y)
        y2=y2-np.maximum(y2-.45,0)*.13*(1-ss(.9,1.4,np.abs(z)))
        y2=y2+.07*ss(1,1.9,z)*ss(0,.3,y)
        return np.stack([x2,y2,z],1)
    done=set()
    for m in j['meshes']:
        for pr in m['primitives']:
            pi,ni=pr['attributes']['POSITION'],pr['attributes']['NORMAL']
            if pi in done: continue
            done.add(pi); P,a=view(pi); N,_=view(ni); o=P.copy()
            J=np.stack([(warp(o+e)-warp(o-e))/2e-3 for e in np.eye(3)*1e-3],2)
            nn=np.linalg.solve(J.transpose(0,2,1),N.astype(float)[...,None])[...,0]
            P[:]=warp(o); N[:]=nn/np.maximum(np.linalg.norm(nn,axis=1,keepdims=True),1e-9)
            a['min'],a['max']=P.min(0).tolist(),P.max(0).tolist()
    js=json.dumps(j,separators=(',',':')).encode(); js+=b' '*(-len(js)%4); rest=d[20+n:]
    open(path,'wb').write(struct.pack('<4sII',b'glTF',2,20+len(js)+len(rest))+struct.pack('<I4s',len(js),b'JSON')+js+rest)
    print(name,len(done))
