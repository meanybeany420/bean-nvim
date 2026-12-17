#!/usr/bin/env python3
"""Stream real ripgrep matches to fzf; keep raw paths separate from display text."""
import base64
import hashlib
import heapq
from itertools import islice
import json
import os
from pathlib import Path
import re
import subprocess
import sys


RESULT_LIMIT = 1000
# shortcut: cap fuzzy candidates after scanning exact phrases; refine broad searches.
FUZZY_LIMIT = 20000
EXCLUDE = ('.git', '.cache', 'node_modules', '.venv', '**/.local/share', '**/.local/state',
           '.hermes', '.ssh', '.gnupg', '.rustup', '.npm', '**/.cargo/registry',
           '__pycache__', 'build', 'dist', 'target', '*.min.js', '*.map')


def raw(field):
    return field['text'].encode('utf-8') if 'text' in field else base64.b64decode(field['bytes'])


def display(text):
    return ''.join(c if c.isprintable() else f'\\x{ord(c):02x}' for c in text)


def emit(stamp, rank, path, number, column, text, bufnr=None):
    metadata = {'path': base64.b64encode(path).decode('ascii'), 'line': number,
                'column': column, 'rank': rank, 'stamp': stamp}
    if bufnr is not None:
        metadata['bufnr'] = bufnr
    name = path.removeprefix(b'./').decode('utf-8', 'replace') or '[No Name]'
    label = '' if path.startswith(b'/') else display(name if len(name) <= 30 else '…' + name[-29:]) + ':'
    record = json.dumps(metadata, separators=(',', ':'))
    sys.stdout.buffer.write(f'{record}\t{label}{number}  {display(text)}\n'.encode())
    sys.stdout.buffer.flush()


def boundary(text, i):
    return not i or not text[i - 1].isalnum() or (text[i].isupper() and text[i - 1].islower())


def subsequence(text, chars, initials):
    start = end = 0
    for char in chars:
        hit = char.search(text, end)
        while hit and initials and not boundary(text, hit.start()):
            hit = char.search(text, hit.end())
        if not hit:
            return None
        if not end:
            start = hit.start()
        end = hit.end()
    # Tighten backwards: in 'function findSearchResults', fsr starts at find.
    if end - start > len(chars):
        pos = end
        for char in reversed(chars):
            pos -= 1
            while not char.match(text, pos) or (initials and not boundary(text, pos)):
                pos -= 1
        start = pos
    return start, end - start - len(chars)


def score(text, terms):
    start, loose, gaps = len(text), 0, 0
    for literal, chars in terms:
        hit = literal.search(text)
        if hit:
            start = min(start, hit.start())
            continue
        match = subsequence(text, chars, True)
        if match is None:
            loose += 1
            match = subsequence(text, chars, False)
            if match is None:
                return None
        start = min(start, match[0])
        gaps += match[1]
    return (loose, gaps), start


def ignored(root, path):
    # Explicit snapshot filenames bypass rg ignores. Check the logical name, even if new.
    parents = list(reversed(path.parents))
    parts = [*parents[1:], path]
    if any(part.match(pattern.removeprefix('**/')) for part in parts for pattern in EXCLUDE):
        return True
    # rg reads ancestor rules too. A closer exception can re-include a file,
    # but not one inside a directory that rg never descends into.
    excluded = set()
    for name in ('.gitignore', '.ignore', '.rgignore'):
        for parent in reversed((root / path).parents):
            rules = parent / name
            if not rules.is_file() or rules.is_symlink():
                continue
            try:
                file = rules.open(encoding='utf-8', errors='replace')
            except OSError:
                continue
            with file:
                for line in file:
                    pattern = line.rstrip()
                    if not pattern or pattern.startswith('#'):
                        continue
                    glob = pattern.removeprefix('!').rstrip('/')
                    if '/' not in glob:
                        glob = '**/' + glob
                    for part in parts:
                        if part == path and pattern.endswith('/'):
                            continue
                        target = root / part
                        if parent in target.parents and target.relative_to(parent).full_match(glob.lstrip('/')):
                            if pattern.startswith('!'):
                                excluded.discard(part)
                            else:
                                excluded.add(part)
    return bool(excluded)


class Sources:
    def __init__(self, manifest):
        if manifest:
            with open(manifest, encoding='utf-8') as file:
                scope = json.load(file)
        else:
            scope = {'root': os.environ['BEAN_SEARCH_ROOT'], 'document': False, 'buffers': []}
        self.root = Path(scope['root']).resolve()
        self.snapshots = {}
        self.shadowed = set()
        if manifest:
            for private in [manifest, *(buf['file'] for buf in scope['buffers'])]:
                file = Path(private).resolve()
                if file.is_relative_to(self.root):
                    self.shadowed.add(b'./' + os.fsencode(file.relative_to(self.root)))
        document = scope['document']
        for buf in scope['buffers'][:1] if document else scope['buffers']:
            name = os.fsencode(buf['path'])
            if name and not document:
                path = Path(buf['path']).resolve()
                if not path.is_relative_to(self.root):
                    continue
                relative = path.relative_to(self.root)
                name = b'./' + os.fsencode(relative)
                if name in self.shadowed:
                    continue
                self.shadowed.add(name)
                if ignored(self.root, relative):
                    continue
            snapshot = Path(buf['file'])
            if snapshot.is_absolute() and snapshot.is_file() and not snapshot.is_symlink():
                self.snapshots[os.fsencode(snapshot)] = name, buf['bufnr']
        self.files = list(self.snapshots)
        if not document:
            self.files.append('.')

    def rows(self, case, pattern):
        if not self.files:
            return
        command = ['rg', '--no-config', '--no-messages', '--hidden', '--sort=path', '--line-buffered', '--json',
                   '--no-require-git', '--max-filesize=8M', *('--glob=!' + g for g in EXCLUDE),
                   # Consume the tail so rg emits only one submatch per line.
                   case, '--', pattern + '(?-u:.*)', *self.files]
        with subprocess.Popen(command, cwd=self.root, stdout=subprocess.PIPE) as process:
            assert process.stdout is not None
            complete = False
            try:
                for row in process.stdout:
                    event = json.loads(row)
                    if event['type'] == 'summary':
                        complete = True
                    if event['type'] != 'match':
                        continue
                    data = event['data']
                    path = raw(data['path'])
                    if path in self.shadowed:
                        continue
                    source = self.snapshots.get(path, (path, None))
                    text = raw(data['lines']).rstrip(b'\r\n').decode('utf-8', 'surrogateescape')
                    yield source, data['line_number'], text
            except GeneratorExit:
                process.terminate()
                raise
            status = process.wait()
            # An unreadable sibling yields status 2 even after a completed scan.
            if status not in (0, 1) and not (status == 2 and complete):
                raise SystemExit(status)


def result(source, number, text, start):
    path, bufnr = source
    column = len(text[:start].encode('utf-8', 'surrogateescape')) + 1
    left = max(0, start - 60)
    return path, number, column, text[left:left + 240], bufnr


def matches(query, manifest=None):
    stamp = hashlib.sha256(query.encode()).hexdigest()[:16]
    query = query.strip()
    if not query:
        return
    sources = Sources(manifest)
    sensitive = any(c.isupper() for c in query)
    case = '-s' if sensitive else '-i'

    def literal(word):
        return re.compile(re.escape(word), 0 if sensitive else re.IGNORECASE)

    phrase = literal(query)
    rank = 0
    for source, number, text in sources.rows(case, re.escape(query)):
        hit = phrase.search(text)
        if hit:
            rank += 1
            emit(stamp, rank, *result(source, number, text, hit.start()))
            if rank == RESULT_LIMIT:
                return
    if len(query) == 1:
        return

    words = query.split()
    terms = [(literal(word), list(map(literal, word))) for word in words]
    # Only ripgrep's linear engine sees wildcards; Python searches literals.
    pattern = '.*'.join(map(re.escape, max(words, key=len)[:32]))

    def candidates():
        for source, number, text in islice(sources.rows(case, pattern), FUZZY_LIMIT):
            if phrase.search(text):
                continue
            match = score(text, terms)
            if match is not None:
                key, start = match
                yield key, result(source, number, text, start)

    for _, row in heapq.nsmallest(RESULT_LIMIT - rank, candidates()):
        rank += 1
        emit(stamp, rank, *row)


if __name__ == '__main__':
    if len(sys.argv) not in (3, 4) or sys.argv[1] != 'matches':
        raise SystemExit('Expected matches QUERY [MANIFEST_PATH]')
    raise SystemExit(matches(*sys.argv[2:]))
