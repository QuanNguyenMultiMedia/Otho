<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="art/logo/wordmark-dark.svg">
    <img src="art/logo/wordmark.svg" alt="Otho. The last o is a smiling head wearing an earbud" width="360">
  </picture>
</p>

A free menu bar equalizer for Mac, with separate volume for each app.

**[Download](https://github.com/QuanNguyenMultiMedia/Otho/releases/latest/download/Otho.zip)** for macOS 15 or later

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="art/panel-dark.png">
    <img src="art/panel.png" alt="The Otho panel: an equalizer curve over the live spectrum, the volume, faders for FaceTime, Music and Safari, and rows for headphones, personal curve and microphone" width="840">
  </picture>
</p>

- 32 bands, per ear if you want
- Correction for about 6,000 headphones, from [AutoEQ](https://github.com/jaakkopasanen/AutoEq)
- A different sound for each output and each app
- Imports and exports `ParametricEQ.txt`
- A microphone for calls without echo, noise or the sound of your speakers

## Install

Unzip it, move Otho to Applications and open it. Allow it to record system audio; nothing is saved or sent.

If the sound stops, open Otho again.

For calls, open Microphone in the panel and click Set up. It adds an audio driver, so macOS asks for your password. Then pick Otho Microphone in your call app. If Otho stops, apps that follow the Mac's input go back to it.

Before you delete Otho, click Remove Otho Microphone in the same place.

## Build

Needs Xcode 16.

```sh
git clone https://github.com/QuanNguyenMultiMedia/Otho.git
cd Otho
OTHO_SIGN_ID=- ./install.sh
```

## Tips

Otho is free. If you like it, you can [leave a tip on Ko-fi](https://ko-fi.com/quannguyen9003).

## License

[MIT](LICENSE)
