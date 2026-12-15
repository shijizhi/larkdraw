#!/usr/bin/env python3
"""Export the bundled bilingual policy as an unpublished, standalone web page."""
from datetime import datetime, timezone
import hashlib
import html
import json
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
source = root / 'Packaging/MacApp/PrivacyPolicy.txt'
raw = source.read_bytes()
policy = raw.decode('utf-8')
header, languages = policy.split('\nEnglish\n', 1)
english, chinese = languages.split('\n简体中文\n', 1)
assert english.strip() and chinese.strip(), 'Both policy languages are required'
headings = {
    'Information handled on your Mac', 'Network and sharing',
    'Your choices and deletion', 'Changes and contact',
    '在 Mac 本机处理的信息', '网络与分享', '你的选择与删除方式', '政策更新与联系',
}


def inline(text):
    return re.sub(r'`([^`]+)`', r'<code>\1</code>', html.escape(text))


def render(text):
    blocks = []
    in_list = False
    for line in text.strip().splitlines():
        if in_list and not line.startswith('- '):
            blocks.append('</ul>')
            in_list = False
        if not line.strip():
            continue
        if line in headings:
            blocks.append('<h3>' + inline(line) + '</h3>')
        elif line.startswith('- '):
            if not in_list:
                blocks.append('<ul>')
                in_list = True
            blocks.append('<li>' + inline(line[2:]) + '</li>')
        else:
            blocks.append('<p>' + inline(line) + '</p>')
    if in_list:
        blocks.append('</ul>')
    return '\n'.join(blocks)


page = '''<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>larkdraw Privacy Policy · 隐私政策</title>
<style>
body { font: 16px/1.65 system-ui, sans-serif; max-width: 76ch; margin: auto; padding: 24px; color: #202124; }
section { margin-top: 40px; } h1,h2,h3 { line-height: 1.3; } code { overflow-wrap: anywhere; font-size: .9em; }
@media (prefers-color-scheme: dark) { body { background: #18191b; color: #f2f2f2; } }
</style></head><body>
<header><h1>larkdraw Privacy Policy · 隐私政策</h1>
<p>''' + inline(header.strip().splitlines()[-1]) + '''</p></header>
<main><section lang="en"><h2>English</h2>''' + render(english) + '''</section>
<section lang="zh-Hans"><h2>简体中文</h2>''' + render(chinese) + '''</section></main>
</body></html>
'''
output = root / '.build/store-materials/privacy'
output.mkdir(parents=True, exist_ok=True)
(output / 'index.html').write_text(page)
(output / 'provenance.json').write_text(json.dumps({
    'published': False,
    'generatedAt': datetime.now(timezone.utc).isoformat(),
    'source': str(source.relative_to(root)),
    'sourceSHA256': hashlib.sha256(raw).hexdigest(),
    'pageSHA256': hashlib.sha256(page.encode()).hexdigest(),
}, indent=2) + '\n')
print(f'Prepared unpublished privacy page: {output / "index.html"}')
print('Host only index.html at the publisher URL after final review; no page has been published.')
