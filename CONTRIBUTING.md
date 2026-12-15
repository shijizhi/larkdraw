# Contributing

Thanks for helping improve larkdraw. Please open an issue to discuss a
substantial change before investing in a pull request. Keep changes focused and
include a regression test for behavior changes when practical.

## Build and verify

Requirements: macOS 13 or later and Xcode with Swift 6 support.

Build the local direct configuration without signing:

```sh
xcodebuild \
  -project Packaging/Xcode/larkdraw.xcodeproj \
  -scheme larkdraw-direct \
  -configuration Direct \
  -destination 'generic/platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build
```

Run the portable test suite with `swift test`. Before proposing a release
change, run `bash scripts/check-mac-release.sh` on Apple Silicon. This also
creates a local sandbox archive; it does not sign or publish an app. Optional
Sketch fixture tests require private source documents and are not part of the
public repository.

For canvas rendering changes, read the repository's `AGENTS.md` first and keep
canvas rasterization and compositing in the existing Metal pipeline. Import
changes must follow the serialized Sketch data semantics and include focused
regression coverage.

## License

By submitting a contribution, you agree that it is offered under the project's
MIT license and that you have the right to submit it. You retain copyright in
your contribution. MIT permits commercial use and redistribution. The project
does not currently require a copyright assignment or a separate agreement for
dual licensing; any future change to contribution terms will be announced
before accepting contributions under those terms.
