<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="art/wordmark-still-dark.svg">
    <source media="(prefers-reduced-motion: reduce)" srcset="art/wordmark-still-light.svg">
    <source media="(prefers-color-scheme: dark)" srcset="art/wordmark-dark.svg">
    <img src="art/wordmark-light.svg" alt="Tonal, its letters stretched by an equalizer curve that moves through the presets Flat, Bass, Voice, Treble, Loudness and Night" width="720">
  </picture>
</p>

<h3 align="center">A menu bar equalizer for Mac</h3>

<p align="center">
  <a href="https://github.com/QuanNguyenMultiMedia/Tonal/releases/latest/download/Tonal.zip"><b>Download Tonal</b></a>
  <br>
  <sub>Free, for macOS 15 or later</sub>
</p>

<br>

<p align="center">
  <img src="art/panel.png" alt="The Tonal panel: master volume, an equalizer curve over the live spectrum, headphone correction, and volume sliders for FaceTime, Music and Safari" width="420">
</p>

<br>

Tonal changes the sound of everything your Mac plays, whichever app it comes from. Click the icon in the menu bar and drag the points on the curve, or start from a preset.

- **Each output keeps its own sound.** Headphones and speakers each have their own curve and volume, and Tonal switches when you do.
- **Headphone correction.** Search about 6,000 models and Tonal applies the matching [AutoEQ](https://github.com/jaakkopasanen/AutoEq) profile. You can also import a `ParametricEQ.txt` file.
- **Personal curve.** Play some music and pick between A and B a few times. Tonal builds a curve from what you prefer. It isn't a hearing test.
- **Apps.** Every app has its own volume and equalizer. Tonal can also bring all apps to an even loudness, and turn the others down while someone speaks on a call.
- **Original.** Hold the button to hear the sound without the equalizer, at the same loudness.

## Installing

Unzip the download, drag Tonal to your Applications folder and open it. macOS will block it the first time because the app isn't notarized by Apple. To let it through, open System Settings, go to Privacy & Security, scroll down and click **Open Anyway**.

Tonal will then ask for permission to record system audio. It needs this to change the sound. It doesn't save the audio or send it anywhere. Tonal only goes online to download the headphone list and the profile you pick, both from GitHub.

If Tonal crashes, it mutes your Mac. Without that, every app would jump back to full volume at once. Turn the sound back on and reopen Tonal.

## Building from source

You need Xcode 16 or later.

```sh
git clone https://github.com/QuanNguyenMultiMedia/Tonal.git
cd Tonal
TONAL_SIGN_ID=- ./install.sh
```

The script builds the app, copies it to Applications and opens it. If you have an Apple Development certificate, run `./install.sh` on its own. Otherwise macOS asks for the audio permission again after every build.

Tonal gets its audio from Core Audio process taps, so it doesn't install a driver. That code is in [`AudioEngine.swift`](Sources/Tonal/AudioEngine.swift), and the sound processing is in [`TonalCore`](Sources/TonalCore). `swift test` checks it without playing anything.

## License

[MIT](LICENSE)
