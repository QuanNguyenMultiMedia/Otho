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
  <img src="art/panel.png" alt="The Tonal panel: master volume, a ten-band equalizer curve, and volume sliders for Music and Safari" width="420">
</p>

<br>

Tonal changes the sound of everything your Mac plays, whichever app it comes from. You can also set the volume of each app separately, so the music can stay low while a video call is loud.

Click the icon in the menu bar and drag the points on the curve. There are a few presets to start from, and you can save your own. If [AutoEQ](https://autoeq.app) has a profile for your headphones, download it as `ParametricEQ.txt` and import it from the preset menu.

## Installing

Unzip the download, drag Tonal to your Applications folder and open it. macOS will block it the first time because the app isn't notarized by Apple. To let it through, open System Settings, go to Privacy & Security, scroll down and click **Open Anyway**.

Tonal will then ask for permission to record system audio. It needs this to change the sound. It doesn't save the audio or send it anywhere.

If Tonal crashes, it mutes your Mac. Without that, every app would jump back to full volume at once. Turn the sound back on and reopen Tonal.

## Building from source

You need Xcode 16 or later.

```sh
git clone https://github.com/QuanNguyenMultiMedia/Tonal.git
cd Tonal
TONAL_SIGN_ID=- ./install.sh
```

The script builds the app, copies it to Applications and opens it. If you have an Apple Development certificate, run `./install.sh` on its own. Otherwise macOS asks for the audio permission again after every build.

Tonal gets its audio from Core Audio process taps, so it doesn't install a driver. That code is in [`AudioEngine.swift`](Sources/Tonal/AudioEngine.swift), and the filters are in [`EQ.swift`](Sources/Tonal/EQ.swift).

## License

[MIT](LICENSE)
