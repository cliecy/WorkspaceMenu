// node render.js zh|en h|v [from to] : every film frame as a PNG in work/frames/<fmt>-<lang>/, from time values only.
// Frames with fast movement are the average (in linear light) of up to 14 exposures over half a frame: motion blur.
const {open}=require('./page'),{launch}=require('./browser'),sharp=require('sharp'),fs=require('fs');sharp.concurrency(1);
const LIN=new Float32Array(256).map((_,i)=>{const c=i/255;return c<=.04045?c/12.92:((c+.055)/1.055)**2.4}),INV=new Uint8Array(65536).map((_,i)=>{const c=i/65535;return Math.round(255*(c<=.0031308?c*12.92:1.055*c**(1/2.4)-.055))});
(async()=>{const [,,lang,fmt,a,b]=process.argv,W=+process.env.WORKERS||8,dir=`work/frames/${fmt}-${lang}`;fs.mkdirSync(dir,{recursive:true});
const ps=await Promise.all(Array.from({length:W},async()=>open(lang,fmt,await launch())));const dur=await ps[0].p.evaluate(()=>TL.dur);
fs.writeFileSync(`work/cues-${fmt}.json`,JSON.stringify(await ps[0].p.evaluate(()=>({dur:TL.dur,TL,cues:CUES}))));
let f=a?Math.round(a*60):0;const end=b?Math.round(b*60):dur*60,exp=[];const t0=Date.now();
await Promise.all(ps.map(async({b,p})=>{const c=await p.context().newCDPSession(p);
 const shot=async t=>{await p.evaluate(t=>render(t),t);return Buffer.from((await c.send('Page.captureScreenshot',{format:'png',optimizeForSpeed:true})).data,'base64')};
 while(f<end){const n=f++,t=n/60,m=await p.evaluate(t=>motion(t,1/120),t),N=m<2.5?1:Math.min(14,Math.ceil(m/5)+1);exp[n]=N;const out=`${dir}/${String(n).padStart(5,'0')}.png`;
  if(N==1){await sharp(await shot(t)).removeAlpha().png({compressionLevel:2}).toFile(out);continue}
  let acc,info;for(let k=0;k<N;k++){const r=await sharp(await shot(t+(k+.5)/N/120)).removeAlpha().raw().toBuffer({resolveWithObject:true});info=r.info;acc=acc||new Float32Array(r.data.length);const d=r.data;for(let i=0;i<d.length;i++)acc[i]+=LIN[d[i]]}
  const o=Buffer.allocUnsafe(acc.length);for(let i=0;i<o.length;i++)o[i]=INV[(acc[i]/N*65535+.5)|0];await sharp(o,{raw:{width:info.width,height:info.height,channels:3}}).png({compressionLevel:2}).toFile(out)}
 await b.close()}));
const e=exp.filter(Boolean);console.log(`${fmt}-${lang}: ${e.length} frames, ${e.reduce((a,b)=>a+b,0)} exposures, ${((Date.now()-t0)/1000).toFixed(0)} s`)})()
