# Release privacy audit — 2026-12-14

Scope: application source, the resolved ZIPFoundation 0.9.21 runtime dependency,
and the local adhoc `larkdraw-release-review.xcarchive`. This is a source and
bundle audit, not an App Store Connect validation result.

## Data and network behavior

The application has no account service, analytics SDK, crash upload service,
or application network request implementation found in the source review.
Documents, recovery records, recent-file bookmarks and component libraries
are processed locally. The app manifest declares no tracking or collected data.
The in-app policy is bundled as `PrivacyPolicy.txt`; its public URL is pending.

## Required reason APIs

The application source review found no direct use of UserDefaults, system
uptime, disk-capacity APIs or file timestamp APIs from Apple's required-reason
categories. Review must be repeated if dependencies or API usage change.

ZIPFoundation uses `lstat` in its file metadata and archive operations.
Its own `PrivacyInfo.xcprivacy` declares
`NSPrivacyAccessedAPICategoryFileTimestamp` with SDK reason `0A2A.1`.
The local Archive contains that manifest at
`Contents/Resources/ZIPFoundation_ZIPFoundation.bundle/Contents/Resources/PrivacyInfo.xcprivacy`.
Do not report the entire application as having no required-reason API usage:
the dependency's declaration is part of the shipped bundle.

Apple's authoritative API categories and reasons:
https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype

## Before distribution

- Generate and inspect the privacy report for the Apple Distribution archive.
- Verify manifests and reasons against that exact dependency closure.
- Supply the public privacy policy URL and verify the App Privacy answers in
  App Store Connect match the submitted build.
- Recheck network behavior, embedded SDKs and required-reason APIs after changes.


## Policy accuracy and publication artifact follow-up — 2026-12-14

The bundled English/Chinese policy now identifies the sandbox data location
separately from the local unsandboxed source edition. It describes recovery
retention after failed/interrupted saves, retained installed-library copies after
removing a catalog entry, possible interrupted temporary files, and macOS's own
recent-file list (cleared via File > Open Recent > Clear Menu). The statements
were traced to the current recovery/installation/recent-list code and verified
sandbox container paths, not inferred from store marketing text.

A renewed source search found no direct URLSession/URLRequest/NSURLConnection/
NWConnection, UserDefaults, uptime, disk-capacity or requested file timestamp
keys. This bounded source search does not prove every dependency/system action
is network-free or replace the final signed privacy report. ZIPFoundation's
required-reason manifest remains part of the shipped closure.

`scripts/prepare-store-privacy-page.py` exports the bundled policy to
`.build/store-materials/privacy/index.html`, with a provenance JSON recording
source/page SHA256 and published=false. HTML parsing confirmed all policy lines,
both language sections and absence of scripts/external resources. No website
was published or URL invented. The current source policy SHA256 is
`238443bb292b5907873a8ff14a08e169aa911cafbab121a1f49a459b29fbd4d9`.

`larkdraw-privacy-policy.xcarchive` passes the full archive verifier; its bundled
PrivacyPolicy.txt equals the source byte for byte. This is an adhoc local bundle,
not distribution signing or App Store Connect approval. Changes were policy text
and an export utility, so product unit tests were not redundantly rerun.
No app instance was launched. Public support/privacy URLs and final contact
identity are still required, and the page must be reviewed before hosting.
