#!/usr/bin/env python3
"""CONFIG-90 static inventory. Never reads process environment or env/key files.
Only emits setting names and source coordinates, never source lines or values.
Run from repository root: python3 docs/redesign/config90-inventory.py
"""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
paths = subprocess.check_output(['git', 'ls-files'], cwd=ROOT, text=True).splitlines()
# Follow repository scripts invoked by workflows, including their own environment reads.
workflow_scripts = set()
for path in paths:
    if path.startswith('.github/workflows/'):
        workflow_scripts.update(re.findall(r'scripts/[A-Za-z0-9_./-]+\.(?:py|sh|js|cjs)', (ROOT / path).read_text()))
reads = {}

def add(name, path, source, pos, kind):
    if not re.fullmatch(r'[A-Z][A-Z0-9_]*', name):
        return
    loc = f'{path}:{source.count(chr(10), 0, pos) + 1}'
    reads.setdefault(name, {}).setdefault(kind, set()).add(loc)

for path in paths:
    if not (path in workflow_scripts or path.startswith(('services/api/src/', 'apps/admin/src/', 'apps/mobile/lib/', 'apps/mobile/android/', 'apps/mobile/ios/', '.github/workflows/', 'infra/')) or path in ('apps/admin/next.config.js', 'apps/admin/playwright.config.ts', 'apps/admin/playwright.family.config.ts', 'render.yaml', 'scripts/check_preview_build.py', 'scripts/build_internal_preview.py', 'scripts/build_dev_preview.py', 'scripts/android_signing.py')):
        continue
    p = Path(path)
    if '.env' in p.name or p.suffix.lower() in ('.pem', '.key', '.json', '.plist', '.pbxproj', '.lock') or 'generated' in p.parts or p.suffix not in ('.ts', '.tsx', '.js', '.dart', '.kts', '.gradle', '.sh', '.yml', '.yaml', '.xcconfig', '.Dockerfile', '.py', '.cjs') and p.name != 'Dockerfile':
        continue
    source = (ROOT / p).read_text()
    kind = 'API' if path.startswith('services/api/') else 'Admin' if path.startswith('apps/admin/') else 'Mobile' if path.startswith('apps/mobile/') else 'Workflow' if path.startswith('.github/') else 'Build' if path.startswith('scripts/') else 'Infra'
    patterns = [r'\b(?:process\.env|env)\s*(?:\.\s*([A-Z][A-Z0-9_]*)|\[\s*[\'\"]([A-Z][A-Z0-9_]*)[\'\"]\s*\])', r'(?:fromEnvironment|getenv|environmentVariable|environment\[)\s*\(?\s*[\'\"]([A-Z][A-Z0-9_]*)[\'\"]']
    if kind in ('Workflow', 'Infra') or p.suffix == '.sh':
        patterns += [r'(?:os\.environ|env)\.(?:get)\([\'\"]([A-Z][A-Z0-9_]*)[\'\"]', r'os\.environ\[[\'\"]([A-Z][A-Z0-9_]*)[\'\"]\]', r'\$\{\{\s*(?:env|secrets|vars)\.([A-Z][A-Z0-9_]*)', r'\$\{([A-Z][A-Z0-9_]*)(?=[:}])', r'\$([A-Z][A-Z0-9_]*)\b']
    # CONFIG-97: switches and numbers are read by name through platform/config/env-read.ts.
    patterns += [r'\b(?:envOn|envNotOff|envSet|envNumber|readNumber)\(\s*[\'\"]([A-Z][A-Z0-9_]*)[\'\"]']
    patterns += [r'(?:os\.environ|env)\.get\([\'\"]([A-Z][A-Z0-9_]*)[\'\"]', r'(?:os\.environ|env)\[[\'\"]([A-Z][A-Z0-9_]*)[\'\"]\]']
    for pattern in patterns:
        for m in re.finditer(pattern, source):
            add(next(g for g in m.groups() if g), path, source, m.start(), kind)
    # Named YAML inputs include values supplied to services and workflow steps.
    if kind in ('Workflow', 'Infra'):
        for m in re.finditer(r'^\s+([A-Z][A-Z0-9_]*):', source, re.M):
            add(m[1], path, source, m.start(), kind)
        for m in re.finditer(r'^\s*-?\s*key:\s*([A-Z][A-Z0-9_]*)', source, re.M):
            add(m[1], path, source, m.start(), kind)
    # Dynamic API readers: flags, forbidden flags, secret loops, real-family text(name).
    if path.endswith(('app-config.ts', 'real-family.ts', 'settings-review.ts', 'chat-media.config.ts')):
        for m in re.finditer(r"['\"]([A-Z][A-Z0-9_]+)['\"]", source):
            add(m[1], path, source, m.start(), kind)
    if path.endswith('env-read.ts'):
        for m in re.finditer(r'^  ([A-Z][A-Z0-9_]*):\s', source, re.M):
            add(m[1], path, source, m.start(), kind)
    # Schema-only keys, including dynamically read numeric fields.
    if path.endswith('app-config.ts'):
        for m in re.finditer(r'^  ([A-Z][A-Z0-9_]*):\s', source, re.M):
            add(m[1], path, source, m.start(), kind)
    if kind == 'Build':
        for m in re.finditer(r"['\"]((?:KASHYAP_|ENABLE_|FIREBASE_)[A-Z0-9_]+)['\"]", source):
            add(m[1], path, source, m.start(), kind)
    # Gradle helper env(name) and iOS shell indirect variables / build settings.
    if kind == 'Mobile':
        for m in re.finditer(r"(?:env|defineEnabled|releaseInput)\(['\"]([A-Z][A-Z0-9_]*)['\"]", source):
            add(m[1], path, source, m.start(), kind)
        for m in re.finditer(r"releaseInput\(['\"][^'\"]+['\"],\s*['\"]([A-Z][A-Z0-9_]*)['\"]", source):
            add(m[1], path, source, m.start(), kind)
        if 'ENABLE_DEV_FULL_STACK' in source:
            add('ENABLE_DEV_FULL_STACK', path, source, source.index('ENABLE_DEV_FULL_STACK'), kind)
    # Docker ARG/ENV are inputs even when no expansion appears in this file.
    if kind == 'Infra':
        for m in re.finditer(r'^\s*(?:ARG|ENV)\s+([A-Z][A-Z0-9_]*)', source, re.M):
            add(m[1], path, source, m.start(), kind)

# Implicit SDK/Node reads documented in project Docker/Compose configuration.
for name in ('AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY', 'AWS_SESSION_TOKEN'):
    reads.setdefault(name, {}).setdefault('SDK', set()).add('services/api/src/media/media-storage.service.ts:56')
# The Firebase preview builder constructs these four names dynamically.
prefix = 'KASHYAP_PREVIEW_FIREBASE_'
for name in ('API_KEY', 'ANDROID_APP_ID', 'MESSAGING_SENDER_ID', 'PROJECT_ID'):
    reads.setdefault(prefix + name, {}).setdefault('Build', set()).add('scripts/build_internal_preview.py:68')
reads.pop(prefix, None)
reads.pop('APP_CONFIG', None)  # dependency-injection symbol, not an environment input
result = {name: {kind: sorted(locs) for kind, locs in sorted(kinds.items())} for name, kinds in sorted(reads.items())}
if '--table' not in sys.argv:
    print(json.dumps(result, indent=2))
else:
    metadata = json.loads((ROOT / 'docs/redesign/config90-settings.json').read_text())
    missing = set(result) - set(metadata)
    if missing:
        raise SystemExit('Missing annotations for: ' + ', '.join(sorted(missing)))
    # Existing documentation mentions; these are not proof of an operational explanation.
    docs = {}
    for path in paths:
        if path.startswith('docs/') and path.endswith('.md') and not Path(path).name.startswith('CONFIG-90'):
            docs[path] = set(re.findall(r'(?<![A-Z0-9_])[A-Z][A-Z0-9_]*(?![A-Z0-9_])', (ROOT / path).read_text()))
    print('| Name | Where read or supplied (all static matches) | Missing / misspelled name | Wrong form; startup refusal? | Earlier documentation |')
    print('| --- | --- | --- | --- | --- |')
    for name, kinds in result.items():
        locs = '<br>'.join(kind + ': ' + ', '.join('`' + loc + '`' for loc in places) for kind, places in kinds.items())
        matches = [path for path, text in docs.items() if name in text]
        priority = ['docs/redesign/GUARD-70.md', 'docs/redesign/CONFIG-65.md', 'docs/redesign/SETTINGS-REVIEW.md']
        matches.sort(key=lambda path: (priority.index(path) if path in priority else len(priority), path))
        documentation = ', '.join('`' + path + '`' for path in matches[:3]) or 'No earlier Markdown mention found; code only'
        data = metadata[name]
        cells = [name, locs, data['missing'].replace('<', '&lt;').replace('>', '&gt;'), data['invalid'].replace('<', '&lt;').replace('>', '&gt;'), documentation]
        print('| ' + ' | '.join(cell.replace('|', '&#124;').replace('NEW: ', '') for cell in cells) + ' |')
