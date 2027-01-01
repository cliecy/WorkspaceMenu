// The Electron app for lab/starts.py on a hosted Mac: one window, or with "hides" one that its close button only hides, as chat apps do.
// It says on its standard output, as TabApp does, everything that happens to its window.
const { app, BrowserWindow } = require("electron")
const [name, color, hides] = process.argv.slice(-3)
const start = Date.now() - process.uptime() * 1000
const say = (e, more = {}) => process.stdout.write(JSON.stringify({ e, t: (Date.now() - start) / 1000, at: new Date().toISOString().slice(11, 23), ...more }) + "\n")
let win, leaving = false
app.setPath("userData", `/tmp/lab/features/electron-${name}`)
const list = (e) => {
  const there = win && !win.isDestroyed()
  const { x, y, width, height } = there ? win.getBounds() : {}
  say(e, { pid: process.pid, windows: there ? { 1: Number(win.getMediaSourceId().split(":")[1]) } : {}, frames: there ? { 1: [x, y, width, height] } : {},
           visible: there && win.isVisible(), minimized: there && win.isMinimized(), active: there && win.isFocused() })
}
const open = () => {
  win = new BrowserWindow({ width: 900, height: 600, title: name, backgroundColor: `rgb(${color})` })
  for (const e of ["show", "hide", "minimize", "restore", "closed", "unresponsive"]) win.on(e, () => say(e, { n: 1 }))
  win.on("close", (event) => {
    say("asked", { n: 1 })
    if (hides === "hides" && !leaving) { event.preventDefault(); win.hide() }
  })
  return win.loadURL(`data:text/html,<title>${name}</title><body style="background:rgb(${color})">`)
}
app.on("before-quit", () => { leaving = true; say("quits") })
app.on("window-all-closed", () => {})
app.on("activate", () => say("activate", { there: !!win && !win.isDestroyed(), visible: !!win && !win.isDestroyed() && win.isVisible() }))
app.whenReady().then(open).then(() => list("ready"))
let rest = ""
process.stdin.on("data", (d) => {
  const lines = (rest + d).split("\n")
  rest = lines.pop()
  for (const line of lines) {
    if (line === "list") list("list")
    if (line === "open") { if (win && !win.isDestroyed()) { win.show(); list("opened") } else open().then(() => list("opened")) }
  }
})
process.stdin.on("end", () => app.exit(0))
