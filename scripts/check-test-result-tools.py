#!/usr/bin/env python3
"""Exercise complete/partial test-report gates and a real failing stage."""
import copy
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
verifier = root / 'scripts/verify-test-results.py'
modules = ['EditorCoreTests', 'EditorCommandsTests', 'EditorInteractionTests', 'DocumentIOTests', 'ImportExportTests']
checked = []
with tempfile.TemporaryDirectory(prefix='larkdraw-test-report-check-') as temporary:
    work = Path(temporary)
    inventory = work / 'inventory.txt'
    summary = work / 'summary.json'
    reports = work / 'reports'
    reports.mkdir()
    report = reports / 'tests-swift-testing.xml'
    valid = ET.Element('testsuites')
    suite = ET.SubElement(valid, 'testsuite', {'errors': '0', 'failures': '0'})
    for module in modules:
        ET.SubElement(suite, 'testcase', {'classname': module, 'name': 'passes()'})
    optional = ET.SubElement(suite, 'testcase', {'classname': 'ImportExportTests', 'name': 'external()'})
    ET.SubElement(optional, 'skipped').text = 'Requires LARKDRAW_SKETCH_FIXTURES directory'
    names = [case.get('classname') + '.' + case.get('name') for case in valid.iter('testcase')]
    inventory.write_text('\n'.join(names))

    def check(label, xml, succeeds):
        if xml is not None:
            ET.ElementTree(xml).write(report)
        elif report.exists():
            report.unlink()
        summary.write_text('stale success')
        result = subprocess.run(['python3', str(verifier), '--inventory', str(inventory),
                                 '--report-directory', str(reports), '--summary', str(summary)],
                                capture_output=True, text=True)
        assert (result.returncode == 0) == succeeds, f'{label}: {result.stdout}{result.stderr}'
        if not succeeds:
            assert not summary.exists(), label + ': stale success retained'
        checked.append(label)

    check('complete successful report', valid, True)
    assert json.loads(summary.read_text())['passed'] == 5
    assert json.loads(summary.read_text())['skipped'] == 1
    missing = copy.deepcopy(valid)
    missing[0].remove(missing[0][-1])
    check('missing case', missing, False)
    duplicate = copy.deepcopy(valid)
    duplicate[0].append(copy.deepcopy(duplicate[0][0]))
    check('duplicate case', duplicate, False)
    failed = copy.deepcopy(valid)
    ET.SubElement(failed[0][0], 'failure').text = 'regression'
    check('failed case', failed, False)
    failed_suite = copy.deepcopy(valid)
    failed_suite[0].set('errors', '1')
    check('suite-level runner error', failed_suite, False)
    unexpected_skip = copy.deepcopy(valid)
    unexpected_skip[0][-1][0].text = 'unexpected unavailable environment'
    check('unexpected skip', unexpected_skip, False)
    check('missing report', None, False)
    inventory.write_text('\n'.join(name for name in names if not name.startswith('DocumentIOTests.')))
    check('missing required module', valid, False)
    inventory.write_text('')
    check('empty inventory', valid, False)

    # Run the real shell gate with a deliberately failing Swift process. It must
    # preserve the exit code/stage and never proceed to signing or archiving.
    checkout = work / 'checkout'
    (checkout / 'scripts').mkdir(parents=True)
    (checkout / 'design').mkdir()
    release_gate = (root / 'scripts/check-mac-release.sh').read_text()
    self_check = 'python3 scripts/check-test-result-tools.py\n'
    assert release_gate.count(self_check) == 1
    # The fixture is testing the later Swift-test failure stage. Avoid recursively
    # running this diagnostic script from inside the isolated release gate.
    release_gate = release_gate.replace(self_check, '# diagnostic self-check omitted in fixture\n')
    output_capture = 'exec > >(tee "$REPORTS/check.log") 2>&1\n'
    assert release_gate.count(output_capture) == 1
    # subprocess capture plus bash process substitution can be denied by the
    # host sandbox; ordinary file redirection preserves the gate behavior here.
    release_gate = release_gate.replace(output_capture, 'exec > "$REPORTS/check.log" 2>&1\n')
    fixture_gate = checkout / 'scripts/check-mac-release.sh'
    fixture_gate.write_text(release_gate)
    fixture_gate.chmod(0o755)
    shutil.copy2(root / 'scripts/check-app-store-listing.py', checkout / 'scripts/check-app-store-listing.py')
    (checkout / 'design/app-store-listing-draft.md').write_text('''# Isolated listing fixture
- Name: `fixture-app`
- Privacy Policy URL: pending
- Support URL: pending
- Copyright field draft: pending

## English (U.S.)
### Subtitle
Test subtitle
### Promotional text
Test promotional text
### Description
Test description
### Keywords
vector,illustration

## 简体中文
### 副标题
测试副标题
### 推广文本
测试推广文本
### 描述
测试描述
### 关键词
矢量设计,插画绘制
''')
    tools = work / 'bin'
    tools.mkdir()
    swift = tools / 'swift'
    swift.write_text('''#!/usr/bin/env python3
import sys
if sys.argv[1:] == ['--version']:
    print('Intentional test shim')
elif sys.argv[1:3] == ['build', '--build-tests']:
    pass
elif sys.argv[1:3] == ['test', 'list']:
    print('DocumentIOTests.example()')
elif sys.argv[1:3] == ['test', '--skip-build']:
    print('Simulated runner exit', file=sys.stderr)
    sys.exit(42)
else:
    sys.exit(99)
''')
    swift.chmod(0o755)
    result = subprocess.run(['bash', 'scripts/check-mac-release.sh'], cwd=checkout,
                            env=dict(os.environ, PATH=str(tools) + os.pathsep + os.environ['PATH']),
                            capture_output=True, text=True)
    assert result.returncode == 42, result.stdout + result.stderr
    report_root = checkout / 'release-check-reports'
    latest = report_root / (report_root / 'latest-run.txt').read_text().strip()
    status = json.loads((latest / 'status.json').read_text())
    assert status['stage'] == 'tests' and status['exitCode'] == 42
    assert not (latest / 'success.txt').exists()
    assert 'Simulated runner exit' in (latest / 'check.log').read_text()
    assert not (checkout / '.build/archives').exists()
    checked.append('failed runner preserves exit/stage and stops before archive')

print(f'{len(checked)} test-result tool checks passed:')
for label in checked:
    print('  ' + label)
