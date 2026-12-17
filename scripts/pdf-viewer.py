#!/usr/bin/env python3
"""Open one PDF, reusing the Markdown launcher's scoped terminal swallowing."""
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

spec = importlib.util.spec_from_file_location('bean_markdown_browser', Path(__file__).with_name('markdown-browser.py'))
assert spec and spec.loader
placement = importlib.util.module_from_spec(spec)
spec.loader.exec_module(placement)


def main(filename):
    pdf = Path(filename).resolve(strict=True)
    if pdf.suffix.lower() != '.pdf':
        raise ValueError('PDF preview requires a PDF file')
    zathura = shutil.which('zathura')
    if not zathura:
        raise RuntimeError('Install zathura and a PDF backend first')
    workspace = None
    if os.environ.get('HYPRLAND_INSTANCE_SIGNATURE'):
        info = placement.hypr_json('activeworkspace')
        workspace = str(info['id']) if info['id'] > 0 else info['name']
    with placement.swallow_launch():
        viewer = subprocess.Popen([zathura, str(pdf)])
        if workspace is not None:
            deadline = time.monotonic() + 15
            while viewer.poll() is None and time.monotonic() < deadline:
                windows = [w for w in placement.hypr_json('clients') if w['pid'] == viewer.pid]
                if windows:
                    for window in windows:
                        action = ('hl.dsp.window.move({workspace=' + json.dumps(workspace)
                                  + ',follow=false,window='
                                  + json.dumps('address:' + window['address']) + '})')
                        result = subprocess.run(['hyprctl', 'dispatch', action], check=True,
                                                capture_output=True, text=True, timeout=3)
                        if result.stdout.strip() != 'ok':
                            raise RuntimeError('Could not place PDF preview: ' + result.stdout)
                    break
                time.sleep(0.1)
            else:
                raise RuntimeError('Zathura preview window did not appear')
    return viewer.wait()


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit('Usage: pdf-viewer.py /absolute/path/document.pdf')
    sys.exit(main(sys.argv[1]))
