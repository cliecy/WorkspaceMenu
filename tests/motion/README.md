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

Comparison against `118806f5`, same simulated Mac and toolchain as above. Run `swift test --scratch-path build/swiftpm-test --filter 'RowPaceTest|AppWriterTest'` for the regression checks, or set `WM_ROW_PACE=2` for the per-refresh tables. A flag query and a position request each take the configured app cost with ±10% jitter, then visibility takes 2 ms. The new path advances a real layout on input when a visible column has three recent replies each taking at least half a frame and reports arrive no faster than roughly one per refresh. The next refresh handles any remaining changes. The flag still gets checked for every write.

At 120 Hz on the original 300 ms quick track with 5 ms apps, the first two windows each stood still on 8 due refreshes instead of 9. The union across all visible windows remained 16/32. Matching each changed position to the latest input within half a point, p95 age fell from 24.19 ms for both windows to 19.65 and 21.26 ms. Both first moved at 40.30 ms and the longest gap between changes stayed at 16.67 ms. During the drag there were 75 position requests in both runs and 76 → 78 queries. Focus reached window 2 at 65.29 → 56.96 ms after release. Its final shift was −960 points at 98.62 → 106.95 ms.

For a 24 point step every 8 ms reversing at 240 ms, the first returning report to first returning movement took 17.29 / 25.63 → 17.29 / 17.29 ms. With one 15 or 40 ms app beside 1 ms apps, its reversal took 50.62 → 42.28 and 108.93 → 100.60 ms respectively. The 40 ms window still needs two serial requests. Its longest gap in that run increased from 83.33 to 91.66 ms.

Across four starting phases (0, 2, 4, 6 ms), mean per-window p95 age on the 120 Hz 5 ms quick track fell from 23.64 to 21.26 ms and mean absolute position error from 48.32 to 37.82 points. On the same track with all windows in one app p95 age fell from 23.94 to 19.64 ms. The 1 ms and 60 Hz quick runs retained their original pacing. Across 192 runs (two rates, four cost profiles, four phases, quick, sharp turn, cancel, replacement, Soft without pictures and same app), including 700 ms of settling, queries rose from 18,199 to 18,293 and positions from 15,651 to 15,747. These counts and timings describe the simulation only.
