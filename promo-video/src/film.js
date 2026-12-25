// The whole film is a pure function of time: render(t) sets every element for second t. No clocks, no transitions.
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
// ---- timeline (120 bpm: a beat is .5 s = 30 frames)
const TL=V?{dur:26,pops:[.25,.5],plane:[.62,1.75],land:[1.25,1.375,1.5,1.625,1.75,1.8125,1.875,2],drop:2,open:3,close:3.75,dive:[4.3,5],s2:5,ping:[5.25,5.5,5.75,6,6.25],go:[[6.5,2],[7,3],[7.5,1]],
 s3:8,cyc:[8,8.5,9,9.5,10],fan:10.5,plus:[11,11.5],turn:12,minus:[13],s4:14,pull:15,chips:[15.5,15.75,16],plug:17.25,home:[17.75,17.875,18],s5:19,l2:19.5,ringT:[19.75,20,20.25,20.5],end:21}
:{dur:32,pops:[.25,.5],plane:[.62,1.75],land:[1.25,1.375,1.5,1.625,1.75,1.8125,1.875,2],drop:2,open:4,close:4.75,dive:[5.35,6],s2:6,ping:[6.5,6.75,7,7.25,7.5],go:[[8,2],[8.5,3],[9,1]],
 s3:10,cyc:[10,10.5,11,11.5,12],fan:12.5,plus:[13,13.5],turn:14,minus:[14.75,15.25],s4:16,pull:17,chips:[17.5,17.75,18],plug:20,home:[20.5,20.75,21],s5:23,l2:23.5,ringT:[24.5,24.75,25,25.25,25.5,25.75,26,26.25,26.5],end:27};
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

// ================= 1 + 2: the desk, then its menu bar =================
const s1=el('sc',film),bg1=el('bg',s1,facets(WALL,'#1a28d8')),bg2=el('bg',s1);bg2.style.background='#fff';
const w1=el('world',s1),MW=820,MH=512,BD=8;
const DB=V?{x:0,y:MH+34,w:MW,h:MH}:{x:MW+26,y:13,w:312,h:499};
const disp=(x,y,w,h,name)=>{const d=el('dd',w1,`<div class="scr" style="width:${w}px;height:${h}px">${wallp}<div class="mb"><b>${name}</b>${w>500?T(['File','Edit','View','Window'],['文件','编辑','显示','窗口']).map(m=>`<span class="m">${m}</span>`).join(''):''}<span class="sp"></span><span class="strip"></span>${w>500?'<time>10:30</time>':''}</div><div class="wins"></div></div>${V?'':'<div class="stand"></div>'}`);d.style.cssText=`left:${x}px;top:${y}px;width:${w}px`;return{e:d,scr:d.firstChild,wins:d.querySelector('.wins'),strip:d.querySelector('.strip'),nm:d.querySelector('.mb b'),W:w-2*BD,H:h-2*BD}};
const dA=disp(0,0,MW,MH,''),dB=disp(DB.x,DB.y,DB.w,DB.h,'');
const area=(d,[x,y,w,h])=>{const g=7,b=26,iw=d.W-g,ih=d.H-b-g;return[g+x*iw,b+g+y*ih,w*iw-g,h*ih-g]};
const M1=[[.05,.05,.52,.6],[.42,.02,.5,.5],[.2,.34,.46,.56],[.5,.36,.46,.55],[.03,.42,.4,.5]],M2=V?[[.06,.08,.5,.62],[.4,.02,.52,.6],[.24,.34,.56,.6]]:[[.04,.05,.72,.5],[.24,.3,.72,.42],[.06,.52,.7,.42]];
const c5=slots('centered',5,false),c6=slots('centered',6,false),e3=slots('even',3,!V);
// order: which slot each window takes when it lands (left to right in the plane's wake)
const A=[['web',0,3,1],['term',4,0,-1],['mail',2,1,.25],['code',1,4,.5],['cal',3,2,.75]].map(([a,sl,li,at],i)=>({a,e:mkWin(a,dA.wins),d:dA,from:area(dA,M1[i]),to:area(dA,c5[sl]),to6:area(dA,c6[[0,1,2,4,5][sl]]),T:TL.land[[1,0,3,2,4][i]],at:at==1?-1:at,z:3+i}));
A[2].at=-1;A[0].at=-1;A[1].at=-1;A[3].at=-1;A[4].at=TL.pops[0];
const Bw=[['chat',-1],['notes',-1],['wind',TL.pops[1]]].map(([a,at],i)=>({a,e:mkWin(a,dB.wins),d:dB,from:area(dB,M2[i]),to:area(dB,e3[i]),T:TL.land[5+i],at,z:3+i}));
const extra={a:'music',e:mkWin('music',dA.wins),slot:area(dA,c6[3])};
const flash=[...A,...Bw].map(w=>{const f=el('slot',w.d.wins);put(f,...w.to);return f});
const WS={1:{apps:['code','web','mail','term','cal']},2:{apps:['mail','cal'],lay:'even'},3:{apps:['music'],lay:'main'},4:{apps:['chat','notes','web']},5:{apps:['term']}};
B.mus2=B.music.replace('p-music"','p-music" style="align-items:flex-start;padding:6px 0 0 455px"').replace('art"','art" style="width:'+(V?92:40)+'px"');
const w2=[[2,'mail',0],[2,'cal',1],[3,'music',0]].map(([n,a,i])=>{const e=mkWin(a,dA.wins);if(n==3)e.querySelector('.bd').innerHTML=B.mus2;put(e,...area(dA,slots(WS[n].lay,WS[n].apps.length,false)[i]));return{n,e}});
const strips={};for(const c of[1,2,3])strips[c]=[1,2,3,4,5].map(n=>{const x=WS[n],k=x.apps;return(n==4?'<hr>':'')+`<span class="w ${n==c?'on':n==4?'out':''}">${n}<span class="icons">${k.slice(0,2).map(ico).join('')}</span>${k.length>2?`<small>+${k.length-2}</small>`:''}</span>`}).join('');
let ti1,ti2,slabE,fly,caps,Z2;
const Y1=V?250:zh?74:58;
function build1(){
 ti1=title(s1,V?T([['Windows'],['that land'],['themselves']],[['窗口，'],['自己归位']]):T([['Windows that'],['land themselves']],[['窗口，自己归位']]),{x:V?56:FW*.045,y:Y1,w:V?870:FW*.91,size:V?210:T(178,248),color:'#fff',align:V||!zh?'left':'center',lh:V?1.04:.98});
 ti2=title(s1,V?T([['Look up.'],["It’s all there."]],[['抬眼一看，'],['全都在']]):T([["Look up. It’s all there."]],[['抬眼一看，全都在']]),{x:V?56:80,y:V?270:T(116,84),w:V?860:1760,size:V?180:T(180,216),color:INK,align:V?'left':'center',lh:1.08});
 slabE=el('slab',s1,T(V?'Windows<br>everywhere?':'Windows everywhere?',V?'窗口<br>又乱了？':'窗口又乱了？'));slabE.style.fontSize=(V?T(160,226):T(162,214))+'px';
 fly=el('fly1',s1,PL('#fff',CYAN),'div');fly.innerHTML=`<svg viewBox="0 0 48 40" width="${V?760:900}" style="overflow:visible;display:block">${PL('#fff',CYAN)}</svg>`;
 caps=el('caps',s1);
 dA.strip.innerHTML=strips[1];const st=dA.strip;Z2={x:BD+st.offsetLeft+st.offsetWidth/2,y:BD+13,w:st.offsetWidth};tracked.push(w1,slabE,fly,...ti1.els,...ti2.els,...A.map(w=>w.e),...Bw.map(w=>w.e))}
const wAll=V?MW:MW+26+312;
function draw1(t){
 if(!vis(s1,t<TL.s3))return;
 // camera
 const h0=V?{x:MW*.5,y:MH+17,sx:FW/2,sy:FH/2,z:1.98,r:-4}:{x:MW*.5+62,y:MH*.5-4,sx:FW/2,sy:FH/2,z:2.12,r:-4};
 const zw=V?1.2:1.53,wide={x:V?MW/2:wAll/2,y:0,sx:V?FW/2-6:FW/2,sy:V?T(940,730):zh?352:438,z:zw,r:0};
 const pushed={...h0,z:h0.z*1.07,r:-2.6};
 let c=camMix(h0,pushed,ioS(P(t,0,1.1)));
 c=camMix(c,{...wide},io(P(t,.95,TL.drop+.02)));
 if(t>TL.drop){const d=t-TL.drop;c.z*=1+d*.0055;c.sy+=ring(t,TL.drop,6,8)*26;c.r=ring(t,TL.drop,5,7)*.5;c.sy+=hit(t,TL.open,12)*5}
 // up into the menu bar
 const zz=(V?884:1670)/Z2.w,bar={x:Z2.x+(V?0:0),y:Z2.y,sx:V?478:FW/2,sy:V?770:zh?470:462,z:zz,r:0};
 const p=io(P(t,...TL.dive));if(p>0)c=camMix(c,bar,p);
 if(t>TL.s2)c.z*=1+(t-TL.s2)*.0035,c.sy+=ring(t,TL.s2,5,9)*10;
 cam(w1,c);
 bg1.querySelector('.fx').setAttribute('transform',`translate(${Math.sin(t*.5)*3} ${t*.9})`);
 const wp=ioS(P(t,TL.dive[1]-.28,TL.dive[1]-.02));vis(bg2,wp>0);bg2.style.clipPath=`polygon(0 0,100% 0,100% ${wp*140}%,0 ${wp*140-40}%)`;
 const cur=t<TL.go[0][0]?1:TL.go.filter(g=>g[0]<=t).at(-1)[1];
 // windows
 const six=t<TL.open?0:t<TL.close?snap((t-TL.open)/.45):1-snap((t-TL.close)/.45);
 A.forEach((w,i)=>{if(!vis(w.e,t>=w.at&&cur==1))return;const q=landP(t,w.T,.42),pop=w.at<0?1:outE(P(t,w.at,w.at+.22));
  let r=mixA(w.from,w.to,q);if(q<1){r[1]-=Math.sin(q*3.1416)*46;r[0]+=Math.sin(t*2.1+i)*3*(1-q);r[1]+=Math.cos(t*2.6+i*2)*3*(1-q)}
  if(six)r=mixA(w.to,w.to6,six);const s=(w.at<0?1:mix(.55,1,pop)*(1+ring(t,w.at,5,10)*.05))*(1-hit(t,w.T,12)*.045);
  put(w.e,...r,s,q<1?Math.sin(q*3.1416)*(i%2?5:-5):0);w.e.style.opacity=w.at<0?1:cl(pop*3);w.e.style.zIndex=q>0&&q<1?16+i:w.z});
 Bw.forEach((w,i)=>{if(!vis(w.e,t>=w.at))return;const q=landP(t,w.T,.42),pop=w.at<0?1:outE(P(t,w.at,w.at+.22));let r=mixA(w.from,w.to,q);if(q<1)r[1]-=Math.sin(q*3.1416)*46;
  put(w.e,...r,(w.at<0?1:mix(.55,1,pop))*(1-hit(t,w.T,12)*.045),q<1?Math.sin(q*3.1416)*-5:0);w.e.style.opacity=w.at<0?1:cl(pop*3);w.e.style.zIndex=q>0&&q<1?16+i:w.z});
 [...A,...Bw].forEach((w,i)=>{const f=flash[i],k=hit(t,w.T,7);if(vis(f,t>=w.T&&k>.02&&cur==1)){f.style.opacity=k;const g=(1-k)*12;put(f,w.to[0]-g,w.to[1]-g,w.to[2]+2*g,w.to[3]+2*g)}});
 if(vis(extra.e,t>=TL.open&&t<TL.close+.12)){const p=snap((t-TL.open)/.3),o=P(t,TL.close,TL.close+.12);put(extra.e,...extra.slot,mix(.5,1,p)*(1-o*.3));extra.e.style.opacity=cl(p*2)*(1-o);extra.e.style.zIndex=9}
 w2.forEach(w=>vis(w.e,w.n==cur));
 const five=t>=TL.open&&t<TL.close;const key=cur+(five?'+':'');
 if(dA.key!=key){dA.key=key;dA.strip.innerHTML=five?strips[1].replace('+3','+4'):strips[cur];dA.nm.textContent=APPS[{1:'code',2:'mail',3:'music'}[cur]][0];
  dB.strip.innerHTML=V?strips[1]:strips[cur].replaceAll('<hr>','');if(!V)dB.strip.innerHTML='';dB.nm.textContent=APPS.chat[0]}
 // each workspace in the strip answers one note
 [...dA.strip.querySelectorAll('.w')].forEach((e,i)=>{const T0=TL.ping[i],g=TL.go.find(g=>g[1]==i+1&&t>=g[0]&&g[0]==TL.go.filter(q=>q[0]<=t).at(-1)?.[0]),k=Math.max(t>=T0?hit(t,T0,5.5):0,g?hit(t,g[0],7):0),up=t>=T0?ring(t,T0,2.6,7):g?ring(t,g[0],2.6,8):0;
  e.style.transform=k>.004?`translateY(${-up*3.2}px) scale(${1+Math.max(0,up)*.24})`:'';e.style.position='relative';e.style.zIndex=k>.05?3:1;
  e.style.background=k>.02?`rgba(18,224,214,${Math.min(1,k*1.9)})`:'';});
 // words
 const sp=P(t,1.02,1.4),sb=ring(t,0,3,5);if(vis(slabE,sp<1)){const w=slabE.offsetWidth,h=slabE.offsetHeight;slabE.style.transform=`translate(${(V?500:FW/2)-w/2+inQ(sp)*FW*1.2}px,${(V?800:FH*.58)-h/2-inQ(sp)*FH*.55}px) rotate(${-5+t*.8+sp*38}deg) scale(${1+hit(t,0,7)*.05+t*.02})`}
 landT(ti1.els,t,TL.drop,TL.dive[0]);ti1.box.forEach((b,i)=>{vis(b,t>1&&t<TL.dive[1])});
 ti2.box.forEach(b=>vis(b,t>TL.dive[1]-.3));rise(ti2.els,t,TL.s2-.12);
 // plane
 const fp=P(t,...TL.plane);if(vis(fly,fp>0&&fp<1)){const e=mix(fp,ioS(fp),.35),x=mix(-1000,FW+300,e),y=mix(V?1500:900,V?-300:-420,e**.85)+Math.sin(e*3.14)*(V?120:150);fly.style.transform=`translate(${x}px,${y}px) rotate(${mix(24,-8,e)}deg) scale(${mix(.75,1.25,Math.sin(e*3.14))})`}
 // keys that switch workspaces
 const g=TL.go.filter(q=>q[0]-.24<=t).at(-1);if(vis(caps,!!g)){const n=g[1];if(caps.n!=n){caps.n=n;caps.innerHTML=`<b>⌥</b><b>${n}</b>`}const dn=t>=g[0]&&t<g[0]+.16;caps.classList.toggle('dn',dn);const a=outE(P(t,TL.go[0][0]-.24,TL.go[0][0]-.04));caps.style.transform=`translate(${V?500:FW-530}px,${(V?1290:FH-250)+(1-a)*400}px) scale(${V?1.4:1.4})`}
}
cue(0,'impact0');TL.pops.forEach((t,i)=>cue(t,'pop',{i}));cue(TL.plane[0],'plane',{end:TL.plane[1]});[...TL.land].forEach((t,i)=>cue(t,'land',{i,pan:-.7+i*.2}));cue(TL.open,'open');cue(TL.close,'closew');cue(TL.dive[0],'whoosh',{end:TL.dive[1]});TL.ping.forEach((t,i)=>cue(t,'ping',{i}));TL.go.forEach(([t,n])=>cue(t,'key',{n}));

// ================= 3: shapes =================
const s3=el('sc',film);s3.style.background=CYAN;const bg3=el('bg',s3,facets(CYAN,'#2aebe1'));
const LN={main:T('Main window','主窗口'),even:T('Even split','平分'),grid:T('Grid','网格'),centered:T('Centered main','居中主窗口'),free:T('Free tiling','自由平铺')};
const ORD=['main','even','grid','centered','free'],CYC=['even','grid','centered','free','main'],TA=['web','code','chat','notes','music','cal'];
const minis=ORD.map(k=>{const e=el('m0',s3);return{k,e,t:TA.map((a,i)=>{const q=el('t0'+(i?'':' m'),e,ico(a));return q}),n:el('nm',s3,LN[k])}});
let ti3,big3;
function build3(){ti3=title(s3,V?T([['Pick a shape.'],['It holds.']],[['选个形状，'],['它就不散']]):T([['Pick a shape. ','It holds.']],[['选个形状，','它就不散']]),{x:V?56:70,y:V?226:T(92,70),w:V?870:1780,size:V?T(142,172):T(190,212),color:INK,align:V?'left':'center',lh:1.08});
 big3=el('nm',s3);minis.forEach(m=>tracked.push(m.e,...m.t));tracked.push(...ti3.els)}
// window count over time: value and when it changed
const N3=[[0,3],...TL.plus.map((t,i)=>[t,4+i]),...TL.minus.map((t,i)=>[t,3+TL.plus.length-1-i])];
function tiles(lay,n,tall){return Array.from({length:6},(_,i)=>{const s=slots(lay,n,tall),r=s[i]||s.at(-1);return[...r,i<n?1:0]})}
function draw3(t){if(!vis(s3,t>=TL.s3&&t<TL.s4+.02))return;
 bg3.querySelector('.fx').setAttribute('transform',`translate(${(t-TL.s3)*-1.6} ${Math.sin(t*.6)*2})`);
 const fan=t>=TL.fan-.02,solo=!fan;
 // states of each layout: changes at N3 and at the turn
 const ev=[...N3.slice(1).map(([a,n])=>[a,'n',n]),[TL.turn,'v']].sort((a,b)=>a[0]-b[0]);
 const st=(k,upto)=>{let n=3,v=false;for(const e of ev)if(e[0]<=upto+1e-9){e[1]=='n'?n=e[2]:v=true}return[n,v]};
 minis.forEach((m,mi)=>{
  const isBig=m.k=='main';if(!vis(m.e,fan||isBig)){vis(m.n,false);return}
  let lay=m.k,cur,Tlast=-9,prev;
  if(solo){const i=TL.cyc.filter(c=>c<=t+1e-9).length-1;lay=CYC[Math.max(0,i)];cur=tiles(lay,3,false);prev=i>0?tiles(CYC[i-1],3,false):tiles('main',3,false);Tlast=TL.cyc[Math.max(0,i)]}
  else{const done=ev.filter(e=>e[0]<=t+1e-9);cur=tiles(m.k,...st(m.k,t));if(done.length){const d=done.at(-1)[0];prev=tiles(m.k,...st(m.k,d-.001));Tlast=d+mi*.035}else prev=cur}
  const p=t<Tlast?0:snap((t-Tlast)/.45);cur=cur.map((r,i)=>mixA(prev[i],r,p));
  const tv=V?0:0,vp=t<TL.turn+mi*.035?0:snap((t-TL.turn-mi*.035)/.5);
  // size and place
  const cell=V?(([a,b])=>({x:mix(a[0],b[0],vp),y:mix(a[1],b[1],vp)}))([[[275,733],[165,815]],[[685,733],[480,815]],[[275,1033],[795,815]],[[685,1033],[322,1255]],[[480,1333],[638,1255]]][mi]):{x:70+168+mi*361,y:672};
  const lw=V?350:336,lh=lw*.625,th=V?356:430,tw=th*.625;
  const bigR={x:V?500:FW/2,y:V?1010:640,w:V?860:930,h:V?600:560};
  const slotR={x:cell.x,y:cell.y,w:mix(lw,tw,vp),h:mix(lh,th,vp)};
  const f=fan?outE(P(t,TL.fan-.02+(isBig?0:mi*.02),TL.fan+.45)):0;
  let R={x:mix(bigR.x,slotR.x,f),y:mix(bigR.y,slotR.y,f),w:mix(bigR.w,slotR.w,f),h:mix(bigR.h,slotR.h,f)};
  const last=solo?Tlast:(ev.filter(e=>e[0]<=t+1e-9).at(-1)?.[0]??-9);
  const bump=1+hit(t,last,14)*(solo?.035:.045),en=solo&&t<TL.s3+.5?1+(1-outE(P(t,TL.s3,TL.s3+.4)))*.35:1;
  const u=R.w>500||R.h>500?14:mix(14,7,f),g=mix(9,5,f);m.e.style.setProperty('--u',u*mix(1,.8,f)+'px');
  m.e.style.borderRadius=mix(30,16,f)+'px';put(m.e,R.x-R.w/2,R.y-R.h/2,R.w,R.h,bump*en*(1+(solo?(t-TL.s3)*.006:0)),ring(t,TL.turn+mi*.035,2.4,6)*9);
  m.t.forEach((q,i)=>{const[x,y,w,h,o]=cur[i],iw=R.w-g*2,ih=R.h-g*2;q.style.opacity=cl(o*1.2);if(!vis(q,o>.01))return;put(q,g+x*iw+g/2,g+y*ih+g/2,Math.max(1,w*iw-g),Math.max(1,h*ih-g),mix(.6,1,o));q.style.borderRadius=mix(16,8,f)+'px';
   const born=N3.find(([a,n])=>a>0&&n==i+1&&a<=t),k=born?hit(t,born[0]+mi*.035,3.2):0;q.style.background=k>.02?`rgb(${mix(255,20,k)},${mix(255,32,k)},${mix(255,200,k)})`:'';
   const s=Math.min(w*iw,h*ih)*.42;q.firstChild.style.setProperty('--s',cl(s,24,170)+'px')});
  if(vis(m.n,fan)){m.n.style.fontSize=(V?44:T(44,52))+'px';const nw=m.n.offsetWidth,a=outE(P(t,TL.fan+.12+mi*.03,TL.fan+.5+mi*.03));m.n.style.opacity=a;m.n.style.transform=`translate(${cell.x-nw/2}px,${(V?cell.y+(vp>.5?0:0)+mix(lh,th,vp)/2+16:cell.y+mix(lh,th,vp)/2+26)+(1-a)*40}px)`}
 });
 if(vis(big3,solo)){const i=TL.cyc.filter(c=>c<=t+1e-9).length-1,k=CYC[Math.max(0,i)];if(big3.k!=k){big3.k=k;big3.textContent=LN[k]}big3.style.fontSize=(V?100:88)+'px';const p=outE(P(t,TL.cyc[i],TL.cyc[i]+.25));big3.style.transform=`translate(${(V?500:FW/2)-big3.offsetWidth/2}px,${(V?1350:955)+(1-p)*44}px)`;big3.style.opacity=cl(p*3)}
 slam(ti3.ph[0],t,TL.s3+.12);slam(ti3.ph[1],t,TL.fan)}
cue(TL.s3,'cut3');TL.cyc.forEach((t,i)=>cue(t,'shape',{i}));cue(TL.fan,'fan');TL.plus.forEach((t,i)=>cue(t,'plus',{i}));cue(TL.turn,'turn');TL.minus.forEach((t,i)=>cue(t,'minus',{i}));

// ================= 4: unplug =================
const s4=el('sc',film);s4.style.background=INK;const bg4=el('bg',s4,facets(INK,'#11143c')),w4=el('world',s4);
const G=V?{lap:[70,1080,680,425],ext:[150,580,780,400],floor:1532}:{lap:[96,512,700,440],ext:[960,352,860,496],floor:976};
const floor0=el('floor0',w4),st1=el('st1',w4),st2=el('st2',w4),extS=el('extS',w4,wallp+'<div class="off0"></div>'),lapS=el('lapS',w4,wallp),lapB=el('lapB',w4);
const box=(e,[x,y,w,h])=>{e.style.left=x+'px';e.style.top=y+'px';e.style.width=w+'px';e.style.height=h+'px'};
box(extS,G.ext);box(lapS,G.lap);box(lapB,[G.lap[0]-46,G.lap[1]+G.lap[3],G.lap[2]+92,24]);
if(V){st1.remove();st2.remove();floor0.style.cssText+=`top:${G.floor-3}px;height:900px`;box(st1,[0,0,0,0])}else{const c=G.ext[0]+G.ext[2]/2,b=G.ext[1]+G.ext[3];box(st1,[c-66,b,132,G.floor-b]);box(st2,[c-130,G.floor-14,260,14]);floor0.style.cssText+=`top:${G.floor}px;height:500px`}
const wire=el('',w4,'<svg style="position:absolute;left:0;top:0;overflow:visible" width="10" height="10"><path class="c" fill="none" stroke="#b9bfe6" stroke-width="13" stroke-linecap="round"/><g class="p"><rect x="-10" y="-21" width="58" height="42" rx="10" fill="#fff"/><rect x="48" y="-12" width="26" height="24" rx="5" fill="#12e0d6"/></g><g class="k" stroke="#12e0d6" stroke-width="11" stroke-linecap="round"></g></svg>');
wire.style.cssText='position:absolute;left:0;top:0;z-index:3';extS.style.zIndex=1;lapS.style.zIndex=2;lapB.style.zIndex=4;
const PC=[[1,['web','code'],0],[2,['mail'],0],[3,['music'],1],[4,['chat','notes'],1],[5,['term'],1]].map(([n,a,x])=>({n,x,e:el('pcx',w4,`${n}<span class="icons">${a.map(ico).join('')}</span>`)}));
let ti4;
function build4(){ti4=title(s4,V?T([['Unplug.'],['Keep working.']],[['线一拔，'],['接着干活']]):T([['Unplug. ','Keep working.']],[['线一拔，','接着干活']]),{x:V?56:70,y:V?T(230,222):T(92,72),w:V?860:1780,size:V?T(160,164):T(196,212),color:'#fff',align:V?'left':'center',lh:1.04});
 const flow=(ids,[x,y,w],fs)=>{let cx=x+38,cy=y+38;const o={};ids.forEach(i=>{const e=PC[i].e;e.style.fontSize='56px';const ww=e.offsetWidth*fs/56;if(cx+ww>x+w-30){cx=x+38;cy+=fs*2+20}o[i]=[cx,cy];cx+=ww+18});return o};
 const fl=56,HS=V?1.18:1.34;const hL=flow([0,1],G.lap,fl),hE=flow([2,3,4],G.ext,fl*HS),aL=flow([0,1,2,3,4],G.lap,fl);PC.forEach((c,i)=>{c.home=c.x?hE[i]:hL[i];c.away=aL[i];c.hs=c.x?HS:1;c.w=c.e.offsetWidth;tracked.push(c.e)});tracked.push(w4,wire.querySelector('.p'),...ti4.els)}
function draw4(t){if(!vis(s4,t>=TL.s4&&t<TL.s5+.02))return;
 const e=outE(P(t,TL.s4-.05,TL.s4+.5)),d=t-TL.s4,jolt=ring(t,TL.pull,7,8)*20+ring(t,TL.home[2],5,9)*12;
 // lean in before the yank, out again after
 const lp=P(t,TL.s4+.12,TL.pull),lean=t<TL.pull?.35*ioS(lp)+.65*lp**2.4:1-outE(P(t,TL.pull,TL.pull+.42)),taut=t<TL.pull?ioS(P(t,TL.s4+.3,TL.pull-.1)):0,shake=t<TL.pull?inQ(P(t,TL.s4+.35,TL.pull)):0;
 // push in on the plug while the cable tightens; the yank throws the camera back out
 const plugAt=V?[G.ext[0]+G.ext[2]*.86,G.ext[1]+G.ext[3]+40]:[G.ext[0]-40,G.ext[1]+G.ext[3]*.62],near4={x:plugAt[0],y:plugAt[1],sx:V?500:FW/2,sy:V?1150:FH*.5,z:V?1.6:2.05,r:V?2:-2.5};
 cam(w4,camMix({x:FW/2,y:V?1100:700,sx:FW/2+jolt,sy:(V?1100:700)+(1-e)*420,z:1+d*.0022,r:ring(t,TL.pull,5,8)*.6},near4,lean));
 bg4.querySelector('.fx').setAttribute('transform',`translate(${d*1.2} ${-d*.5})`);
 const off=t>=TL.pull&&t<TL.plug,k0=extS.lastChild;const flick=t>=TL.plug?hit(t,TL.plug,14):0;k0.style.opacity=off?cl(P(t,TL.pull,TL.pull+.1)*1.2):flick;
 extS.style.borderColor=t>=TL.plug&&t<TL.plug+.5?`rgb(${mix(30,18,hit(t,TL.plug,6))},${mix(33,224,hit(t,TL.plug,6))},${mix(80,214,hit(t,TL.plug,6))})`:'';
 // the cable: from the laptop's side to the display's side
 const a=V?[G.lap[0]+G.lap[2]+46,G.lap[1]+G.lap[3]+6]:[G.lap[0]+G.lap[2]+46,G.lap[1]+G.lap[3]+8],b=V?[G.ext[0]+G.ext[2]*.86,G.ext[1]+G.ext[3]+78]:[G.ext[0]-76,G.ext[1]+G.ext[3]*.62],rest=V?[a[0]+70,G.floor-190]:[a[0]+50,G.floor-190];
 const out=t<TL.pull?0:t<TL.plug-.34?outE(P(t,TL.pull,TL.pull+.55)):1-landP(t,TL.plug,.34),sw=t>=TL.pull?ring(t,TL.pull,2.2,2.6)*out:0;
 const tx=Math.sin(t*173)*5*shake,ty=Math.sin(t*211)*4*shake,pullB=V?[0,16*taut]:[-16*taut,0];const end=[mix(b[0],rest[0],out)+sw*60+tx+pullB[0],mix(b[1],rest[1],out)-Math.sin(out*3.14)*150+sw*34+ty+pullB[1]];const ang=V?mix(-90,-70,out)+sw*70:mix(0,-68,out)+sw*80,ar=ang*Math.PI/180;
 const cx1=V?[a[0]+130,a[1]]:[a[0]+90,a[1]+2],bk=V?200:120,cx2=[end[0]-Math.cos(ar)*bk,end[1]-Math.sin(ar)*bk];
 const hum=Math.sin(t*240)*9*shake,ln=(q,o)=>[mix(a[0],end[0],q)+hum*o,mix(a[1],end[1],q)+hum*o*.4],c1=mixA(cx1,ln(.33,1),taut*.86),c2=mixA(cx2,ln(.67,1),taut*.8);wire.querySelector('.c').setAttribute('d',`M${a}C${c1} ${c2} ${end}`);wire.querySelector('.p').setAttribute('transform',`translate(${end}) rotate(${ang})`);
 const sk=t>=TL.pull&&t<TL.pull+.35?[TL.pull,'#fff']:t>=TL.plug&&t<TL.plug+.35?[TL.plug,CYAN]:0,K=wire.querySelector('.k');
 if(sk){const p=outE(P(t,sk[0],sk[0]+.35)),c=V?[b[0],b[1]-76]:[b[0]+74,b[1]];K.setAttribute('stroke',sk[1]);K.style.opacity=1-inC(p);K.innerHTML=Array.from({length:9},(_,i)=>{const q=(V?0:Math.PI/2)+(i+.5)/9*Math.PI,r1=30+p*90,r2=30+p*190;return`<path d="M${c[0]+Math.cos(q)*r1} ${c[1]+Math.sin(q)*r1}L${c[0]+Math.cos(q)*r2} ${c[1]+Math.sin(q)*r2}"/>`}).join('')}else K.innerHTML='';
 PC.forEach((c,i)=>{let[x,y]=c.home,s=1,r=0,Z=c.hs;const j=i-2;let dim=1;
  if(c.x){const go=landP(t,TL.chips[j],.36),hm=landP(t,TL.home[j],.36),q=t<TL.plug?go:1-hm,T0=t<TL.plug?TL.chips[j]:TL.home[j],mid=t<TL.plug?go:hm;x=mix(c.home[0],c.away[0],q);y=mix(c.home[1],c.away[1],q);Z=mix(c.hs,1,q);
   if(mid>0&&mid<1){y-=Math.sin(mid*3.1416)*(V?60:190);r=Math.sin(mid*3.1416)*(t<TL.plug?-14:14);s=1+Math.sin(mid*3.1416)*.28}
   s*=1-hit(t,T0,12)*.1;if(t>=T0)y+=ring(t,T0,5,10)*10;if(t>=TL.pull&&go==0)x+=ring(t,TL.pull,9,8)*14;if(t<TL.pull)x+=Math.sin(t*190+i)*2.5*shake}
  c.e.style.transform=`translate(${x+c.w*(Z-1)/2}px,${y+112*(Z-1)/2}px) rotate(${r}deg) scale(${s*Z})`;const lit=c.x?Math.max(hit(t,TL.chips[j],6),hit(t,TL.home[j],6)):0;c.e.style.background=lit>.02?`rgb(${mix(255,18,lit)},${mix(255,224,lit)},${mix(255,214,lit)})`:'';c.e.style.zIndex=20+i});
 slam(ti4.ph[0],t,TL.pull);slam(ti4.ph[1],t,TL.chips[2])}
cue(TL.s4,'cut4');cue(TL.pull,'unplug');TL.chips.forEach((t,i)=>cue(t,'chip',{i}));cue(TL.plug,'plug');TL.home.forEach((t,i)=>cue(t,'home',{i}));

// ================= 5: a place to land =================
const s5=el('sc',film),bg5=el('bg',s5,facets(WALL,'#1a28d8')),w5=el('world',s5);
const ringW=(V?[['web',-40,-60,560,560],['code',540,-60,580,560],['mail',-40,520,0,0],['chat',0,0,0,0]]:[]);
const RW=V?[['web',-30,-30,540,500],['code',524,-30,590,500],['cal',-30,1424,540,540],['chat',524,1424,590,540]]
:[['web',-30,-40,700,300],['code',684,-40,560,300],['mail',1258,-40,700,300],['term',-30,274,290,300],['chat',1660,274,290,300],['cal',-30,588,290,300],['notes',1660,588,290,300],['wind',-30,902,1000,300],['music',984,902,970,300]];
const R5=RW.map(([a,x,y,w,h],i)=>({e:mkWin(a,w5),x,y,w,h,T:TL.ringT[V?i:[0,2,4,6,5,7,3,8,1][i]]}));
let ti5,card,wipe;
function build5(){
 ti5=title(s5,V?T([['Give every'],['window'],['a place'],['to land']],[['给每个窗口，'],['一个落脚的地方']]):T([['Give every window'],['a place to land']],[['给每个窗口，'],['一个落脚的地方']]),{x:V?56:280,y:V?T(560,740):T(364,330),w:V?T(864,860):1360,size:V?T(176,170):T(156,192),color:'#fff',align:V?'left':'center',lh:1.1});
 const url=T('cliecy.github.io/WorkspaceMenu','cliecy.github.io/WorkspaceMenu/zh');
 card=el('card0',s5,V?`<img src="/site/img/icon.webp" style="width:290px;height:290px"><div class="n" style="font-size:116px;margin-top:40px">WorkspaceMenu</div><div class="g" style="font-size:${T(66,84)}px;margin-top:40px">${T('Free and open source','免费开源')}</div><div style="display:flex;align-items:center;gap:20px;margin-top:44px;height:104px;padding:0 44px;border-radius:52px;background:#0b0d2c;color:#fff;font:700 44px/1 var(--text)"><svg width="44" height="44" viewBox="0 0 24 24" fill="none" stroke="#12e0d6" stroke-width="3.2" stroke-linecap="round"><circle cx="10" cy="10" r="7"/><path d="m15.5 15.5 6 6"/></svg>${T('Search GitHub: WorkspaceMenu','GitHub 搜 WorkspaceMenu')}</div><div class="u" style="font-size:38px;margin-top:36px;color:#5a5f86">${url}</div>`
 :`<div style="display:flex;align-items:center;gap:32px"><img src="/site/img/icon.webp" style="width:168px;height:168px"><div class="n" style="font-size:140px">WorkspaceMenu</div></div><div class="g" style="font-size:${T(62,66)}px;margin-top:34px">${T('Give every window a place to land','给每个窗口，一个落脚的地方')}</div><div class="u" style="font-size:46px;margin-top:40px"><span style="font-weight:700">${T('Free and open source','免费开源')}</span><span style="color:#5a5f86;margin-left:.7em">${url}</span></div>`);
 // the plane that wipes the picture clean
 wipe=el('fly1',film,`<svg viewBox="0 0 48 40" width="${V?1500:1900}" style="overflow:visible;display:block">${PL('#fff',CYAN)}</svg>`);tracked.push(wipe,card,w5,...R5.map(w=>w.e),...ti5.els)}
function draw5(t){
 const a=TL.s5-.55,b=TL.s5+.25,p=P(t,a,b),on=t>=TL.s5-.42;
 if(vis(wipe,p>0&&p<1)){const W=V?1500:1900;wipe.style.transform=`translate(${mix(-W*1.15,FW+W*.25,p)}px,${mix(FH*.45,-FH*.75,p)}px) rotate(${mix(16,0,p)}deg)`}
 if(!vis(s5,on))return;const q=P(t,TL.s5-.42,TL.s5+.08),X=mix(-40,150,q);s5.style.clipPath=q<1?`polygon(0 0,${X}% 0,${X-40}% 100%,0 100%)`:'';s5.style.zIndex=5;
 bg5.querySelector('.fx').setAttribute('transform',`translate(${Math.sin(t*.4)*3} ${(t-TL.s5)*.8})`);
 const d=t-TL.end;cam(w5,{x:FW/2,y:FH/2,sx:FW/2,sy:FH/2+ring(t,TL.end,6,8)*16,z:1.035-.02*outE(P(t,TL.end,TL.end+.8))+(t-TL.s5)*.0012+hit(t,TL.end,7)*.03,r:0});
 R5.forEach((w,i)=>{const p=landP(t,w.T,.44);if(!vis(w.e,t>w.T-.44))return;const cx=w.x+w.w/2-FW/2,cy=w.y+w.h/2-FH/2,m=Math.hypot(cx,cy)||1,k=(1-p)*(V?1500:1300);const push=ring(t,TL.end,3.4,7)*26;
  const z=V?1.5:1.35;w.e.style.width=w.w/z+'px';w.e.style.height=w.h/z+'px';w.e.style.transformOrigin='50% 50%';
  w.e.style.transform=`translate(${w.x+cx/m*(k+push)+w.w/2-w.w/z/2}px,${w.y+cy/m*(k+push)+w.h/2-w.h/z/2}px) rotate(${(1-p)*(i%2?26:-26)}deg) scale(${z*(1-hit(t,w.T,12)*.05)*(1+(1-p)*.5)})`});
 rise(ti5.ph.slice(0,V?T(2,1):1).flat(),t,TL.s5-.05,TL.end-T(.46,.22));rise(ti5.ph.slice(V?T(2,1):1).flat(),t,TL.l2-.05,TL.end-T(.46,.22));ti5.box.forEach(b=>vis(b,t<TL.end+.1));
 const cw=V?924:1376,chh=V?910:604,cp=landP(t,TL.end,.36);if(vis(card,t>TL.end-.36)){card.style.borderRadius='26px';const cy=V?484+455:274+307;put(card,(V?40:FW/2-cw/2),cy-chh/2+(1-cp)*FH*.95,cw,chh,(1+(1-cp)*.35)*(1-hit(t,TL.end,11)*.05)*(1+Math.max(0,d)*.0016),(1-cp)*-9)}}
cue(TL.s5-.55,'plane',{end:TL.s5+.2});cue(TL.s5,'line1');cue(TL.l2,'line2');TL.ringT.forEach((t,i)=>cue(t,'ring',{i}));cue(TL.end,'end');

const ready=(async()=>{await Promise.all(['900 40px NSC','700 40px NSC','500 40px NSC','800 40px Gabarito','900 40px Gabarito','600 40px "Instrument Sans"','500 40px JBM'].map(f=>document.fonts.load(f,'窗口归位Aa⌥')));build1();build3();build4();build5();render(0);await Promise.all([...document.images].map(i=>i.decode()))})();
function render(t){draw1(t);draw3(t);draw4(t);draw5(t)}
// biggest movement on screen (px) between t and t+dt: sets the number of exposures for motion blur
function motion(t,dt){const at=x=>{render(x);return tracked.map(e=>{if(!e.isConnected||e.offsetParent===null&&!(e instanceof SVGElement))return null;const r=e.getBoundingClientRect();return r.width&&r.right>0&&r.left<FW&&r.bottom>0&&r.top<FH&&getComputedStyle(e).opacity>.05?[r.left,r.top,r.right,r.bottom]:null})};
 const a=at(t),b=at(t+dt);let m=0;a.forEach((r,i)=>{if(r&&b[i])for(let k=0;k<4;k++)m=Math.max(m,Math.abs(r[k]-b[i][k]))});return m}
