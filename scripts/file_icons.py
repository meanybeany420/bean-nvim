#!/usr/bin/env python3
"""Decorate fd's NUL-delimited paths with Neovim's exported file icons."""
import base64
import json
import os
import sys


SCOPE = (os.environ['BEAN_SCOPE'] + ':').encode() if 'BEAN_SCOPE' in os.environ else b''


def icon_for(path, mapping):
    name = os.fsdecode(path.rsplit(b"/", 1)[-1]).lower()
    if name in mapping["files"]:
        return mapping["files"][name]
    while "." in name:
        name = name.split(".", 1)[1]
        if name in mapping["extensions"]:
            return mapping["extensions"][name]
    return mapping["default"]


def label(raw):
    text = raw.decode('utf-8', 'replace')
    if text.isprintable():
        return text.encode()
    return ''.join(c if c.isprintable() else f'\\x{ord(c):02x}' for c in text).encode()


def row(path, mapping):
    # fzf sees printable text; previews and actions use only the original bytes.
    folder = path.endswith(b'/')
    directory, slash, name = path.rstrip(b'/').rpartition(b'/')
    glyph = '󰉋' if folder else icon_for(path, mapping)
    parent = b'\033[2m' + label(directory + slash) + b'\033[0m' if slash else b''
    filename = label(name) + (b'/' if folder else b'')
    if SCOPE:
        # Slash is a field delimiter in the finder, including in its hidden identity.
        fields = SCOPE + base64.b64encode(path, b'+-'), glyph.encode(), parent + filename
    else:
        fields = base64.b64encode(path), glyph.encode(), filename, parent
    return b'\t'.join(fields) + b'\n'


def preference(mapping):
    origin = os.path.relpath(os.fsencode(mapping['origin']))
    prefer_source = (os.environ.get('BEAN_PATH') != '1'
                     and 'tests' not in mapping['origin'].split('/'))
    ancestors = set()
    parent = origin
    while parent and parent not in (b'.', b'..'):
        ancestors.add(parent)
        parent = parent.rpartition(b'/')[0]
    history = {}
    for i, path in enumerate(mapping['visits']):
        if path.startswith('/'):
            key = os.path.relpath(os.fsencode(path))
            history[key] = history.get(key, 0) + 1 / (1 + i / 16)

    def order(path):
        key = path.rstrip(b'/')
        directory, _, name = key.rpartition(b'/')
        dot = name.rfind(b'.')
        if name.startswith(b'.'):
            dot = len(os.path.splitext(name)[0])
        stem = dot if dot > 0 else len(name)
        # A local sibling ties a single visit 32 entries ago.
        local = (directory or b'.') == origin
        score = history.get(key, 0) + (1 / 3 if local else 0)
        test = prefer_source and not path.endswith(b'/') and b'tests' in directory.split(b'/')
        parent = directory
        while ancestors and parent and parent not in ancestors:
            parent = parent.rpartition(b'/')[0]
        return (stem, stem != len(name), test, -score, not local,
                -len(parent) if ancestors else 0, len(name), key.count(b'/'), len(key), key)
    return order


def decorate(source, target, mapping):
    order = preference(mapping) if 'origin' in mapping else None
    pending = b''
    # shortcut: order ties per block so Home and Root stream without an unbounded sort.
    while chunk := source.read(512 * 1024):
        records = (pending + chunk).split(b'\0')
        pending = records.pop()
        if order:
            records.sort(key=order)
        for path in records:
            if path:
                target.write(row(path, mapping))
        target.flush()
    if pending:
        target.write(row(pending, mapping))
    target.flush()


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8", errors="surrogateescape") as config:
        mapping = json.load(config)
    try:
        decorate(sys.stdin.buffer, sys.stdout.buffer, mapping)
    except BrokenPipeError:
        # fzf may close its input as soon as a selection is accepted/cancelled.
        os._exit(0)