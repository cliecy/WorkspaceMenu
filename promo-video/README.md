# WorkspaceMenu promo video: how to render it again

Everything runs headless from this folder. Nothing starts WorkspaceMenu, and nothing is tracked by git (.gitignore is `*`).

    npm install                                   # playwright, sharp, ffmpeg-static, ffprobe-static, fonts
    python3 -m venv venv && venv/bin/pip install numpy scipy pillow soundfile
    bash all.sh                                   # three videos into ~/Movies/WorkspaceMenu-promo (OUT=... to change)
    node cover.js zh|en h|v out.png               # a cover

- `src/film.js`: the film. `TL` holds all the times, `render(t)` draws any moment, `CUES` is what the sound follows. Uses `../site/style.css`, `../site/img/icon.webp` and `../site/fonts`.
- `render.js zh|en h|v [from to]`: frames as PNG in `work/frames`; a range re-renders only that part. `WORKERS=8` for fewer cores.
- `music.py h|v`: the soundtrack, synthesised, placed on `work/cues-*.json`. `encode.sh`: the MP4.
- `still.js zh h prefix t1 t2 ...`: single frames. `check.py`, `sync.py`, `measure.py`: the checks.
- `browser.js` uses Playwright's Chromium 1254; set `SHELL_BIN` for another headless shell.
