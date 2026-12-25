# python sync.py file h|v : the frame on which each thing starts or stops in the finished file, against its cue (0 = on the frame)
import sys,json,subprocess,numpy as np
F='./node_modules/ffmpeg-static/ffmpeg';p,fmt=sys.argv[1:3];W,H=(540,960) if fmt=='v' else (960,540)
v=np.frombuffer(subprocess.run([F,'-v','error','-i',p,'-vf',f'scale={W}:{H}:flags=area','-pix_fmt','gray','-f','rawvideo','-'],capture_output=True).stdout,np.uint8).reshape(-1,H,W);off=[]
for k,w,t,x,y,ww,h in json.load(open(f'work/rects-{fmt}.json')):
  f=round(t*60);x,y,ww,h=[int(q/2) for q in(x,y,ww,h)]
  if ww<6 or h<6:continue
  r=v[f-10:f+10,y:y+h,x:x+ww].astype(np.float32);d=np.abs(np.diff(r,axis=0)).mean((1,2))      # d[i]: change from frame f-10+i to the next; d[9]: onto the cue's frame
  if w=='start':e=next((i for i in range(6,16) if d[i]>max(1.,3*np.median(d[2:7]))),None);n=None if e is None else e-9
  else:e=[i for i in range(4,13) if d[i]>.35*d[4:10].max()];n=None if not e else e[-1]-9
  off.append(n);print(f'{k:16s}{w:6s}{t:7.3f} frame {f}  off by {n}  |',' '.join(f'{q:.1f}' for q in d[5:14]))
ok=[a for a in off if a is not None];print('cues',len(off),'| worst',max(ok,key=abs),'frames | not seen',off.count(None))
