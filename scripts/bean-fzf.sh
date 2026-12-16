#!/bin/sh
# Keep fd paths NUL-delimited until the icon helper encodes them for fzf-lua.
cd -- "$1" || exit 2
fd --type f --hidden --no-require-git --exclude .git --exclude .cache \
  --exclude node_modules --exclude __pycache__ --exclude .venv --exclude target \
  --exclude dist --color never --print0 --strip-cwd-prefix . |
  python3 "$(dirname -- "$0")/file_icons.py" "$2"
