#!/bin/bash
# All checks on the three finished files, side by side: work/final/<name>-*.txt and a contact sheet each (one frame a second)
cd "$(dirname "$0")"; O=${OUT:-$HOME/Movies/WorkspaceMenu-3.0}; F=./node_modules/ffmpeg-static/ffmpeg; P=./venv/bin/python; mkdir -p work/final; rm -f work/final/*
node sync.js h & node sync.js v & wait
one(){ v=$O/WorkspaceMenu-3.0-$1.mp4; n=work/final/$1
 $P check.py $v $2 > $n-1check.txt 2>&1 & $P sync.py $v $2 > $n-2sync.txt 2>&1 &
 $F -hide_banner -nostats -i $v -vf "blackdetect=d=0.02:pix_th=0.08" -an -f null - 2>&1 | grep black_start > $n-black.txt &
 $F -hide_banner -nostats -i $v -af ebur128=peak=true -vn -f null - 2>&1 | grep -E ' I:|LRA:|Peak:' > $n-3loud.txt &
 $F -y -v error -i $v -vf "fps=1:start_time=0.5,scale=$3,tile=$4:padding=6:color=gray" -frames:v 1 $n.png & wait; }
one zh-landscape-1920x1080 h 480:270 6x7 & one en-landscape-1920x1080 h 480:270 6x7 & one zh-vertical-1080x1920 v 216:384 11x4 & wait
