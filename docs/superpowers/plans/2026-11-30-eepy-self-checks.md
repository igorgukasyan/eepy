# eepy self-checks Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** eepy runs four self-checks all the time and shows any failure as a red block at the top of its panel until it passes again.

**Architecture:** Everything lives in the single zsh script `eepy`, next to the existing 30 s check (`check_once`). Each failing check is one small file in `~/.eepy/checks/`, written by eepy or by the hook; the panel reads those files. The tests live in `test.zsh` and run eepy's functions against stubs.

**Tech Stack:** zsh 5.9 (macOS `/bin/zsh`), `zsh/datetime` (`strftime`, already loaded), `ioreg`, `pmset`, `sw_vers`.

**Spec:** `docs/superpowers/specs/2026-11-30-eepy-self-checks-design.md`

## Global Constraints

- The hook never prints and always returns 0 (`hook()` already wraps `hook_run` with `>/dev/null 2>&1; return 0`; keep it that way).
- Records: one file per failing check in `$EEPY_HOME/checks/<name>`, written with temp file + `mv`. Four lines: first seen (epoch), last seen (epoch), macOS version (`sw_vers -productVersion`) when first seen, one-line detail.
- Record names (decided here): `sensors` (check 1), `slept` (check 2), `process-name` and `hook-fields` (check 3), `hold`, `release` and `sleepnow` (check 4).
- Log lines: `CHECK FAILED: <name>: <detail>` when a record is created, `check passed: <name>` when one is removed.
- Battery range: `MinimumTemperature - 5` to `MaximumTemperature + 5` (whole °C); skipped, not failed, when unreadable.
- `sleepnow` check: a 60 s window; `pmset -g log` is read only when a pending `sleepnow` is more than 60 s old.
- `process-name` and `hook-fields` clear 24 h (86400 s) after last seen.
- Red block last lines, exact copy: `not keeping the Mac awake until this passes` (sensors); `still keeping the Mac awake; see ~/Library/Logs/eepy.log` (slept, process-name, hook-fields); `retrying; see ~/Library/Logs/eepy.log` (hold, release, sleepnow).
- No new command, no notifications, no output into Claude Code, no change to `watchdog()` or its plist.
- Docs: British English, no em dashes.
- Run tests with `zsh test.zsh` (all groups) or `zsh test.zsh t_group ...`; a passing run prints `ok`. Tests must never reach real `sudo` or `pmset`.

## Review Focus

1. A sensor that fails once in a while: the red block appears and clears each time, logging `CHECK FAILED` once per appearance, never piling up records. Test in Task 1 (`flap`).
2. `pmset -g log` empty or in a new format after a macOS update: check 2 must say it could not verify, not pass silently or re-read the 1.2 s log every 30 s. Test in Task 4 (`log-unreadable`).
3. Several checks failing at once: one block per record, and the panel's redraw height counts them all, so no stale lines are left. Test in Task 1 (`two-records`).
4. A damaged record file (empty or half-written by something else): the panel still draws, and the next failure rewrites it as new. Test in Task 1 (`empty-record`).
5. A battery whose lifetime minimum is below zero (`"MinimumTemperature"=-3`): parsed as a number, not as unreadable. Test in Task 2 (`negative-minimum`).

---

### Task 1: Failure records and the red block

**Files:**
- Modify: `eepy` (new functions after `log()`, around line 216; `panel()` line 268; `show()` line 315; globals line 94)
- Modify: `test.zsh` (`define_stubs`: add `sw_vers`; new group `t_checks`)
- Modify: `docs/superpowers/specs/2026-10-20-eepy-design.md` (Logging section, line 225)

**Interfaces:**
- Produces:
  - `read_macos` prints `sw_vers -productVersion`, or `?` when unreadable.
  - `check_fail <name> <detail>` creates or updates `$EEPY_HOME/checks/<name>`. If the record exists and its line 1 is a number, it keeps lines 1 and 3. Otherwise it treats the record as new: line 1 = `$(now)`, line 3 = `$(read_macos)`, and logs `CHECK FAILED: <name>: <detail>`. Always sets line 2 = `$(now)` and line 4 = detail. Returns 0.
  - `check_pass <name>`: if the record exists, removes it and logs `check passed: <name>`. Returns 0.
  - `checks_block` sets the global array `CHECKS` to 3 display lines per record (records in name order), each wrapped in `\e[31m` … `\e[0m`:
    - line 1: ` ▲ CHECK FAILED since <first seen as "%d %b %H:%M", day without a leading zero, or ? if line 1 isn't a number>, first seen on macOS <line 3>`
    - line 2: `   <line 4>`
    - line 3: `   <last line for that name, per Global Constraints>`
  - Global `CHECKS=()` (next to `KLINES=()`).

- [ ] **Step 1: Write the failing tests** (new group `t_checks`; add `sw_vers() { print -r -- "${MACOS-27.0.1}" }` to `define_stubs`)

```zsh
t_checks() {
  local d=$EEPY_HOME/checks
  NOW=1000; check_fail sensors "battery temperature unreadable"
  is "$(<$d/sensors)" $'1000\n1000\n27.0.1\nbattery temperature unreadable' record-written
  is "$(grep -c 'CHECK FAILED: sensors: battery temperature unreadable' $EEPY_LOG)" 1 logged-once
  NOW=1030; MACOS=28.0; check_fail sensors "battery temperature unreadable"
  is "$(<$d/sensors)" $'1000\n1030\n27.0.1\nbattery temperature unreadable' keeps-first-seen-and-version
  is "$(grep -c 'CHECK FAILED' $EEPY_LOG)" 1 not-logged-again
  check_pass sensors; [[ -e $d/sensors ]] && is present removed passes
  grep -qx '.* check passed: sensors' $EEPY_LOG || is missing logged pass-logged
  check_pass sensors; is "$(grep -c 'check passed' $EEPY_LOG)" 1 pass-without-record-is-silent
  check_fail sensors x; is "$(grep -c 'CHECK FAILED: sensors' $EEPY_LOG)" 2 flap
  MACOS=27.0.1; NOW=1000; check_fail sensors "battery temperature unreadable"; checks_block
  is $#CHECKS 3 three-lines
  [[ $CHECKS[1] == $'\e[31m ▲ CHECK FAILED since '*', first seen on macOS 28.0\e[0m' ]] || is "$CHECKS[1]" header block-header
  is "$CHECKS[3]" $'\e[31m   not keeping the Mac awake until this passes\e[0m' block-doing
  check_fail release "release failed: read back Yes"; checks_block; is $#CHECKS 6 two-records
  is "$CHECKS[3]" $'\e[31m   retrying; see ~/Library/Logs/eepy.log\e[0m' release-doing
  SHOW=panel KLINES=() PANEL=(a b); show >/dev/null; is $PANEL_H 8 height-counts-block
  : > $d/sensors; checks_block; [[ $CHECKS[4] == *'since ?'* ]] || is "$CHECKS[4]" 'since ?' empty-record
  check_fail sensors y; is "$(head -1 $d/sensors)" $NOW empty-record-rewritten
}
```

(`flap` passes in Step 4 because `check_pass` removed the record, so the next `check_fail` creates it again. The record order is `release`, then `sensors`.)

- [ ] **Step 2: Run them to verify they fail**

Run: `zsh test.zsh t_checks`
Expected: FAIL (`check_fail` not found).

- [ ] **Step 3: Implement `read_macos`, `check_fail`, `check_pass` and `checks_block` in `eepy`, call `checks_block` at the end of `panel()`, and in `show()` print `CHECKS` above `KLINES` with `PANEL_H` counting them**

Write records with a temp file in `$EEPY_HOME/checks/` and `mv -f`, the way `hook_run` writes session files. `mkdir -p` the directory first.

- [ ] **Step 4: Run them to verify they pass**

Run: `zsh test.zsh t_checks t_panel`
Expected: `ok`

- [ ] **Step 5: Add to the main spec's Logging section** a bullet: `**Self-checks:** \`CHECK FAILED: <check>: <detail>\` when a self-check first fails and \`check passed: <check>\` when it passes again (see \`2026-11-30-eepy-self-checks-design.md\`). While any check fails, a red block sits at the top of the panel.`

- [ ] **Step 6: Run the full suite and commit**

Run: `zsh test.zsh` → `ok`

```bash
git add eepy test.zsh docs/superpowers/specs/2026-10-20-eepy-design.md
git commit -m "eepy: self-check records and the red block in the panel"
```

### Task 2: Check 1, sensors and the battery's lifetime range

**Files:**
- Modify: `eepy` (`read_temp_range` after `read_temp`, line 138; `trigger()` line 155; `check_once()` around lines 712 and 720)
- Modify: `test.zsh` (`t_readers`, `t_trigger`, new group `t_sensor_check`)

**Interfaces:**
- Consumes: `check_fail`, `check_pass` (Task 1).
- Produces:
  - `read_temp_range` prints `<min> <max>` from the first `"MinimumTemperature"=<n>` and `"MaximumTemperature"=<n>` in `ioreg -lrn AppleSmartBattery` (whole °C; min may be negative), or `? ?` if either is missing.
  - `trigger <th> <temp> <pct> <src> <lpm> [<tmin> <tmax>]`: `tmin` and `tmax` default to `?`. The new range rule comes after the existing `FAILURE` rules and before `TRIGGER heat`.

- [ ] **Step 1: Write the failing tests**

In `t_readers`:

```zsh
  BATT_OUT='  "BatteryData" = {"MaximumTemperature"=40,"MinimumTemperature"=10,"Temperature"=3080}'
  is "$(read_temp_range)" "10 40" lifetime-range
  BATT_OUT='  "BatteryData" = {"MaximumTemperature"=40,"MinimumTemperature"=-3}'; is "$(read_temp_range)" "-3 40" negative-minimum
  BATT_OUT='  "Temperature" = 3038'; is "$(read_temp_range)" "? ?" range-missing
```

In `t_trigger`:

```zsh
  is "$(trigger 0 310 57 battery 0 10 40)"  "FAILURE battery temperature 3.1°C is outside the battery's lifetime range 10 to 40°C" range-low
  is "$(trigger 0 4600 57 battery 0 10 40)" "FAILURE battery temperature 46.0°C is outside the battery's lifetime range 10 to 40°C" range-high
  is "$(trigger 0 500 57 battery 0 10 40)"  "" range-edge-inside
  is "$(trigger 1 4500 57 battery 0 10 40)" "TRIGGER battery temperature 45.00°C (limit 40.00°C)" range-then-heat
  is "$(trigger 0 310 57 battery 0 '?' '?')" "" range-unreadable-skipped
  is "$(trigger '?' 310 57 battery 0 10 40)" "FAILURE thermal pressure unreadable" unreadable-first
```

New group:

```zsh
t_sensor_check() { loop_reset; lid No; NOW=1000; sess working
  BATT_OUT=$'  "Temperature" = 310\n  "BatteryData" = {"MaximumTemperature"=40,"MinimumTemperature"=10}'
  check_once; is $HOLDING 0 out-of-range-no-hold
  is "$(sed -n 4p $EEPY_HOME/checks/sensors)" "battery temperature 3.1°C is outside the battery's lifetime range 10 to 40°C" recorded
  BATT_OUT='  "Temperature" = 3038'; NOW=1030; check_once
  [[ -e $EEPY_HOME/checks/sensors ]] && is present removed cleared
  is $HOLDING 1 holds-again
  OS_OUT=''; NOW=1060; check_once; is "$(sed -n 4p $EEPY_HOME/checks/sensors)" "thermal pressure unreadable" unreadable-recorded
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `zsh test.zsh t_readers t_trigger t_sensor_check`
Expected: FAIL (`read_temp_range` not found; range cases return "").

- [ ] **Step 3: Implement `read_temp_range` and the `trigger` range rule; in `check_once` read the range, pass it to `trigger`, then `check_fail sensors "${reason#FAILURE }"` when `reason` starts with `FAILURE`, else `check_pass sensors`**

Format the temperature in the reason as `$((temp / 100)).$((temp % 100 / 10))`, the way `check_once` builds `tc`.

- [ ] **Step 4: Run them to verify they pass**

Run: `zsh test.zsh t_readers t_trigger t_sensor_check` → `ok`

- [ ] **Step 5: Run the full suite and commit**

Run: `zsh test.zsh` → `ok`

```bash
git add eepy test.zsh
git commit -m "eepy: check sensors and the battery's lifetime temperature range"
```

### Task 3: Check 4, power commands

**Files:**
- Modify: `eepy` (`hold()` line 462, `release()` line 476)
- Modify: `test.zsh` (`sudo` stub in `define_stubs`; new group `t_power_check`)

**Interfaces:**
- Consumes: `check_fail`, `check_pass` (Task 1).
- Produces: `hold()` and `release()` keep their behaviour and return values, and also record or clear `hold`, `release` and `sleepnow`. Details: `hold failed: read back <value>[, <sudo error>]`, `release failed: read back <value>[, <sudo error>]`, `sleepnow failed: <sudo error or "no error text">`, matching the existing log text after `FAILURE `.

- [ ] **Step 1: Write the failing tests** (in the `sudo` stub, after it records `CALLS`, add `[[ "$*" == *sleepnow* && -n $SLEEPNOW_RC ]] && return $SLEEPNOW_RC`)

```zsh
t_power_check() { loop_reset; local d=$EEPY_HOME/checks
  held Yes; SUDO_RC=1; release; [[ -e $d/release ]] || is missing recorded release-recorded
  SUDO_RC=0; release; [[ -e $d/release ]] && is present removed release-cleared
  held No; SUDO_RC=1; hold; is "$(sed -n 4p $d/hold)" "hold failed: read back No, sudo: stub error" hold-recorded
  SUDO_RC=0; hold; [[ -e $d/hold ]] && is present removed hold-cleared
  lid Yes; SLEEPNOW_RC=1; release; [[ -e $d/sleepnow ]] || is missing recorded sleepnow-recorded
  [[ -e $d/release ]] && is present absent release-ok-while-sleepnow-fails
  SLEEPNOW_RC=; release; [[ -e $d/sleepnow ]] && is present removed sleepnow-cleared
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `zsh test.zsh t_power_check` → FAIL (`release-recorded`).

- [ ] **Step 3: Add `check_fail`/`check_pass` calls next to the existing `FAILURE hold failed`, `FAILURE release failed`, `FAILURE sleepnow failed`, `hold:`, `release:` and `sleepnow (unattended)` log lines**

- [ ] **Step 4: Run to verify it passes**

Run: `zsh test.zsh t_power_check t_hold_release t_late_read_back` → `ok`

- [ ] **Step 5: Run the full suite and commit**

Run: `zsh test.zsh` → `ok`

```bash
git add eepy test.zsh
git commit -m "eepy: show failed hold, release and sleepnow commands as checks"
```

### Task 4: Check 2, `sleepnow` really slept the Mac

**Files:**
- Modify: `eepy` (`release()`; new `sleepnow_verify` after `release()`; `check_once()` after `scan_sessions $t`)
- Modify: `test.zsh` (`pmset` stub; new group `t_slept`)

**Interfaces:**
- Consumes: `check_fail`, `check_pass` (Task 1); the `sleepnow` branch of `release()` (Task 3).
- Produces:
  - `release()` takes `$(now)` just before `sudo -n /usr/bin/pmset sleepnow`. When that succeeds, it writes that epoch to `$EEPY_HOME/sleepnow-pending`.
  - `sleepnow_verify <now>`, called from `check_once`. It does nothing unless the pending file holds an epoch `p` with `now - p > 60`. Then it reads `pmset -g log` once and removes the pending file, with these outcomes:
    - no line starting with a date: `check_fail slept "could not read pmset -g log to verify sleepnow at <%H:%M:%S of p>"`
    - `p` before the oldest dated line: no verdict
    - a line containing `Entering Sleep state` dated from `p` to `p + 60`: `check_pass slept`
    - otherwise: `check_fail slept "sleepnow at <%H:%M:%S of p> did not sleep the Mac"`

  Compare times as strings: the first 19 characters of each `pmset -g log` line (`YYYY-MM-DD HH:MM:SS`, local time) against `strftime '%Y-%m-%d %H:%M:%S'` of `p` and `p + 60`. This takes one `awk` pass, with no `date` call per line.

- [ ] **Step 1: Write the failing tests** (the `pmset` stub: `[[ "$*" == "-g log" ]] && { CALLS+=("pmset -g log"); print -r -- "$PMSET_LOG" }`)

```zsh
t_slept() { loop_reset; local p=$EEPY_HOME/sleepnow-pending
  l() { print -r -- "$(strftime '%Y-%m-%d %H:%M:%S' $1) +0100 $2" }
  NOW=1000; lid Yes; held Yes; release; is "$(<$p)" 1000 pending-written
  CALLS=(); sleepnow_verify 1060; [[ -e $p ]] || is gone kept too-soon
  (( ${CALLS[(I)pmset -g log]} )) && is read "not read" log-not-read-too-soon
  PMSET_LOG="$(l 500 'Wake  Wake from Deep Idle')"$'\n'"$(l 1005 "Sleep  Entering Sleep state due to 'Software Sleep pid=1'")"
  sleepnow_verify 1100; [[ -e $p ]] && is present removed verified-pending-removed
  [[ -e $EEPY_HOME/checks/slept ]] && is present absent verified-no-record
  print 2000 > $p; PMSET_LOG="$(l 500 'Wake  Wake from Deep Idle')"$'\n'"$(l 2070 "Sleep  Entering Sleep state due to 'Idle Sleep'")"
  sleepnow_verify 2100; is "$(sed -n 4p $EEPY_HOME/checks/slept)" "sleepnow at $(strftime %H:%M:%S 2000) did not sleep the Mac" not-slept
  print 400 > $p; sleepnow_verify 2200; [[ -e $p ]] && is present removed too-old-dropped
  is "$(sed -n 4p $EEPY_HOME/checks/slept)" "sleepnow at $(strftime %H:%M:%S 2000) did not sleep the Mac" too-old-no-verdict
  print 3000 > $p; PMSET_LOG="$(l 2995 'Wake  Wake')"$'\n'"$(l 3004 "Sleep  Entering Sleep state due to 'Software Sleep pid=2'")"
  sleepnow_verify 3100; [[ -e $EEPY_HOME/checks/slept ]] && is present removed next-good-sleepnow-clears
  print 4000 > $p; PMSET_LOG='garbage'; sleepnow_verify 4100
  [[ "$(sed -n 4p $EEPY_HOME/checks/slept)" == 'could not read pmset -g log'* ]] || is missing recorded log-unreadable
  [[ -e $p ]] && is present removed log-unreadable-not-reread
  print 5000 > $p; PMSET_LOG="$(l 4000 x)"$'\n'"$(l 5010 "Sleep  Entering Sleep state due to 'Software Sleep pid=3'")"
  NOW=5100; check_once; [[ -e $p ]] && is present removed check-once-verifies
  rm -f $p; NOW=$EPOCHSECONDS; touch -t $(date -r $((NOW - 100)) +%Y%m%d%H%M.%S) $EEPY_HOME/heartbeat
  held Yes; lid Yes; watchdog; [[ -e $p ]] || is missing written watchdog-sleepnow-pending
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `zsh test.zsh t_slept` → FAIL (`pending-written`).

- [ ] **Step 3: Implement the pending write in `release()`, `sleepnow_verify`, and the call in `check_once`**

- [ ] **Step 4: Run to verify it passes**

Run: `zsh test.zsh t_slept t_hold_release t_watchdog` → `ok`

- [ ] **Step 5: Run the full suite and commit**

Run: `zsh test.zsh` → `ok`

```bash
git add eepy test.zsh
git commit -m "eepy: check that each sleepnow really slept the Mac"
```

### Task 5: Check 3, Claude Code hooks

**Files:**
- Modify: `eepy` (`hook_run()` lines 399 and 407; new `checks_expire` after `check_pass`; `check_once()` after `scan_sessions $t`)
- Modify: `test.zsh` (new group `t_hook_check`)
- Modify: `docs/superpowers/specs/2026-10-20-eepy-design.md` (use case 35, line 191)

**Interfaces:**
- Consumes: `check_fail`, `check_pass` (Task 1).
- Produces:
  - `hook_run` calls `check_fail process-name "session <id8>: no claude process found"` and `check_fail hook-fields "session <id8>: Stop without task info"` next to the existing log lines.
  - `checks_expire <now>` calls `check_pass` on `process-name` and `hook-fields` when `now - <line 2> >= 86400`, and never touches other records. `check_once` calls it with `$t`.

- [ ] **Step 1: Write the failing tests**

```zsh
t_hook_check() { local d=$EEPY_HOME/checks out; NOW=1000
  claude_pid() { }
  out=$(print -r '{"hook_event_name":"UserPromptSubmit","session_id":"s2"}' | hook 2>&1); is "$out" "" still-silent
  is "$(sed -n 4p $d/process-name)" "session s2: no claude process found" process-name-recorded
  claude_pid() { print 4000 }; PS_LSTART=(4000 L1)
  print -r '{"hook_event_name":"Stop","session_id":"s1"}' | hook
  is "$(sed -n 4p $d/hook-fields)" "session s1: Stop without task info" hook-fields-recorded
  check_fail sensors x
  checks_expire 87399; [[ -e $d/process-name ]] || is gone kept not-yet-a-day
  checks_expire 87400; [[ -e $d/process-name || -e $d/hook-fields ]] && is present removed day-old-cleared
  [[ -e $d/sensors ]] || is gone kept other-records-untouched
  loop_reset; lid No; NOW=1000; check_fail hook-fields y; NOW=87400; check_once
  [[ -e $d/hook-fields ]] && is present removed check-once-expires
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `zsh test.zsh t_hook_check` → FAIL (`process-name-recorded`).

- [ ] **Step 3: Implement the two `check_fail` calls in `hook_run`, `checks_expire`, and the call in `check_once`**

- [ ] **Step 4: Run to verify it passes**

Run: `zsh test.zsh t_hook_check t_hook` → `ok`

- [ ] **Step 5: Update main-spec use case 35** to: `**Claude Desktop app sessions.** Tracked only if a process named \`claude\` is found above the hook. Otherwise the hook writes nothing to the session files and logs it, so those sessions never keep the Mac awake, and records the \`process-name\` self-check, which shows in the panel's red block for a day.`

- [ ] **Step 6: Run the full suite and commit**

Run: `zsh test.zsh` → `ok`

```bash
git add eepy test.zsh docs/superpowers/specs/2026-10-20-eepy-design.md
git commit -m "eepy: show Claude Code hook problems as checks"
```
