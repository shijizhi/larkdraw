# LarkDraw

**An independent Mac vector editor, recreating Sketch through human–AI collaboration.**

LarkDraw is an open-source macOS vector design app developed through a
conversational AI workflow. Its Metal-backed canvas supports importing Sketch
documents.

**中文：** 一款独立的 Mac 矢量设计应用，通过人机协作复刻 Sketch。

## Interface preview

![LarkDraw editing the First Light vector design](docs/screenshots/first-light-workspace.jpg)

## Build from source

Requirements: macOS 13 or later and Xcode with Swift 6 support.

The GitHub source build runs without App Sandbox by default. In Xcode, open
`Packaging/Xcode/larkdraw.xcodeproj` and select the `larkdraw-direct` scheme.
Its `Direct` configuration targets Apple Silicon and uses a separate Bundle ID
(`com.larkdraw.visualeditormac.direct`). The separate `larkdraw` / `AppStore`
configuration enables App Sandbox for the planned Mac App Store build. This
repository does not publish a signed GitHub application binary.

Build the app target from Terminal:

```sh
xcodebuild \
  -project Packaging/Xcode/larkdraw.xcodeproj \
  -scheme larkdraw-direct \
  -configuration Direct \
  -destination 'generic/platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build
```

The paid Mac App Store build uses the separate `larkdraw` scheme and `AppStore`
configuration. It enables App Sandbox and is signed with the developer's
Apple Distribution team. The GitHub source tree does not contain its
credentials or publish that binary.

GitHub releases are source-only snapshots with checksums and release notes.
They are not signed or notarized installable macOS apps; the official paid app
is intended to be distributed through the Mac App Store.

For repeatable sandbox archives, local release checks and the account holder's
signing/export steps, see [the submission guide](design/app-store-submission-guide.md).
The release scripts require Python 3.9 or newer. Their checks do not replace
App Store Connect validation or TestFlight acceptance.

## Release checks

On an Apple Silicon Mac, run `bash scripts/check-mac-release.sh` to run the
portable tests, create a local sandbox archive and exercise its release gates.
Each run writes a separate directory under `release-check-reports/`;
`latest-run.txt` identifies the newest one. Reports include test inventory, xUnit
results, checked execution/skip counts, the failed stage and exit code, and
archive verification. Failed runs are retained and never automatically retried.
The GitHub Actions workflow runs the same
command on a fresh macOS runner and uploads only diagnostic reports, never an
application binary. A local pass does not prove a hosted CI pass, distribution
signing, Metal runtime acceptance or macOS 13 compatibility.

Third-party Sketch samples are optional private inputs and are not distributed.
Their tests are explicitly skipped unless `LARKDRAW_SKETCH_FIXTURES` points to a
directory containing their original relative filenames. Once enabled, a missing
file fails the test. Run `LARKDRAW_SKETCH_FIXTURES=/path/to/samples swift test` to
include them. Optional document benchmarks use `LARKDRAW_BENCH_SKETCH_URL`.
The release check script disables both inputs to keep its test scope portable.

## License

Original LarkDraw source code is licensed under MIT. This preserves the
copyright holder's ability to sell an official App Store build, while also
allowing recipients to build, use, and redistribute the source commercially.
See [LICENSES.md](LICENSES.md) for the exact scope and third-party notices.
See [CONTRIBUTING.md](CONTRIBUTING.md) for build, test, and contribution
guidance, and [SECURITY.md](SECURITY.md) for private vulnerability reporting.

The current source tree uses project-generated fill textures. Earlier private
Git history contains removed Sketch assets and must not be published. Use
`scripts/prepare-source-release.sh` to export a committed source snapshot
without history into `.build/source-release/`, then initialize a new public
repository from that snapshot. The release check rejects known private folders,
Sketch document packages, build products, and common compiled binaries. Do not
push this private repository's history.
