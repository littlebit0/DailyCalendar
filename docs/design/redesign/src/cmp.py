# HTML 화면과 Figma용 SVG를 그림으로 비교해 다른 자리를 찾는다: cmp.py a.png b.png
import sys,zlib,struct
def rd(f):
    d=open(f,'rb').read();p=8;z=b''
    while p<len(d):
        n,t=struct.unpack('>I4s',d[p:p+8]);c=d[p+8:p+8+n];p+=12+n
        if t==b'IHDR':w,h,_,ct=struct.unpack('>IIBB',c[:10])
        if t==b'IDAT':z+=c
    r=zlib.decompress(z);b=3 if ct==2 else 4;s=w*b;out=[];pv=bytearray(s)
    for y in range(h):
        o=y*(s+1);ft=r[o];l=bytearray(r[o+1:o+1+s])
        if ft==1:
            for i in range(b,s):l[i]=(l[i]+l[i-b])&255
        elif ft==2:
            for i in range(s):l[i]=(l[i]+pv[i])&255
        elif ft==3:
            for i in range(s):l[i]=(l[i]+(((l[i-b] if i>=b else 0)+pv[i])>>1))&255
        elif ft==4:
            for i in range(s):
                A=l[i-b] if i>=b else 0;B=pv[i];C=pv[i-b] if i>=b else 0;q=A+B-C
                x,y1,z1=abs(q-A),abs(q-B),abs(q-C);l[i]=(l[i]+(A if x<=y1 and x<=z1 else B if y1<=z1 else C))&255
        out.append(l);pv=l
    return w,h,b,out
w,h,b,A=rd(sys.argv[1]);w2,h2,b2,B=rd(sys.argv[2]);N=12;hit={}
for y in range(0,min(h,h2)-N,N):
    if all(A[y+j]==B[y+j] for j in range(N)):continue
    for x in range(0,min(w,w2)-N,N):
        d=0
        for k in range(3):
            d=max(d,abs(sum(sum(A[y+j][x*b+k:(x+N)*b:b])-sum(B[y+j][x*b2+k:(x+N)*b2:b2]) for j in range(N)))/(N*N))
        if d>9:g=(x*2//430,y*2//450);hit.setdefault(g,[]).append((round(d),x*2,y*2))
r=sorted(((len(v),max(v)) for v in hit.values()),reverse=True)
print(sys.argv[1].split('/')[-1],len(r),r[:16])
