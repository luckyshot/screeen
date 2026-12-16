<p align="center">
  <img src="assets/screeen.png" width="160" height="160" alt="Screeen icon">
</p>

<h1 align="center">Screeen</h1>

<p align="center">
  <b>Screenshot, pixelate, share. A tiny, native screenshot tool for the Mac menu bar.</b>
</p>

<p align="center">
  <a href="https://github.com/luckyshot/screeen/releases/latest"><img src="https://img.shields.io/github/v/release/luckyshot/screeen?label=download" alt="Download"></a>
  <a href="https://github.com/luckyshot/screeen/actions/workflows/build.yml"><img src="https://github.com/luckyshot/screeen/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20·%20Apple%20Silicon-blue" alt="macOS 14+, Apple Silicon">
  <img src="https://img.shields.io/badge/size-~110%20KB-brightgreen" alt="About 110 KB">
</p>

---

Need to share a screenshot without showing an email address, a token or someone's name? Press **⇧⌘2**, drag over the area, pixelate the private bits and press **Return**. The image is on your clipboard, ready to paste.

<p align="center">
  <img src="assets/screenshot-pixelate.png" width="760" alt="Screeen with an area selected, an email address and an API key pixelated, and the toolbar below the selection">
</p>

## Why Screeen

- **Tiny.** About 110 KB. It uses about 12 MB of memory while it waits in the menu bar, and frees the screenshot as soon as you're done.
- **Instant.** Written in Objective-C against AppKit and ScreenCaptureKit. No Electron, no web view, no runtime, no dependencies.
- **Private.** No accounts, no telemetry, and no network access unless you choose Check for Updates. Your screenshots never leave your Mac.
- **Pixelates, doesn't blur.** Blurred text can sometimes be recovered. Pixelation averages it away.

## Features

- **Select any area** of the screen with a crosshair. The size is shown as you drag.
- **Pixelate** private details by dragging over them.
- **Scroll capture** a long page: Screeen scrolls the area for you and stitches it into one tall image, keeping sticky headers and footers only once.
- **Draw** freehand to point at things, in six colours and three thicknesses.
- **Copy** to the clipboard or **save as PNG**, in your usual screenshot folder with macOS's usual file name.
- **Undo** as many times as you like.
- **Global shortcut** ⇧⌘2, from any app.
- **Open at Login**, one click in the menu.
- Retina screenshots stay sharp and paste at their on-screen size.

<table>
  <tr>
    <td width="50%"><img src="assets/screenshot-draw.png" alt="Drawing a red circle, with the colour and thickness options shown in the toolbar"></td>
    <td width="50%"><img src="assets/screenshot-result.png" alt="The finished screenshot, as copied to the clipboard"></td>
  </tr>
  <tr>
    <td align="center"><sub>Draw to point things out</sub></td>
    <td align="center"><sub>The result, copied to your clipboard</sub></td>
  </tr>
</table>

<p align="center">
  <img src="assets/screenshot-scroll.png" width="560" alt="A long web page stitched together by scroll capture, open in the editor with the toolbar beside it">
  <br><sub>Scroll capture stitches a whole page into one image, ready to pixelate and share</sub>
</p>

## Install

1. Download the `.dmg` from the [latest release](https://github.com/luckyshot/screeen/releases/latest).
2. Open it and drag **Screeen** to **Applications**.
3. Open Screeen. A viewfinder icon appears in the menu bar.
4. The first time, macOS asks for **Screen & System Audio Recording** permission. Turn Screeen on in System Settings › Privacy & Security, then quit and reopen Screeen.

Scroll capture also needs **Accessibility** permission, to send scroll events. macOS asks for it the first time you use it.

The app is not notarized. If macOS blocks it, follow [Apple's instructions for opening an app you trust](https://support.apple.com/en-us/102445).

## Use

Click the menu bar icon or press **⇧⌘2**. The screen freezes and dims. Drag to select an area, and a small toolbar appears next to it.

| | Action | Shortcut |
|---|---|---|
| ▦ | Pixelate: drag inside the selection | P |
| ✎ | Draw: pick a colour and thickness, then draw | D |
| ⤋ | Scroll capture: scroll the area and stitch it into one long image. Esc or Stop ends it early | S |
| ⧉ | Copy to clipboard and close | Return or ⌘C |
| ⤓ | Save as PNG and close | ⌘S |
| | Undo | ⌘Z |
| | Select the whole screen | ⌘A |
| | Pick a different area | Drag outside the selection |
| | Cancel | Esc |

Right-click the menu bar icon for **Open at Login**, **Check for Updates…** and **Quit**.

## Build from source

```sh
make            # builds build/Screeen.app
make install    # copies it to /Applications
```

Needs the Xcode Command Line Tools (`xcode-select --install`). The whole app is one file, [`macos/main.m`](macos/main.m). `scripts/make-icons.sh` regenerates the icon from [`assets/screeen.svg`](assets/screeen.svg), and `scripts/make-screenshots.sh` regenerates the screenshots above by running the app's code over a made-up desktop.

To publish a release, set the same version in [`macos/Info.plist`](macos/Info.plist) (`CFBundleShortVersionString`, and bump `CFBundleVersion`), commit, then push a tag like `v1.0.0`. GitHub Actions builds the `.dmg` and attaches it to the release, and **Check for Updates…** starts offering it.

## License

[MIT](LICENSE)
