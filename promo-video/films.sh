#!/bin/bash
# bash films.sh : the three videos from the cues and the sound that are there already
cd "$(dirname "$0")"; O=${OUT:-$HOME/Movies/WorkspaceMenu-3.0}; export WORKERS=${WORKERS:-5}
s(){ if [ -n "$SLOT" ]; then "$SLOT" "$@"; else "$@"; fi; }
one(){ s node render.js $1 $2 && s bash encode.sh $1 $2 "$O/WorkspaceMenu-3.0-$3.mp4" && echo "made $3"; }
one zh h zh-landscape-1920x1080 & a=$!; one zh v zh-vertical-1080x1920 & b=$!; wait $a; r=$?; one en h en-landscape-1920x1080 || r=1; wait $b || r=1; echo "finished $r"; exit $r
