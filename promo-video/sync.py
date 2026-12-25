# python sync.py file h|v : the frame on which each thing stops (or switches) in the finished file, against its cue
import sys,json,subprocess,numpy as np
F='./node_modules/ffmpeg-static/ffmpeg';p,fmt=sys.argv[1:3];W,H=(540,960) if fmt=='v' else (960,540)
v=np.frombuffer(subprocess.run([F,'-v','error','-i',p,'-vf',f'scale={W}:{H}:flags=area','-pix_fmt','gray','-f','rawvideo','-'],capture_output=True).stdout,np.uint8).reshape(-1,H,W)
for k,t,x,y,w,h in json.load(open(f'work/rects-{fmt}.json')):
  f=round(t*60);x,y,w,h=[int(q/2) for q in(x,y,w,h)]
  if w<4 or h<4:print(k,t,'off screen');continue
  r=v[f-10:f+9,y:y+h,x:x+w].astype(np.float32);d=np.abs(np.diff(r,axis=0)).mean((1,2))   # d[i]: change from frame f-10+i to the next
  print(f'{k:12s} {t:7.4f} frame {f}  change per frame, {f-5}..{f+5}:',' '.join(f'{q:5.1f}'+('|' if j==4 else '') for j,q in enumerate(d[4:15])))
