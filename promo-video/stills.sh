#!/bin/bash
# bash stills.sh zh|en h|v cols width t1 t2 ...  -> work/<lang>-<fmt>.png, a sheet of single frames
l=$1 f=$2 c=$3 w=$4; shift 4; mkdir -p work/st; rm -f work/st/$l$f*; n=0; for t in "$@"; do a[$((n%4))]+=" $t"; n=$((n+1)); done
for k in 0 1 2 3; do [ -n "${a[$k]}" ] && node still.js $l $f work/st/$l$f ${a[$k]} & done; wait
./venv/bin/python sheet.py work/$l-$f.png $c $w work/st/$l$f*.png
