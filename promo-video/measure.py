# python measure.py file.wav : loudness, peak, spectrum per section
import sys,subprocess,re,numpy as np,soundfile as sf
F='./node_modules/ffmpeg-static/ffmpeg';p=sys.argv[1]
o=subprocess.run([F,'-hide_banner','-nostats','-i',p,'-af','ebur128=peak=true','-f','null','-'],capture_output=True,text=True).stderr
print('I',re.findall(r'I:\s+(-?[\d.]+) LUFS',o)[-1],'LRA',re.findall(r'LRA:\s+(-?[\d.]+)',o)[-1],'TP',re.findall(r'Peak:\s+(-?[\d.]+)',o)[-1])
subprocess.run([F,'-y','-v','error','-i',p,'-ar','48000','-c:a','pcm_f32le','work/_m.wav']);x,sr=sf.read('work/_m.wav');print('samples>=0.999:',int((np.abs(x)>=.999).sum()),'crest dB',round(20*np.log10(np.abs(x).max()/np.sqrt((x**2).mean())),1))
B=[(20,60),(60,120),(120,250),(250,500),(500,1000),(1000,2000),(2000,4000),(4000,8000),(8000,16000)];print('sec   rms |',' '.join(f'{a:>5}' for a,_ in B),'| L-R')
for s in range(0,int(len(x)/sr),2):
  y=x[s*sr:(s+2)*sr];S=np.abs(np.fft.rfft(y.mean(1)*np.hanning(len(y))))**2;fr=np.fft.rfftfreq(len(y),1/sr);tot=S.sum()
  print(f'{s:3d} {20*np.log10(np.sqrt((y**2).mean())+1e-9):6.1f} |',' '.join(f'{10*np.log10(S[(fr>=a)&(fr<b)].sum()/tot+1e-9):5.0f}' for a,b in B),'|',round(20*np.log10(np.sqrt((y[:,0]**2).mean())/np.sqrt((y[:,1]**2).mean())),1))
