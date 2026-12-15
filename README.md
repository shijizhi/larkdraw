<div align="center">
  <img src="Packaging/MacApp/Brand/larkdraw-app-icon.png" width="128" alt="LarkDraw app icon" />
  <h1>LarkDraw</h1>
  <p><strong>An independent Mac vector editor, recreating Sketch through human–AI collaboration.</strong><br />
  A native workspace for vector ideas.</p>
  <p>
    <img src="https://img.shields.io/badge/platform-Apple%20Silicon-111827?style=flat-square" alt="Apple Silicon" />
    <img src="https://img.shields.io/badge/macOS-13%2B-2563eb?style=flat-square" alt="macOS 13 or later" />
    <img src="https://img.shields.io/badge/license-MIT-10b981?style=flat-square" alt="MIT license" />
    <img src="https://img.shields.io/badge/distribution-source%20only-f59e0b?style=flat-square" alt="Source-only distribution" />
  </p>
  <p>
    <a href="#features">Features</a> ·
    <a href="#build-from-source">Build from source</a> ·
    <a href="#development">Development</a> ·
    <a href="#license">License</a>
  </p>
  <p><strong>English</strong> · <a href="README.zh.md">简体中文</a></p>
</div>

---

<p align="center">
  <img src="docs/screenshots/first-light-workspace.jpg" alt="LarkDraw's native vector editing workspace" width="100%" />
</p>

LarkDraw is an open-source macOS vector design app that recreates core Sketch workflows. It is developed through an iterative conversation between a human maker and AI. The Metal-backed canvas supports editable vector artwork and Sketch document import.

LarkDraw is an independent project and is not affiliated with Sketch or its owner. Human–AI collaboration describes how the app is built. The app does not require an AI service to run.

## Features

- Create and edit vector shapes, paths, text, and artboards in a native Mac app.
- Adjust position, layout, fills, borders, and other visual properties in the inspector.
- Import Sketch documents and continue working with their supported content.
- Work on a Metal-backed canvas designed for local documents.

Sketch document compatibility can vary with the features used in a source file.

## Build from source

**Requirements:** Apple silicon Mac, macOS 13 or later, and Xcode with Swift 6 support.

Clone the repository, then build the direct macOS app target:

```bash
git clone https://github.com/shijizhi/larkdraw.git
cd larkdraw
xcodebuild \
  -project Packaging/Xcode/larkdraw.xcodeproj \
  -scheme larkdraw-direct \
  -configuration Direct \
  -destination 'generic/platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build
```

You can also open `Packaging/Xcode/larkdraw.xcodeproj` in Xcode and select the `larkdraw-direct` scheme with the `Direct` configuration.

The `Direct` configuration runs without App Sandbox by default. The GitHub repository distributes source code only and does not include a signed, ready-to-install app.

## Development

Run the Swift test suite with:

```bash
swift test
```

On an Apple silicon Mac, the full local release checks can be run with:

```bash
bash scripts/check-mac-release.sh
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidance, [SECURITY.md](SECURITY.md) for private vulnerability reporting, and [LICENSES.md](LICENSES.md) for third-party notices.

## License

LarkDraw source code is licensed under the [MIT License](LICENSE), which permits use, modification, redistribution, and commercial use under its terms. The author may also offer an official paid version. See [LICENSES.md](LICENSES.md) for third-party notices.
