<p align="center"><img src="docs/icon.png" width="128" alt="Shrink Ray icon"></p>

# Shrink Ray

A fast, native macOS micro-app for shrinking oversized iPhone and camera photos into email-ready JPEGs — either by dropping images onto the window or by shooting files directly on the Desktop or in any Finder view with a ray gun (`⌥⌘S`).

Built with pure Apple frameworks (SwiftUI, AppKit, ImageIO, Core Graphics, Core Animation, AVAudioEngine). Zero external dependencies, zero network access, zero telemetry.

> **Status:** `v0.3.1` (active development). Part of the **Arsenal Ray Guns** family of native macOS micro-apps alongside [AutoMatte](https://github.com/joseruimemory/AutoMatte) and [ErrorGun](https://github.com/joseruimemory/ErrorGun).

## Features

- **Ray Gun on the Desktop & in Finder (`⌥⌘S`):** press `⌥⌘S` (or click **PISTOLA**) to arm the sight over every screen. Click any image on the Desktop or in Finder (Icons, List, Columns, or Gallery preview) to shrink it in place beside the original — never overwriting your source file. Press `1`, `2`, or `3` while aiming to switch beam power, and `Esc` or right-click to holster.
- **Three calibrated powers:**
  - **Nano (`960 px`, ~82 % JPEG)** — lightweight attachments for email threads (e.g. Proton Mail).
  - **Micro (`1280 px`, ~84 % JPEG)** — crisp everyday sharing.
  - **Macro (`1920 px`, ~86 % JPEG)** — large visual proof with modest file weight.
- **Anti-bloat guard:** if a photo is already smaller than the target bounds and wouldn't meaningfully shrink, Shrink Ray skips re-encoding instead of inflating it.
- **Privacy by default:** strips GPS and camera EXIF metadata unless you explicitly toggle EXIF on.
- **Modular DIN A6 instrument deck (`340 × 480 pt`):** pixel-aligned 4-column (`C1–C4`) layout shared across the Arsenal Ray Guns family, with **Dev › Mostrar Grelha (`⌥⌘G`)**, paste from clipboard (`⌘V`), and synthesized dispersive-spring ray sound (`AVAudioEngine`).

## Building

Requires macOS 14 or later, Xcode 16+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
swift Scripts/make-icon.swift   # optional: regenerates the public fallback icon
xcodegen generate               # generates ShrinkRay.xcodeproj
./Scripts/build-app.sh          # builds build/ShrinkRay.app
```

To run the unit tests:

```sh
xcodegen generate
xcodebuild -project ShrinkRay.xcodeproj -scheme ShrinkRay test
```

> **Accessibility permission:** The Finder/Desktop ray gun uses macOS Accessibility to identify the file under the cursor. Signing with a consistent Developer ID certificate (set `SHRINKRAY_SIGN_IDENTITY` or keep a Developer ID in your keychain) preserves the permission across builds.

## Roadmap

- Custom exact-dimension presets (e.g. `1760 × 780 px` blog headers).
- Bilingual English / European Portuguese UI localization.

## License

MIT. See [LICENSE](LICENSE).
