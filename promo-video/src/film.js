// WorkspaceMenu 3.0. render(t) sets every element for second t: no clocks, no transitions. Both formats share one timeline
// (120 bpm: a beat is .5 s = 30 frames), so they share one soundtrack too.
const TL={dur:42,
 s1:0,go1:[[.5,2],[1,3],[3,1]],plane:[.95,2.05],drop:2,l1b:3,
 s2:4,pick:[[6.75,1],[8.75,2],[10,0]],go2:[[5,2,'slide'],[6,1,'slide'],[7.25,2,'soft'],[8,3,'soft'],[9,2,'off'],[9.5,1,'off'],[10.5,2,'slide'],[11,3,'slide'],[11.5,4,'slide']],bare:10,
 s3:12,more:[12.5,13,13.5],row:14,step:[[15,3],[15.75,2],[16.5,1],[17.25,0]],
 s4:18,pan:[[18.5,19.2,2],[19.5,19.72,3]],ws4:20,go4:[[20.5,2,'slide'],[21,3,'slide'],[21.5,2,'slide']],
 s5:22,bind:[22.75,23.25,23.75],hold:25,dirs:[[25.5,'r'],[26,'d'],[26.5,'l'],[27,'u']],
 s6:28,hop:[[28.75,'K','↑',1],[29.5,'J','↓',0],...(V?[[30.5,'L','→',2],[31,'J','↓',1],[31.5,'K','↑',2]]:[[30.5,'L','→',1],[31,'L','→',2],[31.5,'H','←',1]])],move:30,
 s7:32,off:32.75,wake:33.6,back:[34,34.125,34.25,34.375,34.5],
 s8:36,l2:36.5,ringT:[36.75,36.875,37,37.125,37.25,37.375,37.5,37.625,37.75],end:38};
// the program's own curves (a spring for the slide, a quick rise and a softer fall for the blur), slowed down so that a film can show them
const spr=(x,w=17,z=.9)=>{if(x<=0)return 0;const d=w*Math.sqrt(1-z*z);return 1-Math.exp(-z*w*x)*(Math.cos(d*x)+z*w/d*Math.sin(d*x))};
const RISE=.15,FALL=.36,soft=x=>x<0||x>RISE+FALL?0:x<RISE?1-(1-x/RISE)**3:(1-(x-RISE)/FALL)**2;
const MB=26,GAP=8;
// ---- three more made-up apps, so that every window is in one place only
Object.assign(APPS,{photo:[T('Photos','照片'),'#7a4dff',S('<rect x="3" y="4" width="18" height="16" rx="2"/><path d="m4 18 6-7 4 4 3-3 4 5"/><circle cx="16" cy="9" r="1.4"/>'),T('On the bridge','桥上')],
 files:[T('Files','文件'),'#2a7bff',S('<path d="M3 6h7l2 3h9v10H3z"/>'),T('Paper planes','纸飞机')],
 map:[T('Map','地图'),'#17a35b',S('<path d="M12 21s7-6.5 7-12a7 7 0 0 0-14 0c0 5.500 7 12 7 12z"/><circle cx="12" cy="9" r="2.400"/>'),T('Where we fly','放飞地点')]});
B.photo=`<svg viewBox="0 0 300 380" preserveAspectRatio="xMidYMid slice" style="width:100%;height:100%;display:block"><path d="M0 0h300v380H0z" fill="#ffb36b"/><path d="M0 0h300v170H0z" fill="#ff7a59"/><circle cx="206" cy="150" r="40" fill="#ffe3a8"/><path d="M0 250q80-50 160-14t140-22v170H0z" fill="#1420c8"/><path d="M0 300q90-34 180-6t120-12v110H0z" fill="#0b0d2c"/><path d="M-10 236q150-120 320 0" fill="none" stroke="#fff" stroke-width="7"/><path d="M50 200v52M100 178v62M150 171v64M200 178v52M250 200v26" stroke="#fff" stroke-width="4"/><g transform="translate(96 72) scale(1.300)">${PL()}</g></svg>`;
B.files=`<ul class="p-mail">${T([['Long glider.pdf','3 folds, wide wings'],['Dart.pdf','fast, needs space'],['Landing line.txt','chalk, 20 metres'],['Bridge photos','12 pictures']],[['长翼滑翔机.pdf','三折，机翼宽'],['飞镖.pdf','飞得快，要大场地'],['落地线.txt','粉笔，二十米'],['桥上的照片','12 张']]).map(([a,b])=>`<li><b>${a}</b><span>${b}</span></li>`).join('')}</ul>`;
B.map=`<svg viewBox="0 0 300 380" preserveAspectRatio="xMidYMid slice" style="width:100%;height:100%;display:block"><path d="M0 0h300v380H0z" fill="#e6f4ea"/><path d="M-10 250q90-60 160-20t160-40v80q-90 0-150 30t-170-10z" fill="#9adcf5"/><path d="M40 0v380M0 90h300M210 0v190M120 90v110M0 340h300" stroke="#fff" stroke-width="14" fill="none"/><path d="M120 150 232 290" stroke="#fff" stroke-width="18"/><g transform="translate(140 118) scale(3)" fill="#ff3b5c"><path d="M12 21s7-6.500 7-12a7 7 0 0 0-14 0c0 5.500 7 12 7 12z"/><circle cx="12" cy="9" r="2.600" fill="#fff"/></g></svg>`;
// ---- a display with its workspaces
const WS={1:[['web','code','term'],'main'],2:[['mail','cal'],'even'],3:[['music','photo'],'even'],4:[['files','map'],'even'],5:[['chat','notes','wind'],'rows']};
const STR=(cur,out)=>[1,2,3,4,5].map(n=>`${n==5?'<hr>':''}<span class="w ${n==cur?'on':n==out?'out':''}">${n}<span class="icons">${WS[n][0].slice(0,2).map(ico).join('')}</span>${WS[n][0].length>2?`<small>+${WS[n][0].length-2}</small>`:''}</span>`).join('');
const rect=(d,[x,y,w,h])=>{const iw=d.W-GAP,ih=d.H-MB-GAP;return[GAP+x*iw,GAP+y*ih,w*iw-GAP,h*ih-GAP]};
function desk(par,w,h,o={}){const e=el('dd',par,`<div class="scr" style="width:${w}px;height:${h}px"><div class="scene">${wallp}<div class="wins"></div></div><div class="mb"><b></b>${o.small?'':T(['File','Edit','View','Window'],['文件','编辑','显示','窗口']).map(m=>`<span class="m">${m}</span>`).join('')}<span class="sp"></span>${o.small?'':'<span class="strip"></span>'}<time>10:30</time></div></div>`);
 const d={e,W:w-16,H:h-16,scene:e.querySelector('.scene'),wins:e.querySelector('.wins'),strip:e.querySelector('.strip'),nm:e.querySelector('.mb b'),mb:e.querySelector('.mb'),ws:{}};
 for(const n of o.ws||[1,2,3,4]){const L=el('lay',d.wins),[apps,lay]=WS[n],R=lay=='rows'?slots('even',apps.length,true):slots(lay,apps.length,false);d.ws[n]={L,w:apps.map((a,i)=>{const r=rect(d,R[i]),q=mkWin(a,L);put(q,...r);q.classList.toggle('on',i==0);return{e:q,r,a}})};tracked.push(L)}
 return d}
const place=(d,x,y,z=1)=>{d.e.style.transformOrigin='0 0';d.e.style.transform=`translate(${x}px,${y}px) scale(${z})`};
function head(d,cur){if(d.cur==cur)return;d.cur=cur;if(d.strip)d.strip.innerHTML=STR(cur,5);const x=WS[cur][0][0];d.nm.textContent=APPS[x][0]}
// what the display shows at time t, after the switches sw = [[time, workspace, style], ...]
function show(d,t,sw,first=1){let i=-1;sw.forEach((s,k)=>{if(s[0]<=t+1e-9)i=k});const cur=i<0?first:sw[i][1],old=i<1?first:sw[i-1][1],st=i<0?'off':sw[i][2]||'slide',x=i<0?9:t-sw[i][0],dir=Math.sign(cur-old),H=d.H-MB;
 const p=st=='slide'?spr(x):1,b=st=='soft'?soft(x):0,seen=st=='soft'&&x<RISE*.7?old:cur;
 for(const n in d.ws){const L=d.ws[n].L,inn=+n==cur&&(st!='soft'||seen==cur),out=+n==old&&old!=cur&&(st=='slide'?x<.55:seen==old&&st=='soft');if(vis(L,inn||out))L.style.transform=st=='slide'?`translateY(${+n==cur?(1-p)*dir*H:-p*dir*H}px)`:''}
 d.scene.style.filter=b>.01?`blur(${b*17}px)`:'';head(d,st=='soft'?seen:cur);return cur}
// ---- keys
function keys(par){const e=el('caps',par);tracked.push(e);return(t,list,x,y,s,until=1e9)=>{const g=list.filter(k=>k[0]-.26<=t).at(-1)||list[0],a=outE(P(t,list[0][0]-.42,list[0][0]-.2)),z=inC(P(t,until,until+.2));if(!vis(e,a>0&&z<1))return;const k=g[1].join();if(e.k!=k){e.k=k;e.innerHTML=g[1].map(q=>`<b>${q}</b>`).join('')}
 e.classList.toggle('dn',list.some(q=>t>=q[0]&&t<q[0]+.17));e.style.transform=`translate(${x-e.offsetWidth/2}px,${y+(1-a)*380+z*420}px) scale(${s})`}}
const sws=l=>l.map(([t,n])=>[t,['⌥',''+n]]);
const slip=(b,t,a,z)=>b.forEach(e=>vis(e,t>=a&&t<z));
const bgfx=(b,t,k=1)=>b.querySelector('.fx').setAttribute('transform',`translate(${Math.sin(t*.5)*3*k} ${t*.9*k})`);

// ================= 1: 3.0, and the windows slide =================
const s1=el('sc',film),bg1=el('bg',s1,facets(WALL,'#1a28d8')),w1=el('world',s1),MW=820,MH=512;
const dA=desk(w1,MW,MH),dB=V?desk(w1,MW,MH,{ws:[5],small:1}):desk(w1,312,499,{ws:[5],small:1});
if(V)for(const [i,w] of dB.ws[5].w.entries()){w.r=rect(dB,slots('even',3,false)[i]);put(w.e,...w.r)}
place(dA,0,0);place(dB,V?0:MW+26,V?MH+30:13);const wAll=V?MW:MW+338;
let ti1,slabE,fly,key1;
function build1(){ti1=title(s1,T([['Windows land themselves.'],['Now they glide.']],[['窗口自己归位，'],['现在会滑动了']]),{x:V?56:86,y:V?240:58,w:V?864:1748,size:V?T(100,152):T(148,158),color:'#fff',lh:1.08});
 slabE=el('slab big',s1,'<small>WorkspaceMenu</small>3.0');slabE.style.fontSize=(V?250:330)+'px';
 fly=el('fly1',s1,`<svg viewBox="0 0 48 40" width="${V?760:900}" style="overflow:visible;display:block">${PL('#fff',CYAN)}</svg>`,'div');key1=keys(s1);tracked.push(w1,slabE,fly,...ti1.els);head(dB,5)}
function draw1(t){if(!vis(s1,t<TL.s2))return;
 const h0=V?{x:MW*.5,y:MH*.5+130,sx:FW/2,sy:FH/2,z:1.72,r:-4}:{x:MW*.5+40,y:MH*.5,sx:FW/2,sy:FH/2,z:2.02,r:-4},wide={x:wAll/2,y:0,sx:V?FW/2-12:FW/2,sy:V?650:418,z:V?1.1:1.5,r:0};
 let c=camMix(h0,{...h0,z:h0.z*1.06,r:-2.8},ioS(P(t,0,1.2)));c=camMix(c,wide,io(P(t,1,TL.drop+.02)));
 if(t>TL.drop){const d=t-TL.drop;c.z*=1+d*.005;c.sy+=ring(t,TL.drop,6,8)*24;c.r=ring(t,TL.drop,5,7)*.5}
 cam(w1,c);bgfx(bg1,t);show(dA,t,TL.go1);
 const sp=P(t,1.12,1.5);if(vis(slabE,sp<1)){const w=slabE.offsetWidth,h=slabE.offsetHeight;slabE.style.transform=`translate(${(V?500:FW/2)-w/2+inQ(sp)*FW*1.2}px,${(V?800:FH*.45)-h/2-inQ(sp)*FH*.55}px) rotate(${-5+t*.8+sp*38}deg) scale(${1+hit(t,0,7)*.05+t*.02})`}
 landT(ti1.box[0]?ti1.ph.slice(0,1).flat():[],t,TL.drop);slam(ti1.ph.slice(1).flat(),t,TL.l1b);vis(ti1.box[0],t>1);vis(ti1.box[1],t>TL.l1b-.2);
 const fp=P(t,...TL.plane);if(vis(fly,fp>0&&fp<1)){const e=mix(fp,ioS(fp),.35),x=mix(-1000,FW+300,e),y=mix(V?1500:900,V?-300:-420,e**.85)+Math.sin(e*3.14)*(V?120:150);fly.style.transform=`translate(${x}px,${y}px) rotate(${mix(24,-8,e)}deg) scale(${mix(.75,1.25,Math.sin(e*3.14))})`}
 key1(t,sws(TL.go1),V?488:FW/2,V?1290:FH-190,1.25)}
cue(0,'impact0');TL.go1.forEach(([t,n],i)=>{cue(t,'key',{n});cue(t,'slide',{d:i==2?-1:1})});cue(TL.plane[0],'plane',{end:TL.plane[1]});cue(TL.drop,'land1');

// ================= 2: three ways to switch =================
const s2=el('sc',film);s2.style.background='#fff';const d2=desk(s2,MW,MH);
const OPT=[[T('Slide','滑动'),T('up or down','上下移过去')],[T('Soft','柔和'),T('a short blur','模糊一下')],[T('Instant','无动画'),T('as before','和以前一样')]].map(([a,b])=>el('opt',s2,`<b>${a}</b><em>${b}</em>`));
let ti2,ti2b,key2,ptr;const Z2=V?1.16:1.37,D2=V?[20,632]:[752,120];
const optR=i=>V?[56+i*294,1350,276,150]:[70,T(560,520)+i*158,600,140];
function build2(){const o={x:V?56:70,y:V?T(230,236):T(92,112),w:V?864:T(620,640),size:V?T(136,168):T(118,150),color:INK,lh:1.1};
 ti2=title(s2,V?T([['Switch spaces'],['your way']],[['换工作区，'],['随你选']]):T([['Switch'],['workspaces'],['your way']],[['换工作区，'],['随你选']]),o);
 ti2b=title(s2,V?T([['No bare desktop'],['in between']],[['中间不会'],['露出桌面']]):T([['No bare'],['desktop'],['in between']],[['中间不会'],['露出桌面']]),o);
 OPT.forEach((e,i)=>{const[x,y,w,h]=optR(i);put(e,x,y,w,h);e.firstChild.style.fontSize=(V?64:78)+'px';e.lastChild.style.fontSize=(V?33:38)+'px';e.style.cssText+=V?';flex-direction:column;justify-content:center;gap:16px':';gap:26px;padding-left:40px;box-sizing:border-box'});
 ptr=el('ptr',s2,'<svg width="86" height="110" viewBox="0 0 24 30" style="overflow:visible;display:block;filter:drop-shadow(0 6px 10px rgba(5,8,60,.4))"><path d="M2 1v22l5.6-5.2 3.9 9 4.2-1.8-3.9-8.8 7.7-.5z" fill="#0b0d2c" stroke="#fff" stroke-width="1.8" stroke-linejoin="round"/></svg>');
 key2=keys(s2);tracked.push(d2.e,ptr,...ti2.els,...ti2b.els)}
function draw2(t){if(!vis(s2,t>=TL.s2&&t<TL.s3))return;const e=outE(P(t,TL.s2-.05,TL.s2+.45));
 place(d2,D2[0],D2[1]+(1-e)*(V?500:420),Z2*(1+(t-TL.s2)*.0012));show(d2,t,TL.go2);
 const pk=TL.pick.filter(p=>p[0]<=t).at(-1),sel=pk?pk[1]:0;OPT.forEach((o,i)=>{o.classList.toggle('sel',i==sel);const[x,y,w,h]=optR(i),a=outE(P(t,TL.s2+.15+i*.07,TL.s2+.65+i*.07));put(o,x-(V?0:(1-a)*700),y+(V?(1-a)*600:0),w,h,1-(pk&&pk[1]==i?hit(t,pk[0],13)*.07:0))});
 const at=i=>{const[x,y,w,h]=optR(i);return V?[x+w*.84,y+h*.6]:[x+w*.86,y+h*.5]};let q=at(0);const st=[[TL.s2+.2,0],...TL.pick];for(let k=1;k<st.length;k++)q=mixA(q,at(st[k][1]),io(P(t,st[k][0]-.5,st[k][0]-.08)));
 const c=hit(t,pk?pk[0]:-9,14),pa=outE(P(t,TL.s2+.4,TL.s2+.9));ptr.style.transform=`translate(${q[0]+(1-pa)*300}px,${q[1]+(1-pa)*600}px) scale(${1-c*.16})`;
 slip(ti2.box,t,TL.s2-.2,TL.bare+.3);slip(ti2b.box,t,TL.bare-.1,99);
 rise(ti2.els,t,TL.s2-.1,TL.bare-T(.46,.36));rise(ti2b.els,t,TL.bare+.02);
 key2(t,sws(TL.go2),V?488:D2[0]+MW*Z2/2,V?1180:872,V?1.05:1.2)}
cue(TL.s2,'cut');TL.pick.forEach(([t,i])=>cue(t,'pick',{i}));TL.go2.forEach(([t,n,k],i)=>{cue(t,'key',{n});if(k!='off')cue(t,k,{d:i==1?-1:1})});

// ================= a row of windows: the same rules for pictures 3 and 4 =================
const ROW=[['web',.6],['mail',.5],['code',.62],['notes',.5],['chat',.56]];
function rowDesk(par,ghosts){const g=ghosts?el('gh',par):null,d=desk(par,MW,500,{ws:[]});d.strip.innerHTML=STR(1,5).replace(/<span class="w on">.*?<\/span><\/span>(<small>.*?<\/small>)?<\/span>/,'');
 d.strip.innerHTML=`<span class="w on">1<span class="icons">${ico('web')}${ico('mail')}</span><small>+3</small></span>`+[2,3,4].map(n=>`<span class="w">${n}<span class="icons">${WS[n][0].map(ico).join('')}</span></span>`).join('');d.nm.textContent=APPS.web[0];
 let x=GAP;d.col=ROW.map(([a,f])=>{const w=f*(d.W-GAP)-GAP,c={a,x,w,e:mkWin(a,d.wins)};x+=w+GAP;if(g){c.g=mkWin(a,g);c.g.style.opacity=.34}return c});d.len=x;d.g=g;d.h=d.H-MB-2*GAP;tracked.push(...d.col.map(c=>c.e));if(g)tracked.push(...d.col.map(c=>c.g));return d}
const maxV=d=>d.len-d.W,fit=(d,v,i)=>{const c=d.col[i];if(c.x-GAP<v)v=c.x-GAP;if(c.x+c.w+GAP>v+d.W)v=c.x+c.w+GAP-d.W;return cl(v,0,maxV(d))};   // only as far as needed
const focus=(d,i)=>{if(d.f==i)return;d.f=i;d.col.forEach((c,k)=>{c.e.classList.toggle('on',k==i);c.g?.classList.toggle('on',k==i)});d.nm.textContent=APPS[d.col[i].a][0]};

// ================= 3: scrolling =================
const s3=el('sc',film);s3.style.background=CYAN;const bg3=el('bg',s3,facets(CYAN,'#2aebe1')),w3=el('world',s3),d3=rowDesk(w3,true);
const flash3=el('slot',d3.wins);let ti3,tag3,key3;
function build3(){ti3=title(s3,V?T([['More windows,'],['still wide']],[['窗口再多，'],['也不越挤越窄']]):T([['More windows, ','still wide']],[['窗口再多，','也不越挤越窄']]),{x:V?56:70,y:V?T(230,230):T(104,92),w:V?864:1780,size:V?T(136,142):T(160,162),color:INK,align:V?'left':'center',lh:1.1});
 tag3=el('tag',s3,T('New layout: Scrolling','新布局：卷轴'));tag3.style.fontSize=(V?66:62)+'px';key3=keys(s3);tracked.push(w3,tag3,...ti3.els)}
const st3=[0];{let v=maxV(d3);TL.v3=[[TL.row,v,4]];for(const[t,i]of TL.step){v=fit(d3,v,i);TL.v3.push([t,v,i])}}
function draw3(t){if(!vis(s3,t>=TL.s3&&t<TL.s4))return;bgfx(bg3,-(t-TL.s3),1.4);const Z=V?1.13:1.2,e=outE(P(t,TL.s3-.05,TL.s3+.4)),X=V?490-MW*Z/2:FW/2-MW*Z/2,Y=V?640:304;
 cam(w3,{x:0,y:0,sx:X,sy:Y+(1-e)*300+ring(t,TL.row,5,8)*14,z:Z*(1+(t-TL.s3)*.0006),r:0});
 const n=2+TL.more.filter(q=>q<=t).length,p=spr(t-TL.row,13,.92),last=TL.more.filter(q=>q<=t).at(-1)??-9,ps=snap((t-last)/.4),iw=d3.W-GAP;
 let v=0,i=4,T0=TL.row,ov=TL.v3[0][1];for(const q of TL.v3)if(q[0]<=t){ov=T0==q[0]?q[1]:TL.v3[TL.v3.indexOf(q)-1][1];v=q[1];i=q[2];T0=q[0]}v=t<TL.row?maxV(d3):mix(ov,v,spr(t-T0,15,.95));
 focus(d3,t<TL.row?n-1:i);
 d3.col.forEach((c,k)=>{const on=k<n;if(!vis(c.e,on)){vis(c.g,false);return}const sq=m=>[GAP+k*iw/m,iw/m-GAP],a=last>0&&k<n-1?mixA(sq(n-1),sq(n),ps):sq(n),b=[c.x-v,c.w],r=mixA(a,b,p),born=k==n-1&&last>0?cl(ps*1.4):1;
  put(c.e,r[0],GAP,Math.max(40,r[1]),d3.h,mix(.6,1,born));c.e.style.opacity=born;c.e.style.zIndex=k==(t<TL.row?n-1:i)?5:2;
  if(vis(c.g,p>.02)){put(c.g,r[0]+8,GAP+MB+8,r[1],d3.h);c.g.style.opacity=.36*cl(p)}});
 const k=hit(t,T0,6);if(vis(flash3,T0>TL.row&&k>.03)){const c=d3.col[i],m=(1-k)*7;flash3.style.opacity=k;put(flash3,c.x-v-m,GAP-m,c.w+2*m,d3.h+2*m)}
 slip(ti3.box,t,TL.s3-.2,99);slam(ti3.ph[0],t,TL.s3+.12);slam(ti3.ph[1],t,TL.row);
 const a=outE(P(t,TL.row+.15,TL.row+.6));if(vis(tag3,a>0))tag3.style.transform=`translate(${V?488-tag3.offsetWidth/2:FW/2-tag3.offsetWidth-24}px,${(V?1230:918)+(1-a)*400}px)`;
 key3(t,TL.step.map(q=>[q[0],['⌥','H']]),V?488:FW/2+170,V?1357:876,V?.86:.8)}
cue(TL.s3,'cut3');TL.more.forEach((t,i)=>cue(t,'squeeze',{i}));cue(TL.row,'row');TL.step.forEach(([t],i)=>{cue(t,'key',{n:4-i});cue(t,'glide',{i,d:1})});

// ================= 4: three fingers =================
const s4=el('sc ink',film);s4.style.background=INK;const bg4=el('bg',s4,facets(INK,'#11143c')),d4=rowDesk(s4,false),d4b=desk(s4,MW,500);
const pad=el('pad0',s4),trail=el('trail',s4),fgs=[0,1,2].map(()=>el('fg',s4));let ti4,ti4b;trail.style.zIndex=21;fgs.forEach(f=>f.style.zIndex=22);
{let v=0;TL.v4=TL.pan.map(([a,b,i])=>{const u=v;v=fit(d4,v,i);return[a,b,i,u,v]})}
// strokes of the fingers: from, to, direction
const STK=[...TL.pan.map(([a,b])=>[a,b,-1,b-a>.5?1:.55]),...TL.go4.map(([t],i)=>[t-.08,t+.24,i==2?1:-1,.7])];
function build4(){const o={x:V?56:70,y:V?230:T(52,92),w:V?864:1780,size:V?T(136,168):T(134,172),color:'#fff',align:V||!zh?'left':'center',lh:1.08},L=(a,b)=>V||!zh?[[a],[b]]:[[a,b]];
 ti4=title(s4,T(L('Three fingers','move the row'),L('三指一扫，','整排跟着走')),o);ti4b=title(s4,T(L('Three fingers','switch workspaces'),L('三指一扫，','换个工作区')),o);tracked.push(d4.e,d4b.e,trail,...fgs,...ti4.els,...ti4b.els)}
function draw4(t){if(!vis(s4,t>=TL.s4&&t<TL.s5))return;bgfx(bg4,t-TL.s4);const e=outE(P(t,TL.s4-.05,TL.s4+.45)),Z=V?1.13:T(1.24,1.3),X=V?490-MW*Z/2:70,Y=V?630:T(384,336),ws=t>=TL.ws4;
 vis(d4.e,!ws);vis(d4b.e,ws);place(ws?d4b:d4,X-(1-e)*(V?0:500),Y+(V?(1-e)*400:0),Z);
 if(ws)show(d4b,t,TL.go4);else{let v=0,f=0;for(const[a,b,i,u,z]of TL.v4)if(t>=a){const h=ioS(P(t,a+.06,b))*.9;v=t<b?mix(u,z,h):mix(mix(u,z,.9),z,spr(t-b,14,1-1e-6));if(t>=b)f=i;else f=i-1}
  focus(d4,Math.max(0,f));d4.col.forEach(c=>put(c.e,c.x-v,GAP,c.w,d4.h))}
 const pw=V?620:590,ph=V?262:430,px=V?488-pw/2:1246,py=V?1236:T(500,452);put(pad,px,py+(1-e)*600,pw,ph);
 const g=STK.filter(q=>t>=q[0]-.22).at(-1),r=V?84:98;let on=0,ux=0,dn=0;if(g){on=outE(P(t,g[0]-.22,g[0]-.04))*(1-inC(P(t,g[1]+.04,g[1]+.2)));dn=ioS(P(t,g[0],g[1]));ux=g[2]*(dn-.5)*pw*.36*g[3]}
 fgs.forEach((f,i)=>{if(!vis(f,on>.01))return;put(f,px+pw/2+ux+(i-1)*(r+14)-r/2,py+ph*.5+[14,-24,4][i]-r/2,r,r,mix(1.5,1,on));f.style.opacity=on});
 const tl=g?Math.abs(g[2]*dn*pw*.36*g[3]):0;if(vis(trail,on>.01&&tl>8)){const x0=px+pw/2-g[2]*.5*pw*.36*g[3],lx=g[2]<0?x0-tl:x0,sp=(r+14);put(trail,lx-sp,py+ph*.5-26,tl+2*sp,52);trail.style.opacity=on*.55;trail.style.background=`linear-gradient(${g[2]<0?90:270}deg,rgba(18,224,214,.95),rgba(18,224,214,0))`}
 slip(ti4.box,t,TL.s4-.2,TL.ws4);slip(ti4b.box,t,TL.ws4,99);rise(ti4.ph[0],t,TL.s4-.1);rise(ti4.ph.slice(1).flat(),t,TL.s4+.4);ti4b.ph[0].forEach(q=>ch(q,0,0,0,1,1));slam(ti4b.ph.slice(1).flat(),t,TL.ws4+.1)}
cue(TL.s4,'cut4');TL.pan.forEach(([a,b],i)=>{cue(a,'touch');cue(a,'follow',{end:b,i});cue(b+.02,'settle',{i})});cue(TL.ws4,'cut');TL.go4.forEach(([t],i)=>{cue(t,'touch');cue(t,'slide',{d:i==2?-1:1})});

// ================= 5: the mouse =================
const s5=el('sc',film);s5.style.background='#fff';
const mou=el('mou',s5,`<svg width="430" height="700" viewBox="0 0 430 700" style="overflow:visible;display:block"><g class="sb"><path class="b1" d="M34 232q-26 4-26 40v52q0 12 14 12h24z"/><path class="b2" d="M46 352H22q-14 0-14 12v52q0 36 30 42z"/></g><path d="M215 12c120 0 185 78 185 216v232c0 142-72 228-185 228S30 602 30 460V228C30 90 95 12 215 12z" fill="#eceef6" stroke="#0b0d2c" stroke-width="11"/><path d="M215 16v246M34 262h362" stroke="#0b0d2c" stroke-width="8" fill="none"/><rect class="b0" x="184" y="92" width="62" height="118" rx="31"/></svg>`);
const BIND=[['1',['⌥','3'],T('Workspace 3','工作区 3')],['2',['⌘','C'],T('Copy','拷贝')],['0',['⌥','F'],T('Full screen','铺满屏幕')]].map(([b,k,l],i)=>({b,e:el('bind',s5,`${i==2&&!V?'':`<span>${l}</span>`}${k.map(q=>`<b>${q}</b>`).join('')}${i==2&&!V?`<span>${l}</span>`:''}`),ln:el('',s5),i}));
const AR=['l','d','u','r'].map(k=>({k,e:el('arr',s5,`<svg width="110" height="110" viewBox="0 0 24 24" fill="none" stroke-width="4.4" stroke-linecap="round" stroke-linejoin="round" style="display:block"><path d="${{l:'M20 12H5M11 5l-7 7 7 7',r:'M4 12h15M13 5l7 7-7 7',u:'M12 20V5M5 11l7-7 7 7',d:'M12 4v15M5 13l7 7 7-7'}[k]}"/></svg>`)}));
const fr5=el('m0',s5),T5=['web','code','mail','music'].map(a=>el('t0',fr5,ico(a)));let ti5,ti5b;
const BS5=V?51:T(60,72);
function build5(){BIND.forEach(b=>{b.e.style.fontSize=BS5+'px';b.W=b.e.offsetWidth});const o={x:V?56:70,y:V?T(230,230):T(56,92),w:V?864:1780,size:V?T(116,122):T(134,136),color:INK,align:V||!zh?'left':'center',lh:1.1};
 ti5=title(s5,T([['Every shortcut,'],['on a mouse button']],V?[['快捷键能做的，'],['鼠标键都能做']]:[['快捷键能做的，','鼠标键都能做']]),o);
 ti5b=title(s5,T([['Hold and move:'],['four directions']],V?[['按住一移，'],['四个方向']]:[['按住一移，','四个方向']]),{...o,size:V?T(116,168):T(134,176)});tracked.push(mou,...BIND.map(b=>b.e),...ti5.els,...ti5b.els,fr5)}
function draw5(t){if(!vis(s5,t>=TL.s5&&t<TL.s6))return;const e=outE(P(t,TL.s5-.05,TL.s5+.5)),h=io(P(t,TL.hold-.35,TL.hold+.15));
 // where the mouse lies
 const A=V?{x:712,y:1030,s:.94}:{x:1010,y:T(690,650),s:T(.98,1.06)},B=V?{x:488,y:1222,s:.42}:{x:500,y:T(738,672),s:T(.52,.6)},m={x:mix(A.x,B.x,h),y:mix(A.y,B.y,h),s:mix(A.s,B.s,h)};
 const done=TL.dirs.filter(d=>d[0]<=t);let ox=0,oy=0;const stp=V?40:52;[[...TL.dirs]].flat().forEach(([T0,k])=>{const p=io(P(t,T0-.1,T0+.2));if(k=='r')ox+=p;if(k=='l')ox-=p;if(k=='d')oy+=p;if(k=='u')oy-=p});ox=(ox-.5*h)*stp;oy=(oy-.5*h)*stp;
 mou.style.transformOrigin='0 0';mou.style.transform=`translate(${m.x-215*m.s+ox}px,${m.y-350*m.s+oy+(1-e)*700}px) scale(${m.s})`;
 const lit=TL.dirs.some(([T0])=>t>T0-.16&&t<T0+.3);
 for(const b of BIND){const T0=TL.bind[b.i],p=landP(t,T0,.4),q=mou.querySelector('.b'+b.b),out=inC(P(t,TL.hold-.45+b.i*.04,TL.hold-.15+b.i*.04));
  const held=t>=TL.hold&&b.b=='1',L=t>=T0&&t<TL.hold-.2||held;q.setAttribute('fill',held?(lit?CYAN:'#0a62ff'):L?CYAN:'#c9cdee');q.setAttribute('stroke',INK);q.setAttribute('stroke-width',9);
  const s=BS5,W=b.W,R=b.b=='0'&&!V;
  const at=[R?1300:(V?462:610)-W,0];
  const tip={'1':[14,284],'2':[14,404],'0':[V?184:246,150]}[b.b],tx=m.x-215*m.s+tip[0]*m.s,ty=m.y-350*m.s+tip[1]*m.s;at[1]=(A.y-350*A.s+tip[1]*A.s)-s*.71;
  if(vis(b.e,t>T0-.4&&out<1))b.e.style.transform=`translate(${at[0]+(R?1:-1)*((1-p)+out)*900}px,${at[1]}px) scale(${1-hit(t,T0,12)*.06})`;
  // the line from the keys to the button
  const a=P(t,T0,T0+.18)*(1-P(t,TL.hold-.5,TL.hold-.4));
  const yc=at[1]+s*.71,pth=`M${R?at[0]-22:at[0]+W+22} ${yc}L${tx+(R?14:-14)} ${ty}`;
  b.ln.innerHTML=a>.01&&pth?`<svg style="position:absolute;left:0;top:0;overflow:visible;z-index:21" width="10" height="10"><path d="${pth}" fill="none" stroke="${INK}" stroke-width="8" stroke-linejoin="round" stroke-linecap="round" pathLength="1" stroke-dasharray="${a} 2"/></svg>`:''}
 // four arrows round it
 const d=V?[230,200]:T([270,254],[290,292]);AR.forEach((a,i)=>{const p=outE(P(t,TL.hold+.1+i*.05,TL.hold+.5+i*.05));if(!vis(a.e,p>0))return;const D={l:[-1,0],r:[1,0],u:[0,-1],d:[0,1]}[a.k],T0=TL.dirs.find(q=>q[1]==a.k)[0],k=t>=T0-.02?hit(t,T0+.12,5):0,q=t<T0-.02?0:t<T0+.12?1:k;a.e.style.color=q>.35?'#1420c8':'#c3c8ea';a.e.firstChild.setAttribute('stroke',q>.35?'#1420c8':'#c3c8ea');const z=(V?.76:T(.94,1.1))*(1+q*.28),dx=D[0]*d[0]*p,dy=D[1]*d[1]*p;a.e.style.transform=`translate(${m.x+dx-55*z+D[0]*q*14}px,${m.y+dy-55*z+D[1]*q*14}px) scale(${z})`});
 // the windows it goes to
 const f=outE(P(t,TL.hold-.1,TL.hold+.4)),w=V?560:800,hh=V?330:520;if(vis(fr5,f>0)){fr5.style.setProperty('--u','13px');fr5.style.borderRadius='28px';put(fr5,V?488-w/2:1010,(V?620:T(430,390))+(1-f)*900,w,hh);const seq=[0,1,3,2,0],n=done.length,cur=seq[n],at0=n?done.at(-1)[0]:-9;
  T5.forEach((q,i)=>{const g=9;put(q,g+(i%2)*(w-g)/2,g+(i>>1)*(hh-g)/2,(w-g)/2-g,(hh-g)/2-g,i==cur?1-hit(t,at0,12)*.05:1);q.style.borderRadius='16px';q.classList.toggle('m',i==cur);q.firstChild.style.setProperty('--s',(V?84:120)+'px')})}
 slip(ti5.box,t,TL.s5-.2,TL.hold+.05);slip(ti5b.box,t,TL.hold-.1,99);rise(ti5.ph[0],t,TL.s5-.1,TL.hold-.46);rise(ti5.ph.slice(1).flat(),t,TL.s5+.4,TL.hold-.44);slam(ti5b.ph[0],t,TL.hold);slam(ti5b.ph.slice(1).flat(),t,TL.hold+.5)}
cue(TL.s5,'cut');TL.bind.forEach((t,i)=>cue(t,'bind',{i}));cue(TL.hold,'hold');TL.dirs.forEach(([t],i)=>cue(t,'dir',{i}));

// ================= 6: several displays =================
const s6=el('sc',film),bg6=el('bg',s6,facets(WALL,'#1a28d8')),w6=el('world',s6);
// two arrangements of the same three displays: left, middle, right
const D6=V?{A:[[0,330],[262,0],[524,330]],B:[[0,196],[262,560],[524,60]],w:476,h:300}:{A:[[0,254],[260,0],[520,254]],B:[[-260,40],[260,170],[780,0]],w:500,h:240};
if(V)D6.B=[[0,0],[262,330],[524,0]];
const SC6=['mail','web','code'].map(a=>{const f=el('m0',w6),q=el('t0',f,ico(a));f.style.setProperty('--u','13px');f.style.borderRadius='28px';q.style.borderRadius='18px';put(q,10,10,D6.w-20,D6.h-20);q.firstChild.style.setProperty('--s','136px');return{f,q}});
const pl6=el('fly1',w6,`<svg viewBox="0 0 48 40" width="150" style="overflow:visible;display:block">${PL('#fff','#a9d4ff')}</svg>`);let ti6,key6;pl6.style.filter='drop-shadow(0 12px 16px rgba(4,6,60,.5))';
function build6(){ti6=title(s6,T([['Press a direction,'],['land on that display']],V?[['往哪边按，'],['就去哪块屏']]:[['往哪边按，','就去哪块屏']]),{x:V?56:70,y:V?230:T(50,86),w:V?864:1780,size:V?T(90,168):T(134,172),color:'#fff',align:V||!zh?'left':'center',lh:1.08});key6=keys(s6);tracked.push(w6,pl6,...ti6.els)}
function draw6(t){if(!vis(s6,t>=TL.s6&&t<TL.s7))return;bgfx(bg6,t-TL.s6);const e=outE(P(t,TL.s6-.05,TL.s6+.45)),Z=V?.9:T(.98,1.08),W=D6.A[2][0]+D6.w;cam(w6,{x:W/2,y:0,sx:V?488:FW/2,sy:(V?650:T(384,322))+(1-e)*400,z:Z*(1+(t-TL.s6)*.002),r:0});
 const mv=i=>io(P(t,TL.move-.18+i*.05,TL.move+.2+i*.05)),at=i=>mixA(D6.A[i],D6.B[i],mv(i)),mid=i=>{const[x,y]=at(i);return[x+D6.w/2,y+D6.h/2]};
 let n=0,T0=-9;TL.hop.forEach((h,i)=>{if(h[0]<=t){n=i+1;T0=h[0]}});const cur=n?TL.hop[n-1][3]:0,old=n>1?TL.hop[n-2][3]:0;
 SC6.forEach((d,i)=>{put(d.f,...at(i),D6.w,D6.h,1,Math.sin(mv(i)*3.1416)*[-4,3,4][i]);const on=t>=T0+.1?i==cur:i==old;d.q.classList.toggle('m',on);const k=on&&n?hit(t,T0+.1,11):0;d.q.style.scale=k>.01?1-k*.05:'none'});
 const p=n?P(t,T0,T0+.24):0;if(vis(pl6,n&&p<1)){const a=mid(old),b=mid(cur),an=Math.atan2(b[1]-a[1],b[0]-a[0])*180/Math.PI,q=ioS(p);pl6.style.transform=`translate(${mix(a[0],b[0],q)-75}px,${mix(a[1],b[1],q)-62}px) rotate(${an+43}deg) scale(${1+Math.sin(p*3.14)*.4})`}
 slip(ti6.box,t,TL.s6-.2,99);slam(ti6.ph[0],t,TL.s6+.12);slam(ti6.ph.slice(1).flat(),t,TL.s6+.5);
 key6(t,TL.hop.map(h=>[h[0],['⌥',h[1],h[2]]]),V?488:FW/2,V?1330:T(894,888),V?1.05:T(.8,.92))}
cue(TL.s6,'cut');TL.hop.forEach(([t],i)=>{cue(t,'key',{n:i+1});cue(t+.1,'hop',{i})});cue(TL.move,'turn');

// ================= 7: restart =================
const s7=el('sc ink',film);s7.style.background=INK;const bg7=el('bg',s7,facets(INK,'#11143c')),w7=el('world',s7);
const eA=desk(w7,MW,MH,{ws:[1]}),eB=V?desk(w7,MW,MH,{ws:[5],small:1}):desk(w7,312,499,{ws:[5],small:1});place(eA,0,0);place(eB,V?0:MW+26,V?MH+30:13);if(V)eB.ws[5].w.forEach((w,i)=>{w.r=rect(eB,slots('even',3,false)[i])});
const blk=[eA,eB].map(d=>el('black',d.e.firstChild,'<i></i>')),W7=[...eA.ws[1].w.map(w=>({...w,d:eA})),...eB.ws[5].w.map(w=>({...w,d:eB}))].map((w,i)=>({...w,T:TL.back[[0,1,2,1,3,4][i]]}));
const fl7=W7.map(w=>el('slot',w.d.wins));let ti7;
function build7(){ti7=title(s7,V?T([['Restart, update,'],['crash. Windows'],['go back in place']],[['重启、更新、'],['崩溃之后，'],['窗口都回原位']]):T([['Restart, update, crash:'],['every window back in place']],[['重启、更新、崩溃之后，'],['窗口都回原位']]),{x:V?56:86,y:V?240:54,w:V?864:1748,size:V?T(104,126):T(132,152),color:'#fff',lh:1.1});head(eA,1);head(eB,5);tracked.push(w7,...W7.map(w=>w.e),...ti7.els)}
function draw7(t){if(!vis(s7,t>=TL.s7&&t<TL.s8+.1))return;bgfx(bg7,t-TL.s7);const e=outE(P(t,TL.s7-.05,TL.s7+.45)),dead=t>=TL.off&&t<TL.wake,d=t-TL.s7;
 cam(w7,{x:wAll/2,y:0,sx:V?FW/2-12:FW/2,sy:(V?692:T(404,418))+(1-e)*420+ring(t,TL.back[4],5,9)*12,z:(V?1.1:1.5)*(1+d*.004),r:0});
 blk.forEach((b,i)=>{const o=t<TL.off?0:t<TL.wake?cl(P(t,TL.off,TL.off+.1)):1-P(t,TL.wake,TL.wake+.16);if(vis(b,o>0)){b.style.opacity=o;b.firstChild.style.display=i==0&&t>TL.off+.2?'':'none';b.firstChild.style.setProperty('--p',100*(ioS(P(t,TL.off+.25,TL.wake-.35))*.72+ioS(P(t,TL.wake-.3,TL.wake-.05))*.28)+'%')}});
 W7.forEach((w,i)=>{const p=t<TL.off+.12?1:landP(t,w.T,.36);if(!vis(w.e,p>0)){vis(fl7[i],false);return}const[x,y,ww,h]=w.r;put(w.e,x+(1-p)*(i%2?160:-160),y+(1-p)*-460,ww,h,1-hit(t,w.T,12)*.05*(t>TL.wake)+(1-p)*.25,(1-p)*(i%2?14:-14));w.e.style.zIndex=p<1?9:1;w.e.style.opacity=cl(p*8);
  const k=t>TL.wake?hit(t,w.T,6):0,g=(1-k)*10;if(vis(fl7[i],k>.03)){fl7[i].style.opacity=k;put(fl7[i],x-g,y-g,ww+2*g,h+2*g)}});
 slip(ti7.box,t,TL.s7-.2,99);const n=V?2:1;rise(ti7.ph.slice(0,n).flat(),t,TL.s7-.08);slam(ti7.ph.slice(n).flat(),t,TL.back[0])}
cue(TL.s7,'cut4');cue(TL.off,'poweroff');cue(TL.wake,'wake');TL.back.forEach((t,i)=>cue(t,'home',{i}));

// ================= 8: a place to land, and where to get it =================
const s8=el('sc',film),bg8=el('bg',s8,facets(WALL,'#1a28d8')),w8=el('world',s8);
const RW=V?[['web',-30,-30,540,500],['code',524,-30,590,500],['cal',-30,1474,540,490],['chat',524,1474,590,490]]
:[['web',-30,-40,700,260],['code',684,-40,560,260],['mail',1258,-40,700,260],['term',-30,234,220,330],['chat',1730,234,220,330],['cal',-30,578,220,310],['notes',1730,578,220,310],['wind',-30,902,1000,300],['music',984,902,970,300]];
const R8=RW.map(([a,x,y,w,h],i)=>({e:mkWin(a,w8),x,y,w,h,T:TL.ringT[V?i*2:[0,2,4,6,5,7,3,8,1][i]]}));let ti8,card,wipe;
function build8(){ti8=title(s8,V?T([['Give every'],['window'],['a place'],['to land']],[['给每个窗口，'],['一个落脚的地方']]):T([['Give every window'],['a place to land']],[['给每个窗口，'],['一个落脚的地方']]),{x:V?56:280,y:V?T(560,740):T(364,330),w:V?T(864,860):1360,size:V?T(176,170):T(156,192),color:'#fff',align:V?'left':'center',lh:1.1});
 const need=T('macOS 15.4 or later, Apple silicon','macOS 15.4 及以上，Apple 芯片'),free=T('Free and open source, MIT','免费开源，MIT 许可'),url='github.com/cliecy/WorkspaceMenu',gh=s=>`<div style="display:inline-flex;align-items:center;margin-top:${V?44:36}px;height:${s*2.05}px;padding:0 ${s*.8}px;border-radius:${s*1.1}px;background:#0b0d2c;color:#fff;font:700 ${s}px/1 var(--text)">${url}</div>`;
 card=el('card0',s8,V?`<img src="/site/img/icon.webp" style="width:260px;height:260px"><div class="n" style="font-size:112px;margin-top:34px">WorkspaceMenu</div><div class="n" style="font-size:150px;margin-top:14px;color:#1420c8">3.0</div><div class="g" style="font-size:${T(56,74)}px;margin-top:34px;color:#0b0d2c">${free}</div>${gh(45)}<div class="u" style="font-size:${T(42,46)}px;margin-top:38px;color:#5a5f86">${need}</div>`
 :`<div style="display:flex;align-items:center;gap:30px"><img src="/site/img/icon.webp" style="width:168px;height:168px"><div class="n" style="font-size:136px">WorkspaceMenu <span style="color:#1420c8">3.0</span></div></div><div class="g" style="font-size:${T(64,70)}px;margin-top:34px;color:#0b0d2c">${free}</div>${gh(54)}<div class="u" style="font-size:${T(42,44)}px;margin-top:34px;color:#5a5f86">${need}</div>`);
 wipe=el('fly1',film,`<svg viewBox="0 0 48 40" width="${V?1500:1900}" style="overflow:visible;display:block">${PL('#fff',CYAN)}</svg>`);tracked.push(wipe,card,w8,...R8.map(w=>w.e),...ti8.els)}
function draw8(t){const p=P(t,TL.s8-.55,TL.s8+.25),on=t>=TL.s8-.42;
 if(vis(wipe,p>0&&p<1)){const W=V?1500:1900;wipe.style.transform=`translate(${mix(-W*1.15,FW+W*.25,p)}px,${mix(FH*.45,-FH*.75,p)}px) rotate(${mix(16,0,p)}deg)`}
 if(!vis(s8,on))return;const q=P(t,TL.s8-.42,TL.s8+.08),X=mix(-40,150,q);s8.style.clipPath=q<1?`polygon(0 0,${X}% 0,${X-40}% 100%,0 100%)`:'';s8.style.zIndex=5;
 bg8.querySelector('.fx').setAttribute('transform',`translate(${Math.sin(t*.4)*3} ${(t-TL.s8)*.8})`);
 const d=t-TL.end;cam(w8,{x:FW/2,y:FH/2,sx:FW/2,sy:FH/2+ring(t,TL.end,6,8)*16,z:1.035-.02*outE(P(t,TL.end,TL.end+.8))+(t-TL.s8)*.0012+hit(t,TL.end,7)*.03,r:0});
 R8.forEach((w,i)=>{const p=landP(t,w.T,.44);if(!vis(w.e,t>w.T-.44))return;const cx=w.x+w.w/2-FW/2,cy=w.y+w.h/2-FH/2,m=Math.hypot(cx,cy)||1,k=(1-p)*(V?1500:1300);const push=ring(t,TL.end,3.4,7)*26;
  const z=V?1.5:1.35;w.e.style.width=w.w/z+'px';w.e.style.height=w.h/z+'px';w.e.style.transformOrigin='50% 50%';
  w.e.style.transform=`translate(${w.x+cx/m*(k+push)+w.w/2-w.w/z/2}px,${w.y+cy/m*(k+push)+w.h/2-w.h/z/2}px) rotate(${(1-p)*(i%2?26:-26)}deg) scale(${z*(1-hit(t,w.T,12)*.05)*(1+(1-p)*.5)})`});
 const n=V?T(2,1):1,o=TL.end-T(.46,.22);rise(ti8.ph.slice(0,n).flat(),t,TL.s8-.05,o);rise(ti8.ph.slice(n).flat(),t,TL.l2-.05,o);ti8.box.forEach(b=>vis(b,t<TL.end+.1));
 const cw=V?924:1500,chh=V?970:634,cp=landP(t,TL.end,.36);if(vis(card,t>TL.end-.36)){card.style.borderRadius='26px';const cy=V?484+485:562;put(card,V?26:FW/2-cw/2,cy-chh/2+(1-cp)*FH*.95,cw,chh,(1+(1-cp)*.35)*(1-hit(t,TL.end,11)*.05)*(1+Math.max(0,d)*.0014),(1-cp)*-9)}}
cue(TL.s8-.55,'plane',{end:TL.s8+.2});cue(TL.s8,'line1');cue(TL.l2,'line2');R8.map(w=>w.T).sort((a,b)=>a-b).forEach((t,i)=>cue(t,'ring',{i}));cue(TL.end,'end');CUES.sort((a,b)=>a.t-b.t);

const ready=(async()=>{await Promise.all(['900 40px NSC','700 40px NSC','500 40px NSC','800 40px Gabarito','900 40px Gabarito','600 40px "Instrument Sans"','500 40px JBM'].map(f=>document.fonts.load(f,'窗口归位Aa⌥')));build1();build2();build3();build4();build5();build6();build7();build8();render(0);await Promise.all([...document.images].map(i=>i.decode()))})();
function render(t){draw1(t);draw2(t);draw3(t);draw4(t);draw5(t);draw6(t);draw7(t);draw8(t)}
// biggest movement on screen (px) between t and t+dt: sets the number of exposures for motion blur
function motion(t,dt){const at=x=>{render(x);return tracked.map(e=>{if(!e.isConnected||e.offsetParent===null&&!(e instanceof SVGElement))return null;const r=e.getBoundingClientRect();return r.width&&r.right>0&&r.left<FW&&r.bottom>0&&r.top<FH&&getComputedStyle(e).opacity>.05?[r.left,r.top,r.right,r.bottom]:null})};
 const a=at(t),b=at(t+dt);let m=0;a.forEach((r,i)=>{if(r&&b[i])for(let k=0;k<4;k++)m=Math.max(m,Math.abs(r[k]-b[i][k]))});return m}
