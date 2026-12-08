# Brim

An original Dynamic-Island-style app for the MacBook notch, built from scratch in
Swift/SwiftUI. Feature ideas were studied (clean-room, public website only) from the
notch-app category; no code, art or branding was copied.

Runs on macOS 13 Ventura or newer, on both Apple silicon and Intel Macs.

![Brim's Home tab](Screenshots/compact-home.png)
![Brim's Calendar tab](Screenshots/compact-calendar.png)

## Features
- **Hover the notch** to expand it; move away to collapse. Displays without a notch get a pill.
- **Live activities** in the collapsed notch: now playing (artwork + equalizer), Pomodoro countdown, "charger connected".
- **Now Playing**: Apple Music and Spotify: artwork, progress, play/pause/next/previous.
- **Pomodoro**: focus / short break / long break cycle with Start, Pause, Skip, Reset and session dots; lengths in Settings.
- **Camera mirror** on Home: a live, mirrored preview you turn on yourself. It runs only while the notch is open on Home.
- **Clipboard history** (text, in memory only; skips password-manager items).
- **File shelf**: drag files up to the notch, drag them out later, AirDrop them.
- **AI usage**: Claude Code token usage for the last 5 hours and today, from local logs.
- **Calendar**: week view of your events (two-finger swipe over the dates moves day by day, with a haptic tick per day; a flick coasts through several days; ‹ › jump a week), **+** to add an event (time, 30 min / 1 hr / 2 hr / All day), plus Reminders: add one (with No date / In 1 hr / Tonight / Tomorrow) and tick them off.
- **Drag to the notch**: a chooser appears. Drop on AirDrop, Clipboard or Shelf.
- **Haptic** on the trackpad when the pointer reaches the notch and it opens (strength in Settings).
- **Settings** (gear in the notch, or the menu-bar icon, ⌘,): haptic strength, open delay, start tab, which live activities, tabs and cards to show, Pomodoro lengths, clipboard size, launch at login.
- Menu-bar icon: clear clipboard/shelf, Settings, Launch at Login, Quit.

## Self-test
`Brim.app/Contents/MacOS/Brim --selftest <script> <outdir>` drives the real panel with clicks,
typing, hovers and drops, and saves PNG snapshots. See `Sources/Brim/SelfTest.swift`.

## Build & run
```sh
./install.sh      # builds, then installs to /Applications and restarts Brim
```

To share it: `./make-dmg.sh` makes `dist/Brim-<version>.dmg` (drag Brim to Applications).
It is signed ad hoc, not notarized, so on another Mac the first open needs
System Settings > Privacy & Security > Open Anyway.

## Updates
Brim checks a GitHub repository's latest release for a newer version (every 6 hours, or
"Check for Updates…" in the menu-bar icon / Settings) and installs it with one click.
1. Make a **public** GitHub repository and put `owner/name` in the `UPDATE_REPO` file.
   Builds made after that know where to look; send friends a .dmg made after this step.
2. To publish: `./release.sh 1.3.0`. It builds the .dmg, installs it here, and opens the
   GitHub "new release" page: drag the .dmg in and press Publish.
Releases must be tagged with the version (`v1.3.0`) and have the .dmg attached.
The first time music plays, macOS asks to let Brim talk to Music/Spotify. Allow it.
