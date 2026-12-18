import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "file_icons.py"


class FileIconsTest(unittest.TestCase):

    def test_context_ties(self):
        paths = [b'tests/main.lua', b'package/src/main.lua', b'x/main.lua']
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / 'icons.json'
            def first(origin, full=False):
                config.write_text(json.dumps(dict(default='i', files={}, extensions={},
                    origin=directory + '/' + origin, visits=[directory + '/tests/main.lua'])))
                rows = subprocess.check_output([sys.executable, SCRIPT, config], cwd=directory,
                    env=dict(os.environ, BEAN_SCOPE='1', BEAN_PATH=str(int(full))),
                    input=b'\0'.join(paths) + b'\0')
                return base64.b64decode(rows.split(b'\t')[0][2:], altchars=b'+-')
            self.assertEqual(first('package/lib'), paths[1])
            self.assertEqual(first('tests/sub'), paths[0])
            self.assertEqual(first('package/lib', True), paths[0])

    def test_path_ranking(self):
        paths = [b'config/main', b'configuration.md', b'config.lua', b'src/config',
                 b'a/main.lua', b'near/main.lua', b'far/nested/main.lua', b'new/main.lua',
                 b'far/nested/data.lua', b'data.luax', b'near/init.lua', b'old/init.lua', b'new/init.lua']
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / 'icons.json'
            config.write_text(json.dumps(dict(default='i', files={}, extensions={},
                origin=directory + '/near', visits=[directory + '/' + p for p in
                    ['new/main.lua', 'far/nested/main.lua', 'far/nested/main.lua', 'new/init.lua']
                    + ['irrelevant'] * 32 + ['old/init.lua']])))
            rows = subprocess.check_output([sys.executable, SCRIPT, config], cwd=directory,
                env=dict(os.environ, BEAN_SCOPE='1'), input=b'\0'.join(paths) + b'\0')
            def ranked(query):
                result = subprocess.check_output(['fzf', '--scheme=path', '--tiebreak=pathname,index',
                    '--delimiter=\\t|/', '--with-nth={2} ./{3..}', '--nth=-1', '--ansi', '--filter=' + query], input=rows)
                return [base64.b64decode(line.split(b'\t')[0][2:], altchars=b'+-') for line in result.splitlines()]
            self.assertEqual(ranked('config'), [paths[i] for i in (3, 2, 1)])
            self.assertEqual(ranked('main.lua'), [paths[i] for i in (6, 7, 5, 4)])

            self.assertEqual(ranked('data.lua'), paths[8:10])
            self.assertEqual(ranked('init'), [paths[i] for i in (12, 10, 11)])

    def test_decorates_nul_records_without_altering_paths(self):
        mapping = {
            "default": "",
            "files": {"makefile": "M"},
            "extensions": {"lua": "L", "py": "P", "tar.gz": "Z", "gz": "G"},
        }
        paths = [b"src/main.lua", b"TEST.PY", b"Makefile", b"x.tar.gz", b"tab\tline\nbreak.unknown", b"bad-\xff.lua"]
        expected = [b"L", b"P", b"M", b"Z", "".encode(), b"L"]
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "icons.json"
            config.write_text(json.dumps(mapping), encoding="utf-8")
            result = subprocess.run(
                [sys.executable, os.fspath(SCRIPT), os.fspath(config)],
                input=b"\0".join(paths) + b"\0", capture_output=True,
            )
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        rows = result.stdout.splitlines()
        self.assertEqual(len(rows), len(paths))
        for row, path, icon in zip(rows, paths, expected):
            key, glyph, filename, directory = row.split(b'\t')
            self.assertEqual(base64.b64decode(key), path)
            self.assertEqual(glyph, icon)
            self.assertTrue(filename.decode().isprintable())
        self.assertIn(b'main.lua\t', rows[0])
        self.assertIn(b'src/', rows[0])


if __name__ == "__main__":
    unittest.main()