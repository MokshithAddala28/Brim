# Working on Brim 2.0

Instructions and progress for the sessions working on the branch `2.0`. Remove this file, `Tools/pictures*`
and `.github/workflows/night.yml` before 2.0 goes to `main`.

## The goal
Make Brim better for 2.0: bring in as many useful notch-app features as fit, redefine each one with Brim's own
touch, and add a few new ideas. Native, fun, easy, and still **clean and simple: no bloat**. Take your time and
make no mistakes. Ten features that feel great beat thirty half-finished ones.

## Hard limits
- Work and push **only on the branch `2.0`** (if a push there is refused, on one branch starting with `claude/2.0`,
  which gets built the same way; note it under Progress). Never push to `main`, never merge, never open a pull request, never
  tag, release or publish, never touch `2.0-results` by hand. The owner checks everything first.
- `VERSION` stays as it is. `get.sh`, the update code, signing and `UPDATE_KEY.pub` stay as they are.
- This repository is public: no personal details, keys or tokens in code, commits or this file.
- Clean room: features may be inspired by other notch apps, but never copy their code, art, texts, names or branding,
  and don't name them in the app.
- No new packages, no analytics, no accounts. No App Store work for now.
- Privacy: everything stays on the Mac. **Lyrics and weather are the only things that may go online. Both are off
  until switched on**, and the switch says exactly what is sent and to whom (lyrics: song, artist, album and length;
  weather: a rounded location or a city the person types). Use services that need no key (such as lrclib.net and
  open-meteo.com), respect their terms, send no identifiers. Update the privacy texts (README, make-dmg.sh) to match.
- Never weaken face unlock or the clipboard's skipping of password-manager items. Face data and the password never
  leave the Mac.
- No new permission prompt at launch. Ask only when someone switches on a feature that needs it, and add it to the
  setup window (`Services/Setup.swift`) if it belongs there. Everything must be fine if the answer is no.
- Don't use connectors (mail, documents and so on). Nothing here needs them.

## What the owner likes (learned over many rounds)
- The island is a **continuation of macOS**: black, growing out of the menu bar with curved shoulders, small, calm,
  with generous spacing. Earlier versions were sent back for being too big, too long, squished or bland.
- Two sizes only, Compact and Standard. Don't add a large one, and don't make either bigger.
- Home = music plus a square camera mirror. The calendar lives only in its own (second) tab, and scrolls.
- The pet (Brick, a boxy line-art cat of our own) shows up only while music plays or when charging starts. Never always.
- Smooth motion, haptics, tabs you can slide across. Styles for Macs without a notch must keep working.
- Texts in the app: short, friendly, plain English that a 12-year-old gets. No jargon.
- Every extra can be switched off, and the default Brim must look about as simple as today. Prefer putting a feature
  where people already are (a gesture, a small button, a passing pop-up) over adding another tab.

## Features, in this order (the owner chose the four groups)
1. **Music and lyrics:** lyrics that follow the song, scrubbing, shuffle and repeat, favorite (Apple Music), swipe the
   cover to skip. Brim talks to Music and Spotify by AppleScript with a 2-second limit; see `Script.limited`.
2. **Volume, brightness, battery:** Brim's own pop-ups in the closed notch for volume, brightness, mute, low battery,
   fully charged, and headphones connecting (with battery where macOS gives it). Don't promise to hide Apple's own
   pop-up unless it really works without breaking the keys.
3. **Quick tools:** a command bar opened with a keyboard shortcut (go to a tab, start a timer, keep awake, find a
   copied item, open an app, small sums), quick notes, pinned copied items, smart actions for copied links and colours.
4. **Focus and day:** stopwatch, focus streaks and a small week chart, a countdown to the next event with a Join button
   when it has a video link, weather, keep awake for a set time.
5. **Then, only if 1-4 are really finished:** text from a picture or the screen, a colour picker, zip and unzip on the
   shelf, a teleprompter under the camera, running Apple Shortcuts, finished-download alerts, camera/mic-in-use dot.
6. **New ideas of our own:** small, delightful, in Brim's character. For example Brick reacting to finished focus
   sessions. Write other ideas down here instead of building everything.

Left out on purpose: stocks, terminal, window snapping, fan control, message mirroring, hiding menu bar icons,
licence keys. They are bloat, or need private or risky access.

## How to work
- The cloud computer runs Linux and **can't build this app**. Every push to `2.0` makes one of GitHub's Macs build it,
  run `Tests/run.sh` and take the pictures in `Tools/pictures`. The outcome lands on the branch `2.0-results`:
  `git fetch -q origin 2.0-results && git show origin/2.0-results:RESULT.txt` (first line = the commit it belongs to).
  Pictures: `git --work-tree=/tmp/results checkout origin/2.0-results -- .` into an empty folder, then **look at them**.
- A round takes 5-15 minutes, longer when GitHub is short of Macs. A newer push cancels the running round, so push a
  finished step, then write the next one while waiting. Don't check more than every few minutes.
- `[all macs]` in the commit message also tests macOS 15 and Intel. Do that after each group. Must keep working on
  macOS 13, Apple silicon and Intel, with and without a notch: guard newer APIs with `#available`, and use only icons
  that exist in macOS 13 (`Tests/icons.sh` checks).
- Per feature: read the code it touches, write the smallest complete version, add a test in `Tests/` (`.txt` scripts for
  the built-in self-test, see `SelfTest.swift`) and a picture, check both, then tick it off below and push. Compare the
  pictures with the earlier ones: spacing, cut-off text, both sizes, the no-notch styles. Fix what looks off.
- Tests never control real music apps, real settings, or the network (feed them samples).
- AppKit answers may arrive on background threads; go to the main thread before touching windows.
- Idle cost matters: no polling where a notification exists, timers only while something is shown.
- Known test-Mac quirks, not Brim bugs: on macos-15-intel SwiftUI's Canvas (the pet) crashes in Metal, and on
  macos-26-intel asking for file icons hangs. Keep tests away from both there.
- If something can't be checked there (real sound, brightness, headphones, camera, permission windows), say so below
  under "To try on a real Mac".
- Commit small. Never leave `2.0` broken: if a round fails and the fix isn't quick, undo that commit.
- If the usage limit stops you, the next session goes on from the list below. Push before anything long.

## Progress
Keep this short and honest. Newest first.

- [x] Start: 1.11.1 plus the new setup window. Overnight build, tests and pictures.

### To try on a real Mac
- The setup window's Allow button for Apple Music.

### Ideas for later
