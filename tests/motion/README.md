# Motion checks without a window manager

Run from the repository root. No input injection, capture, configuration changes or visible windows. The clock probe starts its own windowless AppKit loop and exits after 240 intervals or a 15 second timeout.

```sh
mkdir -p build
swiftc -O tests/motion/Clock.swift -o build/clock
build/clock
build/clock --thread
source_file=Vendor/Defi/Sources/DefiMacOS/WorkspaceMenu/PanResampler.swift
for ref in 47af753b 261d0b3b HEAD; do
  git show "$ref:$source_file" > build/Sampler.swift
  swiftc -O build/Sampler.swift tests/motion/Replay.swift -o build/replay
  build/replay
done
WM_ROW_PACE=1 WM_HUNT_COUNT=10 swift test --scratch-path build/swiftpm-test --filter 'RowPaceTest|SwitchHunt'
swift test --scratch-path build/swiftpm-test --filter 'TurnTests|PanLayerTests|SoftBlurTests|MotionHostTests|SwitchCoverTest'
```

## Results

Apple M4 Pro, macOS 27.2.1, Swift 6.4.4. Release probes and debug SwiftPM tests. The single display reported a 60 Hz maximum. Main and dedicated run loops each recorded 240 display-link timestamp intervals with p50, p95, p99 and max all 16.667 ms and zero missing periods. This measures timestamps only. It cannot establish callback lateness, physical 120 Hz delivery, compositor output or the benefit of #139 on ProMotion.

The offline replay sends 37 samples at 60 Hz, 32 points per report, turning at 576 points. Arrival delay drops from 9 to 2 ms at the first returning sample. This stresses the case where the interpolation clock still sees the outward stroke. For each refresh rate the replay sweeps 100 equally spaced phases. Times below are p50 / p95 / p99 milliseconds from report arrival to sampled position change. Main and #139 have identical sampler code.

| Simulated Hz | First movement, all | Turn, main and #139 | Turn, this change | Missed first turn opportunities, before → after | Final zero after last report, all |
|---|---|---|---|---|---|
| 60 | 8.17 / 15.67 / 16.33 | 14.67 / 22.17 / 22.83 | 8.17 / 15.67 / 16.33 | 39 → 0 | 48.67 / 56.17 / 56.83 |
| 120 | 4.08 / 7.83 / 8.17 | 6.42 / 10.17 / 10.50 | 4.08 / 7.83 / 8.17 | 28 → 0 | 44.50 / 48.25 / 48.58 |

An intermediate version discarded all history at the turn and repeated a sample in all 100 runs at 120 Hz. Keeping the segment and letting the regular clock catch up removed those repeats. Both baseline and final have zero equal consecutive positions in the 80 ms after reversal. Final zero measures a sampler left alone, separate from lifting a gesture.

## Simulated app responses

The same SwiftPM command on main, main with #139 and this branch uses a simulated clock, window list and apps. The simulated display bypasses the real display links. It cannot measure rendered Slide or Soft frames. The 900 point fast-app track with 1 ms answers missed 1/49 and 0/94 due updates in 900 ms at 60 and 120 Hz respectively, and 2/17 and 2/32 in 300 ms. A missed update means at least one visible window stood still while the fingers moved at least a point. At 120 Hz with 5 ms answers the short track missed 16/32. Slow real-window writes remain a limit. The picture path sends zero positions while held and at most three per window after lift in the existing simulated tests. A new 720 point out-and-back test checks the first column stays within one point of its starting place for the last 200 ms at both rates.

SwitchHunt seeds 1–10 yielded seven observed transitions. First new window median / p95 was 241 / 508 ms, all new visible with none of the old windows over them 281 / 508 ms, and keys 24 / 113 ms (19 observations). The keys were lost again twice for 147 ms. No bare desktop time or persistent focus mismatch was recorded. These small samples include slow apps. No claim of faster AX writes or focus delivery follows from them.

Soft schedules at most 60 ticks per active second on a 60 Hz display instead of 120, with the same durations and no repeating timer after teardown. That is a scheduling bound. CPU, power, memory, actual scanout, real AX geometry and focus timing, physical mixed-refresh displays, sleep and permission changes still need live testing by the owner.

## Starting slow moves earlier

Comparison of `0b5b95ff` against `118806f5`, same simulated Mac and toolchain as above. Run `swift test --scratch-path build/swiftpm-test --filter 'RowPaceTest|AppWriterTest'` for the regression checks, or set `WM_ROW_PACE=2` for the per-refresh tables. A flag query and a position request each take the configured app cost with ±10% jitter, then visibility takes 2 ms. The new path advances a real layout on input when a visible column has three recent replies each taking at least half a frame and reports arrive no faster than roughly one per refresh. The next refresh handles any remaining changes. The flag still gets checked for every write.

At 120 Hz on the original 300 ms quick track with 5 ms apps, the first two windows each stood still on 8 due refreshes instead of 9. The union across all visible windows remained 16/32. Matching each changed position to the latest input within half a point, p95 age fell from 24.19 ms for both windows to 19.65 and 21.26 ms. Both first moved at 40.30 ms and the longest gap between changes stayed at 16.67 ms. During the drag there were 75 position requests in both runs and 76 → 78 queries. Focus reached window 2 at 65.29 → 56.96 ms after release. Its final shift was −960 points at 98.62 → 106.95 ms.

For a 24 point step every 8 ms reversing at 240 ms, the first returning report to first returning movement took 17.29 / 25.63 → 17.29 / 17.29 ms. With one 15 or 40 ms app beside 1 ms apps, its reversal took 50.62 → 42.28 and 108.93 → 100.60 ms respectively. The 40 ms window still needs two serial requests. Its longest gap in that run increased from 83.33 to 91.66 ms.

Across four starting phases (0, 2, 4, 6 ms), mean per-window p95 age on the 120 Hz 5 ms quick track fell from 23.64 to 21.26 ms and mean absolute position error from 48.32 to 37.82 points. On the same track with all windows in one app p95 age fell from 23.94 to 19.64 ms. The 1 ms and 60 Hz quick runs retained their original pacing. Across 192 runs (two rates, four cost profiles, four phases, quick, sharp turn, cancel, replacement, Soft without pictures and same app), including 700 ms of settling, queries rose from 18,199 to 18,293 and positions from 15,651 to 15,747. These counts and timings describe the simulation only.

### Faster reports than refreshes

After the first movement, a slow row can now use the next display step when the first high-rate report arrives. Only a held gesture skips the spent step. The regression test `highRateInputUsesTheNextStepOnlyOnce` counts 29 position requests on the fast window during 480 ms of input at 8 ms intervals on a 60 Hz display. Release writes are counted separately in the comparisons below.

For each version, 1,680 OneMac runs used seeds 1, 7, 41, 99, 137 and 2026, at 60 and 120 Hz. Start offsets span one refresh in 16 equal steps for 40 ms requests and four steps for 1, 5 and 15 ms. Each combination ran the quick track and the 8 ms turn above in separate apps and in one app, plus a 4 ms turn at the same speed in separate apps. The 15 and 40 ms profiles have a slow second window beside 1 ms apps, or all four windows in that slow app.

Mean time from first returning input to first returning position sample on the slow window at 60 Hz, in ms, compared with `0b5b95ff`:

| Report spacing | 15 ms app | 40 ms app |
| --- | --- | --- |
| 8 ms | 69.37 → 55.48 | 136.71 → 126.47 |
| 4 ms | 68.51 → 60.87 | 136.54 → 132.38 |

For the 40 ms app at 60 Hz, the quick track's mean p95 age fell from 71.35 to 64.44 ms. With just the input change, final position took longer after release (mean 163.70 → 174.98 ms, p95 210.75 → 220.12 ms). The landing change below recovers that time. Focus timing was unchanged on average. On the 8 ms turn the mean longest sampled gap rose from 94.61 to 96.52 ms and mean settling fell from 113.56 to 104.88 ms. A shared slow process can deliver only one movement during the short drag and miss the turn entirely before release. At 120 Hz with four 5 ms apps and 4 ms reports, mean reversal on window 2 rose slightly from 25.81 to 26.15 ms.

At 120 Hz, the 40 ms app on the 8 ms turn took 113.88 ms on average to reverse at `118806f5` and 99.99 ms in both later versions. The original one-refresh gap increase reflects sampling. At seed 1 and zero phase, two simulated window list changes at 103.2 and 189.6 ms moved to 96.0 and 182.4 ms, still 86.4 ms apart. Their sampled gaps were 83.33 and 91.66 ms. Across all phases and seeds the mean longest sampled gap fell from 90.36 to 84.46 ms.

Including settling, queries and position requests across the 1,680 runs were 137,016 / 112,103 at `118806f5`, 137,861 / 112,950 at `0b5b95ff` and 138,012 / 113,070 with high-rate scheduling alone and 137,828 / 112,963 including the landing change. Both tracked windows ended at the expected positions with the expected focus. The separate 192 runs above now used 18,283 queries and 15,737 position requests. All times are from simulations.

### A slow window near its landing

When the user releases a direct pan, the target is known. If its last three AX replies each took at least one refresh, a flag read and position request will likely span two refreshes. In the second half of the glide, when the position two refreshes ahead rounds to the goal, the layout uses that goal for the target window. The other windows keep moving. A cancelled gesture has no target.

For example, on the 60 Hz quick track with seed 41, zero offset and a 40 ms second app, the input change alone sent x = 2 at 78.9 ms after lift. The final x = 0 arrived at the writer at 84.7 ms and went out at 159.3 ms. The simulated window list showed it at 203.3 ms. Coalescing the tail submitted x = 0 at 51.3 ms, sent it at 78.9 ms and showed it in the list at 119.3 ms. The first refresh showing that final position moved from 218.04 to 134.71 ms. Run `aSlowTargetDoesNotNeedAnotherRoundTripForTheLastPoints` to check both refresh rates.

Mean / p95 ms from release to last sampled position change, 96 runs per cell on that app:

| Hz | `0b5b95ff` | Earlier input only | Also coalesce one step | Also coalesce up to two steps |
| --- | --- | --- | --- | --- |
| 60 | 163.70 / 210.75 | 174.98 / 220.12 | 138.18 / 189.91 | 134.71 / 149.29 |
| 120 | 160.05 / 210.05 | 160.05 / 210.05 | 139.22 / 193.91 | 128.63 / 142.87 |

Across the 1,680 runs the landing change alone improved 109 of 3,360 tracked window settling times and worsened none. All held metrics were identical. Focus never settled later. The 40 ms quick track's mean focus time stayed at 125.85 ms at 60 Hz and 121.25 ms at 120 Hz.

### Returning through an acknowledged position

On a symmetric reversal, an older position can come up again while the flag is being read. With seed 7 and a start offset of 9/16 refresh at 60 Hz, the reports at 200 and 280 ms both corresponded to x = 360. The next report arrived at 288 ms, before the move went out at 291.03 ms. The writer now hints that the pending position repeats its last acknowledged one. The held row can use one more report in that interval. This never discards a request based on remembered geometry. In the test `aTurnCanReplaceARepeatedPositionWhileTheFlagIsBeingRead` the second request went to x = 384, with seven position writes including settling in either case.

In the same 1,680 runs as above, that correction changed mean reversal at 60 Hz for 15 / 40 ms apps from 55.48 / 126.47 to 54.78 / 115.36 ms with 8 ms input, and from 60.87 / 132.38 to 54.62 / 130.81 ms with 4 ms input. For the 40 ms app on the 8 ms turn the p95 reversal dropped from 177.33 to 165.88 ms and p95 of the longest sampled gap from 166.66 to 83.33 ms. At 120 Hz the same turn was unchanged. Total queries / positions including settling reached 137,989 / 113,124. The separate 192 runs were unchanged.

A further 504 turns varied the turn time (224, 240, 264 ms) and response jitter (fixed, ±3%, ±10%). Among 144 runs at 60 Hz with a 40 ms second window, consecutive duplicate positions on that window fell from 15 to 1 and p95 reversal from 179.42 to 166.87 ms. It received 820 moves during the drags in both versions. Its fast neighbour received 4,170 → 4,201. A report arriving after the position request starts cannot change it.

### Capture fallback and uneven replies

When pictures fail after a hold was accepted, the first direct step can still detect slow apps. A cancellation allows a replacement in the same turn to continue at the current offset. While real windows move, a row without slow samples can check again at most once per writer turn budget. Only initially visible columns still in view participate, so a parked window entering late cannot change the pace. A separate history of successful pure position writes catches expensive moves hidden by quick flag reads. Neither history permits omitting a flag check.

The two regression tests fail on `cc170e38`. The same 1,680 direct runs above produced identical events, costs and per-window metrics after this change. Additional OneMac comparisons against that commit used seeds 1, 7 and 41, four phases per refresh and both rates. These are simulated samples, not timings from user windows.

- Of 2,688 capture and direct runs, 99 reported tracking errors on replacement after a refused or late capture before the fix and none afterwards. At 60 Hz after refusal, mean reversal for 15/40 ms replies went from 66.33/126.03 to 58.00/112.14 ms. The 40 ms quick track traded lower mean p95 input age (70.76 to 64.30 ms) for later settling (89.31 to 107.36 ms) and focus (92.09 to 105.98 ms). Total requests rose from 441,798 to 442,915.
- An additional 1,536 refusal runs varied gesture duration (180, 300 and 420 ms), 16 phases, four seeds and early or late refusal. All 768 cancellations restored the original focus. For early refusal at 60 Hz with 40 ms replies, p95 time to the last simulated window-list change across normal releases went from 160.78 to 160.16 ms and p95 focus from 117.60 to 118.02 ms. For late refusal the slow window alone took longer at p95 (182.62 to 187.83 ms at 60 Hz and 187.11 to 194.47 ms at 120 Hz).
- Across 1,152 runs changing costs at start or 100 ms, no tracking or final geometry errors occurred. At 120 Hz with 5 ms replies from the first input, reversal averaged 24.45 then 19.59 ms.
- Across 1,200 runs with separate costs for position writes, 1 ms reads and 40 ms moves at 60 Hz reduced mean quick-track settling from 153.21 to 133.77 ms. Reversal stayed at 101.05 ms and the mean largest gap rose from 50.00 to 55.55 ms. All 24 same-process 1 ms / 80 ms quick runs still reported tracking errors. All final positions and focus matched. Total requests went from 211,028 to 211,104. The reverse case of 40 ms reads and 1 ms moves still performed 25 flag checks for seven writes in the isolated virtual-clock test.

### A row that moves before its pictures arrive

`StripPanTest.aLatePictureIncludesTheWholeDrag` holds capture open over two reports and checks the handoff without a third report. The captured offset plus the remaining drag must reach the next column on release, or go home on cancellation. Slide and Soft use the same checks.

In 2,160 additional simulated holds against `94fe5937`, instrumenting the motion host recorded 51,090 travel commands. At 60/120 Hz, a 96-point drag ending after 24 ms with no further movement previously gave no visible displacement command in 72/120 and 66/120 cases. Both counts fell to zero. On the faster 120 ms track the mean distance still missing just before lift fell from 164.4/141.6 points to zero. Catching up at once increased the p95 largest command increment from 48 to 288 points with waits up to 48 ms. This measures the host boundary, not rendered frames. No real window moved during the simulated holds, and focus and final offsets matched the baseline.

### Returning to a position before the app answers

Run `swift test --scratch-path build/swiftpm-test --filter 'AppWriterTest|RowPaceTest'`. In `returningToAnUnconfirmedPosition`, the app is still handling A when B and then A are queued. Only the unsent A can invite one more report. With or without that report there are two checks and two writes. The other tests exercise readback after rejection, a requested initial frame, pending size, withdrawal and a replacement. The hint never confirms an AX write.

The additional OneMac comparison against `691bd13e` used seeds 1, 7 and 41, all 16 start phases at 60 and 120 Hz, and query/move costs of 2/32, 1/40, 1/80 and 15/15 ms with 10% jitter. Each combination ran a quick drag and two 240 ms reversals, one with 8 ms reports and one with 4 ms reports. Across 1,152 runs, seven repeated coordinates disappeared. Each of those seven reversals and its maximum sampled gap improved by 33.33 ms. No reversal, settling or focus time regressed in this matrix. It cost 44 additional queries and 44 additional moves across all windows (225,674 to 225,762 requests).

In the original 1,680-run matrix, reversal and settling times were unchanged and requests increased from 251,449 to 251,601. Four fast-window runs had a longer maximum interval between simulated window-list changes, by at most 0.3 ms. The 1,152 changing-cost runs matched exactly. These measurements use the simulated clock and app responses.
