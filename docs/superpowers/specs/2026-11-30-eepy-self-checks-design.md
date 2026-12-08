# eepy self-checks: design

Date: 2026-11-30
Status: approved by the owner on 2026-11-30; built on branch `eepy-self-checks`

## Intent

macOS and Claude Code update themselves, and an update can quietly change something eepy depends on. macOS 27 moved the battery temperature in `ioreg`: from 20 to 23 Nov 2026 eepy refused to hold 68 times, and the only sign was a yellow `● PAUSED` line with `FAILURE battery temperature unreadable` in the panel, easy to read past. On 2026-11-30 the on-device checks were run by hand (see the verify list in `2026-10-20-eepy-design.md`).

The owner wants eepy to run those checks itself, all the time, and to make a failed check impossible to miss in its terminal panel.

## Goals

- eepy runs the checks itself. The owner does nothing.
- A failed check shows as a red block at the top of the panel until the check passes again.
- A failure that makes holding unsafe stops eepy holding. The main spec's rule applies: any doubt ends in sleep.
- The record survives restarts, so the block can say since when, and on which macOS version it was first seen.

## Non-goals

- No macOS notifications and no output from the hook into Claude Code. The owner chose the panel only. The hook still never prints and always returns 0.
- No tracking of Claude Code or macOS versions. The checks run all the time instead.
- No watchdog drill (eepy playing dead to test the watchdog). The owner dropped it: the start check that the watchdog ran in the last 2.5 minutes, and the sudo rule the watchdog shares with eepy's own holds and releases, already cover most of it.
- No checks for Esc or permission prompts: both need a person typing. Esc is a documented known limit (verify item 6).
- No change to the watchdog job. It calls the shared `release()`, so check 2 covers its `sleepnow` too.
- No new command.

## Anti-goals (failure even if it "works")

- A false failure blocks holding and never clears.
- The checks slow the 30 s loop noticeably. `pmset -g log` takes about 1.2 s, so it runs only when a `sleepnow` is waiting to be verified.
- The hook prints something or exits non-zero.
- More code, files or moving parts than the checks need.

## Facts

Checked on the owner's Mac on 2026-11-30 (macOS 27.0.1, Claude Code 2.1.332).

- `sw_vers -productVersion` prints `27.0.1` in about 10 ms.
- `pmset -g log` prints about 16,000 lines in 1.2 s and keeps about a week (oldest entry 2026-11-23). A sleep looks like `2026-11-26 11:23:20 +0100 Sleep  Entering Sleep state due to 'Software Sleep pid=81251':...`. The owner's three latest `sleepnow (unattended)` lines (25 and 26 Nov) were each followed by such a line within 5 s.
- `ioreg -lrn AppleSmartBattery` has the battery's lifetime range in the same `BatteryData` line as the live `Temperature` on macOS 27: `"MinimumTemperature"=10` and `"MaximumTemperature"=40`, in whole °C. The live `Temperature` is in hundredths of °C (verify item 9).
- `trigger()` already returns `FAILURE ...` reasons for unreadable sensors, and eepy then won't hold. The panel shows the reason on a yellow `PAUSED` line. `show()` hides `holding:`, `not holding:`, `safety:` and `hook ...` log lines from the panel, so `hook <id>: no claude process found` never shows there today.
- `release()` calls `sleepnow` whenever the Mac is unattended (lid closed, no monitor), and logs `sleepnow (unattended)` or `FAILURE sleepnow failed`. With no active sessions, eepy releases and keeps running; when it stops for a trigger or the time limit, it releases and exits. The watchdog calls the same `release()`.
- `hold()` and `release()` log `FAILURE hold failed` and `FAILURE release failed` when `SleepDisabled` doesn't read back as expected (now after up to 5 reads). A failed release is retried at every check (test `uc27`). These lines reach only the log.
- The hook already logs `hook <id>: no claude process found, ignored` and `FAILURE hook <id>: Stop without task info`.
- Of the owner's 183 Claude Code sessions on record, 173 came from the terminal (`entrypoint` `cli`), 9 from scripts (`sdk-cli`, `sdk-ts`) and 1 from the Claude desktop app, on 2026-07-13, before eepy existed.

## Approaches

1. **Checks inside eepy (chosen).** They run next to the existing safety checks every 30 s. Failures are kept in small files under `~/.eepy/`.
2. **A separate `eepy check` command** that the panel tells the owner to run after an update. Rejected: the owner wants eepy to do the checks, not to be reminded.
3. **Checks in the watchdog job,** so they run every minute even when eepy isn't running. Rejected: the watchdog is the safety net for a crashed eepy and must stay as small as it is, and its results would still only show in the panel.

## Design

### Failure records

- One file per failing check in `~/.eepy/checks/`, named after the check. It holds: first seen (epoch), last seen (epoch), the macOS version (`sw_vers -productVersion`) when first seen, and a one-line detail. Written with temp file + `mv`, like the session files.
- When a check first fails, eepy (or the hook) logs `CHECK FAILED: <check>: <detail>`. When it passes again, the file is deleted and eepy logs `check passed: <check>`.
- `eepy uninstall` removes them with the rest of `~/.eepy`.

### The checks

1. **Sensors.**
   - Every `FAILURE` reason from `trigger()` (an unreadable sensor) is recorded as a failed check. eepy already won't hold in that case; nothing else changes.
   - New: the battery temperature must lie within the battery's lifetime range, with a 5°C margin: `MinimumTemperature - 5` to `MaximumTemperature + 5`. Outside it, `trigger()` returns a `FAILURE` reason (for example `FAILURE battery temp 3.1°C outside lifetime range 10 to 40°C`, short enough for the 65-column panel), checked before the heat and battery triggers. eepy won't hold.
   - If the lifetime values can't be read, or can't belong to a real battery (outside -20 to 80°C, or the minimum not below the maximum), the range part is skipped, not failed.
   - The check passes again once a check finds no `FAILURE` reason.
   - The lid state and monitor count get their own record, `lid` (`lid state unreadable`, `monitor count unreadable`). eepy already treats an unreadable value as lid closed with no monitor, so any doubt still ends in sleep; the record makes it visible. It clears at the next check that reads both.
2. **`sleepnow` really slept the Mac.**
   - After each `sleepnow` that `release()` logs as `sleepnow (unattended)`, it writes the time to `~/.eepy/sleepnow-pending`. Because this lives in `release()`, a `sleepnow` from the watchdog is verified too, at eepy's next check or start.
   - On a later check (or the next start, if eepy exited), once that time is more than 60 s old, eepy reads `pmset -g log` once and looks for a `Sleep` / `Entering Sleep state` line within 60 s after it.
   - Found: delete the pending file, and the check passes. Not found: a failed check (`sleepnow at 11:23:15 did not sleep the Mac`).
   - eepy keeps holding as usual either way: sleep is already re-enabled at that point, so macOS's own heat and low-battery sleep still work.
   - A pending time older than the oldest `pmset -g log` entry is dropped with no verdict.
3. **Claude Code hooks.**
   - When the hook logs `no claude process found` or `Stop without task info`, it also records the failed check (`process name` or `hook fields`). It never prints and always returns 0.
   - eepy keeps working, and those sessions just aren't counted (as today).
   - The check passes 24 h after it was last seen.
   - This changes main-spec use case 35 (Claude desktop app sessions): a desktop session with no `claude` process above the hook now also shows as a failed check.
4. **Power commands.**
   - Each `FAILURE hold failed`, `FAILURE release failed`, `FAILURE sleepnow failed` and `FAILURE lock: pmset displaysleepnow failed` is also recorded as a failed check, one record per command (`hold`, `release`, `sleepnow`, `lock`). A failed `lock` means a held Mac with its lid closed was not locked.
   - eepy's behaviour doesn't change: a failed hold means no hold, a failed release is retried at every check, and `sleepnow` is tried again at the next release.
   - Each record clears when that command next succeeds.
   - This is the check an update to `sudo` or `pmset` would trip, and a failed release is the most dangerous failure eepy has: the Mac can't sleep.

### Red block in the panel

Shown at the very top, above the kitty, in red, while any record exists in `~/.eepy/checks/`:

```
 ▲ CHECK FAILED since 20 Nov 12:59, first seen on macOS 27.0
   battery temperature: unreadable
   not keeping the Mac awake until this passes
```

- The last line says what eepy is doing: `not keeping the Mac awake until this passes` for check 1, `still keeping the Mac awake; see ~/Library/Logs/eepy.log` for checks 2 and 3, `lid` and `lock`, and `retrying; see ~/Library/Logs/eepy.log` for `hold`, `release` and `sleepnow`.
- Each line is cut to the panel's 65 columns with `…`, since a longer line wraps and breaks the redraw. The block is rebuilt on every redraw, so it also shows while eepy is stopping.
- In plain mode (not a terminal), the `CHECK FAILED` and `check passed` log lines are the output.

### Tests

`test.zsh` gets stubs for `sw_vers` and `pmset -g log`, and covers:

- each check failing, being recorded, and clearing
- the temperature range, including lifetime values that can't be read
- a pending `sleepnow` verified, failed, and dropped when older than the log, including one written by the watchdog's release
- the hook recording a check without printing anything
- failed hold, release and `sleepnow` commands recorded, and each cleared by the next success
- the red block in the panel

### Main spec updates

`2026-10-20-eepy-design.md` changes with the code: use case 35 (desktop sessions now show as a failed check), and the Logging section gets the `CHECK FAILED` and `check passed` lines.

## Decided by the owner (2026-11-30)

- eepy does the checks itself, not a reminder to do them.
- Failures show only in the eepy panel, made louder with a red block at the top: no notifications, nothing in Claude Code.
- The checks and what each does when it fails, no Claude Code version tracking, and Esc and permission prompts left out (proposal accepted).
- No watchdog drill.
- Built inside eepy, not as a separate command or in the watchdog job.

## Calls made by Claude (please check)

1. A 5°C margin on the battery's lifetime range, and skipping the range part when the lifetime values can't be read, so a moved key can't cause a false failure.
2. `sleepnow` verification: a 60 s window, run only when a `sleepnow` is pending.
3. Every `no claude process found` counts as a failed check, because the desktop app was used once, months before eepy existed. The one TypeScript Agent SDK session on record (15 Sep) also predates eepy, and `claude -p` script sessions since then were tracked normally.
4. Failed power commands (check 4) are added to what the conversation agreed, as a red-block check that doesn't change eepy's behaviour.
5. After the final review, with the owner's "make the most sensible decisions": an unreadable lid or monitor count (`lid`) and a failed screen lock (`lock`) are recorded too. Both are the same kind of silent breakage as the battery temperature in 2026-11; neither changes eepy's behaviour.

## Left to the builder

- File formats, function names and the exact wording of log lines.
- Parsing and comparing `pmset -g log` times.
- The red block's layout when several checks fail.
- Whether `trigger()` takes the check state as an argument or reads a variable.
