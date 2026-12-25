#!/bin/bash
# Everything again: bash all.sh   (frames, sound, videos). SLOT=<command> in front of every heavy step, two at a time.
set -e; cd "$(dirname "$0")"; O=${OUT:-$HOME/Movies/WorkspaceMenu-3.0}; export WORKERS=${WORKERS:-5}; mkdir -p "$O" work; [ -n "$KEEP" ] || rm -rf work/frames
s(){ if [ -n "$SLOT" ]; then "$SLOT" "$@"; else "$@"; fi; }
node cues.js h; node cues.js v
s ./venv/bin/python music.py h & s ./venv/bin/python music.py v & wait
one(){ s node render.js $1 $2 && s bash encode.sh $1 $2 "$O/WorkspaceMenu-3.0-$3.mp4"; }
one zh h zh-landscape-1920x1080 & a=$!; one zh v zh-vertical-1080x1920 & b=$!; wait $a; wait $b; one en h en-landscape-1920x1080
echo finished
