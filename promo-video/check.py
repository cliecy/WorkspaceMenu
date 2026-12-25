# python check.py file.mp4 h|v : everything that can be measured on the finished file
import sys,json,subprocess,re,struct,numpy as np,soundfile as sf
from scipy.signal import stft
F='./node_modules/ffmpeg-static/ffmpeg';FP='./node_modules/ffprobe-static/bin/darwin/arm64/ffprobe';p,fmt=sys.argv[1:3];J=json.load(open(f'work/cues-{fmt}.json'));tag=p.split('/')[-1]
i=json.loads(subprocess.run([FP,'-v','error','-count_frames','-show_streams','-show_format','-of','json',p],capture_output=True,text=True).stdout)
for s in i['streams']:print({k:s.get(k) for k in('codec_name','profile','width','height','pix_fmt','r_frame_rate','avg_frame_rate','nb_read_frames','duration','start_time','sample_rate','channels','bit_rate','color_space')if s.get(k)})
b=open(p,'rb');atoms=[];o=0
while True:
  b.seek(o);h=b.read(16)
  if len(h)<8:break
  n,k=struct.unpack('>I4s',h[:8]);n=struct.unpack('>Q',h[8:])[0] if n==1 else n;atoms.append(k.decode());o+=n
print('atoms',atoms,'faststart',atoms.index('moov')<atoms.index('mdat'),'size MB',round(o/1e6,1),'length',i['format']['duration'])
w,h=(96,170) if fmt=='v' else (170,96)
W,H=(270,480) if fmt=='v' else (480,270)
r=subprocess.run([F,'-v','error','-i',p,'-vf',f'scale={W}:{H}:flags=area','-pix_fmt','gray','-f','rawvideo','-'],capture_output=True).stdout
v=np.frombuffer(r,np.uint8).reshape(-1,H,W).astype(np.float32);d=np.abs(np.diff(v,axis=0)).mean((1,2))
print('frames',len(v),'expected',J['dur']*60,'| darkest frame mean',round(v.mean((1,2)).min(),1),'| exact repeats',int((d==0).sum()),'longest run',max([len(x) for x in re.findall('1+',''.join('1' if x==0 else '0' for x in d))]+[0]))
# a dropped frame would show as a jump: steps between frames against their neighbours, outside the planned cuts
cuts=[J['TL'][k] for k in('s3','s4')];big=[(round((n+1)/60,3),round(float(d[n]),1)) for n in range(2,len(d)-2) if d[n]>6 and d[n]>4*max(np.median(d[max(0,n-3):n+4]),.5)]
print('sudden changes',big)
subprocess.run([F,'-y','-v','error','-i',p,'-ac','1','-ar','48000',f'work/_{tag}.wav']);x,sr=sf.read(f'work/_{tag}.wav')
fr,t,Z=stft(x,sr,nperseg=512,noverlap=512-96);M=np.log1p(60*np.abs(Z)[fr>900]);fl=np.maximum(0,np.diff(M,axis=1)).sum(0);tm=t[1:]
rows=[]
for c in J['cues']:
  if c['k'] in('plane','whoosh','line1','line2'):continue
  m=(tm>c['t']-.05)&(tm<c['t']+.05);q=fl[m];pk=tm[m][q.argmax()];rows.append((c['k'],c['t'],round((pk-c['t'])*1000),round(q.max()/np.median(fl[(tm>c['t']-1)&(tm<c['t']+1)]),1)))
off=np.array([a[2] for a in rows]);print('onsets',len(rows),'| offset ms: median',np.median(off),'worst',off[np.abs(off).argmax()],'|',[a for a in rows if abs(a[2])>17 or a[3]<2])
for c in J['cues']:
  if c['k']=='plane':
    m=(np.arange(len(x))/sr>c['t']-.1)&(np.arange(len(x))/sr<c['end']+.1)
    print('plane',c['t'],c['end'])
np.save(f'work/diff-{tag}.npy',d)
