#!/bin/zsh
# 사용: ./one.sh <출력이름> <쿼리> <폭> <높이>
cd "$(dirname $0)"; O=${OUT:-..}; mkdir -p $O
P=$(mktemp -d); "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files --user-data-dir=$P --window-size=$3,$4 --force-device-scale-factor=${S:-1} --virtual-time-budget=3000 --enable-logging=stderr --screenshot=$O/$1.png "file://$PWD/one.html?v=${V:-1}&$2" 2>&1 | grep CONSOLE | cut -c1-400; rm -rf $P
