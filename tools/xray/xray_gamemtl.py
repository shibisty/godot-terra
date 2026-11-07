import struct,sys
b=open(sys.argv[1],'rb').read()
def chunks(buf,off=0,end=None):
    end=len(buf) if end is None else end
    while off+8<=end:
        cid,sz=struct.unpack_from('<II',buf,off); yield cid&0x7fffffff,off+8,sz; off+=8+sz
def cstr(buf,off):
    e=buf.index(b'\0',off); return buf[off:e].decode('cp1251')
cls={'water':1,'tree_trunk':2,'bush':3,'bush_sux':3,'earth':4,'earth_slide':4,'gravel':4,'asphalt':5,'concrete':6,'flooring_tile':6}
out=[]
for cid,o,sz in chunks(b):
    if cid!=0x1002: continue
    for _,mo,msz in chunks(b,o,o+sz):
        for c2,o2,s2 in chunks(b,mo,mo+msz):
            if c2==0x1000:
                i=struct.unpack_from('<I',b,o2)[0]; n=cstr(b,o2+4)
                k=n.split('\\')[-1]; c=cls.get(k,0)
                if c==0 and ('fake' in k or 'bush' in k): c=7 if 'fake' in k else 3
                out.append((i,c,n))
for i,c,n in out: print(i,c,n)
