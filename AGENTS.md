# Yonder notes for agents

- Project is generated: edit `project.yml`, run `xcodegen generate` after adding or removing files. `*.xcodeproj` is
  gitignored.
- `Sources/Core` is pure logic: `BreakEngine` (timer rules, unit-tested in `Tests/BreakEngineTests.swift`) and
  `Settings` (one JSON value in UserDefaults; `Settings()` is the recommended setup). Keep rules there, not in views.
- `AppModel` feeds the engine a tick a second plus `SystemProbes` readings (every 5 s, every second near a break) and
  acts on the engine's events through `OverlayController`.
- Video detection: a regular (Dock) app holding a display-sleep power assertion. Menu bar keep-awake tools and helper
  daemons hold them all day, so they must stay excluded. Calls: camera in use, or audio input by a regular app or its
  helper (menu bar tools keep the mic open).
- Overlays are non-activating `OverlayPanel`s: the break panel takes key focus (Esc) without activating the app, the
  pills never do. Never call `NSApp.activate()` for a break.
- Debug builds take `-preview short|long|blink` to show a piece right away.
  `TEST_RUNNER_YONDER_RENDER_DIR=<dir> xcodebuild … test` renders the menu and Settings tabs to PNGs.
- Icon: `swift scripts/make_icon.swift` writes `Resources/AppIcon.icon` (layered Icon Composer document).
- Releases: raise `MARKETING_VERSION` in `project.yml`, commit and push main, then `scripts/release.sh`. It archives,
  exports with Developer ID, notarizes (with the `asc` CLI's signed-in App Store Connect key, or `NOTARY_PROFILE`),
  staples, and publishes `Yonder-<version>.zip` plus `appcast.xml` as a GitHub release; the build number is the
  commit count.
  Sparkle (`Sources/App/Updates.swift`) reads `releases/latest/download/appcast.xml`; debug builds never check. The
  EdDSA private key is in the login Keychain (account `eu.magicsk.yonder`) and `~/.asc/signing/yonder/`: losing it
  means installed copies can't verify updates anymore.
- American English everywhere.
