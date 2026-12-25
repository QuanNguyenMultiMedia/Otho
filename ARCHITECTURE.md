# Otho for Mac

A menu bar equalizer. macOS 15+, SwiftPM, no dependencies. Product `Otho`, target `Tonal`, engine `TonalCore`.
"Tonal" is the old name. It stays in the code, the bundle id, the settings, `~/Library/Application Support/Tonal` and the log `~/Library/Logs/Tonal/tonal.log`: changing any of them loses people's settings or the audio permission.

All apps → Core Audio process taps → a private aggregate device → `DSP` → the real output. No driver.

## Where things are

`Sources/TonalCore`: pure logic, all of it tested. The iPhone app compiles it too.
- `DSP.swift` the render path: strips → mix → output EQ → stage → limiter → fade. `FilterBank`, `Limiter`, `Loudness`, `Stage`
- `EQ.swift` bands, presets, curves, ParametricEQ.txt. `SavedState.swift` everything remembered. `Sound.swift` has `OutputProfile`: one sound per output, where a change by hand becomes that output's own "Custom"
- `RouteRetry`, `RestRule` when a route is tried again and when it rests

`Sources/Tonal`: the app.
- `Store.swift` owns all state. Views read it and call it
- `AudioEngine.swift` the taps and routes. `Watchdog.swift` the second process that keeps a crash from turning into a jump in volume. `CapturePermission.swift`
- `StatusPanel.swift` the menu bar icon and window. `PanelView.swift` the panel, top to bottom. `CurveEditor.swift` the curve, its points, the list of sounds and saving presets
- `Look.swift` sizes, gaps, `Word` and `Press` buttons, faders. `Snapshot.swift` pictures, films and key presses for checking
- `Face/` the head, drawn curve, motion, splash, tips and `Form.metal`. Shared with the iPhone app, so a change here shows there too

`art/logo/build.py` writes the logo files and the head's curves.

## Commands

- `./check.sh <folder> [name]` tests, keyboard, and pictures of the panel in dark and light. Run it before every commit
- `Otho --motion <folder> [name]` films a change, a picture every 50 ms (debug binary, after `shader.sh`)
- `./install.sh` builds, signs, replaces and reopens /Applications/Otho.app
- `./package.sh` builds `build/Otho.zip` for a release and stops if it holds a path or name from this Mac

A new state of the panel gets an entry in `states` in `Snapshot.swift`.

## Rules the sound depends on

- The render path never allocates, locks or logs. It reports through counters that `Store` logs once a second.
- A new route starts before the old one ends. The other way round every app plays unfiltered for about 300 ms.
- Every level change ramps, about 30 ms.
- A tap without the audio permission starts normally and delivers silence, so check the permission first.
- Sign with one stable identity. The permission belongs to the signature, and ad-hoc builds lose it each time.
- Tap an app that isn't running by bundle ID (macOS 26). Leave alone a process playing to another device: it may be replaying Otho's own output.
- An aggregate can't contain another, so a Multi-Output Device is taken apart first.
- A crash silences the output and reopens Otho. A Force Quit leaves it closed and lowers the output to Otho's level. A deliberate quit writes a marker first.
- Tries after a failure slow down and end, as each one cuts the sound for a few seconds.

## Rules the panel depends on

- The panel is laid out at full height and the window only uncovers it. Laid out while the window moves, it shakes.
- Things open right under what was clicked. No sheets, popovers or cards over the panel.
- What opens or closes with an animation must be part of `Room` in `PanelView`.
- Red means in the sound, or the current choice. Everything else is ink or soft.
- Colours, sizes, gaps and speeds come from `Look`, `Font.otho` and `Motion`. With Reduce Motion on, nothing travels.
- A label keeps its name and place while its section is open.
- `.onDisappear` on a `Group` lands on each of its children, so it also runs when one gives way to another. Put it on a real container.
- A clear colour in `Form.metal` must come back premultiplied, or the edge shows a white line.
