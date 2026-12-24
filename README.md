<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="art/logo/wordmark-dark.svg">
    <img src="art/logo/wordmark.svg" alt="Otho. The last o is a smiling head wearing an earbud" width="360">
  </picture>
</p>

Otho is a free equalizer for your Mac. It sits in the menu bar and changes how everything sounds: Spotify, YouTube, calls, all of it.

**[Download it here](https://github.com/QuanNguyenMultiMedia/Tonal/releases/latest/download/Otho.zip)**. You'll need macOS 15 or later.

<p align="center">
  <img src="art/panel.png" alt="The Otho panel in light and dark: an equalizer curve over the live spectrum, the output and headphone correction, the volume, and faders for FaceTime, Music and Safari" width="840">
</p>

Pick a preset or drag the dots until it sounds good. Hold **Original** if you want to check you've actually made it better.

Got decent headphones? Look them up. There are about 6,000 in there, thanks to [AutoEQ](https://github.com/jaakkopasanen/AutoEq), and Otho will correct for yours. Your speakers keep their own sound, so you can switch between them without redoing anything.

Not sure what you like? Put some music on and hit **Tune**. You choose between A and B a few times, and Otho works out the curve.

One app too loud? Turn just that one down. You can give it its own EQ too.

And if you're picky, you get 32 bands, separate left and right, crossfeed, and `ParametricEQ.txt` import and export.

## Your Mac will complain the first time

I haven't paid Apple to notarize it. Open Otho once, then go to System Settings, Privacy & Security, and click **Open Anyway**.

It'll also ask to record your system audio, because that's how it gets hold of the sound. Nothing gets saved or sent anywhere. You'll have to say yes again after each update, sorry.

Coming from Tonal? Same app, new name. Quit Tonal and bin it before you open Otho. Your settings will still be there.

## No sound?

Open Otho again. If it crashes, it mutes your Mac so you don't get blasted at full volume.

Still nothing? In Privacy & Security, under Screen & System Audio Recording, remove Otho, then open it and allow it again.

## Build it yourself

With Xcode 16 or later:

```sh
git clone https://github.com/QuanNguyenMultiMedia/Tonal.git
cd Tonal
TONAL_SIGN_ID=- ./install.sh
```

There's no driver to install. It's all Core Audio process taps, and [`AudioEngine.swift`](Sources/Tonal/AudioEngine.swift) is the place to start reading.

Found a bug? [Tell me](https://github.com/QuanNguyenMultiMedia/Tonal/issues).

## License

[MIT](LICENSE)
