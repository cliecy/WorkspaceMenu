// The WorkspaceMenu website: a small copy of the app that runs in the page. Plain script, no build step.
// It follows the real rules: a click on the strip only opens the panel, a chip only selects, shortcuts switch.
{
const root = document.documentElement
const zh = root.lang.startsWith('zh')
const T = (en, cn) => zh ? cn : en
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches
const $ = (s, r = document) => r.querySelector(s)
const $$ = (s, r = document) => [...r.querySelectorAll(s)]
const wait = ms => new Promise(r => setTimeout(r, ms))

// ---- Layouts, shared by every demo. Fractions [x, y, w, h]; v = stacked instead of side by side ----
const turn = ([x, y, w, h]) => [y, x, h, w]
function slots(lay, n, v, ratio = lay === 'centered' ? .5 : .6, weights, from = 0) {
  if (n < 1) return []
  if (lay === 'scrolling') { // one row that runs past the screen; `from` is the first column in view
    // On an upright display two share a column, one below the other
    if (v) return Array.from({length: n}, (_, i) => {
      const alone = i % 2 === 0 && i === n - 1
      return [Math.floor(i / 2) - from, i % 2 / 2, 1, alone ? 1 : .5]
    })
    const w = n === 1 ? 1 : .5 // a window on its own fills the screen
    return Array.from({length: n}, (_, i) => [(i - from) * w, 0, w, 1])
  }
  if (n === 1 || lay === 'max') return Array.from({length: n}, () => [0, 0, 1, 1])
  let out
  if (lay === 'main') {
    out = [[0, 0, ratio, 1], ...Array.from({length: n - 1}, (_, i) => [ratio, i / (n - 1), 1 - ratio, 1 / (n - 1)])]
  } else if (lay === 'even') {
    const ws = weights || Array(n).fill(1), sum = ws.reduce((a, b) => a + b, 0)
    let x = 0
    out = ws.map(w => { const r = [x, 0, w / sum, 1]; x += w / sum; return r })
  } else if (lay === 'grid') {
    const cols = Math.ceil(Math.sqrt(n)), rows = Math.ceil(n / cols)
    out = Array.from({length: n}, (_, i) => {
      const r = Math.floor(i / cols), k = r === rows - 1 ? n - cols * r : cols
      return [(i % cols) / k, r / rows, 1 / k, 1 / rows]
    })
  } else if (lay === 'centered') {
    if (n === 2) return slots('main', 2, v, .6)
    const side = (1 - ratio) / 2, left = Math.floor((n - 1) / 2), right = n - 1 - left
    out = [[side, 0, ratio, 1],
      ...Array.from({length: right}, (_, i) => [side + ratio, i / right, side, 1 / right]),
      ...Array.from({length: left}, (_, i) => [0, i / left, side, 1 / left])]
  } else { // free tiling: each new window splits the last one
    out = []
    let r = [0, 0, 1, 1], across = true
    for (let i = 0; i < n; i++) {
      if (i === n - 1) { out.push(r); break }
      const [x, y, w, h] = r
      out.push(across ? [x, y, w / 2, h] : [x, y, w, h / 2])
      r = across ? [x + w / 2, y, w / 2, h] : [x, y + h / 2, w, h / 2]
      across = !across
    }
  }
  return v ? out.map(turn) : out
}
const LAYS = [
  ['free', T('Free tiling', '自由平铺')], ['main', T('Main window', '主窗口')], ['even', T('Even split', '平分')],
  ['grid', T('Grid', '网格')], ['centered', T('Centered', '居中')],
  ['scrolling', T('Scrolling', '卷轴')], ['max', T('Maximize all', '全部最大化')],
]
// Free tiling and Scrolling need Keep layout, and neither has a direction.
const HELD = {free: 1, scrolling: 1}, noTurn = lay => HELD[lay] || lay === 'max'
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
let uid = 0, st
const W = app => ({id: ++uid, app, float: false, fr: null, wt: 1})
const MESS = [[.04, .05, .56, .62], [.3, .2, .5, .6], [.14, .38, .5, .58], [.5, .06, .46, .5], [.42, .44, .54, .52]]
function fresh(keep = true) {
  const ws = (d, apps, lay = 'main', k = keep) => {
    const wins = apps.map(W)
    wins.forEach((w, i) => w.fr = MESS[i % MESS.length])
    return {d, keep: k, lay, v: null, r: undefined, wins, z: wins.map(w => w.id), max: null, hist: []}
  }
  st = {cur: 1, last: 2, show: {a: 1, b: 4}, ws: {
    1: ws('a', ['web', 'code', 'term']), 2: ws('a', ['mail', 'cal'], 'even'), 3: ws('a', ['music'], 'main', false),
    4: ws('b', ['chat', 'notes']), 5: ws('b', [], 'main')}}
  st.ws[1].z.reverse()
}
const cur = () => st.ws[st.cur]
const topWin = w => w.wins.find(x => x.id === w.z[w.z.length - 1])
const raise = (w, id) => { w.z = w.z.filter(x => x !== id).concat(id) }
const upright = w => w.v ?? DISP[w.d].v
const tiled = w => w.wins.filter(x => !x.float)

function area(d) {
  const scr = $('.scr', DISP[d].el), bar = $('.mb', scr).offsetHeight, g = scr.clientWidth > 420 ? 7 : 4
  return {W: scr.clientWidth, H: scr.clientHeight, bar, g}
}
const px = ([x, y, w, h], a) => {
  const iw = a.W - a.g, ih = a.H - a.bar - a.g
  return [a.g + x * iw, a.bar + a.g + y * ih, w * iw - a.g, h * ih - a.g].map(Math.round)
}
// The row moves only as far as it must to show the focused window.
function scrolled(w, n) {
  if (w.lay !== 'scrolling') return 0
  const v = upright(w), fit = v ? 1 : 2, column = i => v ? Math.floor(i / 2) : i, i = column(tiled(w).indexOf(topWin(w)))
  if (i >= 0) w.from = Math.min(i, Math.max(i - fit + 1, w.from || 0))
  return w.from = Math.max(0, Math.min(w.from || 0, column(n - 1) + 1 - fit))
}
const wsSlots = (w, n) => slots(w.lay, n, upright(w), w.r, w.lay === 'even' && w.keep ? tiled(w).map(x => x.wt) : undefined, scrolled(w, n))
function frames(w) {
  const a = area(w.d), out = new Map(), t = tiled(w), s = w.keep ? wsSlots(w, t.length) : []
  w.wins.forEach(x => out.set(x.id, px(w.keep && !x.float ? s[t.indexOf(x)] : x.fr || [.2, .2, .6, .6], a)))
  if (w.max) out.set(w.max, px([0, 0, 1, 1], a))
  return out
}

// ---- Drawing ----
const els = new Map()
function put(el, [x, y, w, h]) { el.style.transform = `translate(${x}px,${y}px)`; el.style.width = w + 'px'; el.style.height = h + 'px' }
function winEl(w) {
  let el = els.get(w.id)
  if (!el) {
    el = document.createElement('div')
    el.className = 'win off quick' + (DARK[w.app] ? ' dark' : '')
    el.dataset.id = w.id
    el.innerHTML = `<div class="tb"><button class="x" tabindex="-1" aria-label="${T('Close', '关闭')} ${APPS[w.app][0]}"><i></i></button><i class="y"></i><i class="z"></i><span>${APPS[w.app][3]}</span></div><div class="bd" aria-hidden="true">${BODY[w.app]}</div>`
    els.set(w.id, el)
  }
  return el
}
function strip(d) {
  const item = n => {
    const w = st.ws[n], vis = st.show[w.d] === n
    if (!w.wins.length && !vis) return ''
    const apps = [...new Set([...w.z].reverse().map(id => w.wins.find(x => x.id === id).app))]
    return `<span class="w ${n === st.cur ? 'on' : vis ? 'out' : ''}">${n}${apps.length ? `<span class="icons">${apps.slice(0, 2).map(ico).join('')}</span>` : ''}${apps.length > 2 ? `<small>+${apps.length - 2}</small>` : ''}</span>`
  }
  const group = k => [1, 2, 3, 4, 5].filter(n => st.ws[n].d === k).map(item).join('')
  return [group('a'), group('b')].filter(Boolean).join('<hr>')
}
function draw() {
  const live = new Set()
  for (const n in st.ws) {
    const w = st.ws[n], vis = st.show[w.d] == n, f = frames(w), layer = $('.wins', DISP[w.d].el)
    for (const x of w.wins) {
      live.add(x.id)
      const el = winEl(x), was = el.classList.contains('off'), moved = el.parentNode !== layer
      if (moved) layer.append(el)
      // A hidden workspace is already in shape, so its windows appear in place instead of sliding in.
      el.classList.toggle('quick', was || moved)
      if (was || moved) void el.offsetWidth
      if (!el.classList.contains('drag')) put(el, f.get(x.id))
      el.classList.toggle('off', !vis)
      el.classList.toggle('on', n == st.cur && topWin(w) === x)
      el.style.zIndex = 2 + w.z.indexOf(x.id) + (x.float ? 8 : 0) + (w.max === x.id ? 9 : 0)
    }
  }
  for (const [id, el] of els) if (!live.has(id)) { el.remove(); els.delete(id) }
  for (const d in DISP) {
    $('.strip', DISP[d].el).innerHTML = strip(d)
    const t = topWin(st.ws[st.show[d]])
    $('.mb b', DISP[d].el).textContent = t ? APPS[t.app][0] : T('Finder', '访达')
  }
  if (!panel.hidden) drawPanel()
}
const say = s => { live.textContent = s }

// ---- What the shortcuts do ----
const act = {
  go(n) {
    n = +n
    const w = st.ws[n]
    if (n !== st.cur) st.last = st.cur
    st.cur = n; st.show[w.d] = n
    say(T(`Workspace ${n}`, `工作区 ${n}`))
  },
  back() { act.go(st.last) },
  send(n) {
    const w = cur(), x = topWin(w), to = st.ws[+n]
    if (!x || to === w) return
    moveWin(x, w, to); act.go(n)
  },
  next(by = 1) {
    const w = cur(), list = w.keep ? LAYS : LAYS.filter(l => !HELD[l[0]])
    const k = list.findIndex(l => l[0] === w.lay)
    act.layout(list[(k + by + list.length) % list.length][0])
  },
  layout(lay, w = cur()) {
    if (HELD[lay] && !w.keep) return
    w.lay = lay; w.v = null; w.r = undefined; w.max = null; w.from = 0
    w.wins.forEach(x => x.wt = 1)
    if (!w.keep) arrange(w)
    say(LAYS.find(l => l[0] === lay)[1])
  },
  flip(w = cur()) {
    if (noTurn(w.lay)) return
    const now = !upright(w)
    w.v = now === DISP[w.d].v ? null : now
    w.max = null
    if (!w.keep) arrange(w)
    say(now ? T('Stacked', '上下排') : T('Side by side', '左右排'))
  },
  max() { const w = cur(), t = topWin(w); if (t) w.max = w.max === t.id ? null : t.id },
  float() {
    const w = cur(), t = topWin(w)
    if (!t || !w.keep) return
    if (!t.float) t.fr = grow(fraction(w, t))
    t.float = !t.float; w.max = null
  },
  size(by) {
    const w = cur(), t = topWin(w), i = tiled(w).indexOf(t)
    if (!w.keep || i < 0) return
    if (w.lay === 'even') t.wt = Math.min(2.4, Math.max(.45, t.wt + by * .2))
    else if (w.lay === 'main' || w.lay === 'centered') {
      const base = w.r ?? (w.lay === 'main' ? .6 : .5)
      w.r = Math.min(.78, Math.max(.28, base + by * .05 * (i ? -1 : 1)))
    }
  },
  focus(dir) { const w = cur(), t = near(w, dir); if (t) { raise(w, t.id); w.max = null } },
  move(dir) {
    const w = cur(), a = topWin(w), b = near(w, dir)
    if (a && b && w.keep && !a.float && !b.float) swap(w, a, b)
  },
  keep(w = cur(), on = !w.keep) {
    if (w.keep === on) return
    if (!on) {
      w.wins.forEach(x => { x.fr = fraction(w, x); x.float = false })
      if (w.lay === 'scrolling') { // what was out of view comes back into it
        w.wins.forEach(x => x.fr[0] = Math.min(1 - x.fr[2], Math.max(0, x.fr[0])))
        w.lay = 'main'
      }
    }
    if (on && w.lay === 'free') w.v = null
    w.keep = on
    say(on ? T('Keep layout on', '保持布局：开') : T('Keep layout off', '保持布局：关'))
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
  undo() { const w = cur(), h = w.hist.pop(); if (h) w.wins.forEach(x => x.fr = h.get(x.id) || x.fr) },
}
function fraction(w, x) {
  const [l, t, ww, h] = frames(w).get(x.id), a = area(w.d), iw = a.W - a.g, ih = a.H - a.bar - a.g
  return [(l - a.g) / iw, (t - a.bar - a.g) / ih, (ww + a.g) / iw, (h + a.g) / ih]
}
const grow = ([x, y, w, h]) => { const W2 = Math.min(.6, Math.max(w, .42)), H2 = Math.min(.62, Math.max(h, .42)); return [Math.min(Math.max(x - .05, .06), 1 - W2 - .04), Math.min(Math.max(y - .04, .08), 1 - H2 - .04), W2, H2] }
const remember = w => { w.hist.push(new Map(w.wins.map(x => [x.id, x.fr]))); if (w.hist.length > 20) w.hist.shift() }
function arrange(w) { remember(w); const s = wsSlots(w, w.wins.length); w.wins.forEach((x, i) => x.fr = s[i]) }
function swap(w, a, b) { const i = w.wins.indexOf(a), j = w.wins.indexOf(b); w.wins[i] = b; w.wins[j] = a; w.max = null }
// In Scrolling a new window opens beside the focused one, elsewhere it takes the last slot.
function add(w, x) {
  const i = w.lay === 'scrolling' ? w.wins.indexOf(topWin(w)) : -1
  w.wins.splice(i < 0 ? w.wins.length : i + 1, 0, x); w.z.push(x.id)
}
function moveWin(x, from, to) {
  from.wins = from.wins.filter(y => y !== x); from.z = from.z.filter(id => id !== x.id)
  if (from.max === x.id) from.max = null
  add(to, x); to.max = null; x.float = false
  x.fr = MESS[(to.wins.length - 1) % MESS.length]
}
function moveWs(n, d) {
  n = +n
  const w = st.ws[n], from = w.d
  if (from === d) return
  w.d = d; w.r = undefined
  if (st.show[from] === n) st.show[from] = [1, 2, 3, 4, 5].find(k => st.ws[k].d === from && k !== n) ?? spare(from)
  st.show[d] = n
}
function spare(d) { const k = [5, 4, 3, 2, 1].find(k => !st.ws[k].wins.length); st.ws[k].d = d; return k }
function near(w, dir) {
  const t = topWin(w), f = frames(w)
  if (!t) return
  const c = r => [r[0] + r[2] / 2, r[1] + r[3] / 2], [x, y] = c(f.get(t.id))
  const [dx, dy] = {left: [-1, 0], right: [1, 0], up: [0, -1], down: [0, 1]}[dir]
  return w.wins.filter(o => o !== t).map(o => { const [ox, oy] = c(f.get(o.id)); return {o, along: (ox - x) * dx + (oy - y) * dy, off: Math.abs((ox - x) * dy) + Math.abs((oy - y) * dx)} })
    .filter(m => m.along > 8 && m.along * 1.2 >= m.off * .5).sort((p, q) => p.along + p.off * 2 - q.along - q.off * 2)[0]?.o
}

// ---- Panel ----
let sel = 1, panelOn = 'a'
function openPanel(d) {
  if (!panel.hidden && panelOn === d) return closePanel()
  panelOn = d; sel = st.show[d]; panel.hidden = false
  drawPanel(); placePanel()
}
function closePanel() { panel.hidden = true }
function placePanel() {
  const s = stage.getBoundingClientRect(), b = $('.strip', DISP[panelOn].el).getBoundingClientRect(), w = panel.offsetWidth
  panel.style.top = b.bottom - s.top + 6 + 'px'
  panel.style.left = Math.max(0, Math.min(s.width - w, b.right - s.left - w * .8)) + 'px'
}
function drawPanel() {
  const w = st.ws[sel], v = upright(w), n = Math.max(3, w.wins.length)
  const chip = k => {
    const x = st.ws[k], apps = [...new Set([...x.z].reverse().map(id => x.wins.find(y => y.id === id).app))]
    return `<button class="chip ${k === st.cur ? 'cur' : ''} ${st.show[x.d] === k ? 'show' : ''} ${k === sel ? 'sel' : ''}" data-chip="${k}" aria-label="${T('Workspace', '工作区')} ${k}">${k}<span class="icons">${apps.slice(0, 2).map(ico).join('')}</span>${apps.length > 2 ? `<small>+${apps.length - 2}</small>` : ''}${x.keep ? LOCK : ''}</button>`
  }
  const noDir = noTurn(w.lay), all = Object.values(st.ws)
  panel.innerHTML = `<div class="ds">${['a', 'b'].map(d => `<div class="d" data-d="${d}"><span>${DISP[d].name}</span><div class="cs">${[1, 2, 3, 4, 5].filter(k => st.ws[k].d === d).map(chip).join('')}</div></div>`).join('')}</div>
<p class="hint">${T('Drag a workspace to the other display, or a window below onto a workspace', '把工作区拖到另一块屏，或把下面的窗口拖到别的工作区')}</p>
<div class="sec"><h4>${T('Workspace', '工作区')} ${sel} · ${DISP[w.d].name}${sel === st.cur ? T(' · current', ' · 当前') : ''}</h4>
<button class="keep" role="switch" aria-checked="${w.keep}" data-p="keep">${T('Keep layout', '保持布局')}<u></u></button>
<div class="all">${T('All workspaces:', '所有工作区：')}${all.every(x => x.keep) ? '' : `<button data-p="all">${T('Keep layout in all', '都保持布局')}</button>`}${all.some(x => x.keep) ? `<button data-p="none">${T('Keep none', '都不保持')}</button>` : ''}<button data-p="same">${T('Use this layout', '都用这个布局')}</button></div>
<div class="ths">${LAYS.map(([k, name]) => `<button class="th" data-lay="${k}" aria-pressed="${k === w.lay}" ${HELD[k] && !w.keep ? 'disabled' : ''}><span>${blocks(k, k === 'free' ? 4 : k === 'max' ? 1 : Math.min(n, 5), v)}</span>${name}</button>`).join('')}</div>
<div class="dir">${noDir ? '' : `${v ? T('Stacked', '上下排') : T('Side by side', '左右排')}${w.v === null ? T(' (follows the screen)', '（跟随屏幕）') : T(' (fixed)', '（固定）')}<button data-p="flip">${v ? T('Change to side by side', '改成左右排') : T('Change to stacked', '改成上下排')}</button>`}</div></div>
${w.wins.length ? `<div class="sec cards">${w.wins.map(x => `<div class="card" data-card="${x.id}" style="--s:30px">${ico(x.app)}<span>${APPS[x.app][3]}</span></div>`).join('')}</div>` : ''}`
}
panel.addEventListener('click', e => {
  const b = e.target.closest('button')
  if (!b) return
  const w = st.ws[sel], d = b.dataset
  if (d.chip) sel = +d.chip
  else if (d.lay) act.layout(d.lay, w)
  else if (d.p === 'keep') act.keep(w)
  else if (d.p === 'flip') act.flip(w)
  else if (d.p === 'all' || d.p === 'none') Object.values(st.ws).forEach(x => act.keep(x, d.p === 'all'))
  else if (d.p === 'same') Object.values(st.ws).forEach(x => { if (x !== w && (x.keep || !HELD[w.lay])) { act.layout(w.lay, x); x.v = w.v } })
  draw()
  const again = d.p ? `[data-p="${d.p}"]` : d.lay ? `[data-lay="${d.lay}"]` : `[data-chip="${sel}"]`
  $(again, panel)?.focus({preventScroll: true})
})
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

// ---- Windows: focus, close, drag ----
const holder = id => Object.entries(st.ws).find(([, w]) => w.wins.some(x => x.id == id))
for (const d in DISP) {
  const scr = $('.scr', DISP[d].el), ghost = $('.ghost', scr), nums = $('.nums', scr)
  $('.strip', scr).addEventListener('click', e => { e.stopPropagation(); openPanel(d) })
  scr.addEventListener('pointerdown', e => {
    if (e.target.closest('.strip')) return
    closePanel()
    const el = e.target.closest('.win')
    if (!el) { if (st.cur !== st.show[d]) act.go(st.show[d]); return draw() }
    const [n, w] = holder(el.dataset.id), x = w.wins.find(y => y.id == el.dataset.id)
    if (e.target.closest('.x')) return
    if (+n !== st.cur) act.go(n)
    raise(w, x.id); draw()
    if (!e.target.closest('.tb') || e.button) return
    const from = frames(w).get(x.id), a = area(d), box = scr.getBoundingClientRect(), loose = !w.keep || x.float
    let target = null, numbered = null
    drag(e, {
      start() { el.classList.add('drag') },
      move(m, dx, dy) {
        put(el, [from[0] + dx, from[1] + dy, from[2], from[3]])
        const mx = m.clientX - box.left - scr.clientLeft, my = m.clientY - box.top - scr.clientTop
        const inside = r => mx >= r[0] - a.g && mx <= r[0] + r[2] + a.g && my >= r[1] - a.g && my <= r[1] + r[3] + a.g
        target = null
        let show = null
        if (!loose) {
          const f = frames(w), o = tiled(w).find(y => y !== x && inside(f.get(y.id)))
          if (o) { target = o; show = f.get(o.id) }
        } else {
          const all = slots(HELD[w.lay] ? 'main' : w.lay, Math.max(2, w.wins.length), upright(w))
          const edge = mx < 26 || my < a.bar + 20 || mx > a.W - 26 || my > a.H - 26
          if (m.altKey !== !!numbered) {
            numbered = m.altKey
            nums.innerHTML = numbered ? all.map((s, i) => { const r = px(s, a); return `<b style="left:${r[0]}px;top:${r[1]}px;width:${r[2]}px;height:${r[3]}px">${i + 1}</b>` }).join('') : ''
          }
          const s = (edge || m.altKey) && all.find(s => inside(px(s, a)))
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
            x.fr = target || [Math.min(.9, Math.max(-.3, (r[0] - a.g) / iw)), Math.min(.88, (r[1] - a.bar - a.g) / ih), x.fr[2], x.fr[3]]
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
  KeyM: () => act.keep(), KeyZ: () => act.undo(),
}
const DIRS = {KeyH: 'left', KeyJ: 'down', KeyK: 'up', KeyL: 'right'}
const press = code => { const k = $(`.key[data-k="${code}"]`); if (k) { k.classList.add('dn'); setTimeout(() => k.classList.remove('dn'), 170) } }
function run(code, shift) {
  const digit = /^Digit([1-5])$/.exec(code)
  if (digit) shift ? act.send(digit[1]) : act.go(digit[1])
  else if (DIRS[code]) shift ? act.move(DIRS[code]) : act.focus(DIRS[code])
  else if (DO[code]) DO[code]()
  else return false
  press(code); draw()
  return true
}
$('#keys').addEventListener('click', e => {
  const k = e.target.closest('.key')
  if (!k) return
  stopTour(); closePanel()
  if (k.dataset.k === 'Alt') { sheet.hidden ? showSheet() : hideSheet(); return }
  hideSheet(); run(k.dataset.k)
})
let holdTimer, inView = false
const showSheet = () => { $('.scr', DISP[cur().d === 'b' && innerWidth < 1000 ? 'a' : cur().d].el).append(sheet); sheet.hidden = false }
const hideSheet = () => { clearTimeout(holdTimer); sheet.hidden = true }
new IntersectionObserver(es => { inView = es[0].isIntersecting; if (!inView) hideSheet() }, {threshold: .25}).observe(stage)
addEventListener('keydown', e => {
  if (e.key === 'Escape') { closePanel(); hideSheet() }
  if (!inView || e.metaKey) return
  if (e.key === 'Alt') {
    if (!e.repeat && !e.ctrlKey) { clearTimeout(holdTimer); holdTimer = setTimeout(() => { stopTour(); showSheet() }, 500) }
    return
  }
  hideSheet()
  if (!e.altKey) return
  // The real app adds ⌃ for Keep layout and Undo; ⌥N and ⌥W only exist on this page.
  if ((e.code === 'KeyM' || e.code === 'KeyZ') && !e.ctrlKey) return
  if (e.code === 'KeyN' || e.code === 'KeyW') return
  if (DIRS[e.code] || DO[e.code] || /^Digit[1-5]$/.test(e.code)) { e.preventDefault(); stopTour(); closePanel(); run(e.code, e.shiftKey) }
})
addEventListener('keyup', e => { if (e.key === 'Alt') { if (inView && !sheet.hidden) e.preventDefault(); hideSheet() } })
addEventListener('blur', hideSheet)

// ---- The tour: five moments that play until someone takes over ----
const moms = $$('.mom')
let token = 0
const hi = () => $$('.strip', stage).forEach(s => { s.classList.remove('hi'); void s.offsetWidth; s.classList.add('hi') })
function flyBy() {
  if (calm) return false
  const s = stage.getBoundingClientRect(), w = s.width, h = s.height, p = $('#flyer'), at = (x, y, a, k) => ({transform: `translate(${x * w}px,${y * h}px) rotate(${a}deg) scale(${k})`})
  p.animate([{...at(-.3, .62, 22, .7), opacity: 1}, at(.12, .5, 26, 1), at(.5, .3, 14, 1.15), {...at(1.15, -.35, 0, .8), opacity: 1}], {duration: 1250, easing: 'cubic-bezier(.3,.1,.6,.9)'})
  return true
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
  {t: 6600, async play(go) { fresh(); draw(); await go(900); hi(); await go(900); for (const k of ['Digit2', 'Digit3', 'Tab', 'Digit1']) { run(k); await go(1050) } }},
  {t: 7200, async play(go) { fresh(); draw(); await go(800); act.open('notes'); draw(); await go(1300); act.open('music'); draw(); await go(1500); act.close(); draw(); await go(1100); act.close(); draw() }},
  {t: 7800, async play(go) { fresh(); draw(); for (const k of ['Slash', 'Slash', 'Slash', 'Backslash', 'Backslash']) { await go(1200); run(k) } }},
  {t: 7000, async play(go) { fresh(); draw(); await go(1100); openPanel('a'); await go(1500); moveWs(1, 'b'); draw(); await go(1300); closePanel(); await go(1700); moveWs(1, 'a'); st.show.b = 4; draw() }},
]
async function playMoment(i, loop) {
  const my = ++token
  closePanel(); hideSheet()
  moms.forEach((m, k) => { m.classList.remove('run'); m.setAttribute('aria-pressed', k === i) })
  void moms[i].offsetWidth
  moms[i].style.setProperty('--t', MOM[i].t + 'ms'); moms[i].classList.add('run')
  const go = async ms => { await wait(ms); while (document.hidden || !inView) { await wait(250); if (my !== token) break } if (my !== token) throw 0 }
  const t0 = performance.now()
  try {
    await MOM[i].play(go)
    if (loop) { await go(Math.max(0, MOM[i].t - (performance.now() - t0))); playMoment((i + 1) % MOM.length, true) }
  } catch (x) { if (x) throw x }
}
function stopTour() { if (token < 0) return; token++; moms.forEach(m => m.classList.remove('run')) }
moms.forEach((m, i) => m.addEventListener('click', () => { playMoment(i, false); if (innerWidth <= 1000) stage.scrollIntoView({block: 'center'}) }))
stage.addEventListener('pointerdown', stopTour, true)

fresh(false); draw()
if (calm) { Object.values(st.ws).forEach(w => act.keep(w, true)); draw() }
else wait(350).then(() => playMoment(0, true))
new ResizeObserver(() => { els.forEach(el => el.classList.add('quick')); draw(); if (!panel.hidden) placePanel() }).observe(stage)
setInterval(() => $$('.mb time').forEach(t => t.textContent = new Date().toLocaleTimeString(zh ? 'zh-CN' : 'en-US', {hour: 'numeric', minute: '2-digit'})), 1000)

// ---- The layouts, one window more or less ----
{
  const lab = $('#lab'), minis = $$('.mini', lab), label = $('#count')
  let n = 3, tall = false, auto = !calm, seen = false, dir = 1
  const paint = () => {
    lab.classList.toggle('tall', tall)
    label.textContent = T(`${n} window${n > 1 ? 's' : ''}`, `${n} 个窗口`)
    minis.forEach(m => {
      const row = m.dataset.lay === 'scrolling', s = slots(m.dataset.lay, n, tall, undefined, undefined, row ? Math.max(0, tall ? Math.ceil(n / 2) - 1 : n - 2) : 0)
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
    if (!calm) chips.forEach(([c, v], i) => {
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
