#!/usr/bin/env python3
"""Exercise release gates against a real, already-built local adhoc archive."""
import argparse
import json
import os
import plistlib
import shutil
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('archive', type=Path)
args = parser.parse_args()
archive = args.archive.resolve()
verifier = root / 'scripts/verify-mac-archive.py'
exporter = root / 'scripts/export-mac-app-store.sh'
env = dict(os.environ, MAC_APP_DEVELOPMENT_TEAM='TESTTEAM01',
           MAC_APP_BUNDLE_ID='com.larkdraw.visualeditormac', MAC_APP_ALLOW_PROVISIONING_UPDATES='0')
checks = []


def check(label, command, expected_success, phrase=None):
    result = subprocess.run(command, cwd=root, env=env, capture_output=True, text=True)
    assert (result.returncode == 0) == expected_success, f'{label}: {result.stdout}\n{result.stderr}'
    if phrase:
        assert phrase in result.stdout + result.stderr, f'{label}: wrong failure: {result.stderr}'
    checks.append(label)


work = root / '.build/release-tool-tests'
work.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(dir=work) as temporary:
    temporary = Path(temporary)
    report = temporary / 'verification.json'
    check('valid local archive', ['python3', str(verifier), str(archive), '--report', str(report)], True)
    assert json.loads(report.read_text())['distributionSignatureChecked'] is False
    check('report cannot modify signed archive', ['python3', str(verifier), str(archive), '--report',
          str(archive / 'Products/Applications/larkdraw.app/Contents/Info.plist')], False,
          'reports must be outside the signed archive')
    check('adhoc is not distribution', ['python3', str(verifier), str(archive), '--distribution', '--team', 'TESTTEAM01'], False, 'Adhoc')
    check('wrong bundle identifier', ['python3', str(verifier), str(archive), '--bundle-id', 'wrong.bundle', '--report', str(report)], False, 'Unexpected Bundle ID')
    assert not report.exists(), 'A failed check left a stale success report'
    clone = temporary / 'modified.xcarchive'
    shutil.copytree(archive, clone, symlinks=True)
    info = clone / 'Products/Applications/larkdraw.app/Contents/Info.plist'
    original = info.read_bytes()
    value = plistlib.loads(original)
    value['LSMinimumSystemVersion'] = '14.0'
    info.write_bytes(plistlib.dumps(value))
    check('wrong minimum macOS', ['python3', str(verifier), str(clone)], False, 'minimum macOS 13.0')
    info.write_bytes(original)
    policy = clone / 'Products/Applications/larkdraw.app/Contents/Resources/PrivacyPolicy.txt'
    policy.unlink()
    check('missing signed resource', ['python3', str(verifier), str(clone)], False)
    check('invalid export mode', ['bash', str(exporter), 'upload', str(archive)], False, 'Usage:')
    check('archive directory traversal', ['bash', str(root / 'scripts/archive-mac-app.sh'), 'local',
          '.build/archives/../../escape.xcarchive'], False, 'inside .build/archives')
    check('export directory traversal', ['bash', str(exporter), 'prepare', str(archive), '../outside-release-directory'], False, 'inside .build/store-exports')
    output = root / '.build/store-exports/tool-validation'
    check('prepare export options without signing', ['bash', str(exporter), 'prepare', str(archive), str(output)], True, 'no signing, export or upload')
    options = plistlib.loads((output / 'ExportOptions.plist').read_bytes())
    assert options['method'] == 'app-store-connect' and options['destination'] == 'export'
    assert options['manageAppVersionAndBuildNumber'] is False and options['teamID'] == 'TESTTEAM01'
    placeholder = output / 'existing-package.pkg'
    placeholder.write_bytes(b'disposable overwrite-protection fixture')
    try:
        check('existing package is not overwritten', ['bash', str(exporter), 'prepare', str(archive), str(output)], False, 'package already exists')
        assert placeholder.read_bytes() == b'disposable overwrite-protection fixture'
    finally:
        placeholder.unlink()
    check('prevent exporting adhoc as Store package', ['bash', str(exporter), 'export', str(archive), str(output)], False, 'Adhoc')
    assert not list(output.glob('*.pkg')), 'Rejected export produced a package'

print(f'{len(checks)} release-tool checks passed:')
for label in checks:
    print('  ' + label)
print('Fixture team was used only for local option/gate tests. No signing or upload occurred.')
