#!/usr/bin/env python3
"""Decorate fd's NUL-delimited paths with Neovim's exported file icons."""
import base64
import json
import os
import sys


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
    return ''.join(c if c.isprintable() else f'\\x{ord(c):02x}'
                   for c in raw.decode('utf-8', 'replace')).encode()


def row(path, mapping):
    # fzf sees printable text; previews and actions use only the original bytes.
    directory, slash, name = path.rpartition(b'/')
    parent = b'\033[2m' + label(directory + slash) + b'\033[0m' if slash else b''
    fields = base64.b64encode(path), icon_for(path, mapping).encode(), label(name), parent
    return b'\t'.join(fields) + b'\n'


def decorate(source, target, mapping):
    pending = b''
    while chunk := source.read1(65536):
        records = (pending + chunk).split(b'\0')
        pending = records.pop()
        for path in records:
            if path:
                target.write(row(path, mapping))
        target.flush()
    if pending:
        target.write(row(pending, mapping))
    target.flush()


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as config:
        mapping = json.load(config)
    try:
        decorate(sys.stdin.buffer, sys.stdout.buffer, mapping)
    except BrokenPipeError:
        # fzf may close its input as soon as a selection is accepted/cancelled.
        os._exit(0)