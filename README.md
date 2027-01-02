# Brim

An original Dynamic-Island-style app for the MacBook notch, built from scratch in
Swift/SwiftUI. Feature ideas were studied (clean-room, public website only) from the
notch-app category; no code, art or branding was copied.

Runs on macOS 13 Ventura or newer, on both Apple silicon and Intel Macs.

![Brim's Home tab](Screenshots/compact-home.png)
![Brim's Calendar tab](Screenshots/compact-calendar.png)

## Install
Open **Terminal** (press ⌘-Space and type "Terminal"), paste this line and press Return:
```sh
curl -fsSL https://raw.githubusercontent.com/MokshithAddala28/Brim/main/get.sh | sh
```
It downloads the latest Brim, checks it's genuine, puts it in Applications and opens it.
A setup window then shows the permissions Brim can use, all in one place: press **Allow** next to the ones you want.
After that Brim updates itself. To see the window again, choose **Set Up Brim…** from the menu-bar icon.

**Without Terminal:** download the .dmg from [Releases](https://github.com/MokshithAddala28/Brim/releases/latest),
open it and double-click Brim. macOS blocks it the first time, so press Done, go to
System Settings > Privacy & Security, scroll down and press **Open Anyway**. Brim then moves itself to
Applications, and you never have to do that again.

## Features
- **Hover the notch** to expand it; move away to collapse. On a screen without a notch, pick a style in Settings, under Notch: Half pill, Pill, Notch, Small indent or Hidden.
- **Live activities** in the collapsed notch: now playing (artwork + equalizer), the focus session, timer or stopwatch that's running, "charger connected", and the last 10 minutes before your next event.
- **Pop-ups** in the collapsed notch, with a thin line along its brim that fills up: battery low or full, and headphones connecting (with their battery, if macOS knows it). Each one can be turned off in Settings, under Notch.
- **Volume and brightness keys** show in the notch instead of in macOS's own display, so there's only ever one. A speaker lights up wave by wave, a sun turns and grows, and the line gives a little, once, when you get to the end. This needs the Accessibility permission (Settings, under Notch, has the switch and an Allow button): Brim then answers the volume, mute and brightness keys itself, and never sees what you type. Anything it can't do, like a screen's own speakers, is left to macOS.
- **Command bar**: press ⌃⌥B anywhere (or pick another shortcut in Settings) and type. Go to a tab, start a timer (`tea 4 min`), work out a sum (`15% of 80`), turn one unit into another (`10 km in miles`), keep the Mac awake (`awake 2 hours`), jot down a note, pick a color from the screen, find something you copied, or open an app.
- **Brick, the notch pet**: a little boxy line-art cat that pops up beside the camera while music plays (bobbing along, sweating if the CPU is busy) and when you plug in the charger. He throws a little confetti when you finish a focus session. Turn him off in Settings, under Notch.
- **Now Playing**: Apple Music and Spotify: artwork, play/pause/next/previous. Drag the line under the song to move through it, swipe the cover with two fingers to skip, and use shuffle, repeat and (in Apple Music) favorite.
- **Lyrics** (off until you turn them on): click the cover to turn it over and read along. Click a line to jump to it. The line being sung can also show under the closed notch.
- **Timer tab**: focus sessions (focus / short break / long break, with lengths in Settings), a plain timer, a stopwatch with laps, and your week: a small chart of focused minutes and how many days in a row you've kept it up. Weekends off don't break the streak.
- **Home** (Standard): the playing song with its album and app, beside a square camera mirror. Your calendar and timer have their own tabs.
- **Camera mirror** on Home: a live, mirrored preview you turn on yourself. It runs only while the notch is open on Home.
- **Face unlock (beta):** off until you set it up in Settings. At the lock screen, Brim recognises you and types your password for you. It asks for a blink only when it isn't sure you're really there. Everything stays on your Mac: no pictures are saved, and the password is kept in your keychain. It's less secure than Touch ID, because a good photo or video of you might get through. Needs macOS 14. Turn it off before deleting Brim, so the password is removed too.
- **Tabs**: click an icon, or press and slide across the strip to flick through the pages.
- **Two sizes**: Compact (music plus a timer or the camera mirror) or Standard (music and the camera mirror). Both open as a small island that curves out of the menu bar. Turning tabs off makes the notch narrower.
- **System**: CPU, GPU and memory gauges with a graph of the last minute. Reads take about 0.04 ms, every 2 seconds in the background and every second while you look.
- **Keep Mac awake**: a switch on the System tab that stops your Mac going to sleep by itself; the screen still turns off. Closing a MacBook's lid still puts it to sleep. Click the word beside it to stop after 1, 2 or 4 hours. Hide the switch in Settings, under Tabs.
- **Sound**: output and microphone volume, mute, and switching devices. **Volume for each app** (macOS 14.4+, off until you turn it on): turn one app down without touching the rest. It needs the System Audio Recording permission; apps left at 100% are never touched, sound is never recorded or saved, and if Brim quits every app is back at full volume.
- **Drives**: eject USB drives, SD cards, disk images and network shares (or all at once). The tab only appears while one is connected.
- **Clipboard history** (text, files and images, in memory only; skips password-manager items). Copied links, email addresses and colors get their own small button: open, copy without trackers, write, or switch between hex and rgb. For a copied picture, one click copies the text in it.
- **Notes and pins** on the Clipboard tab: type a quick note, or pin something you copied. They stay until you remove them, also after a restart, in Brim's own folder on your Mac.
- **Shelf**: drag anything up to the notch (files, folders, photos, links, text), drag it out later, AirDrop it, or pack it all into one zip.
  Your files stay where they are. Things that aren't files yet are saved in Brim's own folder until you remove them.
- **AI usage**: Claude Code token usage for the last 5 hours and today, from local logs.
- **Calendar**: week view of your events (two-finger swipe over the dates moves day by day, with a haptic tick per day; a flick coasts through several days; ‹ › jump a week), **+** to add an event (time, 30 min / 1 hr / 2 hr / All day), plus Reminders: add one (with No date / In 1 hr / Tonight / Tomorrow) and tick them off.
  It goes back to today after the notch closes. Events with a video call get a **Join** button.
- **Weather** (off until you turn it on in Settings, under Tabs): the forecast for the day you're looking at, for a city you type in. Weather data by [Open-Meteo.com](https://open-meteo.com/).
- **Drag to the notch**: a chooser appears. Drop on AirDrop, Convert or Shelf.
- **Convert files**: drop any mix of files on Convert, pick as many formats as you like, and get them all at once.
  Pictures (including OCR to text), PDFs, Word, Excel, PowerPoint, text, video and sound go in; about 30 formats
  come out. Brim tells you first if a format would lose quality. New files are saved next to the originals, which
  are left alone. Everything is converted on your Mac. (macOS can read MP3 but not write it, so MP3 isn't offered.)
- **Haptic** on the trackpad when the pointer reaches the notch and it opens (strength in Settings).
- **Settings** (gear in the notch, or the menu-bar icon, ⌘,): a System Settings-style window with pages for General, Notch (size, opening, live activities, pop-ups), Tabs, Command Bar, Music, Sound, Haptics, Pomodoro, Clipboard, Face Unlock and Updates.
- Menu-bar icon: clear clipboard/shelf, Settings, Launch at Login, Quit.

## Privacy
Everything Brim shows stays on your Mac: no account, no tracking. It only goes online to look for a newer Brim, to load
album covers for Spotify songs, to download the face model once if you set up face unlock, and, only if you turn them on, for these two:
- **Lyrics**: the song's name, artist, album and length go to [lrclib.net](https://lrclib.net), a free lyrics library.
- **Weather**: your city's position, rounded to about a kilometre, goes to [open-meteo.com](https://open-meteo.com), a free weather
  service. Searching for the city sends the name you type. Brim never asks for your Mac's location.

## Self-test
`Brim.app/Contents/MacOS/Brim --selftest <script> <outdir>` drives the real panel with clicks,
typing, hovers and drops, and saves PNG snapshots. See `Sources/Brim/SelfTest.swift`.

## Build & run
```sh
./install.sh      # builds, then installs to /Applications and restarts Brim
```
If face unlock is on, the installed Brim hands its saved password to the new build (as the
built-in updater does), so you aren't asked for it again. That needs both builds signed with
the same certificate (`Tools/setup-signing.sh`).

To share it: `./make-dmg.sh` makes `dist/Brim-<version>.dmg` (drag Brim to Applications).
It is not notarized by Apple, so send friends the one-line install above instead.

## Updates
Brim checks a GitHub repository's latest release for a newer version (every 6 hours, or
"Check for Updates…" in the menu-bar icon / Settings) and installs it with one click.
1. Make a **public** GitHub repository and put `owner/name` in the `UPDATE_REPO` file.
   Builds made after that know where to look; send friends a .dmg made after this step.
2. To publish: `./release.sh 1.3.0`. It builds the .dmg, installs it here, and opens the
   GitHub "new release" page: drag the .dmg and the .dmg.sig in and press Publish.
Releases must be tagged with the version (`v1.3.0`) and have both files attached.

**Signing.** `Tools/setup-signing.sh` (once, on the Mac that publishes) makes a code-signing
certificate and an update key. Brim only installs updates signed with both. Back them up with
`Tools/backup-signing.sh <folder>`: if they are lost, people have to install the next version by hand.

If you skip Music or Spotify in the setup window, macOS asks the first time one of them plays.
