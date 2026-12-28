#!/usr/bin/env python3
"""Read signed-build git objects only; retain Dart expressions (never guess payloads).

Output is a reviewable source inventory, not a Dart interpreter or APK execution.
Dynamic paths/bodies retain their enclosing builder for manual review.
"""
import hashlib
import json
import re
import subprocess
from pathlib import Path

BUILDS = [
    (56, 'bfea2d6b131bb6e14eaa0fc7904a37cb3fcbfe3d', 'success'),
    (55, '6d4ed1d8ff6d4008cd2333f5f85d1b7f8130ba90', 'success'),
    (54, '119940c3e99b7d4697a851fa1468f3baf448980d', 'success'),
    (53, '85c854a9e88906b47dccf72c8b8daf49e9a5cc3d', 'success'),
    (52, '053f08e0b9d7c28248f595649317586381dcb4fc', 'success'),
    (51, '3da2416367717ef0cbf021e7a5aa86a24b5cfd60', 'failure'),
    (50, '342fae853091938591034e44e531e95b096a9652', 'success'),
]
ROOT = Path(__file__).resolve().parent.parent


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT).decode()


def string_end(s, start):
    quote = s[start]
    i = start + 1
    while i < len(s):
        if s[i] == '\\':
            i += 2
        elif s.startswith('${', i):
            i = group_end(s, i + 1)
        elif s[i] == quote:
            return i + 1
        else:
            i += 1
    raise ValueError('Unclosed Dart string')


def group_end(s, start):
    closing = {'(': ')', '[': ']', '{': '}'}[s[start]]
    i = start + 1
    while i < len(s):
        if s.startswith('//', i):
            end = s.find('\n', i)
            i = end if end >= 0 else len(s)
        elif s.startswith('/*', i):
            i = s.index('*/', i + 2) + 2
        elif s[i] in "'\"":
            i = string_end(s, i)
        elif s[i] in '([{':
            i = group_end(s, i)
        elif s[i] == closing:
            return i + 1
        else:
            i += 1
    raise ValueError('Unclosed Dart group')


def arguments(s):
    parts, start, i = [], 0, 0
    while i < len(s):
        if s[i] in "'\"":
            i = string_end(s, i)
        elif s[i] in '([{':
            i = group_end(s, i)
        elif s[i] == ',':
            parts.append(s[start:i].strip())
            start = i = i + 1
        else:
            i += 1
    return [*parts, s[start:].strip()]


def route_templates(expression, context, constants, transport):
    if expression in constants:
        expression = constants[expression]
    if expression == 'uri':
        matches = list(re.finditer(r'Uri\.parse\(', context))
        if matches:
            start = matches[-1].end() - 1
            expression = context[start + 1:group_end(context, start) - 1]
    if expression.startswith('Uri.parse('):
        expression = expression[len('Uri.parse('):-1]
    # Only direct string templates are asserted automatically. Conditional paths remain source evidence.
    if not expression or expression[0] not in "'\"":
        return []
    end = string_end(expression, 0)
    if expression[end:].strip():
        return []
    raw, literal, i = expression[1:end - 1], '', 0
    while i < len(raw):
        if raw.startswith('${', i):
            stop = group_end(raw, i + 1)
            value = raw[i + 2:stop - 1]
            if '?' in value:
                if re.search(r"['\"]\?", value):
                    break  # Optional query suffix; the route itself is unchanged.
                return []  # Conditional path segment needs its caller's workflow fixture.
            literal += ':value'
            i = stop
        elif raw[i] == '$':
            name = re.match(r'\$(\w+)', raw[i:])
            if not name:
                return []
            literal += '' if name[1] in ('baseUrl', 'mobileApiBaseUrl') else constants.get(name[1], ':value').strip("'\"")
            i += len(name[0])
        else:
            literal += raw[i]
            i += 1
    literal = literal.split('?')[0]
    if transport == 'profilePhotoRequest':
        literal = '/profile' + literal
    elif transport == 'communityMedia':
        literal = '/community' + literal
    return [literal] if literal.startswith('/') and ':value:value' not in literal else []


def main():
    calls, builds = {}, []
    for number, sha, result in BUILDS:
        entries = []
        files = git('ls-tree', '-r', '--name-only', sha, 'apps/mobile/lib').splitlines()
        sources = {file: git('show', f'{sha}:{file}') for file in files
                   if file.endswith('.dart') and '/dev_preview/' not in file}
        constants = dict(re.findall(r"\bconst\s+(?:String\s+)?(\w+Path)\s*=\s*('[^'\n]*')", '\n'.join(sources.values())))
        for file, source in sources.items():
            local_constants = {**constants, **dict(re.findall(r"\bconst\s+(?:String\s+)?(_path)\s*=\s*('[^'\n]*')", source))}
            pattern = r'\b(requestJson|postIdempotent|profilePhotoRequest|communityMedia|_send)\s*\('
            for match in re.finditer(pattern, source):
                transport = match[1]
                if transport == '_send' and not file.endswith('/genealogy_api_service.dart'):
                    continue
                line_start = source.rfind('\n', 0, match.start()) + 1
                prefix = source[line_start:match.start()]
                if re.search(r'Future[^;=]*$', prefix):
                    continue
                start = source.index('(', match.start())
                end = group_end(source, start)
                args = arguments(source[start + 1:end - 1])
                named = {}
                for arg in args:
                    field = re.match(r'^(\w+):\s*(.*)$', arg, re.S)
                    if field:
                        named[field[1]] = field[2]
                method = args[0] if transport == '_send' else named.get('method', "'POST'" if transport == 'postIdempotent' else "'GET'")
                path = args[1] if transport == '_send' else args[0]
                body = named.get('data', named.get('body'))
                # Preserve the whole surrounding method's builder, including conditional/spread keys.
                declarations = list(re.finditer(r'^\s*(?:Future(?:<[^\n]*?>)?|void|dynamic)\s+\w+\s*\(', source[:match.start()], re.M))
                context_start = declarations[-1].start() if declarations else max(0, line_start - 2500)
                context = source[context_start:end].strip()
                call = dict(file=file, line=source.count('\n', 0, match.start()) + 1,
                            transport=transport, method=method, path=path, body=body,
                            routeTemplates=route_templates(path, context, local_constants, transport),
                            methods=re.findall(r"'(GET|POST|PUT|PATCH|DELETE)'", method),
                            inlineBodyFields=sorted(set(re.findall(r"['\"]([A-Za-z]\w*)['\"]\s*:", body or ''))),
                            source=source[match.start():end], builder=context)
                key = hashlib.sha256(json.dumps(call, sort_keys=True).encode()).hexdigest()[:16]
                calls[key] = call
                entries.append(key)
            # Native refresh, wake, multipart upload and socket setup bypass the JSON helper.
            for token in ['_client.post(', 'http.get(', '_ReelUploadRequest(', 'WebSocket.connect(']:
                for match in re.finditer(re.escape(token), source):
                    if token == '_ReelUploadRequest(' and source[source.rfind('\n', 0, match.start()) + 1:match.start()].strip() == '':
                        continue
                    end = group_end(source, match.end() - 1)
                    args = arguments(source[match.end():end - 1])
                    named = {}
                    for arg in args:
                        field = re.match(r'^(\w+):\s*(.*)$', arg, re.S)
                        if field:
                            named[field[1]] = field[2]
                    tail = source[end:source.find(';', end) + 1]
                    method = "'GET'" if token in ('http.get(', 'WebSocket.connect(') else "'POST'"
                    body = named.get('body')
                    if token == '_ReelUploadRequest(':
                        body = tail  # Multipart fields and the video part are cascade setters after construction.
                    if token == 'WebSocket.connect(':
                        body = source[end:source.find('return NativeChatConnection', end)].strip()
                    call = dict(file=file, line=source.count('\n', 0, match.start()) + 1,
                                method=method, path=args[0], body=body,
                                methods=[] if token == 'WebSocket.connect(' else [method.strip("'")],
                                routeTemplates=[] if token == 'WebSocket.connect(' else route_templates(args[0], source[max(0, match.start() - 1800):end], local_constants, token),
                                transport=token[:-1], source=source[match.start():end],
                                builder=source[max(0, source.rfind('\n', 0, max(0, match.start() - 1800))):end].strip())
                    key = hashlib.sha256(json.dumps(call, sort_keys=True).encode()).hexdigest()[:16]
                    calls[key] = call
                    entries.append(key)
        builds.append(dict(build=number, commit=sha, result=result, calls=entries))
    target = ROOT / 'services/api/test/fixtures/r12-released-mobile.json'
    target.write_text(json.dumps(dict(builds=builds, calls=calls), indent=2) + '\n')
    # Compact human inventory. Expressions are exact source, including conditional/spread fields.
    grouped = {}
    for build in builds:
        for key in build['calls']:
            call = calls[key]
            identity = (call['file'], call['source'])
            entry = grouped.setdefault(identity, dict(call=call, builds=[]))
            entry['builds'].append(str(build['build']))
    rows = [
        '# R12 signed-mobile source request inventory', '',
        'Generated by `python3 scripts/inventory-r12-mobile.py` using read-only `git show <commit>:apps/mobile/lib/...`.',
        'Build 51 failed and is retained for comparison, not counted as released. Numbers below identify source variants, not distinct API routes.',
        'Method/path/body are Dart expressions. `$id`, conditional segments, `data`, `body` and spreads are runtime inputs, not literal wire values.',
        'The JSON companion retains each exact call and its enclosing builder, with file and line per exact commit. A dash means no JSON body at that call.',
        'Native refresh, public health, multipart reel upload and socket connection bypass the JSON helper and are listed as direct transports.', '',
        '| Builds | Source | Method | Path expression | Body expression |',
        '|---|---|---|---|---|',
    ]
    def cell(value):
        return '`' + re.sub(r'\s+', ' ', str(value)).replace('|', '&#124;').replace('`', '&#96;') + '`'
    for entry in grouped.values():
        call = entry['call']
        rows.append('| ' + ' | '.join([
            ','.join(entry['builds']),
            cell(call['file'].removeprefix('apps/mobile/lib/') + ':' + str(call['line'])),
            cell(call.get('method', call['transport'])),
            cell(call.get('path', call['source'])), cell(call.get('body') or '—'),
        ]) + ' |')
    (ROOT / 'docs/redesign/SEVERAL-R12-released-requests.md').write_text('\n'.join(rows) + '\n')
    print(f'{len(calls)} distinct source call sites; ' + ', '.join(f"{b['build']}: {len(b['calls'])}" for b in builds))


if __name__ == '__main__':
    main()
