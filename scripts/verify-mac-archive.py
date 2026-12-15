#!/usr/bin/env python3
"""Inspect a built larkdraw archive. This is not App Store Connect validation."""
import argparse
import hashlib
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path


def run(*args):
    result = subprocess.run(args, capture_output=True)
    if result.returncode:
        raise ValueError(f"{args[0]} failed: " + result.stderr.decode(errors="replace").strip())
    return result


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify(archive, bundle_id, distribution=False, team=None):
    archive = archive.resolve()
    app = archive / 'Products/Applications/larkdraw.app'
    require(app.is_dir(), 'Archive has no Products/Applications/larkdraw.app')
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    require(info.get('CFBundleIdentifier') == bundle_id, 'Unexpected Bundle ID (Direct builds are not Store builds)')
    require(info.get('CFBundlePackageType') == 'APPL', 'Bundle is not an application')
    require(info.get('CFBundleExecutable') == 'larkdraw', 'Unexpected executable name')
    require(info.get('LSMinimumSystemVersion') == '13.0', 'Expected declared minimum macOS 13.0')
    require(info.get('LSApplicationCategoryType') == 'public.app-category.graphics-design', 'Unexpected Store category')
    require(info.get('CFBundleIconName') == 'AppIcon', 'AppIcon is not selected')
    require(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', info.get('CFBundleShortVersionString', '')), 'Marketing version must have three numeric components')
    require(re.fullmatch(r'[0-9]+(?:\.[0-9]+){0,2}', info.get('CFBundleVersion', '')), 'Invalid release build number')
    declarations = info.get('UTExportedTypeDeclarations', [])
    require(any(d.get('UTTypeIdentifier') == 'com.larkdraw.document-package'
                and 'vdesign' in d.get('UTTypeTagSpecification', {}).get('public.filename-extension', []) for d in declarations), 'Missing vdesign document declaration')
    executable = app / 'Contents/MacOS/larkdraw'
    architectures = run('lipo', '-archs', str(executable)).stdout.decode().split()
    require(architectures == ['arm64'], 'First release must contain only arm64')
    load_commands = run('xcrun', 'vtool', '-show-build', str(executable)).stdout.decode()
    require(re.search(r'platform\s+MACOS\b', load_commands) and re.search(r'minos\s+13\.0(?:\.0)?(?:\s|$)', load_commands), 'Mach-O deployment target differs from macOS 13.0')
    run('codesign', '--verify', '--deep', '--strict', str(app))
    raw_entitlements = run('codesign', '-d', '--entitlements', ':-', str(app)).stdout
    entitlements = plistlib.loads(raw_entitlements)
    for key in ['com.apple.security.app-sandbox', 'com.apple.security.files.user-selected.read-write', 'com.apple.security.files.bookmarks.app-scope']:
        require(entitlements.get(key) is True, 'Missing entitlement: ' + key)
    for key in ['com.apple.security.get-task-allow', 'get-task-allow', 'com.apple.security.cs.disable-library-validation', 'com.apple.security.cs.allow-dyld-environment-variables']:
        require(not entitlements.get(key), 'Release must not enable: ' + key)
    resources = app / 'Contents/Resources'
    for name in ['LICENSE', 'ThirdPartyNotices.txt', 'PrivacyPolicy.txt', 'PrivacyInfo.xcprivacy', 'Assets.car']:
        require((resources / name).is_file() and (resources / name).stat().st_size > 0, 'Missing/empty resource: ' + name)
    for name in ['larkdraw_EditorUI.bundle', 'larkdraw_MetalCanvas.bundle', 'ZIPFoundation_ZIPFoundation.bundle']:
        require((resources / name).is_dir(), 'Missing package resources: ' + name)
    require(not any('SketchFillPresets' in p.parts for p in resources.rglob('*')), 'Retired Sketch preset resources remain')
    privacy = plistlib.loads((resources / 'PrivacyInfo.xcprivacy').read_bytes())
    require(privacy.get('NSPrivacyTracking') is False and privacy.get('NSPrivacyCollectedDataTypes') == [], 'App privacy manifest differs from audited no-collection behavior')
    zip_manifest = resources / 'ZIPFoundation_ZIPFoundation.bundle/Contents/Resources/PrivacyInfo.xcprivacy'
    zip_privacy = plistlib.loads(zip_manifest.read_bytes())
    require(any(p.get('NSPrivacyAccessedAPIType') == 'NSPrivacyAccessedAPICategoryFileTimestamp'
                and '0A2A.1' in p.get('NSPrivacyAccessedAPITypeReasons', [])
                for p in zip_privacy.get('NSPrivacyAccessedAPITypes', [])), 'ZIPFoundation required-reason declaration is missing')
    assets = json.loads(run('xcrun', 'assetutil', '--info', str(resources / 'Assets.car')).stdout)
    icons = [r for r in assets if r.get('Name') == 'AppIcon' and r.get('AssetType') == 'Icon Image']
    expected = {(size * scale, scale) for size in [16, 32, 128, 256, 512] for scale in [1, 2]}
    actual = {(r.get('PixelWidth'), r.get('Scale')) for r in icons if r.get('PixelWidth') == r.get('PixelHeight')}
    require(expected <= actual, 'AppIcon catalog lacks one or more macOS 1x/2x renditions')
    signing_text = run('codesign', '-dv', '--verbose=4', str(app)).stderr.decode()
    authorities = re.findall(r'^Authority=(.+)$', signing_text, re.M)
    signing_team = re.search(r'^TeamIdentifier=(.+)$', signing_text, re.M)
    signing_team = signing_team.group(1) if signing_team else None
    if distribution:
        require(team is not None and re.fullmatch(r'[A-Z0-9]{10}', team), 'Distribution verification requires a ten-character team ID')
        require('Signature=adhoc' not in signing_text and authorities, 'Adhoc signature is for local testing, not Store distribution')
        require(authorities[0].startswith(('Apple Distribution:', '3rd Party Mac Developer Application:', 'Mac App Distribution:')), 'Expected Mac App Store application distribution certificate')
        require(signing_team == team, 'Signature team does not match requested team')
        run('codesign', '--verify', '-R', f'anchor apple generic and certificate leaf[subject.OU] = "{team}"', str(app))
    return {
        'archive': str(archive), 'bundleID': bundle_id,
        'version': info['CFBundleShortVersionString'], 'build': info['CFBundleVersion'],
        'architectures': architectures, 'minimumOS': info['LSMinimumSystemVersion'],
        'appIconRenditions': len(icons), 'entitlements': entitlements,
        'signingTeam': signing_team, 'signingAuthorities': authorities,
        'distributionSignatureChecked': distribution,
        'executableSHA256': hashlib.sha256(executable.read_bytes()).hexdigest(),
        'checks': 'Passed local archive checks; App Store upload and runtime verification remain separate.'
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('--bundle-id', default='com.larkdraw.visualeditormac')
    parser.add_argument('--distribution', action='store_true')
    parser.add_argument('--team')
    parser.add_argument('--report', type=Path)
    args = parser.parse_args()
    if args.report and args.report.resolve().is_relative_to(args.archive.resolve()):
        parser.error('Verification reports must be outside the signed archive')
    # Remove a prior success report before checking a replacement archive.
    if args.report and args.report.exists():
        args.report.unlink()
    try:
        report = verify(args.archive, args.bundle_id, args.distribution, args.team)
        encoded = json.dumps(report, ensure_ascii=False, indent=2) + '\n'
        if args.report:
            args.report.parent.mkdir(parents=True, exist_ok=True)
            args.report.write_text(encoded)
        print(encoded, end='')
    except (ValueError, OSError, plistlib.InvalidFileException, KeyError, TypeError) as error:
        print('Archive verification failed: ' + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
