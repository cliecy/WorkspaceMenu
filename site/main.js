// The WorkspaceMenu website: a small copy of the app that runs in the page. Plain script, no build step.
// It follows the real rules: a click on the strip only opens the panel, a chip only selects, shortcuts switch.
{
const root = document.documentElement
const zh = root.lang.startsWith('zh')
const T = (en, cn) => zh ? cn : en
const calm = matchMedia('(prefers-reduced-motion: reduce)')
const $ = (s, r = document) => r.querySelector(s)
const $$ = (s, r = document) => [...r.querySelectorAll(s)]
const wait = ms => new Promise(r => setTimeout(r, ms))

// ---- Layouts, shared by every demo. Fractions [x, y, w, h]; v = stacked instead of side by side ----
// A layout is a tree of runs, side by side ('h') or stacked ('v'), as in the engine: direction keys and resizing go by it.
const OPP = {left: 'right', right: 'left', up: 'down', down: 'up'}
function tree(lay, n) {
  const run = (a, b) => Array.from({length: b - a}, (_, i) => a + i), pack = (o, c) => c.length === 1 ? c[0] : {o, c}
  if (n === 1) return 0
  if (lay === 'main' || lay === 'centered' && n === 2) return {o: 'h', c: [0, pack('v', run(1, n))], s: [.6, .4]}
  if (lay === 'grid') {
    const cols = Math.ceil(Math.sqrt(n))
    return pack('v', Array.from({length: Math.ceil(n / cols)}, (_, r) => pack('h', run(r * cols, Math.min(n, (r + 1) * cols)))))
  }
  if (lay === 'centered') {
    const right = 1 + Math.ceil((n - 1) / 2)
    return {o: 'h', c: [pack('v', run(right, n)), 0, pack('v', run(1, right))], s: [.25, .5, .25]}
  }
  if (lay === 'free') { // each new window splits the last one
    const split = (i, o) => i === n - 1 ? i : {o, c: [i, split(i + 1, o === 'h' ? 'v' : 'h')]}
    return split(0, 'h')
  }
  return {o: 'h', c: run(0, n)}
}
function shares(node, own) {
  const n = node.c.length, all = own ? node.c.map((_, i) => own[i] ?? 1 / n) : node.s || node.c.map(() => 1 / n), sum = all.reduce((a, b) => a + b, 0)
  return all.map(s => s / sum)
}
function place(node, [x, y, w, h], v, wt = {}, out = [], path = 'r') {
  if (typeof node === 'number') { out[node] = [x, y, w, h]; return out }
  const s = shares(node, wt[path]), across = (node.o === 'h') !== v
  let p = 0
  node.c.forEach((c, i) => { place(c, across ? [x + p * w, y, s[i] * w, h] : [x, y + p * h, w, s[i] * h], v, wt, out, path + i); p += s[i] })
  return out
}
function slots(lay, n, v, wt, from = 0) {
  if (n < 1) return []
  if (lay === 'scrolling') { // for the small pictures: one row that runs past the screen; `from` is the first column in view
    if (v) return Array.from({length: n}, (_, i) => {
      const alone = i % 2 === 0 && i === n - 1
      return [Math.floor(i / 2) - from, i % 2 / 2, 1, alone ? 1 : .5]
    })
    const w = n === 1 ? 1 : .5 // a window on its own fills the screen
    return Array.from({length: n}, (_, i) => [(i - from) * w, 0, w, 1])
  }
  if (lay === 'max') return Array.from({length: n}, () => [0, 0, 1, 1])
  if (lay === 'cascade') return Array.from({length: n}, (_, i) => [i * .05, i * .06, .7, .7])
  return place(tree(lay, n), [0, 0, 1, 1], !!v, wt)
}
const LAYS = [
  ['free', T('Free tiling', '自由平铺')], ['main', T('Main window', '主窗口')], ['even', T('Even split', '平分')],
  ['grid', T('Grid', '网格')], ['centered', T('Centered', '居中主窗口')], ['scrolling', T('Scrolling', '卷轴')],
  ['max', T('Maximize all', '全部最大化')], ['cascade', T('Cascade', '层叠')],
]
const layName = lay => LAYS.find(l => l[0] === lay)[1]
// Free tiling and Scrolling need Keep layout, and Cascade can only be arranged once. None of these has a direction.
const HELD = {free: 1, scrolling: 1}, noTurn = lay => HELD[lay] || lay === 'max' || lay === 'cascade'
const allowed = (lay, keep) => keep ? lay !== 'cascade' : !HELD[lay]
const blocks = (lay, n, v) => slots(lay, n, v).map(([x, y, w, h]) =>
  `<i style="left:${x * 100}%;top:${y * 100}%;width:${w * 100}%;height:${h * 100}%"></i>`).join('')

// ---- Made-up apps ----
const S = p => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${p}</svg>`
const PLANE = '<path d="M3 15 45 3 27 37 20 24z" fill="#fff"/><path d="M45 3 20 24l-2 14 7-7z" fill="#a9d4ff"/>'
const APPS = {
  web: [T('Browser', '浏览器'), '#0a62ff', S('<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c5 5 5 13 0 18M12 3c-5 5-5 13 0 18"/>'), T('How to fold a better plane', '怎样折出更好的纸飞机')],
  code: [T('Code', '代码'), '#3a3f8f', S('<path d="m8 6-6 6 6 6M16 6l6 6-6 6"/>'), 'Glider.swift'],
  term: [T('Terminal', '终端'), '#0b0d2c', S('<path d="m4 7 5 5-5 5M12 18h8"/>'), T('Terminal', '终端')],
  mail: [T('Mail', '邮件'), '#14a5ff', S('<rect x="2" y="5" width="20" height="14" rx="2"/><path d="m3 7 9 7 9-7"/>'), T('Inbox', '收件箱')],
  music: [T('Music', '音乐'), '#ff3b5c', S('<path d="M9 18V5l11-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="17" cy="16" r="3"/>'), T('Now playing', '正在播放')],
  chat: [T('Chat', '聊天'), '#00a89f', S('<path d="M4 4h16v12H10l-5 4v-4H4z"/>'), T('Flying club', '飞行俱乐部')],
  notes: [T('Notes', '备忘录'), '#e0a800', S('<path d="M5 6h14M5 12h14M5 18h8"/>'), T('Saturday', '星期六')],
  cal: [T('Calendar', '日历'), '#e5304f', S('<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>'), T('This week', '本周')],
}
const ico = a => `<span class="ico" style="--c:${APPS[a][1]}">${APPS[a][2]}</span>`
const sky = '<svg viewBox="0 0 300 120" preserveAspectRatio="xMidYMid slice" aria-hidden="true"><path d="M0 92q80-34 160-8t140-14v50H0z" fill="#12e0d6"/><path d="M0 106q90-22 180-4t120-8v26H0z" fill="#0a62ff"/><path d="M20 78q70-60 150-32" fill="none" stroke="#1420c8" stroke-width="2.5" stroke-dasharray="1 8" stroke-linecap="round"/><g transform="translate(172 18) scale(1.15)">' + PLANE + '</g></svg>'
const BODY = {
  web: `<div class="p-web"><div class="pic">${sky}</div><h4>${T('How to fold a better plane', '怎样折出更好的纸飞机')}</h4><p>${T('Start with a sharp centre crease. Every fold after it copies its mistakes.', '先压出一条锋利的中线。后面每一折，都会照抄它的误差。')}</p><p>${T('Keep the nose heavy and the wings level. Throw it flat, not hard.', '机头要重，机翼要平。平着送出去，不要用力甩。')}</p></div>`,
  code: `<div class="p-code"><span class="k">struct</span> <span class="f">Glider</span> {
  <span class="k">var</span> nose = <span class="s">12.0</span>  <span class="c">// ${T('grams', '克')}</span>
  <span class="k">var</span> wing = <span class="s">18.5</span>  <span class="c">// ${T('cm', '厘米')}</span>

  <span class="k">func</span> <span class="f">launch</span>(at angle: <span class="f">Double</span>) {
    <span class="k">guard</span> angle &lt; <span class="s">15</span> <span class="k">else</span> { <span class="k">return</span> }
    sky.accept(<span class="k">self</span>)
  }
}</div>`,
  term: `<div class="p-term"><span class="g">~ ›</span> brew install --cask \\
    cliecy/tap/workspacemenu
<span class="d">==> Downloading WorkspaceMenu
==> Installing Cask workspacemenu</span>
<span class="g">~ ›</span> open -a WorkspaceMenu
<span class="g">~ ›</span> ▌</div>`,
  mail: `<ul class="p-mail"><li><b>Mika</b><span>${T('The big sheet of paper arrived', '那张大纸到了')}</span></li><li><b>Jun</b><span>${T('Wind looks good for Saturday', '星期六风向不错')}</span></li><li><b>${T('Print shop', '打印店')}</b><span>${T('Your wing stickers are ready', '机翼贴纸可以取了')}</span></li><li><b>Ana</b><span>${T('Photos from the bridge', '桥上拍的照片')}</span></li></ul>`,
  music: `<div class="p-music"><div class="art"><svg viewBox="0 0 48 48"><circle cx="34" cy="14" r="9" fill="#ffd37a"/><g transform="translate(4 12) scale(.7)">${PLANE}</g></svg></div><div><h4>Tailwind</h4><p>The Paper Routes</p><u></u></div></div>`,
  chat: `<ul class="p-chat"><li>${T('Bridge or park?', '去桥上还是公园？')}</li><li class="me">${T('Bridge. More air.', '桥上，风大。')}</li><li>${T('Bringing the big one', '我带那架大的')}</li><li class="me">${T('10:30, by the stairs', '十点半，楼梯口见')}</li></ul>`,
  notes: `<div class="p-notes"><h4>${T('Saturday', '星期六')}</h4><ul><li class="ok">${T('A3 paper, 20 sheets', 'A3 纸 20 张')}</li><li class="ok">${T('Tape measure', '卷尺')}</li><li>${T('Chalk for the landing line', '画落地线的粉笔')}</li><li>${T('Coffee', '咖啡')}</li></ul></div>`,
  cal: `<div class="p-cal">${[21, 22, 23, 24, 25, 28, 29, 30, 31, 1].map((d, i) => `<b class="${i === 3 ? 'r' : i === 6 || i === 1 ? 'e' : ''}">${d}</b>`).join('')}</div>`,
}
const DARK = {code: 1, term: 1}
const LOCK = '<svg class="lk" viewBox="0 0 10 13" aria-hidden="true"><path d="M2.6 6V3.8a2.4 2.4 0 0 1 4.8 0V6" fill="none" stroke="currentColor" stroke-width="1.6"/><rect x="1" y="5.6" width="8" height="6.8" rx="1.6" fill="currentColor"/></svg>'

// ---- State ----
const stage = $('#stage'), panel = $('#panel'), sheet = $('#sheet'), live = $('#live')
const DISP = {a: {name: T('Studio display', '横屏'), el: $('.main', stage), v: false}, b: {name: T('Upright display', '竖屏'), el: $('.up', stage), v: true}}
let uid = 0, st, shown = null
const W = app => ({id: ++uid, app, float: false, fr: null})
const MESS = [[.04, .05, .56, .62], [.3, .2, .5, .6], [.14, .38, .5, .58], [.5, .06, .46, .5], [.42, .44, .54, .52]]
function fresh(keep = true) {
  const ws = (d, apps, lay = 'main', k = keep) => {
    const wins = apps.map(W)
    wins.forEach((w, i) => w.fr = MESS[i % MESS.length])
    // wt: the proportions somebody set; cols, off: the columns of the row and where the view is
    return {d, keep: k, lay, v: null, wt: {}, cols: null, off: 0, pan: null, wins, z: wins.map(w => w.id), max: null, hist: []}
  }
  st = {cur: 1, last: 2, show: {a: 1, b: 4}, path: null, swapped: null, before: null, ws: {
    1: ws('a', ['web', 'code', 'term']), 2: ws('a', ['mail', 'cal'], 'even'), 3: ws('a', ['music'], 'main', false),
    4: ws('b', ['chat', 'notes']), 5: ws('b', [], 'main')}}
  st.ws[1].z.reverse()
  shown = null
}
const cur = () => st.ws[st.cur]
const topWin = w => w.wins.find(x => x.id === w.z[w.z.length - 1])
const raise = (w, id) => { w.z = w.z.filter(x => x !== id).concat(id) }
const latest = (w, ids) => w.z.filter(id => ids.includes(id)).pop()
const upright = w => w.v ?? DISP[w.d].v
const tiled = w => w.wins.filter(x => !x.float)
const scrolls = w => w.keep && w.lay === 'scrolling'
const clamp = (x, a, b) => Math.min(Math.max(x, a), b)

function area(d) {
  const scr = $('.scr', DISP[d].el), bar = $('.mb', scr).offsetHeight, g = scr.clientWidth > 420 ? 7 : 4
  return {W: scr.clientWidth, H: scr.clientHeight, bar, g}
}
const px = ([x, y, w, h], a) => {
  const iw = a.W - a.g, ih = a.H - a.bar - a.g
  return [a.g + x * iw, a.bar + a.g + y * ih, w * iw - a.g, h * ih - a.g].map(Math.round)
}

// ---- The row. A column is {ids, w}: its windows from top to bottom, and its width if somebody chose one ----
const DEFAULT = d => DISP[d].v ? 1 : .5
/** The columns with a tiled window in them, each with its share of the screen. */
function row(w) {
  const all = w.wins.map(x => x.id), here = tiled(w).map(x => x.id)
  w.cols = (w.cols || []).filter(c => (c.ids = c.ids.filter(id => all.includes(id))).length)
  all.forEach(id => { if (!w.cols.some(c => c.ids.includes(id))) w.cols.push({ids: [id], w: null}) })
  const cs = w.cols.map(c => ({c, ids: c.ids.filter(id => here.includes(id))})).filter(c => c.ids.length)
  cs.forEach(c => { c.s = cs.length === 1 && !w.alone ? 1 : c.c.w ?? DEFAULT(w.d) }) // a window on its own fills the screen
  if (cs.length > 1) w.alone = false
  return cs
}
const order = w => { const ids = w.cols.flatMap(c => c.ids); w.wins.sort((a, b) => ids.indexOf(a.id) - ids.indexOf(b.id)) }
/** Comes back to the columns the workspace had, in the order its windows have now. */
function enterRow(w) {
  const old = w.cols || []
  w.cols = []
  for (const x of w.wins) {
    const from = old.find(c => c.ids.includes(x.id)), last = w.cols[w.cols.length - 1]
    if (from && last?.from === from) last.ids.push(x.id)
    else w.cols.push({ids: [x.id], w: from?.w ?? null, full: from?.full, from})
  }
}
const inFocus = (w, cs) => { const id = latest(w, cs.flatMap(c => c.ids)); return Math.max(0, cs.findIndex(c => c.ids.includes(id))) }
/** How much of a column is in view. Beside the other display one that has less than about half of itself here waits out of view. */
function seen(w, l, r) {
  const s = Math.min(r, 1) - Math.max(l, 0), over = w.d === 'a' ? r > 1 + 1e-6 : l < -1e-6
  return s < .03 || over && s < (r - l) * .55 ? 0 : s
}
const edges = cs => { let x = 0; return cs.map(c => [x, x += c.s]) }
/** Where the view goes: only as far as it must to show the focused column completely, and with little of the screen empty. */
function view(w, cs, f, off) {
  if (cs.length === 1) return (cs[0].s - 1) / 2
  const e = edges(cs), end = e[e.length - 1][1], [l, r] = e[f]
  if (end <= 1 + 1e-9) return 0
  const first = Math.max(r - 1, 0), last = Math.max(first, Math.min(l, end - 1)), full = 2 / 3 - 1e-6
  const filled = o => e.reduce((s, [a, b]) => s + seen(w, a - o, b - o), 0)
  off = clamp(off, first, last)
  if (filled(off) >= full) return off
  let best
  for (const o of [first, last, ...e.map(p => p[0]), ...e.map(p => p[1] - 1)].filter(o => o >= first - 1e-9 && o <= last + 1e-9).sort((p, q) => p - q)) {
    const k = filled(o)
    if (k >= full && (!best || k > best[1] + 1e-6 || k > best[1] - 1e-6 && Math.abs(o - off) < Math.abs(best[0] - off) - 1e-7)) best = [o, k]
  }
  if (best) return best[0]
  const middle = (l + r) / 2 - .5
  return e.every(([a, b]) => seen(w, a - middle, b - middle) >= seen(w, a - off, b - off) - 1e-6) ? middle : off
}
function rowFrames(w, out, a) {
  const cs = row(w), park = new Set()
  if (!cs.length) return park
  if (!w.pan) w.off = view(w, cs, inFocus(w, cs), w.off)
  const o = w.pan ? w.pan.off : w.off, e = edges(cs)
  cs.forEach((c, i) => c.ids.forEach((id, k) => {
    out.set(id, px([e[i][0] - o, k / c.ids.length, c.s, 1 / c.ids.length], a))
    if (!seen(w, e[i][0] - o, e[i][1] - o)) park.add(id)
  }))
  return park
}
/** Where the arrow keys can leave the view from here: [column, view], the present one first. */
function rests(w, cs, f, home) {
  const list = [[f, home]]
  for (const by of [-1, 1]) for (let i = f + by, o = home; cs[i]; i += by) list.push([i, o = view(w, cs, i, o)])
  return list
}
const hand = {
  take(w) {
    const cs = row(w), f = inFocus(w, cs)
    w.pan = {cs, f, home: w.off, off: w.off, x: 0, t: performance.now(), rests: rests(w, cs, f, w.off)}
  },
  /** The row follows the hand; past its ends it gives way at a third of the speed. */
  pull(w, by) {
    const p = w.pan, o = p.home + (p.x += by / (area(w.d).W || 1)), all = p.rests.map(r => r[1]), lo = Math.min(...all), hi = Math.max(...all)
    p.off = o < lo ? lo - (lo - o) / 3 : o > hi ? hi + (o - hi) / 3 : o
  },
  /** It stops where the arrow keys would leave it. A short swipe goes one column on. */
  letGo(w, fast) {
    const p = w.pan, to = fast && Math.abs(p.x) > .04 ? Math.sign(p.x) : 0
    let list = p.rests
    if (to) {
      const on = list.filter(r => (r[0] - p.f) * to > 0), moved = on.filter(r => (r[1] - p.home) * to > 1e-6)
      list = moved.length ? moved : on.length ? on : [list[0]]
    }
    const land = p.home + p.x, way = Math.min(...list.map(r => Math.abs(r[1] - land))), e = edges(p.cs)
    const far = ([i, o]) => i === p.f ? -1 : Math.abs((e[i][0] + e[i][1]) / 2 - o - .5) + Math.abs(i - p.f) * 1e-6
    const [i, o] = list.filter(r => Math.abs(r[1] - land) <= way + 1e-6).sort((a, b) => far(a) - far(b))[0]
    w.off = o; w.pan = null
    raise(w, latest(w, p.cs[i].ids))
    st.path = null
  },
}

function frames(w) {
  const a = area(w.d), out = new Map(), t = tiled(w)
  w.park = scrolls(w) ? rowFrames(w, out, a) : null
  if (w.keep && !w.park) slots(w.lay, t.length, upright(w), w.wt).forEach((s, i) => out.set(t[i].id, px(s, a)))
  w.wins.forEach(x => { if (!out.has(x.id)) out.set(x.id, px(x.fr || [.2, .2, .6, .6], a)) })
  if (w.max) out.set(w.max, px([0, 0, 1, 1], a))
  return out
}

// ---- Drawing ----
const els = new Map()
function put(el, [x, y, w, h]) { el.style.transform = `translate(${x}px,${y}px)`; el.style.width = w + 'px'; el.style.height = h + 'px' }
const nameOf = w => [...new Set([APPS[w.app][0], APPS[w.app][3]])].join(T(', ', '，'))
function winEl(w) {
  let el = els.get(w.id)
  if (!el) {
    el = document.createElement('div')
    el.className = 'win off quick' + (DARK[w.app] ? ' dark' : '')
    el.dataset.id = w.id
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', nameOf(w))
    el.innerHTML = `<div class="tb"><button class="x" tabindex="-1" aria-label="${T('Close', '关闭')} ${APPS[w.app][0]}"><i></i></button><i class="y"></i><i class="z"></i><span>${APPS[w.app][3]}</span></div><div class="bd" aria-hidden="true">${BODY[w.app]}</div>`
    els.set(w.id, el)
  }
  return el
}
const recentApps = w => [...new Set([...w.z].reverse().map(id => w.wins.find(x => x.id === id).app))]
const icons = apps => apps.length ? `<span class="icons">${apps.slice(0, 2).map(ico).join('')}</span>${apps.length > 2 ? `<small>+${apps.length - 2}</small>` : ''}` : ''
function strip(d) {
  const item = n => {
    const w = st.ws[n], vis = st.show[w.d] === n
    if (!w.wins.length && !vis) return ''
    return `<span class="w ${n === st.cur ? 'on' : vis ? 'out' : ''}">${n}${icons(recentApps(w))}</span>`
  }
  const group = k => [1, 2, 3, 4, 5].filter(n => st.ws[n].d === k).map(item).join('')
  return [group('a'), group('b')].filter(Boolean).join('<hr>')
}

// Switching workspaces: 'slide', 'soft' or 'instant'. With Reduce Motion Slide is Soft, and with Reduce Transparency there is no blur.
let style = 'soft'
const lessGlass = matchMedia('(prefers-reduced-transparency: reduce)')
const switching = () => { const s = style === 'slide' && calm.matches ? 'soft' : style; return s === 'soft' && lessGlass.matches ? 'instant' : s }
const still = () => switching() === 'instant' || calm.matches
const running = {a: [], b: []}
/** The windows of one workspace go and those of another come. `up`: 1 for a later workspace, -1 for an earlier one. */
function change(d, up, go, come) {
  running[d].forEach(x => x.cancel()) // when several keys come quickly, the last one wins
  running[d] = []
  const how = switching(), scr = $('.scr', DISP[d].el), play = (el, k, o) => running[d].push(el.animate(k, o))
  if (how === 'slide') {
    const o = {duration: 360, easing: 'cubic-bezier(.3,.05,.15,1)'}, h = scr.clientHeight
    go.forEach(el => play(el, [{translate: '0 0', opacity: 1}, {translate: `0 ${-up * h}px`, opacity: 1}], o))
    come.forEach(el => play(el, [{translate: `0 ${up * h}px`}, {translate: '0 0'}], o))
  } else if (how === 'soft') {
    const o = {duration: 320, easing: 'linear'}, r = scr.clientWidth > 420 ? 14 : 8
    ;[$('.wins', scr), $('.wallp', scr)].forEach(el => play(el, [{filter: 'blur(0)'}, {filter: `blur(${r}px)`, offset: .35}, {filter: 'blur(0)'}], o))
    go.forEach(el => play(el, [{opacity: 1}, {opacity: 1, offset: .35}, {opacity: 0, offset: .4}, {opacity: 0}], o))
    come.forEach(el => play(el, [{opacity: 0}, {opacity: 0, offset: .33}, {opacity: 1, offset: .36}, {opacity: 1}], o))
  }
}
function draw() {
  const live = new Set(), before = shown, go = {a: [], b: []}, come = {a: [], b: []}
  stage.classList.toggle('still', still())
  for (const n in st.ws) {
    const w = st.ws[n], vis = st.show[w.d] == n, f = frames(w), layer = $('.wins', DISP[w.d].el)
    if (vis) { layer.classList.toggle('row', !!w.park); layer.classList.toggle('hand', !!w.pan) }
    for (const x of w.wins) {
      live.add(x.id)
      const el = winEl(x), was = el.classList.contains('off'), moved = el.parentNode !== layer
      if (moved) layer.append(el)
      if (!moved && !was && !vis) go[w.d].push(el)
      if ((moved || was) && vis) come[w.d].push(el)
      // A hidden workspace is already in shape, so its windows appear in place instead of sliding in.
      el.classList.toggle('quick', was || moved)
      if (was || moved) void el.offsetWidth
      if (!el.classList.contains('drag')) put(el, f.get(x.id))
      el.classList.toggle('off', !vis)
      el.classList.toggle('park', !!w.park?.has(x.id))
      el.classList.toggle('on', n == st.cur && topWin(w) === x)
      el.inert = !vis || !!w.park?.has(x.id) // out of sight, so a screen reader doesn't find it there either
      if (n == st.cur && topWin(w) === x) el.setAttribute('aria-current', 'true'); else el.removeAttribute('aria-current')
      el.style.zIndex = 2 + w.z.indexOf(x.id) + (x.float ? 8 : 0) + (w.max === x.id ? 9 : 0)
    }
  }
  for (const [id, el] of els) if (!live.has(id)) { el.remove(); els.delete(id) }
  for (const d in DISP) {
    const bar = $('.strip', DISP[d].el)
    bar.innerHTML = strip(d)
    bar.setAttribute('aria-label', T(`WorkspaceMenu, ${DISP[d].name}, workspace ${st.show[d]}: open the panel`, `WorkspaceMenu，${DISP[d].name}，工作区 ${st.show[d]}：打开面板`))
    const t = topWin(st.ws[st.show[d]])
    $('.mb b', DISP[d].el).textContent = t ? APPS[t.app][0] : T('Finder', '访达')
    if (before && before[d] !== st.show[d]) change(d, st.show[d] > before[d] ? 1 : -1, go[d], come[d])
  }
  shown = {...st.show}
  if (!panel.hidden) drawPanel()
  tell()
}
// ---- What a screen reader is told: what was done, and which window has the focus now. Not while the tour plays by itself ----
let words = [], told = '', mute = true, telling
const say = s => { if (!words.includes(s)) words.push(s) }
/** One sentence for several changes. */
const sayOnly = (s, f) => { const n = words.length; f(); words.length = n; say(s) }
function tell() {
  const w = cur(), t = topWin(w), i = t ? w.wins.indexOf(t) + 1 : 0, now = [st.cur, t?.id, i].join()
  if (now !== told) say(t ? T(`${nameOf(t)}, window ${i} of ${w.wins.length}`, `${nameOf(t)}，第 ${i} 个窗口，共 ${w.wins.length} 个`) : T('No windows', '没有窗口'))
  told = now
  if (mute) words = []
  if (!words.length) return
  clearTimeout(telling)
  telling = setTimeout(() => {
    const s = words.join(T('. ', '。'))
    words = []
    live.textContent = s === live.textContent ? s + '\u00a0' : s // the same words again are read again
  }, 90)
}
/** Shows for a moment where the focus went. Only on this page. */
function cue() {
  const t = topWin(cur()), el = t && els.get(t.id)
  el?.animate([{outline: '3px solid #12e0d6', outlineOffset: '-3px'}, {outline: '3px solid #12e0d6', outlineOffset: '-3px', offset: .5}, {outline: '3px solid transparent', outlineOffset: '-3px'}], 800)
}

// ---- What the shortcuts do ----
const act = {
  go(n) {
    n = +n
    const w = st.ws[n], over = w.d !== cur().d
    if (n !== st.cur) st.last = st.cur
    st.cur = n; st.show[w.d] = n
    say(over ? T(`${DISP[w.d].name}, workspace ${n}`, `${DISP[w.d].name}，工作区 ${n}`) : T(`Workspace ${n}`, `工作区 ${n}`))
  },
  back() { act.go(st.last) },
  send(n) {
    const w = cur(), x = topWin(w), to = st.ws[+n]
    if (!x || to === w) return
    moveWin(x, w, to); act.go(n)
  },
  next(by = 1) {
    const w = cur(), list = LAYS.filter(l => allowed(l[0], w.keep)), k = list.findIndex(l => l[0] === w.lay)
    act.layout(list[(k + by + list.length) % list.length][0])
  },
  layout(lay, w = cur()) {
    if (!allowed(lay, w.keep)) return
    if (lay === 'scrolling' && w.lay !== lay) enterRow(w)
    w.lay = lay; w.v = null; w.wt = {}; w.max = null
    if (!w.keep) arrange(w)
    say(layName(lay))
  },
  flip(w = cur()) {
    if (noTurn(w.lay)) return
    const now = !upright(w)
    w.v = now === DISP[w.d].v ? null : now
    w.max = null
    if (!w.keep) arrange(w)
    say(now ? T('Stacked', '上下排') : T('Side by side', '左右排'))
  },
  tidy(w = cur()) { // Arrange now
    say(T('Arranged', '排好了'))
    if (!w.keep) return arrange(w)
    w.wt = {}; w.max = null
    if (scrolls(w)) { row(w); w.cols = w.cols.flatMap(c => c.ids.map(id => ({ids: [id], w: c.w}))) }
  },
  max() {
    const w = cur(), t = topWin(w)
    if (!t) return
    if (!scrolls(w) || t.float) { w.max = w.max === t.id ? null : t.id; say(w.max ? T('Maximized', '已最大化') : T('Restored', '已还原')); return }
    // In the row: full width, and back to the width before
    const cs = row(w), {c, s} = cs[inFocus(w, cs)]
    if (cs.length === 1) { w.alone = s >= 1 && (c.w ?? DEFAULT(w.d)) < 1 }
    else if (s < 1) { c.full = {w: c.w}; c.w = 1 }
    else { c.w = c.full ? c.full.w : null; c.full = null }
    say(s < 1 ? T('Maximized', '已最大化') : T('Restored', '已还原'))
  },
  float() {
    const w = cur(), t = topWin(w)
    if (!t) return
    if (w.keep && !t.float) t.fr = fraction(w, t)
    t.float = !t.float; w.max = null
    say(t.float ? T(`${APPS[t.app][0]} is floating`, `${APPS[t.app][0]} 已浮动`) : T(`${APPS[t.app][0]} is back in the layout`, `${APPS[t.app][0]} 已放回布局`))
  },
  size(by) {
    const w = cur(), t = topWin(w)
    if (!t) return
    say(by > 0 ? T('Larger', '变大') : T('Smaller', '变小'))
    by *= .05
    if (!w.keep || t.float) { // it grows from its middle, within the screen
      const [x, y, ww, h] = t.fr, to = clamp(ww + by, .2, 1)
      t.fr = [clamp(x - (to - ww) / 2, 0, 1 - to), y, to, h]
      w.max = null
    } else if (scrolls(w)) {
      const cs = row(w), {c, s} = cs[inFocus(w, cs)]
      w.alone = cs.length === 1
      c.w = clamp(s + by, .2, 1); c.full = null
    } else if (w.lay !== 'max') {
      const at = way(w, t.id)
      if (!at.length) return
      const {node, i, path} = at[at.length - 1], s = shares(node, w.wt[path]), n = s.length
      by = clamp(by, .15 - s[i], (n - 1) * (Math.min(...s.filter((_, k) => k !== i)) - .12))
      w.wt[path] = s.map((x, k) => k === i ? x + by : x - by / (n - 1))
    }
  },
  /** To the window on that side, and from the edge on to the next display. */
  focus(dir) {
    const w = cur(), t = near(w, dir)
    if (t) { raise(w, t.id); w.max = null; st.path = null; return }
    const d = beyond(w.d, dir)
    if (!d) { if (st.path) st.path.at = performance.now(); return }
    const n = st.show[d], to = st.ws[n], id = wayBack(dir, n) ?? landing(w, to, dir)
    const from = {dir: OPP[dir], n: st.cur, id: topWin(w)?.id, at: performance.now()}
    act.go(n)
    if (id) raise(to, id)
    if (to.max !== id) to.max = null
    st.path = from
  },
  move(dir) {
    const w = cur(), x = topWin(w)
    if (!x) return
    st.path = null
    if (w.keep && !x.float) {
      if (scrolls(w)) { if (moveInRow(w, x, dir)) return }
      else {
        const s = st.swapped, side = beside(w, x.id, dir), back = s?.a === x.id && s.dir === dir && side.includes(s.b) && s.b
        const o = back ? w.wins.find(y => y.id === back) : near(w, dir)
        if (o) { swap(w, x, o); st.swapped = {a: x.id, b: o.id, dir: OPP[dir]}; return }
      }
    } else if (!x.float && !goesBack(x, dir) && slotMove(w, x, dir)) return
    carry(w, x, dir)
  },
  /** ⌃⌥: in the row, puts the window into the column beside it. */
  join(dir) {
    const w = cur(), x = topWin(w)
    if (!x || x.float || !scrolls(w)) return
    const cs = row(w), i = inFocus(w, cs), to = cs[i + (dir === 'right' ? 1 : dir === 'left' ? -1 : NaN)]
    if (!to) return
    cs[i].c.ids = cs[i].c.ids.filter(id => id !== x.id); to.c.ids.push(x.id)
    row(w); order(w)
    say(T('Stacked onto the column beside it', '叠到旁边那列了'))
  },
  keep(w = cur(), on = !w.keep, one = true) {
    if (one && st.before) st.before.done = true // the next change to all starts a new restore point
    if (w.keep === on) return
    if (!on) {
      w.wins.forEach(x => { if (!x.float) x.fr = fraction(w, x) })
      if (w.lay === 'scrolling') { // what was out of view comes back into it
        w.wins.forEach(x => x.fr[0] = clamp(x.fr[0], 0, 1 - x.fr[2]))
      }
      if (HELD[w.lay]) w.lay = 'main'
    } else if (w.lay === 'cascade') w.lay = 'free'
    if (on && w.lay === 'free') w.v = null
    w.keep = on
    say(on ? T('Keep layout on', '保持布局：开') : T('Keep layout off', '保持布局：关'))
  },
  /** A change to every workspace. Several in a row are undone together by Restore previous. */
  all(text, change) {
    if (!st.before || st.before.done) st.before = {was: Object.fromEntries(Object.entries(st.ws).map(([n, w]) => [n, {keep: w.keep, lay: w.lay, v: w.v}]))}
    sayOnly(text, () => Object.values(st.ws).forEach(change))
    st.before.done = false
  },
  restore() {
    const {was} = st.before
    sayOnly(T('The layouts are back as they were', '布局恢复成之前的样子'), () => {
      for (const n in was) { const w = st.ws[n]; act.keep(w, was[n].keep, false); if (w.lay !== was[n].lay) act.layout(was[n].lay, w); w.v = was[n].v }
    })
    st.before = null
  },
  open(app) {
    const w = cur(), x = W(app)
    x.fr = MESS[w.wins.length % MESS.length]
    add(w, x); w.max = null
  },
  close(id = topWin(cur())?.id) {
    const w = Object.values(st.ws).find(s => s.wins.some(x => x.id === id))
    if (!w) return
    w.wins = w.wins.filter(x => x.id !== id); w.z = w.z.filter(x => x !== id)
    if (w.max === id) w.max = null
  },
  undo() { const w = cur(), h = !w.keep && w.hist.pop(); say(h ? T('Undone', '已撤销') : T('Nothing to undo', '没有可撤销的')); if (h) { w.max = null; w.wins.forEach(x => x.fr = h.get(x.id) || x.fr) } },
}
const allSay = on => on ? T('Keep layout on in all workspaces', '所有工作区都保持布局') : T('Keep layout off in all workspaces', '所有工作区都不保持布局')
const canRestore = () => !!st.before && Object.entries(st.before.was).some(([n, b]) => { const w = st.ws[n]; return b.keep !== w.keep || b.lay !== w.lay || b.v !== w.v })
const fractions = ([l, t, w, h], a) => { const iw = a.W - a.g, ih = a.H - a.bar - a.g; return [(l - a.g) / iw, (t - a.bar - a.g) / ih, (w + a.g) / iw, (h + a.g) / ih] }
const fraction = (w, x) => fractions(frames(w).get(x.id), area(w.d))
const remember = w => { w.hist.push(new Map(w.wins.map(x => [x.id, x.fr]))); if (w.hist.length > 20) w.hist.shift() }
/** Once: each window goes to the slot nearest to it, and the focused one to the main slot. */
function arrange(w) {
  const t = tiled(w), s = slots(w.lay, t.length, upright(w)), main = w.lay === 'main' || w.lay === 'centered', focused = topWin(w)
  const cost = (x, i) => main && x === focused && i ? 99 : Math.hypot(x.fr[0] + x.fr[2] / 2 - s[i][0] - s[i][2] / 2, x.fr[1] + x.fr[3] / 2 - s[i][1] - s[i][3] / 2)
  let best = [Infinity]
  const pick = (k, free, sum, got) => {
    if (sum >= best[0]) return
    if (k === t.length) { best = [sum, got]; return }
    free.forEach(i => pick(k + 1, free.filter(j => j !== i), sum + cost(t[k], i), [...got, i]))
  }
  pick(0, t.map((_, i) => i), 0, [])
  remember(w); w.max = null
  t.forEach((x, k) => x.fr = s[best[1][k]])
}
function swap(w, a, b) {
  if (scrolls(w)) {
    const at = id => { const c = w.cols.find(c => c.ids.includes(id)); return [c, c.ids.indexOf(id)] }, [ca, i] = at(a.id), [cb, j] = at(b.id)
    ca.ids[i] = b.id; cb.ids[j] = a.id
    return order(w)
  }
  const i = w.wins.indexOf(a), j = w.wins.indexOf(b)
  w.wins[i] = b; w.wins[j] = a; w.max = null
}
// In the row a new window opens beside the focused one, on an upright display below it if that is alone in its column.
// Elsewhere it takes the last slot. `end`: it comes over from the other display and enters at that end.
function add(w, x, end) {
  if (scrolls(w) && !x.float) {
    const cs = row(w), at = cs.length ? cs[inFocus(w, cs)].c : null
    if (!at || end) w.cols[end === 'start' ? 'unshift' : 'push']({ids: [x.id], w: null})
    else if (DISP[w.d].v && at.ids.length === 1) at.ids.push(x.id)
    else w.cols.splice(w.cols.indexOf(at) + 1, 0, {ids: [x.id], w: null})
    w.wins.push(x); order(w)
  } else w.wins[end === 'start' ? 'unshift' : 'push'](x)
  w.z.push(x.id)
}
function moveWin(x, from, to, end) {
  if (from.keep && !x.float) x.fr = fraction(from, x).map((v, i) => i < 2 ? clamp(v, 0, .8) : v)
  from.wins = from.wins.filter(y => y !== x); from.z = from.z.filter(id => id !== x.id)
  if (from.max === x.id) from.max = null
  add(to, x, end); to.max = null
}
function moveWs(n, d) {
  n = +n
  const w = st.ws[n], from = w.d
  if (from === d) return
  w.d = d; w.wt = {}
  if (st.show[from] === n) st.show[from] = [1, 2, 3, 4, 5].find(k => st.ws[k].d === from && k !== n) ?? spare(from)
  st.show[d] = n
}
function spare(d) { const k = [5, 4, 3, 2, 1].find(k => !st.ws[k].wins.length); st.ws[k].d = d; return k }

// ---- What lies on a side ----
/** The runs a tiled window sits in, from the whole screen down to it. */
function way(w, id) {
  const i = tiled(w).findIndex(x => x.id === id), has = node => node === i || !!node.c?.some(has), out = []
  if (i < 0) return out
  for (let node = tree(w.lay, tiled(w).length), path = 'r'; node.c;) {
    const k = node.c.findIndex(has)
    out.push({node, i: k, path}); node = node.c[k]; path += k
  }
  return out
}
const lies = dir => dir === 'left' || dir === 'right', ahead = dir => dir === 'right' || dir === 'down' ? 1 : -1
/** The windows of the nearest part of the layout on that side. */
function beside(w, id, dir) {
  const t = tiled(w), flat = node => typeof node === 'number' ? [t[node].id] : node.c.flatMap(flat)
  const at = way(w, id).reverse().find(({node, i}) => (node.o === 'h') !== upright(w) === lies(dir) && node.c[i + ahead(dir)] !== undefined)
  if (!at) return []
  // Of a part that runs the same way only its end is beside this window, else the one used last counts
  const end = node => typeof node === 'number' ? node : (node.o === 'h') !== upright(w) === lies(dir) ? end(node.c[ahead(dir) > 0 ? 0 : node.c.length - 1])
    : end(node.c.find(c => flat(c).includes(latest(w, flat(node)))))
  const all = flat(at.node.c[at.i + ahead(dir)]), first = t[end(at.node.c[at.i + ahead(dir)])].id
  return [first, ...all.filter(k => k !== first)]
}
function near(w, dir) {
  const t = topWin(w)
  if (!t) return
  const by = id => w.wins.find(x => x.id === id)
  if (w.keep && !t.float) {
    if (!scrolls(w)) return by(beside(w, t.id, dir)[0])
    const cs = row(w), i = cs.findIndex(c => c.ids.includes(t.id))
    return by(lies(dir) ? cs[i + ahead(dir)] && latest(w, cs[i + ahead(dir)].ids) : cs[i].ids[cs[i].ids.indexOf(t.id) + ahead(dir)])
  }
  // Windows that lie where they like: the nearest by its middle, first of all among those in the same row or column
  const f = frames(w), a = f.get(t.id), mid = (r, k) => r[k] + r[k + 2] / 2, k = lies(dir) ? 0 : 1, j = 1 - k
  const all = w.wins.filter(o => o !== t && !w.park?.has(o.id)).map(o => {
    const r = f.get(o.id)
    return {o, r, on: (mid(r, k) - mid(a, k)) * ahead(dir), off: Math.abs(mid(r, j) - mid(a, j)), same: Math.min(a[j] + a[j + 2], r[j] + r[j + 2]) > Math.max(a[j], r[j])}
  })
  const there = all.filter(m => m.on > 1), rows = there.filter(m => m.same)
  const best = (rows.length ? rows : there).sort((p, q) => p.on + 2.5 * p.off - q.on - 2.5 * q.off)[0]
  if (best) return best.o
  // On top of each other: one after another
  const pile = [t, ...all.filter(m => Math.abs(m.on) <= 8 && m.off <= 8).map(m => m.o)].sort((p, q) => p.id - q.id)
  return pile.length > 1 ? pile[(pile.indexOf(t) + ahead(dir) + pile.length) % pile.length] : undefined
}

// ---- Over the edge to the other display ----
const beyond = (d, dir) => d === 'a' && dir === 'right' ? 'b' : d === 'b' && dir === 'left' ? 'a' : null
/** The opposite key soon after goes back to the window one came from. */
function wayBack(dir, n) {
  const p = st.path
  return p && p.dir === dir && p.n === n && performance.now() - p.at < 10000 && st.ws[n].wins.some(x => x.id === p.id) ? p.id : undefined
}
/** The window over there that faces this one; of several the one used last. */
function landing(from, to, dir) {
  if (to.max) return to.max
  const top = topWin(to), t = topWin(from)
  if (!top || to.keep && top.float) return top?.id
  const span = (w, r) => { const y = $('.scr', DISP[w.d].el).getBoundingClientRect().top + r[1]; return [y, y + r[3]] }
  const mine = t ? span(from, frames(from).get(t.id)) : span(from, [0, 0, 0, area(from.d).H]), f = frames(to)
  let there = to.wins.filter(x => !to.keep || !x.float).map(x => ({id: x.id, r: f.get(x.id), y: span(to, f.get(x.id))}))
  if (to.park) { // in a row those completely in view
    const whole = there.filter(m => !to.park.has(m.id) && m.r[0] >= 0 && m.r[0] + m.r[2] <= area(to.d).W)
    there = whole.length ? whole : there.filter(m => !to.park.has(m.id))
  }
  const shared = m => Math.min(mine[1], m.y[1]) - Math.max(mine[0], m.y[0]), faces = m => shared(m) >= .25 * Math.min(mine[1] - mine[0], m.y[1] - m.y[0])
  const side = m => dir === 'right' ? m.r[0] : -m.r[0] - m.r[2]
  const first = (list, by) => { const e = Math.min(...list.map(side)); return list.filter(m => side(m) <= e + by) }
  if (to.keep) there = first(there, 2)
  let good = there.filter(faces)
  if (!good.length) { const most = Math.max(...there.map(shared)); good = there.filter(m => shared(m) >= most - 40) }
  if (!to.keep) good = first(good, 40)
  return latest(to, good.map(m => m.id))
}
function moveInRow(w, x, dir) {
  const cs = row(w), i = inFocus(w, cs), {c} = cs[i], by = ahead(dir)
  if (!lies(dir)) {
    const k = c.ids.indexOf(x.id)
    if (c.ids[k + by] === undefined) return false
    c.ids[k] = c.ids[k + by]; c.ids[k + by] = x.id
  } else if (cs[i].ids.length > 1) { // out of its stack, into a column of its own
    c.ids = c.ids.filter(id => id !== x.id)
    w.cols.splice(w.cols.indexOf(c) + (by > 0 ? 1 : 0), 0, {ids: [x.id], w: c.w})
  } else {
    if (!cs[i + by]) return false
    const a = w.cols.indexOf(c), b = w.cols.indexOf(cs[i + by].c)
    w.cols[a] = cs[i + by].c; w.cols[b] = c
  }
  order(w)
  return true
}
/** With Keep layout off: to the next slot of the layout, where it changes places with the window that has it. */
function slotMove(w, x, dir) {
  const t = tiled(w), k = lies(dir) ? 0 : 1, j = 1 - k, by = ahead(dir), mid = (r, i) => r[i] + r[i + 2] / 2, same = (a, b) => a.every((v, i) => Math.abs(v - b[i]) < .02)
  let s = slots(w.lay, t.length, upright(w))
  if (w.lay === 'max' || w.lay === 'cascade' || t.length === 1) s = [{left: [0, 0, .5, 1], right: [.5, 0, .5, 1], up: [0, 0, 1, .5], down: [0, .5, 1, .5]}[dir]]
  const here = s.findIndex(r => same(r, x.fr)), from = x.fr
  if (s.length === 1) { if (here === 0) return false; remember(w); x.fr = s[0]; w.max = null; return true }
  const list = s.map((r, i) => ({r, i, on: (mid(r, k) - mid(from, k)) * by, off: Math.abs(mid(r, j) - mid(from, j)), same: Math.min(from[j] + from[j + 2], r[j] + r[j + 2]) > Math.max(from[j], r[j]) + 1e-6}))
    .filter(m => m.i !== here && m.on > .004)
  const rows = list.filter(m => m.same)
  let to = (rows.length ? rows : list).sort((p, q) => p.on + 2.5 * p.off - q.on - 2.5 * q.off)[0]?.r
  if (!to && here < 0) to = [...s].sort((p, q) => (mid(q, k) - mid(p, k)) * by || Math.abs(mid(p, j) - mid(from, j)) - Math.abs(mid(q, j) - mid(from, j)))[0]
  if (!to) return false
  remember(w)
  // The window that has the slot, or lies nearest to it
  const dist = (q, r) => Math.hypot(mid(q, 0) - mid(r, 0), mid(q, 1) - mid(r, 1)), at = o => s.find(r => same(r, o.fr)) || [...s].sort((p, q) => dist(p, o.fr) - dist(q, o.fr))[0]
  const other = here >= 0 && t.find(o => o !== x && at(o) === to)
  if (other) other.fr = s[here]
  x.fr = to; w.max = null
  return true
}
/** Whether it lies where it landed and the key leads back to where it came from. */
const goesBack = (x, dir) => x.trip?.dir === dir && x.trip.at === x.fr + ''
/** Takes the window over to the other display. It comes in at the edge it crossed; the opposite key puts it back in its old place. */
function carry(w, x, dir) {
  const d = beyond(w.d, dir)
  if (!d) return
  const n = st.show[d], to = st.ws[n], free = x.float || !w.keep, r = frames(w).get(x.id), a = area(to.d), back = x.trip, home = goesBack(x, dir)
  if (to.keep && !x.float) {
    const root = tree(to.lay, to.wins.length || 1), along = to.lay === 'scrolling' || root.c && (root.o === 'h') !== upright(to)
    moveWin(x, w, to, dir === 'right' && along ? 'start' : 'end')
  } else {
    const was = free ? x.fr : null
    moveWin(x, w, to)
    if (home && back.fr) { x.fr = back.fr; x.trip = null }
    else {
      const y = r[1] + $('.scr', DISP[w.d].el).getBoundingClientRect().top - $('.scr', DISP[d].el).getBoundingClientRect().top
      const [, fy, fw, fh] = fractions([0, y, Math.min(r[2], a.W - 2 * a.g), Math.min(r[3], a.H - a.bar - 2 * a.g)], a)
      x.fr = [dir === 'right' ? 0 : 1 - fw, clamp(fy, 0, 1 - fh), fw, fh]
      x.trip = {dir: OPP[dir], d: w.d, fr: was, at: x.fr + ''}
    }
  }
  act.go(n)
}

// ---- Panel ----
let sel = 1, panelOn = 'a', more = false
function openPanel(d, byKey) {
  if (!panel.hidden && panelOn === d) return closePanel()
  panelOn = d; sel = st.show[d]; more = false; panel.hidden = false
  drawPanel(); placePanel()
  $$('.strip', stage).forEach(b => b.setAttribute('aria-expanded', b === $('.strip', DISP[d].el)))
  if (byKey) $(`[data-chip="${sel}"]`, panel).focus({preventScroll: true})
}
function closePanel() {
  if (panel.contains(document.activeElement)) $('.strip', DISP[panelOn].el).focus({preventScroll: true})
  panel.hidden = true
  $$('.strip', stage).forEach(b => b.setAttribute('aria-expanded', false))
}
function placePanel() {
  const s = stage.getBoundingClientRect(), b = $('.strip', DISP[panelOn].el).getBoundingClientRect(), w = panel.offsetWidth
  panel.style.top = b.bottom - s.top + 6 + 'px'
  panel.style.left = Math.max(0, Math.min(s.width - w, b.right - s.left - w * .8)) + 'px'
}
const chips = () => ['a', 'b'].flatMap(d => [1, 2, 3, 4, 5].filter(k => st.ws[k].d === d))
function drawPanel() {
  const w = st.ws[sel], v = upright(w), n = Math.max(3, w.wins.length)
  const chip = k => {
    const x = st.ws[k]
    return `<button class="chip ${k === st.cur ? 'cur' : ''} ${st.show[x.d] === k ? 'show' : ''} ${k === sel ? 'sel' : ''}" data-chip="${k}" aria-pressed="${k === sel}" aria-label="${[`${T('Workspace', '工作区')} ${k}`, ...recentApps(x).map(a => APPS[a][0]), ...(x.wins.length ? [] : [T('empty', '空')]), ...(k === st.cur ? [T('in use', '正在用')] : st.show[x.d] === k ? [T('showing', '正显示')] : []), ...(x.keep ? [T('keeps its layout', '保持布局')] : [])].join(T(', ', '，'))}">${k}${icons(recentApps(x))}${x.keep ? LOCK : ''}</button>`
  }
  const thumb = k => `<button class="th" data-lay="${k}" aria-pressed="${k === w.lay}" ${allowed(k, w.keep) ? '' : 'disabled'}><span>${blocks(k, k === 'free' ? 4 : k === 'max' ? 1 : k === 'cascade' ? 3 : Math.min(n, 5), k === 'scrolling' ? DISP[w.d].v : v)}</span>${layName(k)}</button>`
  const extra = LAYS.slice(6).map(l => l[0]), all = Object.values(st.ws), btn = (p, t) => `<button data-p="${p}">${t}</button>`
  // The direction, or for the row how many windows are out of view
  let line = ''
  if (scrolls(w)) {
    frames(w)
    const cs = row(w), at = i => cs.slice(i).length, k = inFocus(w, cs), out = cs.map((c, i) => c.ids.some(id => w.park.has(id)) ? (i < k ? -c.ids.length : c.ids.length) : 0)
    const l = -out.filter(x => x < 0).reduce((a, b) => a + b, 0), r = out.filter(x => x > 0).reduce((a, b) => a + b, 0), en = c => c === 1 ? '1 more window' : `${c} more windows`
    line = l && r ? T(`${en(l)} on the left, ${r} on the right`, `左边还有 ${l} 个窗口，右边还有 ${r} 个`) : l ? T(`${en(l)} on the left`, `左边还有 ${l} 个窗口`) : r ? T(`${en(r)} on the right`, `右边还有 ${r} 个窗口`) : ''
  } else if (!noTurn(w.lay)) {
    line = `${v ? T('Stacked', '上下排') : T('Side by side', '左右排')}${w.v === null ? T(' (follows the screen)', '（随屏幕方向）') : T(' (fixed)', '（固定）')}`
      + btn('flip', w.v !== null ? T('Follow the screen again', '改回跟随屏幕') : v ? T('Change to side by side', '改成左右排') : T('Change to stacked', '改成上下排'))
  }
  const big = w.keep && w.max && w.wins.length > 1 && w.wins.find(x => x.id === w.max), free = w.keep ? w.wins.filter(x => x.float) : []
  const note = big ? T(`${APPS[big.app][0]} is maximized and covers ${w.wins.length - 1} window${w.wins.length > 2 ? 's' : ''}`, `${APPS[big.app][0]} 已最大化，盖住了 ${w.wins.length - 1} 个窗口`) + btn('unmax', T('Restore', '还原'))
    : free.length === 1 ? T(`${APPS[free[0].app][0]} is floating`, `${APPS[free[0].app][0]} 在浮动`) + btn('return', T('Return', '放回'))
    : free.length ? T(`${free.length} windows are floating`, `${free.length} 个窗口在浮动`) + btn('return', T('Return all', '全部放回')) : ''
  panel.innerHTML = `<div class="ds">${['a', 'b'].map(d => `<div class="d" data-d="${d}" role="group" aria-label="${DISP[d].name}"><span>${DISP[d].name}</span><div class="cs">${[1, 2, 3, 4, 5].filter(k => st.ws[k].d === d).map(chip).join('')}</div></div>`).join('')}</div>
<p class="hint">${T('Drag a workspace to the other display, or a window below onto a workspace', '把工作区拖到另一块屏，或把下面的窗口拖到别的工作区')}</p>
<div class="sec"><h4>${T('Workspace', '工作区')} ${sel} · ${DISP[w.d].name}${sel === st.cur ? T(' · current', ' · 当前') : ''}</h4>
<button class="keep" role="switch" aria-checked="${w.keep}" data-p="keep">${T('Keep layout', '保持布局')}<u></u></button>
<div class="all" role="group" aria-label="${T('All workspaces', '所有工作区')}">${T('All workspaces:', '所有工作区：')}${all.every(x => x.keep) ? '' : btn('all', T('Keep layout in all', '都保持布局'))}${all.some(x => x.keep) ? btn('none', T('Keep none', '都不保持')) : ''}${all.every(x => x.lay === w.lay && x.v === w.v) ? '' : btn('same', T('Use this layout', '都用这个布局'))}${canRestore() ? btn('restore', T('Restore previous', '恢复之前')) : ''}</div>
<div class="ths" role="group" aria-label="${T('Layout', '布局')}">${LAYS.slice(0, 6).map(l => thumb(l[0])).join('')}${extra.includes(w.lay) ? thumb(w.lay) : `<button class="th mr" data-p="more" aria-expanded="${more}"><span aria-hidden="true">•••</span>${T('More', '更多')}</button>`}</div>
${more ? `<div class="ths" role="group" aria-label="${T('More layouts', '更多布局')}">${extra.filter(k => k !== w.lay).map(thumb).join('')}</div>` : ''}
<div class="dir">${line}</div>${note ? `<div class="dir">${note}</div>` : ''}</div>
${w.wins.length ? `<div class="sec cards" role="list" aria-label="${T('Windows', '窗口')}">${w.wins.map(x => `<div class="card" role="listitem" data-card="${x.id}" style="--s:30px">${ico(x.app)}<span>${APPS[x.app][3]}</span>${w.keep && x.float ? `<small>${T('Floating', '浮动中')}</small>` : ''}</div>`).join('')}</div>` : ''}`
}
panel.addEventListener('click', e => {
  const b = e.target.closest('button')
  if (!b) return
  const w = st.ws[sel], d = b.dataset
  if (d.chip) sel = +d.chip
  else if (d.lay) act.layout(d.lay, w)
  else if (d.p === 'keep') act.keep(w)
  else if (d.p === 'flip') act.flip(w)
  else if (d.p === 'more') more = !more
  else if (d.p === 'unmax') { w.max = null; say(T('Restored', '已还原')) }
  else if (d.p === 'return') { w.wins.forEach(x => x.float = false); say(T('Back in the layout', '已放回布局')) }
  else if (d.p === 'restore') act.restore()
  else if (d.p === 'all' || d.p === 'none') act.all(allSay(d.p === 'all'), x => act.keep(x, d.p === 'all', false))
  else if (d.p === 'same') act.all(T(`${layName(w.lay)} in all workspaces`, `所有工作区都用${layName(w.lay)}`), x => { if (x !== w && allowed(w.lay, x.keep)) { act.layout(w.lay, x); x.v = w.v } })
  draw()
  const again = d.p ? `[data-p="${d.p}"]` : d.lay ? `[data-lay="${d.lay}"]` : `[data-chip="${sel}"]`
  ;($(again, panel) || $(`[data-chip="${sel}"]`, panel)).focus({preventScroll: true})
})
/** Arrow keys, digits, Return and Esc in the open panel. They only select, and Return only closes. */
function panelKey(e) {
  if (panel.hidden || e.metaKey || e.ctrlKey || e.altKey) return false
  const list = chips(), by = {ArrowLeft: -1, ArrowUp: -1, ArrowRight: 1, ArrowDown: 1}[e.key], on = document.activeElement, inside = panel.contains(on)
  if (e.key !== 'Escape' && !inside && on !== document.body && !on.classList.contains('strip')) return false // other controls keep their keys
  if (by) sel = list[clamp(list.indexOf(sel) + by, 0, list.length - 1)]
  else if (/^[1-5]$/.test(e.key)) sel = +e.key
  else if (e.key === 'Escape' || e.key === 'Enter' && (on === document.body || on.dataset.chip)) { closePanel(); return true }
  else return false
  drawPanel()
  if (inside) $(`[data-chip="${sel}"]`, panel).focus({preventScroll: true})
  return true
}
function drag(e, {start, move, end}) {
  const x0 = e.clientX, y0 = e.clientY
  let on = false
  const mv = m => {
    if (!on && Math.hypot(m.clientX - x0, m.clientY - y0) < 5) return
    if (!on) { on = true; start?.() }
    move(m, m.clientX - x0, m.clientY - y0)
  }
  const up = m => {
    removeEventListener('pointermove', mv); removeEventListener('pointerup', up); removeEventListener('pointercancel', up)
    if (on) { end(m, m.type === 'pointercancel'); addEventListener('click', c => c.stopPropagation(), {capture: true, once: true}); setTimeout(() => dispatchEvent(new Event('click')), 0) }
  }
  addEventListener('pointermove', mv); addEventListener('pointerup', up); addEventListener('pointercancel', up)
}
panel.addEventListener('pointerdown', e => {
  const it = e.target.closest('[data-chip],[data-card]')
  if (!it || e.button) return
  const card = it.dataset.card, chip = it.dataset.chip
  let fly, over
  drag(e, {
    start() { fly = it.cloneNode(true); fly.classList.add('fly'); fly.style.width = it.offsetWidth + 'px'; document.body.append(fly) },
    move(m) {
      fly.style.left = m.clientX + 'px'; fly.style.top = m.clientY + 'px'
      over?.classList.remove('over')
      over = document.elementFromPoint(m.clientX, m.clientY)?.closest(card ? '#panel [data-chip]' : '#panel [data-d]')
      over?.classList.add('over')
    },
    end(m, cancel) {
      fly.remove()
      if (over && !cancel) {
        if (card) {
          const from = st.ws[sel], to = st.ws[over.dataset.chip], x = from.wins.find(y => y.id == card)
          if (x && to !== from) moveWin(x, from, to)
        } else moveWs(chip, over.dataset.d)
      }
      draw()
    },
  })
})

// ---- Hold a mouse button and move: one direction, then step by step for as long as the hand goes on ----
function stroke(e, {move, end}) {
  const FIRST = 24, t0 = performance.now(), x0 = e.clientX, y0 = e.clientY
  let dir = null, last = {way: 0, t: 0}, once = true, corner = [0, 0], length = 0
  const along = (x, y, d) => ({left: [-x, y], right: [x, y], up: [-y, x], down: [y, x]})[d]
  const step = () => { run(Object.keys(DIRS).find(k => DIRS[k] === dir)); if (!still()) cue() }
  const mv = m => {
    const x = m.clientX - x0, y = m.clientY - y0, t = performance.now()
    move?.(x, y, dir)
    if (dir) {
      const [a] = along(x, y, dir)
      if (t - last.t < (once ? 250 : 150)) { last.way = Math.max(last.way, a - FIRST / 2); return } // a quick flick is one step
      if (a - last.way < FIRST) return
      last = {way: a, t}; once = false
      return step()
    }
    const leg = Math.hypot(x - corner[0], y - corner[1])
    if (leg >= 4) { length += leg; corner = [x, y] }
    const d = Math.abs(x) > Math.abs(y) ? x < 0 ? 'left' : 'right' : y < 0 ? 'up' : 'down', [a, b] = along(x, y, d)
    if (a < (t - t0 < 120 ? 60 : FIRST) || Math.abs(b) > a * .6 || Math.hypot(x, y) < length * .6) return
    dir = d; last = {way: a, t}
    move?.(x, y, dir)
    step()
  }
  const stop = () => {
    removeEventListener('pointermove', mv); removeEventListener('pointerup', stop); removeEventListener('pointercancel', stop); removeEventListener('keydown', esc, true)
    end?.()
  }
  const esc = k => { if (k.key === 'Escape') { k.preventDefault(); k.stopPropagation(); stop() } }
  addEventListener('pointermove', mv); addEventListener('pointerup', stop); addEventListener('pointercancel', stop); addEventListener('keydown', esc, true)
}
{ // The mouse drawn on the page, for everybody without a spare button
  const pad = $('#mouse'), body = $('.body', pad)
  const show = dir => { if (dir) pad.dataset.dir = dir; else delete pad.dataset.dir }
  pad.addEventListener('pointerdown', e => {
    if (e.button > 1) return
    e.preventDefault(); pad.focus({preventScroll: true}); pad.setPointerCapture(e.pointerId)
    stopTour(); closePanel(); hideSheet(); pad.classList.add('held')
    stroke(e, {
      move(x, y, dir) { const r = Math.hypot(x, y) || 1, k = Math.min(r, 26) / r; body.style.transform = `translate(${x * k}px,${y * k}px)`; show(dir) },
      end() { pad.classList.remove('held'); body.style.transform = ''; show() },
    })
  })
  pad.addEventListener('keydown', e => {
    const dir = {ArrowLeft: 'left', ArrowRight: 'right', ArrowUp: 'up', ArrowDown: 'down'}[e.key]
    if (!dir || e.altKey || e.metaKey) return
    e.preventDefault(); e.stopPropagation(); stopTour(); closePanel(); show(dir)
    act.focus(dir); draw(); cue()
  })
  pad.addEventListener('keyup', () => show())
  pad.addEventListener('blur', () => show())
}
// A real spare button works too, over the desktop.
stage.addEventListener('pointerdown', e => {
  if (!e.button || e.button === 2 || e.pointerType !== 'mouse') return
  e.preventDefault(); e.stopPropagation(); closePanel()
  stroke(e, {})
}, true)
for (const type of ['mousedown', 'mouseup', 'auxclick']) stage.addEventListener(type, e => { if (e.button && e.button !== 2) e.preventDefault() })

// ---- Windows: focus, close, drag. The row: wheel and fingers ----
const holder = id => Object.entries(st.ws).find(([, w]) => w.wins.some(x => x.id == id))
for (const d in DISP) {
  const scr = $('.scr', DISP[d].el), ghost = $('.ghost', scr), nums = $('.nums', scr), bar = $('.strip', scr)
  bar.addEventListener('click', e => { e.stopPropagation(); stopTour(); openPanel(d, !e.detail) })
  bar.addEventListener('contextmenu', e => { e.preventDefault(); stopTour(); openPanel(d) })
  // Two fingers sideways, or the wheel with ⇧. In the app it is three fingers, which a web page never gets.
  let idle
  scr.addEventListener('wheel', e => {
    const w = st.ws[st.show[d]], dx = (e.shiftKey && !e.deltaX ? e.deltaY : e.deltaX) * (e.deltaMode ? 30 : 1)
    if (!scrolls(w) || e.ctrlKey || !dx || !e.shiftKey && Math.abs(e.deltaY) > Math.abs(e.deltaX)) return
    e.preventDefault(); stopTour(); closePanel()
    if (!w.pan) { if (row(w).length < 2) return; hand.take(w) }
    hand.pull(w, dx); draw()
    clearTimeout(idle)
    const n = st.show[d]
    idle = setTimeout(() => { if (!w.pan) return; if (st.show[d] === n) act.go(n); hand.letGo(w, true); draw(); cue() }, 130)
  }, {passive: false})
  scr.addEventListener('pointerdown', e => {
    if (e.target.closest('.strip') || e.target.closest('.sheet')) return
    closePanel()
    const el = e.target.closest('.win'), shows = st.ws[st.show[d]]
    if (e.pointerType === 'touch' && scrolls(shows) && !e.target.closest('.tb') && row(shows).length > 1) {
      let x = 0, trail = []
      drag(e, {
        start() { hand.take(shows) },
        move(m, dx) { if (!shows.pan) return; trail = [...trail.slice(-4), [performance.now(), dx]]; hand.pull(shows, x - dx); x = dx; draw() },
        end() {
          if (!shows.pan) return
          const [t, from] = trail[0] || [0, x]
          act.go(st.show[d]); hand.letGo(shows, Math.abs(x - from) / Math.max(1, performance.now() - t) > .25); draw(); cue()
        },
      })
    }
    if (!el) { if (st.cur !== st.show[d]) act.go(st.show[d]); return draw() }
    const [n, w] = holder(el.dataset.id), x = w.wins.find(y => y.id == el.dataset.id)
    if (e.target.closest('.x')) return
    if (+n !== st.cur) act.go(n)
    raise(w, x.id); st.path = null
    if (w.max && w.max !== x.id) w.max = null
    draw()
    if (!e.target.closest('.tb') || e.button) return
    const from = frames(w).get(x.id), a = area(d), box = scr.getBoundingClientRect(), loose = !w.keep || x.float
    let target = null, numbered = null
    drag(e, {
      start() { el.classList.add('drag') },
      move(m, dx, dy) {
        put(el, [from[0] + dx, from[1] + dy, from[2], from[3]])
        // A real pointer stops at the edge of the display.
        const mx = clamp(m.clientX - box.left - scr.clientLeft, 0, a.W), my = clamp(m.clientY - box.top - scr.clientTop, 0, a.H)
        const inside = r => mx >= r[0] - a.g && mx <= r[0] + r[2] + a.g && my >= r[1] - a.g && my <= r[1] + r[3] + a.g
        target = null
        let show = null
        if (!loose) {
          const f = frames(w), o = tiled(w).find(y => y !== x && !w.park?.has(y.id) && inside(f.get(y.id)))
          if (o) { target = o; show = f.get(o.id) }
        } else if (!x.float) { // a window that floats stays out of snapping
          const all = slots(HELD[w.lay] ? 'main' : w.lay, Math.max(2, tiled(w).length), upright(w))
          const top = my < a.bar + 20 && !(w.lay === 'even' && upright(w)), edge = my < a.bar + 20 || mx < 26 || mx > a.W - 26 || my > a.H - 26
          if (m.altKey !== !!numbered) {
            numbered = m.altKey
            nums.innerHTML = numbered ? all.map((s, i) => { const r = px(s, a); return `<b style="left:${r[0]}px;top:${r[1]}px;width:${r[2]}px;height:${r[3]}px">${i + 1}</b>` }).join('') : ''
          }
          const s = m.altKey ? all.find(s => inside(px(s, a))) : top && mx > 60 && mx < a.W - 60 ? [0, 0, 1, 1] : edge && all.find(s => inside(px(s, a)))
          if (s) { target = s; show = px(s, a) }
        }
        ghost.classList.toggle('on', !!show)
        if (show) put(ghost, show)
      },
      end(m, cancel) {
        el.classList.remove('drag'); ghost.classList.remove('on'); nums.innerHTML = ''
        if (!cancel) {
          if (!loose) { if (target) swap(w, x, target) }
          else {
            remember(w)
            const r = [from[0] + m.clientX - e.clientX, Math.max(a.bar, from[1] + m.clientY - e.clientY)], iw = a.W - a.g, ih = a.H - a.bar - a.g
            x.fr = target || [clamp((r[0] - a.g) / iw, -.3, .9), Math.min(.88, (r[1] - a.bar - a.g) / ih), x.fr[2], x.fr[3]]
            w.max = null
          }
        }
        draw()
      },
    })
  })
  scr.addEventListener('click', e => {
    const b = e.target.closest('.tb .x')
    if (b) { act.close(+b.closest('.win').dataset.id); draw() }
  })
}
document.addEventListener('pointerdown', e => { if (!panel.hidden && !panel.contains(e.target) && !stage.contains(e.target)) closePanel() })

// ---- Keys: on the desk and on the real keyboard ----
const EXTRA = ['notes', 'chat', 'music', 'cal', 'web']
let extra = 0
const DO = {
  Tab: () => act.back(), KeyF: () => act.max(), Slash: () => act.next(), Backslash: () => act.flip(), KeyT: () => act.float(),
  Minus: () => act.size(-1), Equal: () => act.size(1), KeyN: () => { if (cur().wins.length < 6) act.open(EXTRA[extra++ % EXTRA.length]) }, KeyW: () => act.close(),
}
const DIRS = {KeyH: 'left', KeyJ: 'down', KeyK: 'up', KeyL: 'right'}
const press = code => { const k = $(`.key[data-k="${code}"]`); if (k) { k.classList.add('dn'); setTimeout(() => k.classList.remove('dn'), 170) } }
/** What the starter shortcuts do. False for keys that have none. */
function what(code, shift, ctrl) {
  const n = /^Digit([1-5])$/.exec(code)?.[1], dir = DIRS[code]
  if (ctrl) {
    if (code === 'KeyM') return shift ? () => { const on = !Object.values(st.ws).some(w => w.keep); act.all(allSay(on), w => act.keep(w, on, false)) } : () => act.keep()
    if (shift) return
    return dir ? () => act.join(dir) : code === 'KeyZ' ? act.undo : code === 'Backslash' ? () => act.tidy() : undefined
  }
  if (n) return shift ? () => act.send(n) : () => act.go(n)
  if (dir) return shift ? () => act.move(dir) : () => act.focus(dir)
  return shift ? undefined : DO[code]
}
function run(code, shift, ctrl) {
  const it = what(code, shift, ctrl), was = topWin(cur())?.id
  if (!it) return false
  Object.values(st.ws).forEach(w => { w.pan = null }) // a key takes the row out of the hand
  it(); press(code); draw()
  if (DIRS[code] && !ctrl && topWin(cur())?.id !== was) cue()
  return true
}
$('#keys').addEventListener('click', e => {
  const k = e.target.closest('.key')
  if (!k) return
  stopTour(); closePanel()
  if (k.dataset.k === 'Alt') { if (!sheet.hidden) return hideSheet()
    showSheet(); mute = false; say(T('The shortcuts are listed in the model above', '快捷键列在上面的模型里')); tell(); return
  }
  hideSheet(); run(k.dataset.k)
})
const altKey = $('.key[data-k=Alt]')
let holdTimer, inView = false
const pick = (shift, ctrl) => { sheet.dataset.mods = ctrl ? 'ctrl' : shift ? 'shift' : 'alt'; $$('button', sheet).forEach(b => b.setAttribute('aria-pressed', b.dataset.mods === sheet.dataset.mods)) }
const showSheet = (shift, ctrl) => { pick(shift, ctrl); $('.scr', DISP[cur().d === 'b' && innerWidth < 1000 ? 'a' : cur().d].el).append(sheet); sheet.hidden = false; altKey.setAttribute('aria-expanded', true) }
const hideSheet = () => { clearTimeout(holdTimer); sheet.hidden = true; altKey.setAttribute('aria-expanded', false) }
sheet.addEventListener('click', e => { const m = e.target.dataset.mods; if (m) { e.stopPropagation(); pick(m === 'shift', m === 'ctrl') } })
new IntersectionObserver(es => { inView = es[0].isIntersecting; if (!inView) hideSheet() }, {threshold: .25}).observe(stage)
addEventListener('keydown', e => {
  if (panelKey(e)) { e.preventDefault(); return }
  if (e.key === 'Escape') hideSheet()
  if (!inView || e.metaKey) return
  if (['Alt', 'Shift', 'Control'].includes(e.key) && !sheet.hidden) { pick(e.shiftKey, e.ctrlKey); return }
  if (e.key === 'Alt') {
    if (!e.repeat) { clearTimeout(holdTimer); const {shiftKey, ctrlKey} = e; holdTimer = setTimeout(() => { stopTour(); showSheet(shiftKey, ctrlKey) }, 500) }
    return
  }
  if (!e.altKey) return
  hideSheet()
  if (e.code === 'KeyN' || e.code === 'KeyW') return // only the keys on this page open and close windows
  if (what(e.code, e.shiftKey, e.ctrlKey)) { e.preventDefault(); stopTour(); closePanel(); run(e.code, e.shiftKey, e.ctrlKey) }
})
addEventListener('keyup', e => {
  if (e.key === 'Alt') { if (inView && !sheet.hidden) e.preventDefault(); hideSheet() }
  else if ((e.key === 'Shift' || e.key === 'Control') && !sheet.hidden && e.altKey) pick(e.shiftKey, e.ctrlKey)
})
addEventListener('blur', hideSheet)

// ---- How workspaces change ----
const sw = $('#sw'), swNote = $('#swnote')
function noteStyle() {
  swNote.textContent = style === 'instant' ? T('No animation at all. The row jumps too.', '完全没有动画，卷轴也直接到位。')
    : style === 'slide' && calm.matches ? T('Your system asks for less motion, so Slide is Soft here, as in the app.', '你的系统打开了「减弱动态效果」，所以这里的滑动就是柔和，和 App 里一样。')
    : style === 'slide' ? T('The windows move out and in. The app needs Screen Recording for it.', '旧窗口移出去，新窗口移进来。App 里要有「录屏」权限。')
    : lessGlass.matches ? T('Your system asks for less transparency, so there is no blur here, as in the app.', '你的系统打开了「降低透明度」，所以这里没有模糊，和 App 里一样。')
    : T('A short blur. This is how the app starts.', '轻轻模糊一下。装好时就是这样。')
}
function useStyle(s) { style = s; $(`input[value=${s}]`, sw).checked = true; noteStyle(); draw() }
const styleName = () => $('input:checked + span', sw).textContent
sw.addEventListener('change', e => {
  stopTour(); closePanel(); useStyle(e.target.value); say(swNote.textContent.replace(/[.。]$/, ''))
  // Shows it right away on the display where the focus is
  const here = chips().filter(n => st.ws[n].d === cur().d && st.ws[n].wins.length)
  if (here.length > 1) run('Digit' + here[(here.indexOf(st.cur) + 1) % here.length])
  else run('Digit1')
})
for (const q of [calm, lessGlass]) q.addEventListener('change', () => { noteStyle(); draw() })

// ---- The tour: moments that play until someone takes over ----
const moms = $$('.mom')
let token = 0
const hi = () => $$('.strip', stage).forEach(s => { s.classList.remove('hi'); void s.offsetWidth; s.classList.add('hi') })
function flyBy() {
  if (calm.matches) return false
  const s = stage.getBoundingClientRect(), w = s.width, h = s.height, p = $('#flyer'), at = (x, y, a, k) => ({transform: `translate(${x * w}px,${y * h}px) rotate(${a}deg) scale(${k})`})
  p.animate([{...at(-.3, .62, 22, .7), opacity: 1}, at(.12, .5, 26, 1), at(.5, .3, 14, 1.15), {...at(1.15, -.35, 0, .8), opacity: 1}], {duration: 1250, easing: 'cubic-bezier(.3,.1,.6,.9)'})
  return true
}
/** A row of four on the first workspace, with a column wider than half the screen, so that the next one shows in part. */
function longRow() {
  fresh()
  const w = st.ws[1]
  add(w, W('notes'))
  act.layout('scrolling', w)
  raise(w, w.wins[0].id); row(w)
  w.cols[0].w = .6; w.cols[2].w = .6; w.off = 0
}
const MOM = [
  {t: 5600, async play(go) {
    fresh(false); act.open('cal'); draw(); await go(1300)
    if (flyBy()) await go(420)
    // The windows land one after another, in the plane's wake.
    Object.values(st.ws).forEach(w => act.keep(w, w !== st.ws[3]))
    const late = [...els.values()].filter(e => !e.classList.contains('off'))
    late.sort((a, b) => a.getBoundingClientRect().left - b.getBoundingClientRect().left).forEach((e, i) => { e.style.transitionDelay = i * 85 + 'ms' })
    draw(); await go(900).finally(() => late.forEach(e => { e.style.transitionDelay = '' }))
  }},
  {t: 7600, async play(go) {
    longRow(); draw(); await go(1300)
    for (const k of ['KeyL', 'KeyL', 'KeyL']) { run(k); await go(950) }
    run('KeyH'); await go(500); run('KeyH'); await go(500); run('KeyH')
  }},
  {t: 6600, async play(go) { fresh(); draw(); await go(900); hi(); await go(900); for (const k of ['Digit2', 'Digit3', 'Tab', 'Digit1']) { run(k); await go(1050) } }},
  {t: 7200, async play(go) { fresh(); draw(); await go(800); act.open('notes'); draw(); await go(1300); act.open('music'); draw(); await go(1500); act.close(); draw(); await go(1100); act.close(); draw() }},
  {t: 7800, async play(go) { fresh(); draw(); for (const k of ['Slash', 'Slash', 'Slash', 'Backslash', 'Backslash']) { await go(1200); run(k) } }},
  {t: 7000, async play(go) { fresh(); draw(); await go(1100); openPanel('a'); await go(1500); moveWs(1, 'b'); draw(); await go(1300); closePanel(); await go(1700); moveWs(1, 'a'); st.show.b = 4; draw() }},
]
async function playMoment(i, loop, one = MOM[i]) {
  const my = ++token
  mute = loop
  closePanel(); hideSheet()
  moms.forEach((m, k) => { m.classList.remove('run'); m.setAttribute('aria-pressed', k === i) })
  if (moms[i]) { void moms[i].offsetWidth; moms[i].style.setProperty('--t', one.t + 'ms'); moms[i].classList.add('run') }
  const go = async ms => { await wait(ms); while (document.hidden || !inView) { await wait(250); if (my !== token) break } if (my !== token) throw 0 }
  const t0 = performance.now()
  try {
    await one.play(go)
    if (loop) { await go(Math.max(0, one.t - (performance.now() - t0))); playMoment((i + 1) % MOM.length, true) }
  } catch (x) { if (x) throw x }
}
function stopTour() { mute = false; if (token < 0) return; token++; moms.forEach(m => m.classList.remove('run')) }
const toStage = () => { const r = stage.getBoundingClientRect(); scrollTo({top: scrollY + r.top - Math.max(60, (innerHeight - r.height) / 2), behavior: calm.matches ? 'auto' : 'smooth'}) }
moms.forEach((m, i) => m.addEventListener('click', () => { playMoment(i, false); if (innerWidth <= 1000) toStage() }))
stage.addEventListener('pointerdown', stopTour, true)

// "Try it" beside what is new: sets the desktop up for it, shows it once and leaves the rest to you
const TRY = {
  row: MOM[1],
  switch: {async play(go) {
    fresh(); draw(); await go(900)
    for (const s of ['slide', 'soft', 'instant']) { useStyle(s); say(styleName()); run(st.cur === 1 ? 'Digit2' : 'Digit1'); await go(1300) }
    useStyle('soft')
  }},
  mouse: {async play(go) {
    fresh(); draw(); $('#mouse').focus({preventScroll: true}); await go(900)
    const pad = $('#mouse'), body = $('.body', pad)
    try {
      for (const [dir, x, y] of [['right', 26, 0], ['down', 0, 26], ['right', 26, 0], ['left', -26, 0], ['left', -26, 0]]) {
        pad.classList.add('held'); pad.dataset.dir = dir; body.style.transform = `translate(${x}px,${y}px)`
        act.focus(dir); draw(); cue(); await go(520)
        pad.classList.remove('held'); delete pad.dataset.dir; body.style.transform = ''; await go(330)
      }
    } finally { pad.classList.remove('held'); delete pad.dataset.dir; body.style.transform = '' }
  }},
  displays: {async play(go) { fresh(); draw(); await go(900); for (const k of ['KeyL', 'KeyL', 'KeyJ', 'KeyK', 'KeyH', 'KeyH']) { run(k); await go(750) } }},
}
$$('[data-try]').forEach(b => b.addEventListener('click', () => { toStage(); playMoment(-1, false, TRY[b.dataset.try]) }))

fresh(false); draw(); noteStyle()
if (calm.matches) { Object.values(st.ws).forEach(w => act.keep(w, true)); draw() }
else wait(350).then(() => { if (!token) playMoment(0, true) })
new ResizeObserver(() => { els.forEach(el => el.classList.add('quick')); draw(); if (!panel.hidden) placePanel() }).observe(stage)
const clock = () => $$('.mb time').forEach(t => t.textContent = new Date().toLocaleTimeString(zh ? 'zh-CN' : 'en-US', {hour: 'numeric', minute: '2-digit'}))
clock(); setInterval(clock, 1000)

// ---- The film: loads only when somebody presses play. Without JavaScript its link opens the file ----
{
  const a = $('#film a')
  let fails = false
  a.addEventListener('click', e => {
    if (fails || e.metaKey || e.ctrlKey || e.shiftKey) return
    e.preventDefault(); stopTour()
    const v = document.createElement('video')
    Object.assign(v, {src: a.href, poster: $('img', a).src, controls: true, autoplay: true, playsInline: true})
    v.setAttribute('aria-label', T('The WorkspaceMenu 3.0 video', 'WorkspaceMenu 3.0 视频'))
    v.addEventListener('error', () => { // the cover comes back, and its link now opens the file
      fails = true
      $('b', a).textContent = T('Open the video file', '打开视频文件')
      $('small', a).textContent = T('It can’t play here', '这里放不了')
      v.replaceWith(a); a.focus({preventScroll: true})
    }, {once: true})
    a.replaceWith(v); v.focus({preventScroll: true})
  })
}

// ---- The layouts, one window more or less ----
{
  const lab = $('#lab'), minis = $$('.mini', lab), label = $('#count')
  let n = 3, tall = false, auto = !calm.matches, seen = false, dir = 1
  const paint = () => {
    lab.classList.toggle('tall', tall)
    label.textContent = T(`${n} window${n > 1 ? 's' : ''}`, `${n} 个窗口`)
    minis.forEach(m => {
      const row = m.dataset.lay === 'scrolling', s = slots(m.dataset.lay, n, tall, undefined, row ? Math.max(0, tall ? Math.ceil(n / 2) - 1 : n - 2) : 0)
      while (m.children.length < 6) m.append(document.createElement('i'))
      ;[...m.children].forEach((b, i) => {
        const r = s[i] || [...(s[s.length - 1])]
        b.style.cssText = `left:calc(5px + ${r[0]}*(100% - 10px));top:calc(5px + ${r[1]}*(100% - 10px));width:calc(${r[2]}*(100% - 10px));height:calc(${r[3]}*(100% - 10px));opacity:${i < s.length ? 1 : 0};scale:${i < s.length ? 1 : .6}`
        b.className = i === (row ? n - 1 : 0) ? 'm' : ''
      })
    })
  }
  const set = k => { n = Math.min(6, Math.max(1, k)); paint() }
  $('#less').onclick = () => { auto = false; set(n - 1) }
  $('#plus').onclick = () => { auto = false; set(n + 1) }
  $('#turn').onclick = () => { auto = false; tall = !tall; paint() }
  new IntersectionObserver(es => { seen = es[0].isIntersecting }, {threshold: .3}).observe(lab)
  setInterval(() => { if (!auto || !seen || document.hidden) return; if (n === 6) dir = -1; if (n === 2) { if (dir < 0) tall = !tall; dir = 1 } set(n + dir) }, 1500)
  paint()
}

// ---- Keep layout on and off, side by side ----
{
  const both = $$('#duo .scr'), order = ['web', 'code', 'chat', 'notes', 'music', 'mail'], undo = $('#undo'), tidy = $('#tidy')
  const spots = [[.05, .06, .55, .6], [.34, .28, .54, .62], [.12, .4, .42, .54], [.52, .05, .42, .5], [.28, .14, .4, .44], [.48, .46, .48, .5]]
  let n = 2, once = null
  both.forEach(s => order.forEach((app, i) => {
    const el = document.createElement('div')
    el.className = 'win off quick' + (DARK[app] ? ' dark' : '')
    el.innerHTML = `<div class="tb" style="cursor:default;touch-action:auto"><i></i><i class="y"></i><i class="z"></i><span>${APPS[app][3]}</span></div><div class="bd">${BODY[app]}</div>`
    el.style.zIndex = i + 1
    $('.wins', s).append(el)
  }))
  const paint = () => both.forEach((s, side) => {
    const a = {W: s.clientWidth, H: s.clientHeight, bar: 0, g: 7}, kept = slots('main', n, false)
    ;[...$('.wins', s).children].forEach((el, i) => {
      const was = el.classList.contains('off'), on = i < n
      el.classList.toggle('quick', was)
      if (was) void el.offsetWidth
      if (on) put(el, px(side ? once?.[i] || spots[i] : kept[i], a))
      el.classList.toggle('off', !on); el.classList.toggle('on', i === n - 1)
    })
    undo.disabled = !once
  })
  $('#another').onclick = () => { if (n === 6) { n = 2; once = null } else n++; paint() }
  tidy.onclick = () => { once = slots('main', n, false); paint() }
  undo.onclick = () => { once = null; paint() }
  new ResizeObserver(paint).observe($('#duo'))
}

// ---- Unplug the display ----
{
  const rig = $('#rig'), btn = $('#pull'), lap = $('.lap .s', rig), ext = $('.ext .s', rig), wire = $('.wire path', rig)
  const chips = [[1, ['web', 'code']], [2, ['mail']], [3, ['music'], 1], [4, ['chat', 'notes'], 1], [5, ['term'], 1]].map(([k, apps, v]) => {
    const c = document.createElement('span')
    c.className = 'pc' + (v ? ' v' : '')
    c.innerHTML = `<em aria-hidden="true">↳</em>${k}<span class="icons">${apps.map(ico).join('')}</span>`
    ;(v ? ext : lap).append(c)
    return [c, v]
  })
  let on = true
  const cable = () => {
    const r = rig.getBoundingClientRect(), l = lap.getBoundingClientRect(), e = ext.getBoundingClientRect()
    const x1 = l.right - r.left + l.width * .05, y1 = l.bottom - r.top + 4, x2 = on ? e.left - r.left : x1 + (e.left - l.right) * .55, y2 = on ? e.top - r.top + e.height * .7 : y1 + 6
    wire.setAttribute('d', `M${x1} ${y1}C${x1 + 60} ${y1} ${x2 - 70} ${y2} ${x2} ${y2}`)
  }
  btn.onclick = () => {
    const was = chips.map(([c]) => c.getBoundingClientRect())
    on = !on
    rig.classList.toggle('gone', !on)
    btn.textContent = on ? btn.dataset.off : btn.dataset.on
    chips.forEach(([c, v]) => { if (v) (on ? ext : lap).append(c) })
    cable()
    if (!calm.matches) chips.forEach(([c, v], i) => {
      const now = c.getBoundingClientRect()
      c.animate([{transform: `translate(${was[i].left - now.left}px,${was[i].top - now.top}px)`}, {transform: 'none'}], {duration: 520, delay: v ? i * 45 : 0, easing: 'cubic-bezier(.2,.95,.25,1)', fill: 'backwards'})
    })
  }
  new ResizeObserver(cable).observe(rig)
}

// ---- Copy the Homebrew command ----
$$('.brew').forEach(b => b.addEventListener('click', async () => {
  const tag = $('b', b), text = tag.textContent
  try { await navigator.clipboard.writeText($('span', b).textContent.trim()); tag.textContent = T('Copied', '已复制') }
  catch { getSelection().selectAllChildren($('span', b)); tag.textContent = T('Press ⌘C', '按 ⌘C') }
  setTimeout(() => { tag.textContent = text }, 1600)
}))
}
