# The films of WorkspaceMenu

The sources of the 3.0 films (42 s, 60 fps, three versions). Everything runs headless from this folder and is drawn by the code: it never starts WorkspaceMenu and never records a screen. The 2.0 films are one commit back (`git log -- promo-video/src/film.js`).

    npm install                                   # playwright, sharp, ffmpeg-static, ffprobe-static, fonts
    python3 -m venv venv && venv/bin/pip install numpy scipy pillow soundfile
    bash all.sh                                   # three videos into ~/Movies/WorkspaceMenu-3.0 (OUT=... to change, SLOT=<command> in front of heavy steps)
    bash web.sh                                   # the two landscape films small, 1280x720 under 3.5 MB, and posters, into .../web (needs the frames in work/)
    bash checkall.sh                              # all checks on the finished files, into work/final
    node cover.js zh|en h|v out.png               # a cover

- `src/kit.js`: what all films share: maths, made-up apps, windows, titles, the camera.
- `src/film.js`: the 3.0 film. `TL` holds all the times, `render(t)` draws any moment, `CUES` is what the sound follows. Uses `../site/style.css`, `../site/img/icon.webp` and `../site/fonts`.
- `render.js zh|en h|v [from to]`: frames as PNG in `work/frames`; a range renders only that part again. `WORKERS=8` for more browsers.
- `cues.js h|v` writes the times, `music.py h|v` makes the soundtrack on them, `encode.sh` the MP4.
- `stills.sh zh h 4 520 t1 t2 ...`: a sheet of single frames. `safe.js`: text against the safe areas. `check.py`, `sync.py`, `measure.py`: the finished files.
- `browser.js` uses Playwright's Chromium 1254; set `SHELL_BIN` for another headless shell.

What the pictures say is true of 3.0 as written in `CHANGELOG-3.0.md` and `docs/manual.md`. Three things are drawn for explanation only: the faint windows beside the display in the picture of the row, the paper plane between displays, and the short cyan frame round a window. The slide and the blur have the program's curves, slowed down so that they can be seen.
