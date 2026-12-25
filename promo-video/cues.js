// node cues.js h|v : the times of all sounds, from the film itself
const {open}=require('./page');(async()=>{const f=process.argv[2],{b,p}=await open('zh',f);require('fs').writeFileSync(`work/cues-${f}.json`,JSON.stringify(await p.evaluate(()=>({dur:TL.dur,TL,cues:CUES}))));await b.close()})()
