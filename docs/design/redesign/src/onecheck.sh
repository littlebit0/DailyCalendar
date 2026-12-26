#!/bin/zsh
# 1안 전체 화면의 글자 크기·대비·잘림·겹침 검사
V=${V:-1}; cd "${0:h}"; T=$(mktemp -d); i=0
for m in L K; do for g in 캘린더 일정 시간표,잊모기 설정 학사 시작·잠금 Android 태블릿 데스크톱 접근성,위젯 기준; do ((i++)); (perl -e 'alarm 60; exec @ARGV' "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir=$T/$i --allow-file-access-from-files --window-size=3400,9000 --dump-dom "file://$PWD/one.html?v=$V&g=$g&m=$m&check" 2>/dev/null | grep -o '<pre>.*</pre>' | sed 's/<[^>]*>//g' > $T/$i.txt; echo "[$m $g] $(cut -c1-${1:-1500} $T/$i.txt)" > $T/$i.out) & [ $((i%5)) -eq 0 ] && wait; done; done; wait
for k in {1..$i}; do cat $T/$k.out; done; rm -rf $T
