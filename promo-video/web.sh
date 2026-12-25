#!/bin/bash
# bash web.sh : the two landscape films for the website, from the frames of render.js: 1280x720, two passes, about 3.4 MB, and a poster each
# FPS=60|30, OUT=<folder>. Posters: the frame at POSTER seconds.
cd "$(dirname "$0")"; F=$PWD/node_modules/ffmpeg-static/ffmpeg; O=${OUT:-$HOME/Movies/WorkspaceMenu-3.0/web}; R=${FPS:-60}; mkdir -p "$O"
D=$(node -p "require('./work/cues-h.json').dur"); VB=$(node -p "Math.floor(3.4e6*8/$D/1000-96-28)")
one(){ local l=$1 P; P=$(mktemp -d); local V=(-framerate 60 -i work/frames/h-$l/%05d.png)
 local X="select='not(mod(n,$((60/R))))',setpts=N/$R/TB,scale=1280:720:flags=lanczos+accurate_rnd+full_chroma_int:out_color_matrix=bt709:out_range=tv,format=yuv420p"
 local C=(-r $R -c:v libx264 -preset veryslow -tune animation -b:v ${VB}k -maxrate 2500k -bufsize 5000k -profile:v high -g $((R*5)) -threads 4 -color_primaries bt709 -color_trc bt709 -colorspace bt709 -color_range tv -passlogfile "$P/p")
 "$F" -y -v error "${V[@]}" -t $D -vf "$X" "${C[@]}" -pass 1 -an -f null /dev/null &&
 "$F" -y -v error "${V[@]}" -i work/music-h.wav -t $D -map 0:v -map 1:a -vf "$X" "${C[@]}" -pass 2 -c:a aac_at -b:a 96k -ar 48000 -movflags +faststart -metadata title="WorkspaceMenu 3.0" "$O/film-$l.mp4" &&
 "$F" -y -v error -i work/frames/h-$l/$(printf %05d $(node -p "Math.round(${POSTER:-3.7}*60)")).png -vf scale=1280:720:flags=lanczos -c:v libwebp -quality 88 -compression_level 6 "$O/poster-$l.webp"; }
one zh & a=$!; one en & b=$!; wait $a; r=$?; wait $b || r=1; echo "web $R fps: $r"; exit $r
