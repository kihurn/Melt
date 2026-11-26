# Melt release verification

Melt 0.1.0 targets macOS 26. The test machine was an 8 GB MacBook Neo (Mac17,5, Apple A18 Pro) running macOS 26.7.1. Measurements use the ad-hoc-signed arm64 Release bundle built with the installed Swift 6.3.3 Command Line Tools.

## Functional checks

- The native app launched with Overview and showed real battery and memory pressure readings.
- Cleanup → Running apps listed live estimates. A process Melt could not read showed “Footprint unavailable” and its quit action was disabled.
- Melt requested a normal quit of TextEdit with a disposable document. TextEdit presented its save panel. Cancel preserved the document and editor. The late-save path exposed a status bug, which was fixed and covered by a regression test.
- On the final build, Quiet Work Session showed a wall-clock end time, and Check Now still completed during Quiet. The red close button left the process running. Reopening through macOS exposed the same session and Settings navigation. Command-Q ended the process.
- Twelve SwiftPM tests cover foreground history, the 45-minute boundary, protected work, exclusion and snooze precedence, sustained pressure, battery episode coalescing and fresh rearming, helper ownership, PID reuse, two CPU intervals, and quit validation.
- The deterministic pressure replay starts with 30 minutes of healthy idle and schedules zero scans. It then verifies one confirmed investigation for a sustained pressure episode, blocks duplicate confirmation, and cancels when pressure returns to normal or a Quiet Work Session starts.
- The bundle passed strict ad-hoc signature verification. It links system libraries only.

## Measurement method

The final benchmark used AC power, with 31 samples per interval and no sampling gaps. The baseline ran with Melt stopped. The second interval used the same Mac and Release bundle with its window controller loaded and window closed via `--measure-closed-window`. Temporary `caffeinate -dis` assertions kept the display and system awake. The second interval began after a 75-second startup settle. The desktop's normal background workload continued. Whole-system CPU varied between intervals, so the results characterize Melt's process cost and do not estimate energy savings.

At roughly one-minute intervals, `top` captured system CPU state and `pmset` captured power state. A PID-filtered `proc_pid_rusage` probe measured physical footprint, cumulative user and system CPU, and package-idle and interrupt wakeups. Average CPU is the increase in cumulative CPU time divided by elapsed time, as a share of one core. The test also captured PID-filtered `nettop` samples and read the local log for process scans and unsolicited suggestion badges.

## AC trial results

Local times on 19 November 2026.

| Metric | Melt stopped | Melt running, window closed |
| --- | --- | --- |
| Sample window | 18:36:21–19:06:57 | 19:08:14–19:39:01 |
| Samples on AC | 31 of 31 | 31 of 31 |
| System CPU idle range | 1.9–52.6% | 0.6–33.1% |
| Physical footprint | — | **17.15–17.25 MB** |
| Average process CPU | — | **0.00062% of one core** |
| Package-idle wakeups | — | 0 |
| Interrupt wakeups | — | 227, about 7.4/min |
| Process scans during interval | 0 | **0** |
| Unsolicited suggestions during interval | 0 | 0 |
| Observed process network traffic | — | **0 bytes in or out** |

The closed-window session recorded one scan outside the measured interval, 34 power events across startup and measurement, and no unsolicited suggestions. The PID-filtered network log had 31 sample headers and no process or socket rows. A normal quit completed and a PID check found no Melt process afterward.

## On-battery observation

The earlier battery baseline lasted 30 minutes. The Mac slept during the corresponding Melt run, so the run was excluded from the continuous comparison. For the first uninterrupted 16 minutes and 19 seconds with Melt running, physical footprint was 18.24–19.56 MB and average process CPU was 0.00204% of one core. During that interval Melt performed one fast-discharge investigation with three scans around ten seconds apart. No unsolicited suggestion was recorded. Real power notifications were frequent enough to exercise that investigation on this Mac. The process also scanned once after a later wake.

## Review and remaining checks

An independent review found an activation-event race, missed qualifying battery windows, premature battery rearming, stale trend availability and a lingering menu bar badge. The fixes and regression cases are included. The live TextEdit save test also surfaced the late-quit acknowledgement issue.

App close, Settings reopening, a native Window menu restore and process exit were exercised. Direct Dock and status-item clicks and visual removal of the menu bar item were not independently verified. The fixed late-exit status is covered by the test suite.

## Current limits

Build detection depends on identifiable subprocesses in readable process trees. Playback, calls, and app-specific idle signals currently lack dedicated integrations. An app with unknown work status requires explicit opt-in before it can appear in Suggested. Security app detection uses known bundle IDs and protects built-in system apps by default. Battery trend detection depends on notification cadence and stays unavailable when readings are too sparse. Home AI requires the gateway contract and is a separate milestone.
