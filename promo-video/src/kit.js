// Shared by all films: maths, made-up apps, windows, titles, camera. A film is a pure function of time: render(t) sets every element for second t. No clocks, no transitions.
const Q=new URLSearchParams(location.search),zh=(Q.get('lang')||'zh')=='zh',V=Q.get('fmt')=='v';document.documentElement.lang=zh?'zh-Hans':'en';
const FW=V?1080:1920,FH=V?1920:1080,T=(e,c)=>zh?c:e,film=document.getElementById('film');
document.documentElement.style.setProperty('--FW',FW+'px');document.documentElement.style.setProperty('--FH',FH+'px');
const WALL='#1420c8',INK='#0b0d2c',CYAN='#12e0d6',BLUE='#0a62ff';
// ---- maths
const cl=(x,a=0,b=1)=>Math.min(b,Math.max(a,x)),mix=(a,b,p)=>a+(b-a)*p,P=(t,a,b)=>cl((t-a)/(b-a)),mixA=(a,b,p)=>a.map((v,i)=>mix(v,b[i],p));
const inC=x=>x*x*x,inQ=x=>x*x,outC=x=>1-(1-x)**3,outE=x=>x>=1?1:1-2**(-10*x),io=x=>x<.5?8*x**4:1-(-2*x+2)**4/2,ioS=x=>x*x*(3-2*x);
const ring=(t,T0,f=5,k=9)=>t<T0?0:Math.sin((t-T0)*f*2*Math.PI)*Math.exp(-(t-T0)*k);   // what is left of an impact
const hit=(t,T0,k=9)=>t<T0?0:Math.exp(-(t-T0)*k);
const landP=(t,T0,d)=>{const x=P(t,T0-d,T0);return x<1?.25*x*x+.75*x**3.4:1};       // speeds up and stops dead at T0
const snap=x=>outE(cl(x));
// ---- layouts, same rules as site/main.js
const turnR=([x,y,w,h])=>[y,x,h,w];
function slots(lay,n,v){let o;if(n==1)return[[0,0,1,1]];
 if(lay=='main')o=[[0,0,.6,1],...Array.from({length:n-1},(_,i)=>[.6,i/(n-1),.4,1/(n-1)])];
 else if(lay=='even')o=Array.from({length:n},(_,i)=>[i/n,0,1/n,1]);
 else if(lay=='grid'){const c=Math.ceil(Math.sqrt(n)),r=Math.ceil(n/c);o=Array.from({length:n},(_,i)=>{const q=Math.floor(i/c),k=q==r-1?n-c*q:c;return[(i%c)/k,q/r,1/k,1/r]})}
 else if(lay=='centered'){if(n==2)return slots('main',2,v);const s=.25,l=Math.floor((n-1)/2),r=n-1-l;o=[[s,0,.5,1],...Array.from({length:r},(_,i)=>[.75,i/r,s,1/r]),...Array.from({length:l},(_,i)=>[0,i/l,s,1/l])]}
 else{o=[];let r=[0,0,1,1],a=true;for(let i=0;i<n;i++){if(i==n-1){o.push(r);break}const[x,y,w,h]=r;o.push(a?[x,y,w/2,h]:[x,y,w,h/2]);r=a?[x+w/2,y,w/2,h]:[x,y+h/2,w,h/2];a=!a}}
 return v?o.map(turnR):o}
// ---- made-up apps: the site's drawings; each language has its own content
const S=p=>`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">${p}</svg>`;
const PL=(a='#fff',b='#a9d4ff')=>`<path d="M3 15 45 3 27 37 20 24z" fill="${a}"/><path d="M45 3 20 24l-2 14 7-7z" fill="${b}"/>`;
const APPS={web:[T('Browser','浏览器'),'#0a62ff',S('<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c5 5 5 13 0 18M12 3c-5 5-5 13 0 18"/>'),T('How to fold a better plane','怎样折出更好的纸飞机')],
 code:[T('Code','代码'),'#3a3f8f',S('<path d="m8 6-6 6 6 6M16 6l6 6-6 6"/>'),T('Glider.swift','纸飞机.swift')],
 term:[T('Terminal','终端'),'#0b0d2c',S('<path d="m4 7 5 5-5 5M12 18h8"/>'),T('Terminal','终端')],
 mail:[T('Mail','邮件'),'#14a5ff',S('<rect x="2" y="5" width="20" height="14" rx="2"/><path d="m3 7 9 7 9-7"/>'),T('Inbox','收件箱')],
 music:[T('Music','音乐'),'#ff3b5c',S('<path d="M9 18V5l11-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="17" cy="16" r="3"/>'),T('Now playing','正在播放')],
 chat:[T('Chat','聊天'),'#00a89f',S('<path d="M4 4h16v12H10l-5 4v-4H4z"/>'),T('Flying club','飞行俱乐部')],
 notes:[T('Notes','备忘录'),'#e0a800',S('<path d="M5 6h14M5 12h14M5 18h8"/>'),T('Saturday','星期六')],
 cal:[T('Calendar','日历'),'#e5304f',S('<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>'),T('This week','本周')]};
APPS.wind=[...APPS.web];APPS.wind[3]=T('Wind forecast','风力预报');
const ico=a=>`<span class="ico" style="--c:${APPS[a][1]}">${APPS[a][2]}</span>`;
const skyS='<svg viewBox="0 0 300 120" preserveAspectRatio="xMidYMid slice"><path d="M0 92q80-34 160-8t140-14v50H0z" fill="#12e0d6"/><path d="M0 106q90-22 180-4t120-8v26H0z" fill="#0a62ff"/><path d="M20 78q70-60 150-32" fill="none" stroke="#1420c8" stroke-width="2.5" stroke-dasharray="1 8" stroke-linecap="round"/><g transform="translate(172 18) scale(1.15)">'+PL()+'</g></svg>';
const B={
 web:`<div class="p-web"><div class="pic">${skyS}</div><h4>${APPS.web[3]}</h4><p>${T('Start with a sharp centre crease. Every fold after it copies its mistakes.','先压出一条锋利的中线。后面每一折，都会照抄它的误差。')}</p><p>${T('Keep the nose heavy and the wings level. Throw it flat, not hard.','机头要重，机翼要平。平着送出去，不要用力甩。')}</p></div>`,
 wind:`<div class="p-web"><h4>${T('Saturday: light wind','星期六：微风')}</h4><svg viewBox="0 0 200 110" style="width:100%"><rect width="200" height="110" rx="8" fill="#e9fdff"/>${[34,52,40,68,82,60,44].map((h,i)=>`<rect x="${14+i*26}" y="${100-h}" width="16" height="${h}" rx="4" fill="${i==4?'#1420c8':'#12e0d6'}"/>`).join('')}</svg><p style="margin-top:8px">${T('Best at half past ten.','十点半最合适。')}</p></div>`,
 code:zh?`<div class="p-code"><span class="k">struct</span> <span class="f">纸飞机</span> {
  <span class="k">var</span> 机头 = <span class="s">12.0</span>  <span class="c">// 克</span>
  <span class="k">var</span> 机翼 = <span class="s">18.5</span>  <span class="c">// 厘米</span>

  <span class="k">func</span> <span class="f">起飞</span>(角度: <span class="f">Double</span>) {
    <span class="k">guard</span> 角度 &lt; <span class="s">15</span> <span class="k">else</span> { <span class="k">return</span> }
    天空.接住(<span class="k">self</span>)
  }
}</div>`:`<div class="p-code"><span class="k">struct</span> <span class="f">Glider</span> {
  <span class="k">var</span> nose = <span class="s">12.0</span>  <span class="c">// grams</span>
  <span class="k">var</span> wing = <span class="s">18.5</span>  <span class="c">// cm</span>

  <span class="k">func</span> <span class="f">launch</span>(at angle: <span class="f">Double</span>) {
    <span class="k">guard</span> angle &lt; <span class="s">15</span> <span class="k">else</span> { <span class="k">return</span> }
    sky.accept(<span class="k">self</span>)
  }
}</div>`,
 term:zh?`<div class="p-term"><span class="g">~ ›</span> ls 飞行记录
第一次.txt  第二次.txt
<span class="g">~ ›</span> cat 第二次.txt
<span class="d">飞了 21 米
落在楼梯口
机头还能再重一点</span>
<span class="g">~ ›</span> ▌</div>`:`<div class="p-term"><span class="g">~ ›</span> ls flights
first.txt  second.txt
<span class="g">~ ›</span> cat second.txt
<span class="d">Flew 21 metres
Landed by the stairs
Needs a heavier nose</span>
<span class="g">~ ›</span> ▌</div>`,
 mail:`<ul class="p-mail">${T([['Mika','The big sheet of paper arrived'],['Jun','Wind looks good for Saturday'],['Print shop','Your wing stickers are ready'],['Ana','Photos from the bridge']],[['阿俊','那张大纸到了'],['小雨','星期六风向不错'],['打印店','机翼贴纸可以取了'],['老周','桥上拍的照片']]).map(([a,b])=>`<li><b>${a}</b><span>${b}</span></li>`).join('')}</ul>`,
 music:`<div class="p-music"><div class="art"><svg viewBox="0 0 48 48"><circle cx="34" cy="14" r="9" fill="#ffd37a"/><g transform="translate(4 12) scale(.7)">${PL()}</g></svg></div><div><h4>${T('Tailwind','顺风')}</h4><p>${T('The Paper Routes','纸上航线')}</p><u></u></div></div>`,
 chat:`<ul class="p-chat">${T(['Bridge or park?','Bridge. More air.','Bringing the big one','10:30, by the stairs'],['去桥上还是公园？','桥上，风大。','我带那架大的','十点半，楼梯口见']).map((s,i)=>`<li class="${i%2?'me':''}">${s}</li>`).join('')}</ul>`,
 notes:`<div class="p-notes"><h4>${APPS.notes[3]}</h4><ul>${T(['A3 paper, 20 sheets','Tape measure','Chalk for the landing line','Coffee'],['大张白纸 20 张','卷尺','画落地线的粉笔','咖啡']).map((s,i)=>`<li class="${i<2?'ok':''}">${s}</li>`).join('')}</ul></div>`,
 cal:`<div class="p-cal">${[21,22,23,24,25,28,29,30,31,1].map((d,i)=>`<b class="${i==3?'r':i==6||i==1?'e':''}">${d}</b>`).join('')}</div>`};
const el=(c,par,html='',tag='div')=>{const e=document.createElement(tag);e.className=c;e.innerHTML=html;par.append(e);return e};
const winH=a=>`<div class="tb"><button class="x"><i></i></button><i class="y"></i><i class="z"></i><span>${APPS[a][3]}</span></div><div class="bd">${B[a]}</div>`;
const mkWin=(a,par)=>el('win on'+(a=='code'||a=='term'?' dark':''),par,winH(a));
const vis=(e,on)=>{e.style.display=on?'':'none';return on};
const tracked=[];                                             // [element] whose movement decides how many exposures a frame needs
const put=(e,x,y,w,h,s=1,r=0)=>{e.style.width=w+'px';e.style.height=h+'px';e.style.transform=`translate(${x}px,${y}px)`+(r?` rotate(${r}deg)`:'')+(s!=1?` scale(${s})`:'')};
// ---- titles
function title(par,parts,{x,y,w,size,color,align='left',lh=1.02}){               // parts: lines, each a list of phrases
 const o={ph:[],box:[]};let fs=size;const cv=document.createElement('canvas').getContext('2d');
 parts.forEach(l=>{cv.font=`900 200px Gabarito,NSC`;cv.letterSpacing='-4px';fs=Math.min(fs,w/cv.measureText(l.join('')).width*200)});
 parts.forEach((l,i)=>{const e=el('ttl',par);e.style.cssText+=`font-size:${fs}px;color:${color};width:${w}px;text-align:${align};transform:translate(${x}px,${y+i*fs*lh}px)`;
  l.forEach(s=>{const ph=[];for(const wd of s.split(/(?<= )/)){const g=zh?e:el('',e,'','span');for(const c of wd){const k=el('',g,'','span');k.textContent=c;if(c==' ')k.style.width='.26em';ph.push(k)}}o.ph.push(ph)});o.box.push(e)});
 o.fs=fs;o.els=o.ph.flat();o.ph.forEach(ph=>{const c=ph.map(e=>{const b=e.getBoundingClientRect();return[(b.left+b.right)/2,(b.top+b.bottom)/2]}),x0=Math.min(...c.map(a=>a[0])),x1=Math.max(...c.map(a=>a[0])),y0=c.reduce((a,b)=>a+b[1],0)/c.length;ph.forEach((e,i)=>{e.off=[c[i][0]-(x0+x1)/2,c[i][1]-y0]})});return o}
const ch=(e,x,y,r,s,op)=>{e.style.transform=x||y||r||s!=1?`translate(${x}px,${y}px) rotate(${r}deg) scale(${s})`:'';e.style.opacity=op};
const slam=(ph,t,T0,out=1e9)=>ph.forEach((e,i)=>{const a=T0-.13,p=P(t,a,T0),q=P(t,out+i*.012,out+.2+i*.012),s=(1+(1-p*p)*.6)*(1+ring(t,T0,4,11)*.05);ch(e,e.off[0]*(s-1),e.off[1]*(s-1)-inC(q)*FH*.4,0,s,t<a?0:cl(p*2)*(1-q))});
const rise=(ph,t,T0,out=1e9)=>ph.forEach((e,i)=>{const p=outE(P(t,T0+i*.022,T0+.5+i*.022)),q=inC(P(t,out+i*.01,out+.2+i*.01));ch(e,0,(1-p)*120-q*FH*.4,(1-p)*8,1,t<T0+i*.022?0:cl(p*3)*(1-q))});
const landT=(ph,t,T0,out=1e9)=>{const n=ph.length;ph.forEach((e,i)=>{const Ti=T0-(n-1-i)*.3/n,p=landP(t,Ti,.5),q=inC(P(t,out+i*.01,out+.22+i*.01));ch(e,-(1-p)*FW*.75-0,(1-p)*(1-p)*FH*.5+Math.sin(p*3.14)*-70-q*FH*.5+ring(t,T0,5,10)*14,(1-p)*-55,1+(1-p)*.3,t<Ti-.5?0:cl(p*8)*(1-q))})};
// ---- a camera: world point (x,y) sits at frame point (sx,sy), zoom z
const cam=(w,c)=>{w.style.transform=`translate(${c.sx}px,${c.sy}px) rotate(${c.r||0}deg) scale(${c.z}) translate(${-c.x}px,${-c.y}px)`};
const camMix=(a,b,p)=>({x:mix(a.x,b.x,p),y:mix(a.y,b.y,p),sx:mix(a.sx,b.sx,p),sy:mix(a.sy,b.sy,p),r:mix(a.r||0,b.r||0,p),z:Math.exp(mix(Math.log(a.z),Math.log(b.z),p))});
const facets=(a,b)=>`<svg viewBox="0 0 160 90" preserveAspectRatio="xMidYMid slice"><path d="M-20 -20h200v150H-20z" fill="${a}"/><g class="fx"><path d="M104 -10 210 -10 210 60z" fill="${b}"/><path d="M-30 52 64 120-30 120z" fill="${b}"/></g></svg>`;
const wallp='<svg class="wallp" viewBox="0 0 160 100" preserveAspectRatio="none"><path d="M0 0h160v160H0z" fill="#3b50f2"/><path d="M0 62 160 26v74H0z" fill="#0a62ff"/><path d="M58 100 160 48v52z" fill="#12e0d6"/><path d="M0 80l92 20H0z" fill="#0f18a6"/></svg>';
const CUES=[];const cue=(t,k,o={})=>CUES.push({t,k,...o});

