<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="Yonder app icon">
</p>

<h1 align="center">Yonder</h1>

<p align="center">
  <em>Look up. Look far. Rest your eyes.</em><br>
  A calm macOS menu bar app that reminds you to blink, look into the distance and take real breaks,
  only while you're actually at the screen.
</p>

<p align="center">
  <a href="https://github.com/magicsk/Yonder/releases/latest"><strong>Download the latest release</strong></a>
  · macOS 26 or later · signed and notarized · updates itself
</p>

<p align="center">
  <img src="docs/screenshots/break-look-far.jpg" alt="A look-far break: a soft glowing orb rising inside a countdown ring over the blurred screen, with the words Look far away">
</p>

## Why

Staring at a screen up close keeps the focusing muscles of your eyes clenched, and you blink less (and less fully)
than you think. Eye doctors recommend the **20-20-20 rule**: every 20 minutes, look at something 20 feet (6 m) away for
20 seconds. Yonder turns that into a gentle ritual you don't have to remember, and stays out of the way the rest of the
time.

## What it does

- **Look-far breaks**: every 20 minutes of screen time, the screen softly blurs over. Two slow blinks, then the orb
  drifts into the distance while a ring counts down your 20 seconds of looking far away.
- **Longer rests**: once an hour, a 5-minute break with a few ideas: stretch, get water, look out a window.
- **Blink reminders**: a tiny "Blink" pill under the menu bar every 5 minutes. No sound, no focus stealing.
- **Only when you're there**: the timer runs only while you use the Mac. Two minutes without input and it waits.
  Five minutes away, a locked screen or sleep already counts as a break.
- **Smart pause**: a break that comes due waits while you're playing a game, watching a video, in a call or using an
  app you listed, then arrives once you're done. Plain fullscreen apps (Xcode, Terminal) still get their breaks.
- **Do not disturb**: pause from the menu for 30 minutes, an hour, two, until tomorrow or until you resume, or set
  active hours and days.
- **Snooze or skip** from the heads-up pill 10 seconds before a break, or from the break itself; Esc skips.
- **No permissions to grant, no accounts, no tracking.** Everything runs on your Mac; the only network request is the
  update check.

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/break-blink.jpg" alt="The break opens with Blink slowly: close your eyes fully, twice"></td>
    <td width="50%"><img src="docs/screenshots/break-rest.jpg" alt="The hourly longer rest with a warm orb, a tip and a 4:57 countdown"></td>
  </tr>
  <tr>
    <td align="center">Every break opens with two slow, full blinks</td>
    <td align="center">Once an hour, a longer rest</td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/heads-up.png" height="96" alt="Heads-up pill: Eye break in 8, with Start now, Snooze and Skip">
  &nbsp;
  <img src="docs/screenshots/blink-reminder.png" height="96" alt="Blink reminder pill">
</p>
<p align="center"><sub>A heads-up before each break, and a quiet blink reminder in between</sub></p>

## The menu and settings

<p align="center">
  <img src="docs/screenshots/menu.png" width="360" alt="Menu bar popover: Next break in 20 min, a progress bar, Break now, Pause, and today's breaks">
</p>

<table>
  <tr>
    <td width="33%"><img src="docs/screenshots/settings-general.png" alt="General settings: open at login, minutes in the menu bar, end sound, updates"></td>
    <td width="33%"><img src="docs/screenshots/settings-breaks.png" alt="Breaks settings: look-far interval and length, longer rest, blink reminders"></td>
    <td width="33%"><img src="docs/screenshots/settings-pausing.png" alt="Pausing settings: away time, games, video, calls, apps and active hours"></td>
  </tr>
</table>

## Recommended defaults

Everything is adjustable in Settings; these are where it starts, and why.

| Setting | Default | Why |
| --- | --- | --- |
| Look-far break | every 20 min, 20 s | The 20-20-20 rule (American Optometric Association; [a 2023 study](https://pubmed.ncbi.nlm.nih.gov/35963776/) found it reduces digital eye strain) |
| Blink guidance | 2 slow blinks first | Screen work brings more incomplete blinks ([Optometry and Vision Science, 2014](https://pubmed.ncbi.nlm.nih.gov/24413278/)) |
| Longer rest | 5 min every hour | NIOSH field studies: a 5-minute break each hour cut eye soreness without lowering output ([NIOSH](https://archive.cdc.gov/www_cdc_gov/niosh/updates/restbrks.html)) |
| Blink reminder | every 5 min | Blink prompts raised blink rate in computer users ([2015 trial](https://pubmed.ncbi.nlm.nih.gov/26164310/)) |
| Away after | 2 min without input | Long enough to read a page without being "away" |

## How smart pause decides

- **Video**: an app with a Dock icon keeps the display awake (browsers and players do while a video plays), and it's
  fullscreen or you aren't touching anything. Menu bar keep-awake tools (Amphetamine, caffeinate and friends) don't
  count.
- **Calls**: the camera is on, or an app (or Safari, a web view, FaceTime) is recording from a microphone.
- **Games**: the app says it's a game (its App Store category or Game Mode support), or it lives in a Steam library.
  Anything else can go on your own list.

Screen time keeps counting while a break waits, because a two-hour movie is still two hours of screen. When it ends,
the break comes once nothing has held it for 15 seconds.

## Install

Download `Yonder-<version>.zip` from the [latest release](https://github.com/magicsk/Yonder/releases/latest), unzip it
and move **Yonder.app** to Applications. On first launch it opens Settings and adds itself to your login items (switch
that off in Settings › General). Updates arrive through [Sparkle](https://sparkle-project.org): automatically, or with
"Check for Updates…" in Settings.

## Build from source

Requires Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
xcodebuild -project Yonder.xcodeproj -scheme Yonder -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Yonder.app
```

Tests: `xcodebuild -project Yonder.xcodeproj -scheme Yonder -derivedDataPath build/DerivedData test`. The break
timer's rules live in `Sources/Core/BreakEngine.swift`, pure Swift with no AppKit, and the tests drive it second by
second.

Releases are made with `scripts/release.sh` (archive, Developer ID export, notarization, Sparkle appcast, GitHub
release); see [AGENTS.md](AGENTS.md). The icon is a layered Icon Composer document generated by
`swift scripts/make_icon.swift`.
