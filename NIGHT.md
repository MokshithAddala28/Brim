# Working on Brim 2.0

Instructions and progress for the sessions working on the branch `2.0`. Remove this file, `Tools/pictures*`
and `.github/workflows/night.yml` before 2.0 goes to `main`.

## The goal
Make Brim better for 2.0: bring in as many useful notch-app features as fit, redefine each one with Brim's own
touch, and add a few new ideas. Native, fun, easy, and still **clean and simple: no bloat**. Take your time and
make no mistakes. **The owner wants about 15 features to try in the morning** (list below). Finish each one before
starting the next: if time runs out, twelve that work are better than fifteen that don't.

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

## The 15 features, in this order
The owner chose the four groups and asked for about 15. Tick them off under Progress.

Music and lyrics. Brim talks to Music and Spotify by AppleScript with a 2-second limit; see `Script.limited`.
1. Lyrics that follow the song (off until switched on).
2. Better player: drag to scrub, shuffle, repeat, and favorite in Apple Music.
3. Swipe the cover to skip.

Volume, brightness, battery. Don't promise to hide Apple's own pop-up unless it really works without breaking the keys.
4. Brim's own pop-up in the closed notch for volume, mute and brightness.
5. Battery moments: low battery and fully charged.
6. Headphones connecting, with battery where macOS gives it.

Quick tools.
7. A command bar opened with a keyboard shortcut: go to a tab, start a timer, keep awake, find a copied item, open an app.
8. Small sums and unit conversions in that command bar.
9. Quick notes.
10. Pinned copied items, plus smart actions for copied links and colours.

Focus and day.
11. Stopwatch.
12. Focus streak with a small week chart.
13. Countdown to the next event, with a Join button when it has a video link.
14. Keep awake for a set time.
15. Weather (off until switched on).

Only when those are really finished: text from a picture or the screen, a colour picker, zip and unzip on the shelf, a
teleprompter under the camera, finished-download alerts, and one small delightful idea of our own in Brim's character
(for example Brick celebrating a finished focus session). Write other ideas down here instead of building everything.
If a feature turns out risky or doesn't fit, skip it, say why under Progress, and take one of these instead.

Fifteen features must not make Brim look fuller: at most one new tab in total, and the first look stays as simple as today.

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
For each finished feature: where it is, and how to try it in one line.
- The setup window's Allow button for Apple Music.

### Ideas for later
