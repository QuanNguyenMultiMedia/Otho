<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="art/logo/wordmark-dark.svg">
    <img src="art/logo/wordmark.svg" alt="Otho. The last o is a smiling head wearing an earbud" width="360">
  </picture>
</p>

A free menu bar equalizer for Mac, with separate volume for each app.

**[Download](https://github.com/QuanNguyenMultiMedia/Tonal/releases/latest/download/Otho.zip)** for macOS 15 or later

<p align="center">
  <img src="art/panel.png" alt="The Otho panel in light and dark: an equalizer curve over the live spectrum, the output and headphone correction, the volume, and faders for FaceTime, Music and Safari" width="840">
</p>

- 32 bands, per ear if you want
- Correction for about 6,000 headphones, from [AutoEQ](https://github.com/jaakkopasanen/AutoEq)
- A different sound for each output and each app
- Imports and exports `ParametricEQ.txt`

## Install

The app isn't notarized. Open it once, then click Open Anyway in System Settings, Privacy & Security. Allow it to record system audio; nothing is saved or sent.

If you have Tonal, the old version, quit and delete it first. Your settings stay.

If the sound stops, open Otho again.

## Build

Needs Xcode 16.

```sh
git clone https://github.com/QuanNguyenMultiMedia/Tonal.git
cd Tonal
TONAL_SIGN_ID=- ./install.sh
```

## License

[MIT](LICENSE)
