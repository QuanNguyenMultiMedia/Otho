<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="art/wordmark-still-dark.svg">
    <source media="(prefers-reduced-motion: reduce)" srcset="art/wordmark-still-light.svg">
    <source media="(prefers-color-scheme: dark)" srcset="art/wordmark-dark.svg">
    <img src="art/wordmark-light.svg" alt="Tonal, its letters stretched by an equalizer curve that moves through the presets Flat, Bass, Voice, Treble, Loudness and Night" width="720">
  </picture>
</p>

<h3 align="center">An equalizer for everything your Mac plays.<br>And a volume slider for each app.</h3>

<p align="center">
  <a href="https://github.com/QuanNguyenMultiMedia/Tonal/releases/latest/download/Tonal.zip"><b>Download for Mac</b></a>
  <br>
  <sub>Free · macOS 15 or later · Apple silicon and Intel · 300 KB</sub>
</p>

<br>

<p align="center">
  <img src="art/panel.png" alt="The Tonal panel: master volume, a ten-band equalizer curve, and volume sliders for Music and Safari" width="420">
</p>

<br>

- **Drag the curve.** Ten bands. Move the dots until it sounds right, or start from one of six presets.
- **Turn one app down.** Safari at 45%, Music at 120%. Every app goes up to 200%.
- **Fix your headphones.** Import their [AutoEQ](https://autoeq.app) profile, a `ParametricEQ.txt` file.
- **Forget it's there.** It lives in the menu bar. No driver, no account, no network code.

## First launch

Tonal isn't notarized by Apple, so macOS blocks it once.

1. Unzip it, move Tonal to Applications and open it. macOS will refuse.
2. Go to **System Settings › Privacy & Security** and choose **Open Anyway**.
3. Allow it to capture system audio. Without that it has nothing to equalize.

> [!NOTE]
> If Tonal ever crashes, your Mac goes silent on purpose, so nothing jumps to full volume in your ears. Unmute to carry on.

## How it works

```mermaid
flowchart LR
    A[Your apps] -->|Core Audio taps| B[Volume per app] --> C[Equalizer] --> D[Soft limiter] --> E[Speakers]
```

About 1,400 lines of Swift and no dependencies. The sound path is in [`AudioEngine.swift`](Sources/Tonal/AudioEngine.swift) and [`EQ.swift`](Sources/Tonal/EQ.swift). The wordmark up top is drawn with the same filter math, in [`wordmark.py`](art/wordmark.py).

## Build it yourself

You need the Swift 6 toolchain, which comes with Xcode 16.

```sh
git clone https://github.com/QuanNguyenMultiMedia/Tonal.git
cd Tonal
TONAL_SIGN_ID=- ./install.sh
```

This builds Tonal, puts it in Applications and opens it. If you have an Apple Development certificate, leave out `TONAL_SIGN_ID=-` and macOS will remember the audio permission between builds.

## License

[MIT](LICENSE). Made by [Quan Nguyen](https://github.com/QuanNguyenMultiMedia).
