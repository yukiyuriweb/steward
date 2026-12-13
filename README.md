# Steward

A lightweight, native macOS app for looking after your Mac — no Electron. It starts with launchd: see every launch agent and daemon, when it runs next and what it last did, and start, stop, enable or edit your own.

- Lists the jobs in `~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons` and Apple's own folders in `/System/Library`, with search
- Shows each job's state (running, waiting, failed last time, not loaded or disabled), its runs since loading and last exit code, its schedule in words — `StartCalendarInterval`, `StartInterval`, `RunAtLoad`, `KeepAlive`, `WatchPaths` and the rest — and the date of its next calendar run
- Run Now, Stop, Restart, Enable (load, now and at login) and Disable (unload, and keep it from loading at login) for agents in your session
- Edits your own agents' property lists as text, with XML highlighting; checks that the text is a valid property list before saving, and reloads a loaded job so the change takes effect. Binary property lists are shown and saved as XML
- Follows the job's `StandardOutPath` and `StandardErrorPath` logs as they grow
- Creates new agents from a template, and moves agents you no longer want to the Trash
- Written in Swift with SwiftUI only — no Electron, no dependencies

Daemons and agents outside your home folder need administrator rights to change, so Steward shows them read-only.

## What launchctl commands it runs

| Action | Command |
|---|---|
| Status | `launchctl print gui/<uid>`, `launchctl print system`, `launchctl print-disabled …` |
| Run Now / Restart | `launchctl kickstart [-k] gui/<uid>/<label>` |
| Stop | `launchctl kill SIGTERM gui/<uid>/<label>` |
| Enable | `launchctl enable gui/<uid>/<label>`, then `launchctl bootstrap gui/<uid> <plist>` |
| Disable | `launchctl bootout gui/<uid>/<label>`, then `launchctl disable gui/<uid>/<label>` |

## Build

Requires macOS 26 and Swift 6.2.

```sh
./build.sh            # builds build/Steward.app
./build.sh --install  # also copies it to ~/Applications
swift test
```

## License

MIT
