#!/bin/bash
# all checks on the three finished files, side by side
cd "$(dirname "$0")"; O=~/Movies/WorkspaceMenu-promo; F=./node_modules/ffmpeg-static/ffmpeg; P=./venv/bin/python; mkdir -p work/final; rm -f work/final/*
node sync.js h & node sync.js v & wait
one(){ v=$O/WorkspaceMenu-$1.mp4; n=work/final/$1
 $P check.py $v $2 > $n-1check.txt & $P sync.py $v $2 | cut -c1-124 > $n-2sync.txt &
 $F -hide_banner -nostats -i $v -vf "blackdetect=d=0.02:pix_th=0.08" -an -f null - 2>&1 | grep black_start > $n-black.txt &
 $F -y -v error -i $v -vf "fps=1:start_time=0,scale=$3,tile=$4:padding=5:color=gray" -frames:v 1 $n.png & wait; }
one zh-landscape-1920x1080 h 480:270 6x6 & one en-landscape-1920x1080 h 480:270 6x6 & one zh-vertical-1080x1920 v 216:384 9x3 & wait
for f in zh-landscape-1920x1080 en-landscape-1920x1080 zh-vertical-1080x1920; do $P measure.py $O/WorkspaceMenu-$f.mp4 | head -2 > work/final/$f-3loud.txt; done
