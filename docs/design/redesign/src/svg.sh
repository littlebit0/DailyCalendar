#!/bin/zsh
# 1안 전체를 묶음별 SVG로 저장. Figma 화면에 끌어 놓으면 편집 가능한 레이어가 된다.
V=${V:-1}; cd "${0:h}"; P=$(mktemp -d); D="../${V}안-Figma용"; mkdir -p $D
perl -e 'alarm 110; exec @ARGV' "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --allow-file-access-from-files --user-data-dir=$P --window-size=4000,3000 --timeout=90000 --virtual-time-budget=60000 --enable-logging=stderr --dump-dom "file://$PWD/one.html?v=$V&all&f&svg" > $P/o.html 2> $P/e.txt; grep CONSOLE $P/e.txt | cut -c1-500
python3 -I - $P/o.html $D <<'P'
import sys,re,json,base64,xml.dom.minidom as x
h=open(sys.argv[1]).read(); m=re.search(r'<pre id="out">([^<]*)',h)
if not m: print(h[-800:]); sys.exit(1)
for n,s in json.loads(base64.b64decode(m[1])):
    x.parseString(s.encode()); open(f'{sys.argv[2]}/{int(n.split()[0]):02d} {n.split(" ",1)[1]}.svg','w').write(s); print(n,len(s)//1024,'KB',s.count('<text'),'글자')
P
rm -rf $P
# Figma 콘솔로 한 번에 넣을 때 쓰는 묶음 파일
python3 -I - $D $V <<'P'
import sys,json,glob,os,re
o={}
for f in sorted(glob.glob(sys.argv[1]+'/*.svg')):
    s=open(f).read(); s=re.sub(r'(font-family="Noto Sans JP"[^>]*font-weight=)"600"',r'\1"700"',s); open(f,'w').write(s); o[os.path.basename(f)[:-4]]=s
json.dump(o,open(sys.argv[1]+'/../'+sys.argv[2]+'안-묶음.json','w'),ensure_ascii=False)
P
