<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="art/logo/wordmark-dark.svg">
    <img src="art/logo/wordmark.svg" alt="Otho. The last o is a smiling head wearing an earbud" width="360">
  </picture>
</p>

Otho is an equalizer for the Mac menu bar. It works on everything you play, and every app gets its own volume.

**[Download Otho](https://github.com/QuanNguyenMultiMedia/Tonal/releases/latest/download/Otho.zip)** (free, macOS 15 or later)

<p align="center">
  <img src="art/panel.png" alt="The Otho panel in light and dark: an equalizer curve over the live spectrum, the output and headphone correction, the volume, and faders for FaceTime, Music and Safari" width="840">
</p>

## Using it

Click the head in the menu bar and drag the points on the curve. You can have up to 32 of them: bells, shelves, cuts and notches, on both ears or just one.

Your headphones and speakers each keep their own curve and volume. Search for your headphones by model and Otho adds their [AutoEQ](https://github.com/jaakkopasanen/AutoEq) correction under your curve. The list has about 6,000.

Under Personal curve, Tune plays your music two ways and asks which you prefer. After a few rounds you have a curve of your own.

Hold Original to hear the sound without the equalizer, at the same loudness.

Click an app's small curve to give that app its own equalizer. Click the output's name for balance, mono and crossfeed. Settings has keyboard shortcuts, and switches to even out loud and quiet apps and to turn everything else down during a call.

Curves import and export as `ParametricEQ.txt`.

## Installing

Unzip it, move Otho to Applications and open it. Apple hasn't notarized it, so macOS will refuse the first time. Go to System Settings, Privacy & Security, and click Open Anyway.

macOS then asks to let Otho record system audio, and asks again after each update. Otho needs this to reach the sound. It doesn't save or send any of it. It goes online only to GitHub, for the headphone list and profiles and to check for a new version once a day.

If you had Tonal, that was Otho's name up to 1.3. Quit it and put it in the Trash first. Your settings carry over.

## If the sound stops

Open Otho again. If it crashes, it leaves the Mac muted so that nothing jumps to full volume.

If that doesn't help, remove Otho from Screen & System Audio Recording in System Settings, Privacy & Security, then open it and allow it again.

## Building

You need Xcode 16 or later.

```sh
git clone https://github.com/QuanNguyenMultiMedia/Tonal.git
cd Tonal
TONAL_SIGN_ID=- ./install.sh
```

This also installs and opens the app. With an Apple Development certificate, leave out `TONAL_SIGN_ID=-` and macOS won't ask for the audio permission after every build.

There's no audio driver. Otho uses Core Audio process taps, in [`AudioEngine.swift`](Sources/Tonal/AudioEngine.swift). The filters are in [`TonalCore`](Sources/TonalCore), and `swift test` checks them without playing anything.

## License

[MIT](LICENSE)
