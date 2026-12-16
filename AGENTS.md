# Screeen: notes for working on this repo

A macOS menu bar screenshot tool. The whole app is `macos/main.m` (Objective-C, AppKit + ScreenCaptureKit, no dependencies). Keep it small: no frameworks or packages without asking.

## Layout of main.m

- **Canvas**: the captured image plus a replayable list of edits (pixelate, pen) for undo.
- **Toolbar**: buttons are grouped (tools, pen colours, pen widths, scroll, actions); `refresh` shows/hides groups and lays them out.
- **Overlay**: the full-screen window where the area is picked and edited. Two modes:
  - normal: the frozen screen fills the view (`_imageRect` = bounds);
  - result (`result:YES`): a scroll capture shown shrunk to fit (`_imageRect`, `_scale` = image px per view point); the selection is locked to the whole image and the scroll button is hidden.
  Pen widths and pixelate blocks are in screen points × `backingScaleFactor`, so output looks the same in both modes.
- **ScrollCapture**: automatic scroll capture (see below).
- **App**: status item, ⇧⌘2 hot key (Carbon, needs no Accessibility), permissions, Check for Updates.

## Scroll capture

Press S (or the toolbar button) after selecting an area. The overlay closes, the app hides so the previous app gets focus back, then on a background queue:

1. Capture the area with `SCScreenshotManager` (`sourceRect` in display points, top-left origin), excluding Screeen's own windows (the floating Stop pill).
2. Warp the pointer to the area's centre and post continuous pixel scroll-wheel events (`CGEventPost`, needs Accessibility) for 75% of the area's height.
3. Capture again until two frames in a row match (page has settled).
4. Hash every pixel row. Rows identical at the top/bottom of both frames are sticky header/footer. `FindShift` finds the vertical offset where the most non-flat rows match (≥60%), preferring the offset nearest the requested scroll when content repeats.
5. Drop the previous frame's footer from the result and append the new rows plus the new footer.

Stops when nothing moves (end of page), no offset matches, Esc/Stop, or 30,000 px. The result opens in the overlay's result mode.

The stitching was tested offline with a synthetic page (sticky header and footer, repeated separators, short last scroll) and was byte-identical; that test was not kept. It was also confirmed working on real pages.

Accessibility permission is asked for only when scroll capture is first used, with Screeen's own explanation first. Nothing else needs it.

## Check for Updates

Right-click menu. Calls `https://api.github.com/repos/luckyshot/screeen/releases/latest` only when clicked (the README promises no other network access), compares `tag_name` minus `v` with `CFBundleShortVersionString` (numeric compare) and links to the releases page. It does not download or install.

## Building and testing

- `make` builds `build/Screeen.app` (ad-hoc signed), `make install` copies it to /Applications.
- Quit the running Screeen before reinstalling, or `open` just re-activates the old process: `pkill -x screeen; open /Applications/Screeen.app`.
- Each build has a new ad-hoc signature, so macOS may forget Screen Recording and Accessibility permissions after a reinstall.
- `scripts/make-screenshots.sh` regenerates the README screenshots from made-up content by `#include`-ing main.m. It sets Overlay ivars `_scale` and `_imageRect` via KVC and calls `-select:`, so renaming those breaks it. Re-run it when the toolbar or editor changes.

## Releasing

1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `macos/Info.plist`.
2. Commit and push to `main`.
3. `git tag -a vX.Y.Z -m "Screeen X.Y.Z" && git push origin vX.Y.Z`. The Build workflow makes the `.dmg` and `SHA256SUMS.txt` and publishes the release (takes a few minutes).

The repo uses SHA-256 object format, so CI checks out with plain git instead of `actions/checkout`. `gh` is not installed on the main Mac; check releases with `curl https://api.github.com/repos/luckyshot/screeen/releases/latest`.

## Releases

- 0.1.0: screenshot, pixelate, draw, copy/save.
- 0.2.0: scroll capture, Check for Updates.

## Ideas not done

- Offer an automatic daily update check (off by default), or in-place install (hard: the app isn't notarized).
- Scroll capture: let the editor scroll/zoom a very long result instead of only shrinking it.
