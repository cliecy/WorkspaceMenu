// Records the README posters from the website (site/), slowed down and frame by frame.
//   python3 -m http.server 8931 -d site &
//   npm pack @fontsource/noto-sans-sc, unpack it, and set NOTO=<folder>/package/files (Chinese text in the pictures)
//   node docs/images/record.js hero|shapes|unplug|look en|zh     (needs playwright; writes frames to build/posters/)
//   ffmpeg -framerate 20 -i build/posters/hero-en/%04d.png -filter_complex \
//     "split[a][b];[a]palettegen=max_colors=160[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" docs/images/hero-en.gif
// look is a still: copy build/posters/look-<lang>.png.
// The website's own pictures come from here too: og (what a shared link shows, site/img/og*.png) and still (what the page shows
// without JavaScript, site/img/still*.webp, made with cwebp -q 82). They also need NOTO's neighbour @fontsource/jetbrains-mono:
// MONO=<folder>/package/files. Both fonts are under the SIL Open Font License. site/video/ and site/img/film*.webp are the 3.0 film and its covers.
const {chromium}=require('playwright');const fs=require('fs');const [,,scene,lang]=process.argv;const K=8,FPS=20;
const zh=lang=='zh';const N=(process.env.NOTO||'.')+'/noto-sans-sc-chinese-simplified-',OUT='build/posters';
const css={
 base:`.bar,.skip{display:none!important}body{overflow:hidden}*{scrollbar-width:none}
 ${zh?`@font-face{font-family:NSC;src:url(/nsc-900) format("woff2");font-weight:700 900}@font-face{font-family:NSC;src:url(/nsc-500) format("woff2");font-weight:100 600}:root{--head:Gabarito,NSC;--text:"Instrument Sans",NSC;--mono:Menlo,"DejaVu Sans Mono",NSC,monospace}`:`:root{--mono:"DejaVu Sans Mono",monospace}`}`,
 hero:`main>section:not(.hero),.end,.acts,.tag30,.hero .meta,.hero .lead{display:none!important}.hero{height:780px;padding-top:40px!important}.hero .row{margin:0!important}.stage{margin-top:28px!important}h1{font-size:${zh?153:112}px!important;margin-top:18px}
 .tag0{display:flex;align-items:center;gap:14px;font:700 32px/1 var(--head)}.tag0 img{width:50px;height:50px}.hero .plane{top:250px}`,
 shapes:`main>section:not(.lab),.end,.lab .ctl,.lab .lead{display:none!important}.lab{height:600px;padding:56px 0 0!important}.lays{margin-top:20px!important}.lays p{display:none}h2{font-size:${zh?112:118}px!important}.lays h3{font-size:23px}`,
 unplug:`main>section:not(.plug),.end,.plug .ctl,.plug h2 br,.plug .lead{display:none!important}.plug{height:700px;padding:52px 0 0!important}h2{font-size:${zh?134:109}px!important;white-space:nowrap}.rig{margin-top:44px!important;grid-template-columns:.66fr 1fr!important;gap:110px!important}.pc{font-size:22px!important}`,
 look:`main>section:not(.line),.end,.line .lead,.legend{display:none!important}.line{padding:52px 0 0!important}h2{font-size:${zh?122:124}px!important}.big{margin-top:48px!important;font-size:34px!important}`,
 og:`main>section:not(.hero),.end,.row:not(.wins *,.stage *),.hero .meta,.tag30,.stage .up{display:none!important}.hero{height:630px;padding-top:${zh?34:36}px!important;overflow:hidden}.hero .wrap{width:1104px;max-width:none;padding:0;margin:0 48px}h1{font-size:${zh?100:94}px!important;margin:0}
 .tag0{position:absolute;right:0;top:${zh?22:8}px;display:flex;align-items:center;gap:12px;font:800 30px/1 var(--head)}.tag0 img{width:46px;height:46px}.tag0 b{color:var(--cyan)}.hero .plane{left:760px;right:auto;top:-20px;width:480px}
 .stage{display:block!important;width:${zh?800:700}px;margin:${zh?36:30}px auto 0!important}.beyond{position:absolute;inset:0;opacity:.34}.beyond .win{opacity:1!important;transition:none!important}`,
 still:`main>section:not(.hero),.end,.sky,.hero .top{display:none!important}.hero{padding:0 0 60px!important}`};
const own=['og','still'].includes(scene); if(own&&!process.env.MONO)throw Error('set MONO, see the top');
if(own)css.base+='@font-face{font-family:JBM;src:url(/jbm-400) format("woff2")}'+(zh?':root{--mono:JBM,NSC,monospace}':':root{--mono:JBM,monospace}');
const H={hero:780,shapes:590,unplug:700,look:492,og:630,still:900}[scene], still=own||scene=='look';
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1200,height:H},deviceScaleFactor:still&&scene!='og'?2:1});
await p.route('**/nsc-*',r=>r.fulfill({path:N+r.request().url().slice(-3)+'-normal.woff2',contentType:'font/woff2'}));
if(own)await p.route('**/jbm-400',r=>r.fulfill({path:process.env.MONO+'/jetbrains-mono-latin-400-normal.woff2',contentType:'font/woff2'}));
await p.addInitScript(k=>{const s=setTimeout,i=setInterval;window.setTimeout=(f,t=0,...a)=>s(f,t*k,...a);window.setInterval=(f,t=0,...a)=>i(f,t*k,...a)},still?1:K);
await p.route(/\/(zh\/)?$/,async r=>{const q=await r.fetch();let t=await q.text();t=t.replace('</head>',`<style>${css.base}${css[scene]}</style></head>`);if(scene=='unplug')t=t.replace(/(<section class="plug">[\s\S]*?)<br>/,zh?'$1':'$1 ');if(scene=='hero')t=t.replace('<h1>',`<div class="tag0"><img src="${zh?'../':''}img/icon.webp">WorkspaceMenu</div><h1>`);if(scene=='og')t=t.replace('<h1>',`<div class="tag0"><img src="${zh?'../':''}img/icon.webp"><span>WorkspaceMenu <b>3.0</b></span></div><h1>`);await r.fulfill({response:q,body:t})});
const c=await p.context().newCDPSession(p);await c.send('Animation.enable');if(!still)await c.send('Animation.setPlaybackRate',{playbackRate:1/K});
await p.goto('http://127.0.0.1:8931/'+(zh?'zh/':''));await p.evaluate(()=>document.fonts.ready);
// The long row with its second window in use. In og the windows past the edges of the display are drawn too, faintly.
if(own){await p.evaluate(()=>document.querySelector('.mom:nth-child(2)').click());await p.waitForTimeout(2150);
 await p.evaluate(og=>{document.querySelectorAll('.mb time').forEach(e=>e.textContent='10:30');if(og){const s=document.querySelector('.main .scr'),w=s.querySelector('.wins'),c=w.cloneNode(true),r=s.getBoundingClientRect();
  const d=document.createElement('div');d.className='beyond';d.style.cssText=`left:${s.clientLeft}px;top:${s.clientTop}px;width:${s.clientWidth}px;height:${s.clientHeight}px`;d.append(c);s.parentNode.prepend(d)}},scene=='og');await p.waitForTimeout(scene=='og'?60:0);
 fs.mkdirSync(OUT,{recursive:true});await(scene=='og'?p:p.locator('.stage')).screenshot({path:`${OUT}/${scene}-${lang}.png`});await b.close();return}
if(still){await p.waitForTimeout(500);await p.screenshot({path:`${OUT}/${scene}-${lang}.png`});await b.close();return}
const click=s=>()=>p.evaluate(s=>document.querySelector(s).click(),s), key=k=>()=>p.keyboard.press(k);
const plan={hero:[[4.6,key('Alt+Digit1')],[4.7,key('Alt+Slash')],[5.7,key('Alt+Slash')],[6.7,key('Alt+Slash')]],
 shapes:[[0,click('#less')],[.7,click('#plus')],[1.4,click('#plus')],[2.1,click('#plus')],[3.0,click('#turn')],[4.0,click('#less')],[4.6,click('#less')],[5.3,click('#turn')]],
 unplug:[[1.1,click('#pull')],[3.4,click('#pull')]]}[scene], len={hero:7.8,shapes:6.2,unplug:5.0}[scene];
const d=`${OUT}/${scene}-${lang}`;fs.rmSync(d,{recursive:true,force:true});fs.mkdirSync(d,{recursive:true});const t0=Date.now();let late=0;
for(let f=0;f<len*FPS;f++){const t=f/FPS;while(plan.length&&plan[0][0]<=t+1e-6)await plan.shift()[1]();const due=t0+t*1000*K,w=due-Date.now();if(w>0)await p.waitForTimeout(w);else late=Math.max(late,-w/K);await p.screenshot({path:`${d}/${String(f).padStart(4,'0')}.png`})}
console.log(scene,lang,'max late ms',Math.round(late));await b.close()})()
