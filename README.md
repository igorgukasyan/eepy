# eepy

[![test](https://github.com/igorgukasyan/eepy/actions/workflows/test.yml/badge.svg)](https://github.com/igorgukasyan/eepy/actions/workflows/test.yml)

Keeps a MacBook awake with the lid closed while Claude Code is working, then lets it sleep. Close the lid, put it in your bag, and the sessions keep running until they finish.

A sleeping kitty in the terminal shows what it is doing.

<p align="center"><img src="art/panel.png" width="560" alt="eepy's terminal panel: a sleeping kitty, status, gauges and sessions"></p>

## How it works

macOS sleeps on lid close, and `caffeinate` cannot stop that on battery. eepy uses `pmset disablesleep 1` while any Claude Code session is busy (including background commands, sub-agents and loops), and switches it back off 2 minutes after work ends. If the lid is closed at that point, it sleeps the Mac with `pmset sleepnow`.

Its rule is "better asleep than damaged". It releases and sleeps the Mac when:

- the Mac gets hot (OS thermal pressure "serious" or worse)
- the battery reaches 40°C
- the battery drops to the floor (20% by default)
- a sensor can't be read
- optionally, the Mac goes on battery (`--unplug`) or into Low Power Mode (`--low-power`)

A watchdog job checks every minute and re-enables sleep if eepy has crashed, hung or been killed. Closing the lid while eepy holds also locks the screen.

## Install

Needs a MacBook on macOS 15 or later (for the built-in `jq`) and Claude Code. Setup asks for your password once.

```sh
curl -fsSL https://raw.githubusercontent.com/igorgukasyan/eepy/main/install.sh | zsh
```

This downloads eepy from GitHub's `main` branch and runs `eepy setup`. From a clone, `./eepy setup` does the same with your local copy. Setup adds:

- a copy of `eepy` and `kitty.txt` in `~/.eepy/`, which everything below runs, so moving or pulling the repo doesn't change the running version
- a sudoers rule that allows only the three `pmset` commands eepy needs (`/etc/sudoers.d/eepy`)
- the watchdog job (`/Library/LaunchDaemons/local.eepy.watchdog.plist`)
- the `eepy` command (`~/.local/bin/eepy`, a link to the copy)
- Claude Code hooks in `~/.claude/settings.json` (a backup is saved next to it)

Start a new Claude Code session afterwards so the hooks load. To update, stop eepy and run `eepy update`. `eepy uninstall` removes all of it.

On a company-managed Mac, ask IT first: security tools may flag a new sudoers rule or system background job.

## Use

```sh
eepy                  # hold while any Claude session is working, until you stop it
eepy 2h               # same, for 2 hours only
eepy --no-claude      # plain mode: hold until stopped, ignoring Claude
eepy --battery 10     # battery floor 10% instead of 20%
```

Stop it with Ctrl-C. `eepy --help` prints every option.

Pressing Esc in Claude Code tells eepy nothing, so that session counts as working for up to an hour. After an Esc, send any short message or `/exit` before closing the lid. Defaults and the kitty's thoughts are at the top of the `eepy` script.

The log is at `~/Library/Logs/eepy.log`. Every hold, release and sleep is written there with its reason.

eepy also checks itself all the time: its sensors, its power commands, that each sleep really happened and that Claude Code's hooks still reach it. If a macOS or Claude Code update breaks one of these, a red `CHECK FAILED` block sits at the top of the panel until it passes again.

## Development

```sh
zsh test.zsh          # self-check; stubs sudo and pmset, so it never touches the real power settings
python3 -I art/gen.py # regenerate kitty.txt from art/cat.png
```

Design and plan: `docs/superpowers/specs/2026-10-20-eepy-design.md`, `docs/superpowers/plans/2026-10-20-eepy.md`. Parked ideas: `docs/ideas.md`.

## Licence

MIT, see `LICENSE`.
