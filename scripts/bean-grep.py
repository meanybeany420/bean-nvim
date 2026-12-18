#!/usr/bin/env python3
"""Stream real ripgrep matches to fzf; keep raw paths separate from display text."""
import base64
import hashlib
import heapq
from functools import lru_cache
import json
import os
from pathlib import Path
import re
import subprocess
import sys


RESULT_LIMIT = 1000
FUZZY_BELOW = 24  # Avoid a second scan when literal hits already fill a page.
EXCLUDE = ('.git', '.cache', 'node_modules', '.venv', '**/.local/share', '**/.local/state',
           '.hermes', '.ssh', '.gnupg', '.rustup', '.npm', '**/.cargo/registry',
           '__pycache__', 'build', 'dist', 'target', '*.min.js', '*.map')


def raw(field):
    return field['text'].encode('utf-8') if 'text' in field else base64.b64decode(field['bytes'])


def display(text):
    if text.isprintable():
        return text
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


DECLARATION = re.compile(r'\b(?:def|function|fn|func|class|struct|enum|interface)\s+$')


def phrase_score(text, phrase):
    best = None
    for hit in phrase.finditer(text):
        start, end = hit.span()
        if not boundary(text, start):
            tier = 4
        elif end < len(text) and (text[end].isalnum() or text[end] == '_'):
            tier = 2 if boundary(text, end) or text[end] == '_' else 3
        else:
            tier = 0 if DECLARATION.search(text, max(0, start - 64), start) else 1
        if best is None or tier < best[0]:
            best = tier, start
        if tier == 0:
            break
    return best


def score(text, terms):
    start, loose, gaps = len(text), 0, 0
    previous = end = 0
    reversed_terms = False
    for literal, chars in terms:
        hit = literal.search(text)
        if hit:
            reversed_terms |= hit.start() < previous
            previous = hit.end()
            end = max(end, previous)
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
    return (loose, gaps, reversed_terms, end - start if not gaps else 0), start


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


class NeedJSON(Exception):
    """A filename includes a newline, or rg printed a diagnostic inline."""


class Sources:
    def __init__(self, manifest):
        if manifest:
            # Neovim can write raw non-UTF-8 filename bytes into this private manifest.
            with open(manifest, encoding='utf-8', errors='surrogateescape') as file:
                scope = json.load(file)
        else:
            scope = {'root': os.environ['BEAN_SEARCH_ROOT'], 'document': False, 'buffers': []}
        self.scope = scope.get('scope', '')
        self.root = Path(scope['root']).resolve()
        origin = scope.get('origin', '')
        self.origin = b'./' + os.path.relpath(os.fsencode(origin), os.fsencode(self.root)) if origin.startswith('/') else None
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

    def rows(self, case, pattern, structured):
        if not self.files:
            return
        output = ['--json'] if structured else ['-H', '-n', '--null', '--no-heading', '--color=never']
        command = ['rg', '--no-config', '--no-messages', '--hidden', *output,
                   '--no-require-git', '--max-filesize=8M', *('--glob=!' + g for g in EXCLUDE),
                   # Only JSON needs to suppress multiple submatches per line.
                   case, '--', pattern + ('(?-u:.*)' if structured else ''), *self.files]
        with subprocess.Popen(command, cwd=self.root, stdout=subprocess.PIPE) as process:
            assert process.stdout is not None
            complete = False
            try:
                for row in process.stdout:
                    if structured:
                        event = json.loads(row)
                        if event['type'] == 'summary':
                            complete = True
                        if event['type'] != 'match':
                            continue
                        data = event['data']
                        path, number, line = raw(data['path']), data['line_number'], raw(data['lines'])
                    else:
                        path, _, rest = row.partition(b'\0')
                        number, sep, line = rest.partition(b':')
                        if not sep or not number.isdigit():
                            raise NeedJSON
                        number = int(number)
                    if path in self.shadowed:
                        continue
                    source = self.snapshots.get(path, (path, None))
                    yield source, number, line.rstrip(b'\r\n').decode('utf-8', 'surrogateescape')
            except (GeneratorExit, NeedJSON):
                process.terminate()
                raise
            status = process.wait()
            if status == 2 and not structured:
                raise NeedJSON
            # An unreadable sibling yields status 2 even after a completed scan.
            if status not in (0, 1) and not (status == 2 and complete):
                raise SystemExit(status)


def matches(query, manifest=None):
    stamp = hashlib.sha256(query.encode()).hexdigest()[:16]
    query = query.strip()
    if not query:
        return
    sources = Sources(manifest)
    stamp = sources.scope + stamp
    sensitive = any(c.isupper() for c in query)
    case = '-s' if sensitive else '-i'

    def literal(word):
        return re.compile(re.escape(word), 0 if sensitive else re.IGNORECASE)

    phrase = literal(query)
    pattern = re.escape(query)

    def classify(text, fuzzy):
        if fuzzy:
            if phrase.search(text):
                return None
            match = score(text, terms)
        else:
            match = phrase_score(text, phrase)
        if match is not None:
            key, start = match
            column = len(text[:start].encode('utf-8', 'surrogateescape')) + 1
            left = max(0, start - 60)
            return key, column, text[left:left + 240]

    cached = lru_cache(maxsize=256)(classify)

    published = None

    def candidates(fuzzy, structured):
        nonlocal published, rank
        previous, near, seen = None, False, set()
        for source, number, text in sources.rows(case, pattern, structured):
            match = (cached if len(text) <= 512 else classify)(text, fuzzy)
            if match is not None:
                key, column, preview = match
                if source != previous:
                    previous = source
                    path = source[0]
                    near = path == sources.origin or (sources.origin and
                           os.path.dirname(path) == os.path.dirname(sources.origin))
                    seen.clear()
                # rg groups each file. Prefer one hit per file among equally good matches.
                tier = key[0] if isinstance(key, tuple) else key
                order = (key, tier in seen, not near)
                seen.add(tier)
                row = (source[0], number, column, preview, source[1])
                # The first declaration in the active file cannot be outranked.
                if key == 0 and source[0] == sources.origin and published is None:
                    published = (source[0], number)
                    rank = 1
                    emit(stamp, rank, *row)
                elif published is None or (source[0], number) != published:
                    yield order, row

    rank = 0
    for fuzzy in (False, True):
        if fuzzy:
            words = query.split()
            terms = [(literal(word), list(map(literal, word))) for word in words]
            # Only ripgrep's linear engine sees wildcards; Python searches literals.
            pattern = '.*'.join(map(re.escape, max(words, key=len)[:32]))
        try:
            best = heapq.nsmallest(RESULT_LIMIT - rank, candidates(fuzzy, False))
        except NeedJSON:
            # Retry safely; a previously emitted current-file definition is skipped.
            best = heapq.nsmallest(RESULT_LIMIT - rank, candidates(fuzzy, True))
        for _, row in best[:RESULT_LIMIT - rank]:
            rank += 1
            emit(stamp, rank, *row)
        if rank >= FUZZY_BELOW or len(query) == 1:
            break


def serve(manifest):
    """One private listener per picker; closing Neovim's input pipe stops it."""
    import select
    import signal
    import socket

    endpoint = Path(manifest).with_name('grep.sock')
    with socket.socket(socket.AF_UNIX) as listener:
        if not hasattr(os, 'pidfd_open'):
            return
        listener.bind(str(endpoint))
        listener.listen()
        print('ready', flush=True)
        while sys.stdin not in select.select([sys.stdin, listener], [], [])[0]:
            client, _ = listener.accept()
            with client:
                query = bytearray()
                while not query.endswith(b'\0') and len(query) < 131072:
                    if sys.stdin in select.select([sys.stdin, client], [], [])[0]:
                        return
                    chunk = client.recv(4096)
                    if not chunk:
                        break
                    query.extend(chunk)
                if not query.endswith(b'\0'):
                    continue
                # Fork after imports. Each query and its rg share a disposable process group.
                pid = os.fork()
                if not pid:
                    os.setpgrp()
                    os.dup2(client.fileno(), 1)
                    try:
                        matches(query[:-1].decode(), manifest)
                    except BrokenPipeError:
                        os._exit(0)
                    os._exit(0)
                os.setpgid(pid, pid)
                with os.fdopen(os.pidfd_open(pid), 'rb', buffering=0) as child:
                    ready = select.select([sys.stdin, client, child], [], [])[0]
                    if child not in ready:
                        os.killpg(pid, signal.SIGTERM)
                os.waitpid(pid, 0)


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == 'serve':
        raise SystemExit(serve(sys.argv[2]))
    if len(sys.argv) not in (3, 4) or sys.argv[1] != 'matches':
        raise SystemExit('Expected matches QUERY [MANIFEST_PATH]')
    raise SystemExit(matches(*sys.argv[2:]))
