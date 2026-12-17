#!/usr/bin/env python3
"""Open a local Markdown preview as an isolated app on the calling workspace."""
import json
import os
import re
from contextlib import contextmanager
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
from urllib.parse import urlsplit


def hypr_json(*command):
    result = subprocess.run(['hyprctl', '-j', *command], check=True,
                            capture_output=True, text=True, timeout=3)
    return json.loads(result.stdout)


def swallow_config(options):
    fields = ','.join(key + '=' + json.dumps(value) for key, value in options.items())
    result = subprocess.run(['hyprctl', 'eval', 'hl.config({misc={' + fields + '}})'],
                            check=True, capture_output=True, text=True, timeout=3)
    if result.stdout.strip() != 'ok':
        raise RuntimeError('Could not configure preview swallowing: ' + result.stdout)


@contextmanager
def swallow_launch(keep=False):
    if not os.environ.get('HYPRLAND_INSTANCE_SIGNATURE'):
        yield
        return
    origin = hypr_json('activewindow')
    original = {}
    for name in ('enable_swallow', 'swallow_regex', 'swallow_exception_regex'):
        value = hypr_json('getoption', 'misc:' + name)
        original[name] = value.get('bool', value.get('str'))
    try:
        swallow_config({'enable_swallow': False} if keep else {
            'enable_swallow': True, 'swallow_regex': re.escape(origin['class']),
            'swallow_exception_regex': ''})
        yield
    finally:
        # Native window relations survive disabling discovery of new swallow pairs.
        swallow_config(original)


def main(url, keep=False):
    parsed = urlsplit(url)
    if parsed.scheme != 'http' or parsed.hostname != '127.0.0.1':
        raise ValueError('Only local live-preview URLs are supported')
    chromium = shutil.which('chromium')
    if not chromium:
        raise RuntimeError('Chromium is required for the separate Markdown preview')

    workspace = None
    if os.environ.get('HYPRLAND_INSTANCE_SIGNATURE'):
        info = hypr_json('activeworkspace')
        workspace = str(info['id']) if info['id'] > 0 else (
            info['name'] if info['name'].startswith('special:') else 'name:' + info['name'])

    cache = Path(os.environ.get('XDG_CACHE_HOME', Path.home() / '.cache'))
    sessions = cache / 'nvim-bean' / 'markdown-preview'
    sessions.mkdir(parents=True, exist_ok=True, mode=0o700)
    # A fresh data directory prevents routing into ANY existing browser session.
    with tempfile.TemporaryDirectory(prefix='session-', dir=sessions) as profile:
        command = [chromium, '--ozone-platform=wayland',
                   '--class=bean-markdown-preview', '--no-first-run',
                   '--no-default-browser-check', '--new-window',
                   '--user-data-dir=' + profile, '--app=' + url]
        with swallow_launch(keep=keep):
            browser = subprocess.Popen(command)
            if workspace is not None:
                deadline = time.monotonic() + 15
                while browser.poll() is None and time.monotonic() < deadline:
                    windows = [w for w in hypr_json('clients') if w['pid'] == browser.pid]
                    if windows:
                        # Use the exact new window address, never a broad browser rule.
                        for window in windows:
                            action = ('hl.dsp.window.move({workspace=' + json.dumps(workspace)
                                      + ',follow=false,window='
                                      + json.dumps('address:' + window['address']) + '})')
                            result = subprocess.run(['hyprctl', 'dispatch', action],
                                                    check=True, capture_output=True, text=True, timeout=3)
                            if result.stdout.strip() != 'ok':
                                raise RuntimeError('Hyprland could not place preview: ' + result.stdout)
                        break
                    time.sleep(0.1)
                else:
                    raise RuntimeError('The separate preview window did not appear')
        return browser.wait()


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--keep', action='store_true', help='Keep the editor visible beside the preview')
    parser.add_argument('url')
    args = parser.parse_args()
    sys.exit(main(args.url, keep=args.keep))
