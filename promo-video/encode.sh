#!/bin/bash
# bash encode.sh zh|en h|v output.mp4
F=./node_modules/ffmpeg-static/ffmpeg; D=$(node -p "require('./work/cues-$2.json').dur")
$F -y -v error -framerate 60 -i work/frames/$2-$1/%05d.png -i work/music-$2.wav -t $D -map 0:v -map 1:a \
 -vf "scale=out_color_matrix=bt709:out_range=tv:flags=accurate_rnd+full_chroma_int,format=yuv420p" -c:v libx264 -preset slow -crf 15 -maxrate 24M -bufsize 36M -profile:v high -g 120 -threads 8 \
 -color_primaries bt709 -color_trc bt709 -colorspace bt709 -color_range tv -c:a aac -b:a 320k -ar 48000 -movflags +faststart -metadata title="WorkspaceMenu 3.0" "$3"
