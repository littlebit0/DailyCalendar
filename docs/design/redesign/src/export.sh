#!/bin/zsh
# 1안 전체를 스크립트 없는 HTML 한 파일로 저장 (Figma로 보낼 파일)
V=${V:-1}; cd "${0:h}"; P=$(mktemp -d)
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --allow-file-access-from-files --user-data-dir=$P --virtual-time-budget=4000 --dump-dom "file://$PWD/one.html?v=$V&all" > $P/o.html 2>/dev/null
python3 -I - $P/o.html base.css one.css ../${V}안-전체.html <<'P'
import sys,re
h=open(sys.argv[1]).read()
h=re.sub(r'<script\b[\s\S]*?</script>','',h); h=re.sub(r'<link[^>]*>','',h)
css=''.join(open(f).read() for f in sys.argv[2:4])
h=h.replace('<style>','<style>'+css+'</style><style>',1)
if not h.lower().startswith('<!doctype'): h='<!DOCTYPE html>'+h
open(sys.argv[4],'w').write(h); print(len(h),'bytes, sections',h.count('class="sec"'),'screens',h.count('class="fr"'),'undefined',h.count('undefined'),'color-mix',h.count('color-mix'))
P
rm -rf $P
