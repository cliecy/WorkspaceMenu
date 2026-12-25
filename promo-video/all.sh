#!/bin/bash
# everything again: bash all.sh   (frames, sound, videos; the three versions side by side)
set -e; cd "$(dirname "$0")"; O=${OUT:-$HOME/Movies/WorkspaceMenu-promo}; export WORKERS=${WORKERS:-3}; mkdir -p "$O" work; rm -rf work/frames
node render.js zh h & a=$!; node render.js en h & b=$!; node render.js zh v & c=$!; wait $a; wait $b; wait $c
./venv/bin/python music.py h & a=$!; ./venv/bin/python music.py v & b=$!; wait $a; wait $b
bash encode.sh zh h "$O/WorkspaceMenu-zh-landscape-1920x1080.mp4"
bash encode.sh en h "$O/WorkspaceMenu-en-landscape-1920x1080.mp4"
bash encode.sh zh v "$O/WorkspaceMenu-zh-vertical-1080x1920.mp4"
