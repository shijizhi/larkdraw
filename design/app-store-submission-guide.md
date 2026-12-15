# Mac App Store submission handoff

Status: local build and preparation tools exist. No distribution-signed build,
exported Store package, upload validation, TestFlight acceptance or submission
has been completed. Local checks are not Apple's validation.

## Confirmed product decisions

- Product: larkdraw; Bundle ID: `com.larkdraw.visualeditormac`.
- First release: Apple Silicon, minimum macOS 13, version `0.1.0`.
- Mac App Store: paid sandbox build. GitHub: MIT source only, with no binary.
- The approved blue/white tangram bird is the application icon. Publisher
  confirmed authorship of the source artwork.

## Account holder inputs still required

- Apple Developer team, application and installer distribution signing access,
  App Store Connect app record and upload permission.
- Public support and privacy-policy URLs, final contact/copyright identity,
  price, regions, age-rating and export-compliance answers.
- Before the first upload, confirm the app record uses the permanent Bundle ID
  `com.larkdraw.visualeditormac` and choose its one-time SKU. App Store Connect
  associates builds by Bundle ID, version, and build number; Apple says the
  Bundle ID cannot be changed after a build is uploaded.
- Complete the app-level age rating and content-rights declaration, and make
  the App Store Connect primary category agree with the Xcode category. Confirm
  export-compliance answers against the exact shipped build. If distribution in
  the EU or China mainland is selected, check the applicable trader/contact and
  regional filing requirements before enabling those storefronts.
- Set the paid price, tax category, and initial country/region availability in
  App Store Connect before submission.
- Completion of applicable paid-app agreements, tax and banking information in
  App Store Connect by the account holder. Do not commit account credentials,
  certificates, private keys or personal review contact details.

Apple describes the roles and supported upload methods in
[Upload builds](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/).
[App and compliance information](https://developer.apple.com/help/app-store-connect/reference/app-information/app-and-compliance-information/)
documents the Bundle ID, age-rating, content-rights and category fields.
Regional disclosures are described in that same reference; determine their
applicability from the selected territories and publisher status.
Apple's [publishing workflow](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/overview-of-publishing-your-app-on-the-app-store)
also requires choosing a price and tax category before the app can be submitted.
Provisioning can be managed by Xcode's automatic signing workflow:
[App Store profiles](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile).

## Local archive check

Use Xcode with Swift 6 support and Python 3.9 or newer for these scripts.
From the repository root:

```sh
scripts/archive-mac-app.sh local .build/archives/larkdraw-candidate.xcarchive
python3 scripts/check-release-tools.py .build/archives/larkdraw-candidate.xcarchive
python3 scripts/check-app-store-listing.py
```

The listing checker enforces the current name, subtitle, promotional text,
description and keyword limits for both draft locales. Before account entry, also
run `python3 scripts/check-app-store-listing.py --require-publisher-fields`;
that mode intentionally fails until the public HTTPS policy/support URLs and
final copyright identity are supplied. Neither mode verifies App Store Connect
acceptance, fetches URL contents, or checks claims against the final signed build.

The archive script writes a sibling `.verification.json` report. The verifier
checks the signed bundle, identity/version/document metadata, arm64-only
Mach-O, minimum macOS declaration and binary load command, expected sandbox
permissions, absent debugging exceptions, ten icon variants, resource bundles,
privacy policy/licences and ZIPFoundation's required-reason manifest.
It does not demonstrate macOS 13 runtime compatibility or full privacy/API
coverage. Its output explicitly records whether a distribution signature was
checked.

The release-tool tests modify temporary copies only. They reject a wrong Bundle
ID, wrong minimum system, removed signed resource, adhoc distribution attempt,
output traversal and invalid command mode. Test team IDs are configuration
fixtures and never used to sign or upload.

## Distribution archive and local export

Configure the real team in the shell; replace the example value before running:

```sh
export MAC_APP_DEVELOPMENT_TEAM=YOURTEAMID
export MAC_APP_BUILD_VERSION=2
# Set only when Xcode is authorized to obtain/update signing assets:
export MAC_APP_ALLOW_PROVISIONING_UPDATES=1

scripts/archive-mac-app.sh app-store .build/archives/larkdraw-store.xcarchive
scripts/export-mac-app-store.sh prepare .build/archives/larkdraw-store.xcarchive .build/store-exports/build-2
scripts/export-mac-app-store.sh export .build/archives/larkdraw-store.xcarchive .build/store-exports/build-2
```

`YOURTEAMID` is a placeholder, not a working team. Archive signing defaults to
the Apple Distribution selector; `MAC_APP_SIGNING_IDENTITY` can select a valid
installed Mac App Store application certificate when necessary. The distribution
gate rejects adhoc, development and Developer ID signatures, mismatched teams,
and debugging entitlements.

`prepare` generates and validates options only. It can inspect a local archive
but that does not make the archive distributable. `export` first requires the
distribution gate, then invokes `xcodebuild -exportArchive` with
`method=app-store-connect` and `destination=export`. Build-number management is
disabled so the selected build number remains explicit. It requires a new
output directory if a `.pkg` is already present. It checks installer signing
and writes `SHA256SUMS`. Neither mode uploads anything.

The method/option names are checked against this machine's `xcodebuild -help`.
Apple documents `.pkg` and export-option artifacts in
[Archive export files](https://help.apple.com/xcode/mac/current/en.lproj/deva1f2ab5a2.html).
The successful signed-export path remains unverified until real signing access
is available. Keep Xcode export/signing logs with that release's evidence.

## Privacy report and Store materials

In Xcode Organizer, select the exact signed archive and use its context menu's
Generate Privacy Report action. Compare the aggregate report with
`design/privacy-audit.md`, both shipped manifests and the App Privacy answers.
Apple describes this report in
[Integrate privacy into your development process](https://developer.apple.com/videos/play/wwdc2025/246/).

Use `design/app-store-listing-draft.md` for the two-language listing draft and
`design/app-review-notes.md` for concrete reviewer steps. Supply public URLs
that open without login, using the bundled policy text as the policy source.
Use `design/app-store-support-page-draft.md` as the bilingual support-page
content draft; replace its contact and policy URL placeholders before hosting.
Capture final screenshots from the submitted build and original sample designs.
Do not use private imported customer documents or incomplete feature claims.

Apple currently accepts Mac screenshots at 1280×800, 1440×900, 2560×1600 or
2880×1800; keep a consistent 16:10 composition. Source:
[Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/).
Suggested sequence: vector drawing/inspector, original multicolor typography,
layer organization and export. Screenshots are not yet prepared for submission.

Place 1–10 final-build JPEG/PNG screenshots in
`.build/store-materials/screenshots/`. Before handing off submission assets,
run `bash scripts/check-store-submission-assets.sh`. It checks both locales'
publisher fields and screenshot file count, decodability, accepted dimensions
and alpha-channel absence. It cannot establish that images show the submitted
build or satisfy App Review's accuracy rules; review each image against the
final signed build before upload.

## Upload and TestFlight gate

Use Organizer's distribution/upload workflow or upload the exported package
with Transporter. Save Apple's validation messages and wait for build processing
in App Store Connect. Fix every blocking upload issue; a local signature check
does not prove the build is accepted.

Install the processed TestFlight build in a clean user account. Complete the
document workflows, crash recovery, grant/revoke/reselect access, import and
export cases in the release plan. Verify on the minimum supported macOS and
other supported Apple Silicon systems. Check large documents and Metal
validation/performance using the actual installed build.

Only after these gates pass, attach the tested build and final metadata,
screenshots, review contact and policy/support URLs. The account holder chooses
the final paid price/regions and performs submission/release. Never label a
local adhoc archive or an unprocessed upload as ready for sale.

## GitHub source publication

Run `scripts/prepare-public-source-repo.sh` from the final committed tree. It
creates and verifies a clean, one-commit candidate under
`.build/public-source-preview/`, with the same tree as the source commit and no
remote. Review that candidate and its source archive before publishing. After
GitHub authentication, create the new public repository from inside the
candidate directory:

```sh
gh repo create larkdraw --public --source=. --remote=origin --push
```

GitHub CLI authentication is separate from Git's push authentication. If `gh`
is unavailable, create an empty public `larkdraw` repository from the already
signed-in GitHub website (do not initialize it with a README, license, or
`.gitignore`), then push the reviewed candidate:

```sh
git remote add origin https://github.com/OWNER/larkdraw.git
git push -u origin main
```

Replace `OWNER` with the GitHub account or organization that owns the new
repository. This pushes only the sanitized candidate; do not run these commands
from the private working repository.

Do not push the private repository history containing removed Sketch assets.
The snapshot contains source/resources/licenses, not an installable app. The
command above is the explicit public upload step; neither source-preparation
script publishes or uploads anything.

For the first sanitized snapshot, subsequent source-only releases, version tags,
and bilingual release notes, follow [the GitHub source release procedure](github-source-release.md)
and [the release notes template](github-source-release-template.md). GitHub
releases must not contain App Store builds or other installable app binaries.


## Preparing the public policy page

Run `python3 scripts/prepare-store-privacy-page.py`. Review
`.build/store-materials/privacy/index.html`, generated from the same bilingual
`Packaging/MacApp/PrivacyPolicy.txt` used by the application. The adjacent
provenance JSON records hashes and is a local review artifact; publish only the
HTML after confirming final support/contact information. This command performs
no hosting, upload or account changes.

Supply the resulting publisher-controlled public privacy URL and a support URL
with actual contact/help information in App Store Connect. Recheck the public
page without sign-in and against the exact submitted build. If policy practices
or contact text change, update the source, regenerate the page and rebuild the
Archive so bundled and public versions stay consistent. The support URL,
contact, copyright and pricing questions remain account-holder inputs.


## Original review document and screenshot scene

Regenerate with `bash scripts/prepare-review-example.sh`; use the original
`Examples/First Light.vdesign` as a starting point and Save As a working copy.
The script produces a review ZIP/checksum under `.build/store-materials/review/`
and SVG artifact checks under `.build/review-example-previews/`. Check actual
application opening/editing/export on the submitted build before supplying the
ZIP or using this scene for screenshots. The independent previews are not App
Store screenshots. Validation and current limitations are in
`design/review-example-validation.md`.
