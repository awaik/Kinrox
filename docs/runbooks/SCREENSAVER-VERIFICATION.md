# Screensaver Verification

## Music-reactive screensavers — 2026-12-06

Owner request 2026-12-06: keep Matrix but make it volumetric, cheerful and anime-coloured,
add five stylish fractals that move with the music, and let the screensaver button show a
picker that starts the chosen screensaver. Design:
[Figma page 19](https://www.figma.com/design/vvWQ5IQdSuOFw2BebZkS8U/Kinrox?node-id=361-304).

### Behavior

- Catalog: Matrix, Aurora, Bloom, Kaleidoscope, Nebula, Bubbles
  (`Screensaver.catalog`). Each is a Metal fragment shader in
  `Shared/Screensavers/Shaders/`, compiled at runtime from the bundled source folder
  (Xcode 26 has no Metal Toolchain installed), cached per pipeline.
- Entry points: a `sparkles.tv` button in the video controls bar, the Home titlebar,
  the music deck (hidden in the compact deck), and the **Screensaver** menu with one
  item per kind plus **Exit Screensaver**. The picker shows real renders; one click starts.
- A playing movie pauses first; activation still waits for the mpv pause event with the
  five-second timeout. Music (Spotify through Soloist and local audio) keeps playing and
  stays controllable from the Mac, media keys and the remote. Switching kinds while one
  runs is immediate. Esc and the one-shot three-second hint are unchanged.
- Audio: `SystemAudioTap` creates a private Core Audio process tap
  (`CATapDescription(stereoMixdownOfProcesses:)`, macOS 14.2+) on Kinrox and its
  direct children with the same uid (Soloist), plus a private aggregate device on the
  default output. Other apps are not heard; nothing is recorded, stored or sent.
  `AudioSpectrumAnalyzer` (vDSP FFT 1024/512) produces bass, mid, treble, energy and
  beats; `ScreensaverMotion` smooths them into shader uniforms. The tap runs only while
  a screensaver is visible. macOS asks once for system audio recording
  (`NSAudioCaptureUsageDescription`); if music is audible for five seconds and the tap
  delivers only zeros, an inline hint links to Privacy & Security. Without audio the
  visuals keep a calm idle motion.
- Rendering: `ScreensaverMetalView` (MTKView) draws a full-screen triangle at a per-kind
  render scale (Matrix 1, Bloom 0.75, Kaleidoscope/Bubbles 0.8, Aurora/Nebula 0.5), caps
  the longer edge at 3840 px and pauses while the window is occluded.
- Protocol: remotes declaring `screensavers.v2` in `requestState.features` receive every
  kind and `state.screensavers`; others see any active kind as `matrix`. The iPhone picker
  shows the same stills in a two-column grid with one Start/Turn Off action; the music
  remote has a Screensavers row that opens it. An older Mac offers Matrix alone.

### Verification — 2026-12-06

Environment: macOS 26.5.2, Xcode 26.5, Apple M1 Max.

| Check | Result |
|---|---|
| `swift test --package-path Packages/RemoteProtocol` | 141 tests passed, including picker projection and catalog validation |
| Full `PlayerMac` test suite | 456 tests in 84 suites passed |
| `ButtonHitAreaTests` (real AppKit mouse events) | Screensaver titlebar and deck buttons take clicks at their corners and edges; `.plainFullArea` and `PressScaleStyle` cover empty label space; a `.plain` control ignores it. See AGENTS.md Section 9, rule 12 |
| `RemoteiOS` `build-for-testing`, `generic/platform=iOS`, unsigned | Passed; device test run pending (rule 11) |
| `python3 Scripts/check-localization.py` | 30 locales, 529 UI keys |
| `swift-format lint --strict` on PlayerMac, RemoteiOS, Packages, Shared | Passed |
| Live process tap (verification tool, own process, tap muted, −40 dB test kicks at 120 bpm) | Capturing at 48 kHz stereo float; bass peaks 0.7–1.0, 2 beats/s detected |
| Tap + analysis CPU (same tool, 7.6 s including playback) | 0.12 s CPU (≈1.6% of one core), peak footprint 7.0 MiB |

GPU time per frame, 120 frames after warm-up, music-level uniforms:

| Screensaver | 3024×1964 display, median / p95 | 3840×2160 display, median / p95 |
|---|---|---|
| Matrix | 1.26 / 1.36 ms | 1.75 / 1.86 ms |
| Aurora | 0.60 / 0.68 ms | 0.82 / 0.91 ms |
| Bloom | 0.23 / 0.36 ms | 0.31 / 0.34 ms |
| Kaleidoscope | 0.40 / 0.46 ms | 0.55 / 0.62 ms |
| Nebula | 1.25 / 1.36 ms | 1.70 / 1.91 ms |
| Bubbles | 0.27 / 0.35 ms | 0.36 / 0.45 ms |

The live-tap check found and fixed two analyzer issues: the first hops after a tap opens
can carry a click that pinned the adaptive peaks for seconds (now eight warm-up hops are
ignored), and peaks decayed too slowly for quiet music (now they halve in about 1.5 s).

### Validation boundaries

- Not yet run: the full Kinrox app with the screensaver visible over real Spotify/Soloist
  and local music, including the macOS permission prompt, whole-app CPU/GPU/memory, and
  output-device switching. The owner's installed Kinrox was running, so a second Debug
  instance was not launched.
- RemoteiOS tests and UI need the physical iPhone (rule 11).
- Spotify Developer Policy forbids synchronizing Spotify recordings with visual media
  (ads, films, videos, slideshows); a local, non-recorded visualizer is not named there.
  Owner decision 2026-12-06: ship visuals that react to Spotify audio played through Soloist.

## Smooth motion and Matrix water — 2026-12-06

Owner request 2026-12-06: the screensavers felt abrupt and mechanical, Matrix glyphs fell
too fast, and Matrix should look like glyphs floating on layers of water with waves both
across the screen and up from the depth, moving smoothly with the music. Owner decisions:
feedback trails yes, beat ripples start from a point floating across the screen, 120 Hz.

### Causes found

- Fast levels moved geometry: the beat pulse jumped to 1 in one frame and changed zoom in
  Bloom, Kaleidoscope and Bubbles; bass with a 60 ms attack bent fractal parameters to
  which Nebula, Kaleidoscope and Bubbles are chaotic, so the patterns boiled.
- Music multiplied the Matrix rain speed: flow advanced at 0.55/s in silence and up to
  2.65/s with music, and glyph columns already moved 3–8 rows per unit.
- Each beat shifted the hue by 0.03 at once, and the Matrix palette switched colours in the
  last fifth of each segment, so columns snapped colour on beats.
- Linear rotation and straight camera paths; glyphs swapped 9 times a second without a
  cross-fade; sub-pixel Kaleidoscope lines and Julia edges aliased.
- The analyzer mapped linear magnitudes against peaks that halve in 1.5 s and found beats
  with a bass threshold only.

### Behavior

- `ScreensaverMotion` separates music by speed. `swell` (critically damped, about 1.5 s)
  and `dance` move geometry; `bass`, `mid`, `treble` and `energy` use critically damped
  springs (`ScreensaverSpring`, about 0.25 s) and drive light. `dance` (owner follow-up
  2026-12-06: the fractals should pulse as a whole, like Bloom) is
  `0.3·bass + 0.55·beat + 0.15·tempo breathing` passed through one more spring
  (70 ms up, 220 ms down), so even its acceleration has no steps; it swings about 0.27
  per beat at 120 BPM.
  A beat starts a pulse that eases in to 1 over 120 ms and fades with a 220 ms time
  constant, a ripple from the drifting point
  (`ScreensaverDrift`, twelve slots, at least 0.35 s apart so active rings finish fading
  even after Matrix's 0.5 s surface delay) and nudges the continuously
  drifting hue. `ScreensaverTempo` establishes the beat period from observed intervals
  before folding occasional missed beats onto it, so slow music does not lock to double
  tempo while visuals breathe in tempo between beats; confidence fades in silence.
  Flow advances at 0.6/s, up to 0.95/s with a full swell.
- `AudioSpectrumAnalyzer` maps band and RMS levels in decibels over 30 dB below peaks that
  fall 2.5 dB/s, never more than 22 dB below the loudest band, with a −56/−64 dBFS gate.
  Beats come from bass-weighted spectral flux of the log spectrum above
  `max(median + 3·MAD, 1.5 · 85th percentile, 0.2 · peak)` over 0.75 s, picked at local
  maxima at least 0.22 s apart and only after half the history has filled; gated silent
  hops advance the onset history with zero flux and zero the prior spectrum so sparse
  drum patterns retain their silence-to-attack onsets.
- Matrix: five crossing wave trains (horizontal, vertical, diagonal) and the beat rings
  form a sea sampled at the surface and at depth; deep water runs 1.4 s ahead and rings
  reach the surface 0.5 s after the deepest layer. Each layer is refracted and rocked in
  Gerstner orbits, lifted by the wave height, and lit by caustic focus; the background has
  light shafts and a faint caustic web. Rain is about 2.5× slower under music; heads glide
  between cells; glyphs cross-fade on separate steady clocks (3×/s at the head and 0.45×/s
  in trails) so head passages never accelerate cycling later in a session.
- Dance in each screensaver: Matrix swells its sea and moves the whole field toward the
  viewer, and a soap-bubble lens at the drifting point (the source of the rings) grows and
  magnifies the rain behind its iridescent rim; ring amplitude is 0.022 at the surface and
  0.027 at depth. Aurora's curtains leap up, fold deeper and brighten their rays. Kaleidoscope
  zooms, turns and reshapes its folds. Nebula narrows its field of view and shifts the fractal
  shape by 0.004. Bubbles zoom. Bloom keeps its own breathing (orbit-trap glow with the bass,
  tempo zoom), which the owner approved as the reference.
- Aurora is now three curtains that fill the sky down to the horizon, with vertical rays, an
  altitude colour gradient, a diffuse glow below each lower edge and stars; beats run a light
  wave along the curtains. Nebula flies a curving path. Kaleidoscope's folds move with slow
  noise and eased rotation, with lines at least 1.2 px. Bloom eases its seed and rotation
  and takes four samples per pixel. Bubbles move on slow oscillators; beat rings shine
  across the film.
- Feedback for Aurora, Kaleidoscope and Nebula: a second colour attachment writes an
  `rgba16Float` history; the next frame reads it warped (Aurora rises, Kaleidoscope turns
  and sinks inward with a max blend, Nebula expands) and blends it with a frame-rate
  independent half-life (80, 120 and 70 ms). Previews and first frames have no history.
- `ScreensaverMetalView` runs at the display's maximum rate, up to 120 Hz, refreshes the
  rate when the window changes screens, snaps frame steps to whole refresh intervals while
  carrying the fractional remainder across frames (`ScreensaverFrameClock`), and only
  presents drawables after a render pass encodes cleanly.

### Verification — 2026-12-06

Environment: macOS 26.5.2, Xcode 26.5, Apple M1 Max.

| Check | Result |
|---|---|
| Screensaver suites (`ScreensaverAudioTests`, motion, monitor, `ScreensaverTests`) | Passed (32 tests on 2026-12-06; 37 tests on 2026-12-07 after review fixes), including isolated kicks across silence, stable Matrix glyph rate minutes into playback, 60 BPM tempo lock and missed-beat resilience, 12-slot ripple lifetime, frame-clock remainder carry, screen-change rate refresh, failed-render guard and the 272-byte uniform layout |
| Full `PlayerMac` test suite | 2026-12-06: 473 total (461 passed, 12 skipped, 0 failed; skips include live Soloist checks). 2026-12-07 review follow-up: 478 total in 84 suites (466 passed, 12 skipped, 0 failed) |
| Analyzer on a dense synthetic mix (pad, bass line, 120 BPM kick) | All 7 kicks after warm-up found, no false beats; the earlier threshold produced 2 false beats from the shimmer of the steady bass |
| `RemoteiOS` build, `generic/platform=iOS`, unsigned | Passed; device run pending (rule 11) |
| `swift-format lint --strict` on PlayerMac, RemoteiOS, Packages, Shared | Passed |
| Offscreen renders and 12 s clips of every screensaver with synthetic music | Checked silent and music frames; Aurora and Bubbles brightness reduced after the first renders |

GPU time per frame at 120 Hz with synthetic music, 120 frames after warm-up:

| Screensaver | 3024×1964, median / p95 | 3840×2160, median / p95 |
|---|---|---|
| Matrix | 2.48 / 2.57 ms | 3.38 / 3.56 ms |
| Aurora | 0.62 / 0.82 ms | 0.84 / 0.85 ms |
| Bloom | 1.40 / 1.45 ms | 1.15 / 1.29 ms |
| Kaleidoscope | 0.93 / 0.99 ms | 1.03 / 1.08 ms |
| Nebula | 1.25 / 1.26 ms | 1.71 / 1.72 ms |
| Bubbles | 0.32 / 0.33 ms | 0.43 / 0.44 ms |

Smoothness: mean luminance change between consecutive frames of each 60 fps clip
(`ffmpeg tblend=difference` + `signalstats`), silence first, then synthetic 120 BPM music.
The music median shows how much the picture moves with the music; a beat that jolts it
shows up as a large frame-to-frame jump in that change ("jolt", relative to the median).
Single frames that a capture-timing artifact duplicated are excluded.

| Screensaver | Silence median | Music median | Music max / median | Jolt |
|---|---|---|---|---|
| Matrix | 2.13 | 4.36 | 2.1 | 0.5 |
| Aurora | 0.03 | 0.44 | 2.6 | 1.1 |
| Bloom | 0.03 | 0.26 | 2.4 | 1.7 |
| Kaleidoscope | 0.23 | 2.82 | 2.3 | 0.9 |
| Nebula | 0.46 | 0.84 | 1.7 | 0.6 |
| Bubbles | 0.17 | 1.65 | 3.2 | 1.2 |

Before the dance, music medians were Aurora 0.13, Kaleidoscope 0.50 and Bubbles 0.31: only
light changed. The first pulse shape (alpha function, steepest at the very start) gave
Bubbles a maximum of 7.2; driving geometry from the eased beat directly gave Bubbles a jolt
of 3.4, which the extra dance spring removed.

After the 2026-12-07 review fixes (12 ripple slots, two glyph clocks) the 4K medians are
Matrix 3.83 ms, Aurora 0.88, Bloom 1.07, Kaleidoscope 0.95, Nebula 1.71 and Bubbles 0.56;
a fresh Matrix clip shows no jolt above 1. Figma page 19 carries stills rendered from these
shaders (music frames at 11.5 s, Bloom at 55 s) and the updated motion notes.

Not yet run: the screensavers in the running app over real Spotify/Soloist and local music,
and whole-app CPU/GPU/energy at 120 Hz.

---

## Matrix Screensaver — 2026-10-29 (history)

Implemented 2026-10-29 after owner approval of
[Figma page 07](https://www.figma.com/design/vvWQ5IQdSuOFw2BebZkS8U/Kinrox?node-id=63-304).
The approved correction to [exit hint 67:491](https://www.figma.com/design/vvWQ5IQdSuOFw2BebZkS8U/Kinrox?node-id=67-491)
is a single three-second appearance per activation. Shipped in Mac 0.3.0 (build 5) on 2026-10-30; companion App Store publication remains separate.

## Behavior

- Mac menu **Screensaver** contains only **Matrix**. It covers the player with
  independent downward green code streams, fading tails, and bright leading glyphs.
  SwiftUI Canvas draws at up to 30 fps while the view exists. The iPhone card uses
  a static preview; the Mac screensaver is animated. Reduce Motion uses a still field.
- A playing movie pauses before Matrix appears. Activation waits for the actual
  mpv pause event, with a five-second error timeout. Starting without media or with
  an already paused movie is immediate.
- The exit hint disappears after three seconds. Mouse movement and repeated menu
  selection do not restore it. Starting a new screensaver session shows it again.
- **Esc** exits Matrix and retains the movie position, pause, and native fullscreen.
  Playback resumes only when the user presses Play. Playback shortcuts and automatic
  next-file playback cannot advance the movie under Matrix. Opening a new file exits
  the screensaver and loads that file normally.
- iPhone **Screensavers** opens the Matrix card, with one start/stop action and a
  movie-pause explanation. Active state includes the paused title and position.
  Turning Matrix off returns to the paused remote. A Mac-initiated start is reflected
  on the remote too. Activation dismisses the ready destination so only the active
  remote screen remains, including Settings and a single Back step to players.
  Controls are disabled during disconnection.

## Integration

- `Shared/Design/MatrixRainView.swift` owns the procedural drawing, using the
  `screensaver/matrix-code` and `screensaver/matrix-head` color tokens.
  Timeline dates are captured by Canvas to invalidate each frame. The timeline
  must not depend on `scenePhase`: the Mac window uses an AppKit `NSHostingView`,
  outside a SwiftUI Scene, and should also keep animating on a second display.
- `PlayerViewModel` owns activation and mpv-confirmed pause; `ScreensaverPresentation`
  owns the cancellable three-second hint. `PlayerWindowController` consumes the first
  plain Esc before AppKit can leave fullscreen. Pairing cards keep priority for Esc;
  starting Matrix dismisses the welcome screen’s Connect iPhone card.
- Protocol v1 adds optional `PlayerState.screensaver` and the `setScreensaver`
  command (`off` / `matrix`). Legacy state encodes exactly as before and decodes
  without the new field. New Mac snapshots always advertise support with a value;
  a missing field disables the new remote controls and explains that Mac needs an update.
- State transitions publish immediately, including inside the position throttle.
  A command acknowledgement never invents active state on the iPhone. Remote starts
  wait for confirmed activation before acknowledgement; failure, cancellation, or
  the five-second timeout returns the existing `internal` protocol error. Other
  incoming commands remain responsive during this wait.
- New user-facing strings are translated in all 30 existing locales. Source keys,
  identifiers, and documentation remain English.

## Automated verification — 2026-10-29

Environment: macOS 26.5.2, Xcode 26.5, Apple Silicon; iPhone 17 simulator on iOS 26.5.

| Check | Result |
|---|---|
| `swift test --package-path Packages/RemoteProtocol` | 120 tests in 21 suites passed |
| Full `PlayerMac` test suite | 130 tests in 27 suites passed |
| Full `RemoteiOS` test suite | 51 tests in 10 suites passed |
| Final `ScreensaverTests` rerun after animation correction | 7 tests passed, including the new real-frame rendering regression |
| Final Mac and iOS Debug builds | Passed |
| `python3 Scripts/check-localization.py` | 30 locales, 263 UI keys |
| Strict Swift formatting lint on screensaver sources and tests | Passed |

Coverage includes legacy JSON byte compatibility, new command/state round trips,
encrypted remote start/stop, pause confirmation and failure, cancellation before
confirmation, blocked EOF advance, no automatic resume, preservation of position and
fullscreen, hint expiration, older Mac capability handling, and demo isolation.
The rendering regression captures two different frames from an AppKit-hosted
window with `scenePhase` set to background, without another state change to trigger
drawing. It honors the host's Reduce Motion setting and does not change it.

The Mac suite uses `DerivedData/MatrixValidation`, because an older loose
`RemoteProtocol.swiftmodule` in the existing default build directory shadowed the
new package framework. Existing artifacts were preserved. The iOS build uses
`DerivedData/MatrixiOS` and the dedicated **Kinrox Matrix QA** simulator
(`D016057C-D2C9-4B23-B69A-946B77EEF1EE`).

```sh
./Scripts/generate.sh
swift test --package-path Packages/RemoteProtocol
xcodebuild -workspace Kinrox.xcworkspace -scheme PlayerMac \
  -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath DerivedData/MatrixValidation \
  -clonedSourcePackagesDirPath DerivedData/SourcePackages test
xcodebuild -workspace Kinrox.xcworkspace -scheme RemoteiOS \
  -configuration Debug \
  -destination 'platform=iOS Simulator,id=D016057C-D2C9-4B23-B69A-946B77EEF1EE' \
  -derivedDataPath DerivedData/MatrixiOS test
python3 Scripts/check-localization.py
```

## Manual acceptance

1. Set Kinrox playback volume to zero, leaving system volume untouched. Open a
   synthetic test movie; select **Screensaver → Matrix** during playback.
2. Confirm the movie pauses, green streams continue falling after the exit hint
   disappears, and moving the pointer does not bring the hint or player controls back.
3. Press Esc: confirm the same paused position. Repeat in native fullscreen and
   confirm the first Esc exits Matrix while the window remains fullscreen.
4. With no movie, confirm Matrix still starts and Esc returns to the welcome screen.
5. On iPhone, open **Screensavers**, start Matrix, and stop it. Confirm the active
   card and return to the paused film at the same position. Repeat with a Mac-initiated
   start, disconnection/reconnection, and an older Mac that has no screensaver support.

The Russian iPhone entry, ready, active, and returned-paused screens were checked
in the simulator's isolated demo mode. Starting paused the demo at 0:43:00;
stopping retained that position and displayed Play.

On Mac, the native menu contained only Matrix. The animated code changed across
successive captures and continued after the hint disappeared. A synthetic five-minute
movie was playing at zero Kinrox volume before activation; Esc returned to the movie
paused at 0:10. Repeating activation in native fullscreen and pressing Esc retained
both 0:10 and fullscreen. Starting without media and returning to the welcome screen
also passed. System volume was untouched.

## Validation boundaries

- No physical iPhone installation or live phone-to-Mac acceptance run in this task.
  Encrypted transport behavior is covered by automated integration tests; simulator
  UI verification uses demo data.
- No validation on macOS 14/15, iOS 17, a projector, or a second display in this task.
- No release, App Store upload, or distribution change is part of this task.

## Review follow-up — 2026-10-29

- Full Mac suite: 133 tests in 27 suites passed. Remote regressions cover delayed
  acknowledgement, pause failure, timeout, cancellation, file opening, and shutdown.
- Full iOS suite: 53 tests in 10 suites passed, including demo playback guards and
  exiting Matrix when opening a recent movie. Protocol suite: 120 tests passed.
- Manual simulator check: start from Screensavers, confirm Settings on the single
  active screen, Back once to players, reopen, then stop and retain the paused position.
  The activation observer runs on the visible destination because SwiftUI can suspend
  updates to the covered remote view.
- Manual isolated Mac build: Connect iPhone → Screensaver / Matrix closes the card;
  Esc returns to welcome without reopening it. No media was played in this check.
- Pairing-card Esc priority was inspected in code; it was not manually exercised
  with a new physical phone in this follow-up.
