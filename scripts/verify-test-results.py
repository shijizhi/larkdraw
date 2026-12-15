#!/usr/bin/env python3
"""Require a complete, successful xUnit report for the built test inventory."""
import argparse
from collections import Counter
import json
from pathlib import Path
import xml.etree.ElementTree as ET

REQUIRED_MODULES = {
    'EditorCoreTests', 'EditorCommandsTests', 'EditorInteractionTests',
    'DocumentIOTests', 'ImportExportTests',
}
OPTIONAL_SKIP_REASONS = {
    'Requires LARKDRAW_SKETCH_FIXTURES directory',
    'Requires LARKDRAW_BENCH_SKETCH_URL',
}


def verify(inventory_path, reports):
    lines = [line.strip() for line in inventory_path.read_text().splitlines() if line.strip()]
    if not lines or len(lines) != len(set(lines)):
        raise ValueError('Empty or duplicate test inventory')
    expected = set(lines)
    modules = {name.split('.', 1)[0] for name in expected}
    if not REQUIRED_MODULES <= modules:
        raise ValueError('Test inventory is missing required modules')
    if not reports:
        raise ValueError('No xUnit reports were produced')
    observed = set()
    passed, skipped = Counter(), Counter()
    for report in reports:
        root = ET.parse(report).getroot()
        if root.tag not in ('testsuites', 'testsuite'):
            raise ValueError(f'Unexpected xUnit root in {report.name}')
        for suite in root.iter('testsuite'):
            if int(suite.get('failures', '0')) or int(suite.get('errors', '0')):
                raise ValueError(f'Failed suite in {report.name}')
        for case in root.iter('testcase'):
            module, name = case.get('classname', ''), case.get('name', '')
            identity = module + '.' + name
            if identity not in expected or identity in observed:
                raise ValueError(f'Unexpected or duplicate test case: {identity}')
            observed.add(identity)
            if case.find('failure') is not None or case.find('error') is not None:
                raise ValueError(f'Failed test: {identity}')
            reason = case.find('skipped')
            if reason is not None:
                if (reason.text or '').strip() not in OPTIONAL_SKIP_REASONS:
                    raise ValueError(f'Unexpected test skip: {identity}')
                skipped[module] += 1
            else:
                passed[module] += 1
    missing = expected - observed
    if missing:
        raise ValueError(f'Incomplete test run; missing {len(missing)} cases: {", ".join(sorted(missing)[:5])}')
    if any(passed[module] == 0 for module in REQUIRED_MODULES):
        raise ValueError('A required module executed no successful tests')
    return {
        'inventoryCount': len(expected), 'passed': sum(passed.values()),
        'skipped': sum(skipped.values()),
        'modules': {module: {'passed': passed[module], 'skipped': skipped[module]} for module in sorted(modules)},
        'reports': [str(path) for path in reports],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--inventory', type=Path, required=True)
    parser.add_argument('--report-directory', type=Path, required=True)
    parser.add_argument('--summary', type=Path, required=True)
    args = parser.parse_args()
    # A failure must never leave an earlier success summary beside the logs.
    args.summary.unlink(missing_ok=True)
    try:
        summary = verify(args.inventory, sorted(args.report_directory.glob('tests*.xml')))
    except (OSError, ValueError, ET.ParseError) as error:
        parser.exit(1, f'Test result verification failed: {error}\n')
    args.summary.write_text(json.dumps(summary, indent=2) + '\n')
    print(f'Verified {summary["passed"]} executed tests and {summary["skipped"]} explicit optional skips across {len(summary["modules"])} modules.')


if __name__ == '__main__':
    main()
