#!/bin/sh
# Keep paths NUL-delimited until the icon helper encodes them for fzf-lua.
cd -- "$1" || exit 2
icons=$2
kind=$3
hidden=$4
ignored=$5
set -- --type "$kind" --no-require-git --exclude .git --color never --print0 --strip-cwd-prefix
if [ "$hidden" = 1 ]; then set -- "$@" --hidden; fi
if [ "$ignored" = 1 ]; then
  set -- "$@" --no-ignore
else
  set -- "$@" --exclude .cache --exclude node_modules --exclude __pycache__ --exclude .venv --exclude target --exclude dist
fi
if [ "$PWD" = / ]; then
  set -- "$@" --one-file-system --exclude /proc --exclude /sys --exclude /dev --exclude /run
fi
fd "$@" . | python3 "$(dirname -- "$0")/file_icons.py" "$icons"
