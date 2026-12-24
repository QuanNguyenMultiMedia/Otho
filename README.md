<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="art/logo/wordmark-dark.svg">
    <img src="art/logo/wordmark.svg" alt="Otho. The last o is a smiling head wearing an earbud" width="360">
  </picture>
</p>

<h3 align="center">A menu bar equalizer for Mac</h3>

<p align="center">
  <a href="https://github.com/QuanNguyenMultiMedia/Tonal/releases/latest/download/Otho.zip"><b>Download Otho</b></a>
  <br>
  <sub>Free, for macOS 15 or later</sub>
</p>

<br>

<p align="center">
  <img src="art/panel.png" alt="The Otho panel in light and dark: an equalizer curve over the live spectrum, the output and headphone correction, the volume, and faders for FaceTime, Music and Safari" width="840">
</p>

<br>

Otho changes the sound of everything your Mac plays, whichever app it comes from. Click the icon in the menu bar and drag the points on the curve, or start from a preset.

- **A full parametric equalizer.** Up to 32 bands per curve: bells, shelves, low and high cuts, and notches. Any band can work on both ears or just one. The live spectrum runs behind the curve.
- **Each output keeps its own sound.** Headphones and speakers each have their own curve, volume and balance, and Otho switches when you do. Click the output's name to change it, or to turn on mono or crossfeed.
- **Headphone correction.** Search about 6,000 models and Otho applies the matching [AutoEQ](https://github.com/jaakkopasanen/AutoEq) profile. You can also import and export `ParametricEQ.txt` files.
- **Personal curve.** Play some music and pick between A and B a few times. Otho builds a curve from what you prefer. It isn't a hearing test.
- **Apps.** Every app has its own volume and equalizer. Otho can also bring all apps to an even loudness, and turn the others down while someone speaks on a call.
- **Original.** Hold the button to hear the sound without the equalizer, at the same loudness.
- **Shortcuts.** Set your own keys to turn the equalizer on or off, move to the next preset, or hear the original.

## Installing

Unzip the download, drag Otho to your Applications folder and open it. macOS will block it the first time because the app isn't notarized by Apple. To let it through, open System Settings, go to Privacy & Security, scroll down and click **Open Anyway**.

Otho will then ask for permission to record system audio. It needs this to change the sound. It doesn't save the audio or send it anywhere. Otho only goes online for three things, all on GitHub: the headphone list, the profile you pick, and a daily check for a new version.

When a new version is out, a link to it appears at the bottom of the panel. macOS asks for the audio permission again after an update. If there's no sound or no effect, remove Otho from the list in System Settings, Privacy & Security, Screen & System Audio Recording, and open it again.

If Otho crashes, it mutes your Mac. Without that, every app would jump back to full volume at once. Reopen Otho and the sound comes back.

Otho was called Tonal up to 1.3. To move over, quit Tonal, put it in the Trash and open Otho. Your settings carry over.

## Building from source

You need Xcode 16 or later.

```sh
git clone https://github.com/QuanNguyenMultiMedia/Tonal.git
cd Tonal
TONAL_SIGN_ID=- ./install.sh
```

The script builds the app, copies it to Applications and opens it. If you have an Apple Development certificate, run `./install.sh` on its own. Otherwise macOS asks for the audio permission again after every build.

Otho gets its audio from Core Audio process taps, so it doesn't install a driver. That code is in [`AudioEngine.swift`](Sources/Tonal/AudioEngine.swift), and the sound processing is in [`TonalCore`](Sources/TonalCore). `swift test` checks it without playing anything.

## License

[MIT](LICENSE)
