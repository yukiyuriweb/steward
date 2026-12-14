# Steward

A lightweight, native macOS app for looking after your Mac — no Electron. It starts with launchd: see every launch agent and daemon, when it runs next and what it last did, and start, stop, enable or edit your own.

- Lists the jobs in `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons` and Apple's own folders in `/System/Library`, with search
- Shows each job's state (running, waiting, failed last time, not loaded or disabled), its runs since loading and last exit code, its schedule in words — `StartCalendarInterval`, `StartInterval`, `RunAtLoad`, `KeepAlive`, `WatchPaths` and the rest — and the date of its next calendar run
- Run Now, Stop, Restart, Enable (load, now and at login) and Disable (unload, and keep it from loading at login) for agents in your session
- Edits your own agents' property lists as text, with XML highlighting; checks that the text is a valid property list before saving, and reloads a loaded job so the change takes effect. Binary property lists are shown and saved as XML
- Shows what each job is for from a `Description` string in its property list, in the list and in the job's overview, and finds jobs by it. launchd ignores keys it doesn't know, so the note lives in the file itself; you can write it for your own agents in the overview
- Follows the job's `StandardOutPath` and `StandardErrorPath` logs as they grow
- Finds jobs left behind by apps you removed — their program is gone, or none of their apps is installed — and moves them to the Trash, together with their helper tool in `/Library/PrivilegedHelperTools`. Daemons and agents outside your home folder ask for an administrator password
- Written in Swift with SwiftUI only — no Electron, no dependencies

Starting, stopping and editing daemons and agents outside your home folder need administrator rights, so Steward only lets you move them to the Trash. Apple's jobs in `/System/Library` are on the sealed system volume and are shown read-only.

## What launchctl commands it runs

| Action | Command |
|---|---|
| Status | `launchctl print gui/<uid>`, `launchctl print system`, `launchctl print-disabled …` |
| Run Now / Restart | `launchctl kickstart [-k] gui/<uid>/<label>` |
| Stop | `launchctl kill SIGTERM gui/<uid>/<label>` |
| Enable | `launchctl enable gui/<uid>/<label>`, then `launchctl bootstrap gui/<uid> <plist>` |
| Disable | `launchctl bootout gui/<uid>/<label>`, then `launchctl disable gui/<uid>/<label>` |
| Move to Trash (daemon) | as root: `launchctl bootout system/<label>`, then `mv` the files to `~/.Trash` and `chown` them to you |

## Install (one line)

```sh
curl -fsSL https://raw.githubusercontent.com/yukiyuriweb/steward/main/install.sh | bash
```

This downloads the source, builds it on your Mac, installs it to `~/Applications/Steward.app` and launches it.
Run the same line again to update.

Requires macOS 26 or later on Apple Silicon and the Xcode Command Line Tools with Swift 6.2 or later (`xcode-select --install`).

## Build manually

```sh
git clone https://github.com/yukiyuriweb/steward.git Steward && cd Steward && ./build.sh && open build/Steward.app
```

`./build.sh` produces `build/Steward.app`. `./build.sh --install` also copies it to `~/Applications` and relaunches it. `swift test` runs the tests.

## Uninstall

```sh
osascript -e 'quit app id "local.steward"'; rm -rf ~/Applications/Steward.app
```

## License

MIT
