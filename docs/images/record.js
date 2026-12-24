// Records the README posters from the website (site/), slowed down and frame by frame.
//   python3 -m http.server 8931 -d site &
//   npm pack @fontsource/noto-sans-sc, unpack it, and set NOTO=<folder>/package/files (Chinese text in the pictures)
//   node docs/images/record.js hero|shapes|unplug|look en|zh     (needs playwright; writes frames to build/posters/)
//   ffmpeg -framerate 20 -i build/posters/hero-en/%04d.png -filter_complex \
//     "split[a][b];[a]palettegen=max_colors=160[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" docs/images/hero-en.gif
// look is a still: copy build/posters/look-<lang>.png.
const {chromium}=require('playwright');const fs=require('fs');const [,,scene,lang]=process.argv;const K=8,FPS=20;
const zh=lang=='zh';const N=(process.env.NOTO||'.')+'/noto-sans-sc-chinese-simplified-',OUT='build/posters';
const css={
 base:`.bar,.skip{display:none!important}body{overflow:hidden}*{scrollbar-width:none}
 ${zh?`@font-face{font-family:NSC;src:url(/nsc-900) format("woff2");font-weight:700 900}@font-face{font-family:NSC;src:url(/nsc-500) format("woff2");font-weight:100 600}:root{--head:Gabarito,NSC;--text:"Instrument Sans",NSC;--mono:Menlo,"DejaVu Sans Mono",NSC,monospace}`:`:root{--mono:"DejaVu Sans Mono",monospace}`}`,
 hero:`main>section:not(.hero),.end,.acts,.hero .meta,.hero .lead{display:none!important}.hero{height:780px;padding-top:40px!important}.hero .row{margin:0!important}.stage{margin-top:28px!important}h1{font-size:${zh?153:112}px!important;margin-top:18px}
 .tag0{display:flex;align-items:center;gap:14px;font:700 32px/1 var(--head)}.tag0 img{width:50px;height:50px}.hero .plane{top:250px}`,
 shapes:`main>section:not(.lab),.end,.lab .ctl,.lab .lead{display:none!important}.lab{height:600px;padding:56px 0 0!important}.lays{margin-top:20px!important}.lays p{display:none}h2{font-size:${zh?112:118}px!important}.lays h3{font-size:26px}`,
 unplug:`main>section:not(.plug),.end,.plug .ctl,.plug h2 br,.plug .lead{display:none!important}.plug{height:700px;padding:52px 0 0!important}h2{font-size:${zh?134:109}px!important;white-space:nowrap}.rig{margin-top:44px!important;grid-template-columns:.66fr 1fr!important;gap:110px!important}.pc{font-size:22px!important}`,
 look:`main>section:not(.line),.end,.line .lead,.legend{display:none!important}.line{padding:52px 0 0!important}h2{font-size:${zh?122:124}px!important}.big{margin-top:48px!important;font-size:34px!important}`};
const H={hero:780,shapes:590,unplug:700,look:492}[scene], still=scene=='look';
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1200,height:H},deviceScaleFactor:still?2:1});
await p.route('**/nsc-*',r=>r.fulfill({path:N+r.request().url().slice(-3)+'-normal.woff2',contentType:'font/woff2'}));
await p.addInitScript(k=>{const s=setTimeout,i=setInterval;window.setTimeout=(f,t=0,...a)=>s(f,t*k,...a);window.setInterval=(f,t=0,...a)=>i(f,t*k,...a)},still?1:K);
await p.route(/\/(zh\/)?$/,async r=>{const q=await r.fetch();let t=await q.text();t=t.replace('</head>',`<style>${css.base}${css[scene]}</style></head>`);if(scene=='unplug')t=t.replace(/(<section class="plug">[\s\S]*?)<br>/,zh?'$1':'$1 ');if(scene=='hero')t=t.replace('<h1>',`<div class="tag0"><img src="${zh?'../':''}img/icon.webp">WorkspaceMenu</div><h1>`);await r.fulfill({response:q,body:t})});
const c=await p.context().newCDPSession(p);await c.send('Animation.enable');if(!still)await c.send('Animation.setPlaybackRate',{playbackRate:1/K});
await p.goto('http://127.0.0.1:8931/'+(zh?'zh/':''));await p.evaluate(()=>document.fonts.ready);
if(still){await p.waitForTimeout(500);await p.screenshot({path:`${OUT}/${scene}-${lang}.png`});await b.close();return}
const click=s=>()=>p.evaluate(s=>document.querySelector(s).click(),s), key=k=>()=>p.keyboard.press(k);
const plan={hero:[[4.6,key('Alt+Digit1')],[4.7,key('Alt+Slash')],[5.7,key('Alt+Slash')],[6.7,key('Alt+Slash')]],
 shapes:[[0,click('#less')],[.7,click('#plus')],[1.4,click('#plus')],[2.1,click('#plus')],[3.0,click('#turn')],[4.0,click('#less')],[4.6,click('#less')],[5.3,click('#turn')]],
 unplug:[[1.1,click('#pull')],[3.4,click('#pull')]]}[scene], len={hero:7.8,shapes:6.2,unplug:5.0}[scene];
const d=`${OUT}/${scene}-${lang}`;fs.rmSync(d,{recursive:true,force:true});fs.mkdirSync(d,{recursive:true});const t0=Date.now();let late=0;
for(let f=0;f<len*FPS;f++){const t=f/FPS;while(plan.length&&plan[0][0]<=t+1e-6)await plan.shift()[1]();const due=t0+t*1000*K,w=due-Date.now();if(w>0)await p.waitForTimeout(w);else late=Math.max(late,-w/K);await p.screenshot({path:`${d}/${String(f).padStart(4,'0')}.png`})}
console.log(scene,lang,'max late ms',Math.round(late));await b.close()})()
