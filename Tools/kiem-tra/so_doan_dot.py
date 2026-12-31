# So các đoạn được đốt (vị trí, S, F) giữa hai thư mục G-code: so_doan_dot.py CŨ MỚI
import os,re,sys,collections
OLD,NEW=sys.argv[1:3]
def burns(p):
    x=y=0.;s=0;f=0;m=1;las='';out=collections.Counter();L=0;box=[1e9,1e9,-1e9,-1e9];bad=0
    for l in open(p):
        l=l.strip()
        if l.startswith(';') or not l: continue
        d=dict((a,float(b)) for a,b in re.findall(r'([GMXYSF])(-?[\d.]+)',l))
        if 'M' in d: las=int(d['M'])
        if d.get('G') in(0,1): m=d['G']
        s=d.get('S',s);f=d.get('F',f)
        nx,ny=d.get('X',x),d.get('Y',y)
        if (nx,ny)!=(x,y):
            if m==0 and s>0 and las==3: bad+=1
            if m==1 and s>0:
                if las==5: bad+=1
                a,b=sorted([(round(x*200),round(y*200)),(round(nx*200),round(ny*200))]);out[(a,b,s,f)]+=1;L+=((nx-x)**2+(ny-y)**2)**.5
            box=[min(box[0],nx),min(box[1],ny),max(box[2],nx),max(box[3],ny)]
        x,y=nx,ny
    return out,L,box,bad
def near(k,c):
    (a,b,s,f)=k
    import itertools
    for d in itertools.product((-1,0,1),repeat=4):
        q=((a[0]+d[0],a[1]+d[1]),(b[0]+d[2],b[1]+d[3]));q=tuple(sorted(q))+(s,f)
        if c.get(q,0)>0: c[q]-=1; return True
    return False
sai=0
for n in sorted(os.listdir(OLD)):
    o,lo,bo,_=burns(os.path.join(OLD,n));w,lw,bw,bad=burns(os.path.join(NEW,n))
    r=w-o; miss=o-w; rem=dict(r)
    m2=sum(0 if near(k,rem) else 1 for k,c in miss.items() for _ in range(c)); extra=sum(rem.values())
    out=[round(bw[i]-bo[i],2) for i in range(4)]
    sai+=not(m2==0==extra==bad)
    print('OK ' if m2==0==extra==bad else 'SAI',n[:20],n[-20:-6],'đoạn',sum(o.values()),'thiếu',m2,'thừa',extra,'dài %.2f/%.2f'%(lo,lw),'G0 sáng',bad,'khung lệch',out)
print('KẾT QUẢ:', 'ĐẠT' if sai==0 else '%d file SAI'%sai); sys.exit(sai>0)
