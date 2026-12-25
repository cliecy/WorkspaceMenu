# WorkspaceMenu promo video: final report

## Files, in ~/Movies/WorkspaceMenu-promo/
| File | Size | Length |
| --- | --- | --- |
| WorkspaceMenu-zh-landscape-1920x1080.mp4 (Bilibili) | 17.8 MB | 33.0 s, 1980 frames |
| WorkspaceMenu-en-landscape-1920x1080.mp4 (X) | 17.8 MB | 33.0 s, 1980 frames |
| WorkspaceMenu-zh-vertical-1080x1920.mp4 (Xiaohongshu, Douyin, WeChat Channels) | 14.6 MB | 27.0 s, 1620 frames |
| cover-zh-landscape-1920x1080.png, cover-en-landscape-1920x1080.png, cover-zh-vertical-1080x1920.png | 0.3-0.4 MB each | |
| post-texts.md | 5 KB | all five platforms |

## Storyboard as it ended up (120 bpm; landscape / vertical seconds)
1. 0 / 0: two messy screens, 「窗口又乱了？」 "Window mess?" (added hook). The plane crosses, eight landings from 1.25 to 2.0, then 「窗口，自己归位」. One window opens, the rest make room; it closes.
2. 6 / 5: dive into the menu bar, 「抬眼一看，全都在」. The five workspaces answer one by one, then ⌥2 ⌥3 ⌥1 switch.
3. 10 / 8: 「选个形状，」 one layout per beat; 「它就不散」 all five hold while windows come and go and the screens turn upright.
4. 16 / 14: the cable is pulled at 18 / 16 and the music drops out, 「线一拔，」; three workspaces land on the laptop, 「接着干活」; plugged in again, they go home and the music returns.
5. 24 / 20: 「给每个窗口，一个落脚的地方」, windows land around it, the last one is the name card at 28 / 22. The vertical one ends on a large name plus "GitHub 搜 WorkspaceMenu".

## Measured on the finished files
- H.264 High, yuv420p, bt709, constant 60 fps, AAC 48 kHz stereo, faststart. Frame counts are exact, no two neighbouring frames are identical, no black frames.
- Loudness -14.2 LUFS on all three; true peak -1.0, -1.0 and -1.3 dBTP; no clipped samples.
- Sync: every sound cue has an onset within 2 ms of its time (many cues share the beat with the drums). The workspace chips, the name card, the key presses, the unplugging and the plugging in stop or start on the exact video frame. During the first landings the camera moves too, so there I compared single frames by eye.
- I looked at the one-frame-per-second sheets of all three files, about 30 to 50 further frames per version, and key text frames at full size.

## Sources and licences
- Music and effects: original, synthesised in code (music.py), no samples, no third-party rights.
- Pictures: the website's own drawings (MIT, this repository), redrawn for the film. All app icons are generic.
- Fonts: Gabarito, Instrument Sans, Noto Sans SC, JetBrains Mono, all SIL OFL 1.1. See licences.md.

## Not confirmed
- Nobody has listened to it. I can only measure sound, so please play it once before it goes out.
- Safe areas: no official figures found for Xiaohongshu, Douyin or WeChat Channels. All vertical text sits inside the 220 / 420 / 160 px margins, apart from the 24 px-wide edge cases of the workspace strip and menu bar.
- Text limits: X (280, links count 23) is from X's documentation. Xiaohongshu's 20-character title is from a news report. Bilibili, Douyin and WeChat Channels limits are not confirmed; the texts stay under the stricter figures I know.
- X's current upload limits, and how each platform re-encodes 60 fps.
- Bilibili asks for a declaration on videos with AI-generated content (from a search result). post-texts.md mentions it.

## Render again
Project: this folder (promo-video/ in the wm-promo-video worktree, untracked). `bash all.sh` makes all three in about five minutes; README.md has the parts.
