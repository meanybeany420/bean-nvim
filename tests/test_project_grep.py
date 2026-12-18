import base64
import hashlib
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts' / 'bean-grep.py'


class ProjectGrep(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.work = Path(scratch.name)
        self.root = self.work / "quote's $USER project"
        self.root.mkdir()
        self.env = dict(os.environ, BEAN_SEARCH_ROOT=str(self.root), HOME=str(self.work),
                        XDG_CONFIG_HOME=str(self.work))

    def search(self, query, *args):
        result = subprocess.run(['python3', SCRIPT, 'matches', query, *args], env=self.env,
                                capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        records = []
        for rank, line in enumerate(result.stdout.decode('utf-8').splitlines(keepends=True), 1):
            self.assertTrue(line.endswith('\n'))
            metadata, display = line[:-1].split('\t')
            self.assertTrue(display and display.isprintable(), repr(display))
            record = json.loads(metadata)
            self.assertEqual(record.pop('stamp'), hashlib.sha256(query.encode()).hexdigest()[:16])
            self.assertEqual(record['rank'], rank)
            records.append(record)
        return records

    def test_real_rg_literal_paths_ignores_columns_and_queries(self):
        root = self.root
        search = self.search
        (root / '.git').mkdir()
        (root / '.gitignore').write_text('ignored.txt\n')
        name = "odd:\t' $USER\nname.txt"
        line = 'αβ check_password(value)'
        (root / name).write_text('first\n' + line + '\n')
        for name2 in ['ignored.txt', 'node_modules/x.txt', '.git/private', '.cache/x']:
            path = root / name2
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('check_password\n')
        (root / '.hidden').write_text('hidden_token\n')
        records = search('check_password')
        self.assertEqual(len(records), 1)
        self.assertEqual(base64.b64decode(records[0]['path']), os.fsencode('./' + name))
        self.assertEqual(records[0]['line'], 2)
        self.assertEqual(records[0]['column'], line.encode().index(b'check_password') + 1)
        self.assertEqual(len(search('hidden_token')), 1)
        self.assertEqual(search(''), [])
        self.assertEqual(search('absent'), [])
        query = "$(touch OWNED) ' [x] $USER; & |"
        (root / 'literal.txt').write_text(query + '\n')
        self.assertEqual(len(search(query)), 1)
        self.assertFalse((root / 'OWNED').exists())
        raw = os.fsencode(root) + b'/invalid-\xff.txt'
        with open(raw, 'wb') as handle:
            handle.write(b'raw_path_token\n')
        self.assertEqual(base64.b64decode(search('raw_path_token')[0]['path']), b'./invalid-\xff.txt')

    def test_rank_before_limiting_and_choose_best_occurrence(self):
        (self.root / 'source').write_text('preloaded\n' * 1000 +
            'loadConfig()\npreloaded; load()\nfunction load()\n')
        hits = self.search('load')
        self.assertEqual(len(hits), 1000)
        self.assertEqual([(h['line'], h['column']) for h in hits[:3]],
                         [(1003, 10), (1002, 12), (1001, 1)])

    def test_late_initials_and_compact_ordered_terms(self):
        (self.root / 'a').write_text('fileBufferReader\n' * 20001 + 'f_b_r\n')
        self.assertEqual(self.search('fbr')[0]['line'], 20002)
        (self.root / 'a').write_text('buffer file\nfile other buffer\nfileBuffer\nfile_buffer\nfile buffer\n')
        hits = self.search('file buffer')
        self.assertEqual([h['line'] for h in hits], [5, 3, 4, 2, 1])

    def test_nearby_ties_and_repetitive_files(self):
        (self.root / 'z').mkdir()
        (self.root / 'z/near').write_text('token\n' * 1001)
        (self.root / 'a').write_text('token\n')
        manifest = self.manifest([])
        data = json.loads(manifest.read_text())
        data['origin'] = str(self.root / 'z/editor')
        manifest.write_text(json.dumps(data))
        hits = self.search('token', manifest)
        self.assertEqual([base64.b64decode(h['path']) for h in hits[:2]], [b'./z/near', b'./a'])

    def test_non_utf8_origin_and_dirty_path(self):
        manifest = self.manifest([(self.root / 'rawfile', 'unsaved')])
        data = json.loads(manifest.read_text())
        data['origin'] = data['buffers'][0]['path']
        manifest.write_bytes(json.dumps(data).encode().replace(b'rawfile', b'raw\xfffile'))
        hits = self.search('unsaved', manifest)
        self.assertEqual(base64.b64decode(hits[0]['path']), b'./raw\xfffile')

    def test_fuzzy_fallback_only_for_sparse_literals(self):
        source = self.root / 'source'
        source.write_text('load()\n' * 40 + 'local old array data\n')
        self.assertEqual(len(self.search('load')), 40)
        source.write_text('load()\nlocal old array data\n')
        self.assertEqual([hit['line'] for hit in self.search('load')], [1, 2])

    @unittest.skipUnless(hasattr(os, 'pidfd_open'), 'Linux warm worker')
    def test_warm_worker_reuses_process_and_reloads_manifest(self):
        import socket
        manifest = self.manifest([('', 'firstValue')], True)
        with subprocess.Popen(['python3', SCRIPT, 'serve', manifest], env=self.env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as server:
            assert server.stdin is not None and server.stdout is not None
            try:
                self.assertTrue(select.select([server.stdout], [], [], 3)[0])
                self.assertEqual(server.stdout.readline(), b'ready\n')
                for query in ('firstValue', 'secondValue'):
                    self.manifest([('', query)], True)
                    with socket.socket(socket.AF_UNIX) as client:
                        client.settimeout(3)
                        client.connect(str(self.work / 'grep.sock'))
                        client.sendall(query.encode() + b'\0')
                        with client.makefile('rb') as stream:
                            rows = stream.readlines()
                    self.assertEqual(len(rows), 1)
                    self.assertIn(query.encode(), rows[0])
            finally:
                server.stdin.close()
                server.wait(timeout=3)
            self.assertEqual(server.returncode, 0)

    def test_current_definition_streams_before_scan_ends_without_duplicates(self):
        import runpy
        from unittest.mock import patch
        worker = runpy.run_path(str(SCRIPT))
        manifest = self.manifest([])
        data = json.loads(manifest.read_text())
        data['origin'] = str(self.root / 'source')
        manifest.write_text(json.dumps(data))
        sent = []

        def rows(sources, case, pattern, structured):
            if pattern != 'load':
                return
            yield (b'./source', None), 1, 'def load():'
            self.assertEqual(len(sent), 1)
            if not structured:
                raise worker['NeedJSON']
            yield (b'./other', None), 2, 'load()'

        with patch.object(worker['Sources'], 'rows', rows), \
                patch.dict(worker['matches'].__globals__, emit=lambda *args: sent.append(args)):
            worker['matches']('load', manifest)
        self.assertEqual([(row[1], row[2]) for row in sent], [(1, b'./source'), (2, b'./other')])

    def test_rank_phrase_terms_boundaries_and_loose_subsequences(self):
        lines = ['fxxbxxr token', 'token foo_bar_run', 'token elsewhere fbr',
                 'ñ 😀 FBR token', 'fooBarRun token', 'token', 'fbr']
        (self.root / 'source').write_text('\n'.join(lines))
        hits = self.search('fbr token')
        self.assertEqual([hit['line'] for hit in hits[:2]], [4, 3])
        self.assertEqual({hit['line'] for hit in hits[2:4]}, {2, 5})
        self.assertEqual([hit['line'] for hit in hits[4:]], [1])
        self.assertEqual(hits[0]['column'], len('ñ 😀 '.encode()) + 1)
        self.assertEqual(hits[1]['column'], 1)
        self.assertEqual([hit['line'] for hit in self.search('fBR')], [5])
        self.assertEqual(self.search('  '), [])

    def test_literal_punctuation_smart_case_and_unicode_byte_offsets(self):
        prefix = 'İ 🙂 '
        (self.root / 'source').write_text(prefix + 'Éclair & a.*[x]|!$\néclair & abx\n')
        self.assertEqual(self.search('écr')[0]['column'], len(prefix.encode()) + 1)
        self.assertEqual(len(self.search('Écr')), 1)
        self.assertEqual([m['line'] for m in self.search('a.*[x]|!$')], [1])

    def manifest(self, buffers, document=False):
        entries = []
        for number, (path, text) in enumerate(buffers, 1):
            file = self.work / f'snapshot {number}'
            file.write_text(text)
            entries.append({'bufnr': number, 'path': str(path), 'file': str(file)})
        manifest = self.work / 'manifest.json'
        manifest.write_text(json.dumps({'root': str(self.root), 'document': document,
                                        'buffers': entries}))
        return manifest

    def test_document_uses_first_snapshot_even_outside_or_unnamed(self):
        (self.root / 'disk').write_text('token')
        for name in (self.work / '.cache/other', ''):
            manifest = self.manifest([(name, 'α token\n'), (self.root / 'other', 'token')], True)
            self.assertEqual(self.search('tkn', manifest), [dict(
                path=base64.b64encode(os.fsencode(name)).decode(), line=1, column=4, bufnr=1, rank=1)])

    def test_project_shadows_disk_and_limits_snapshots_to_visible_paths(self):
        root = self.root
        name = "sub/$USER:\t'\n.txt"
        (root / 'sub').mkdir()
        (root / name).write_text('stale token')
        (root / '.gitignore').write_text('ignored/\n*.tmp\n!ok.tmp\n')
        (root / 'sub/.gitignore').write_text('/local.txt\n')
        (root / 'unchanged').write_text('token')
        (root / 'link').symlink_to(self.work, target_is_directory=True)
        buffers = [(root / name, 'edit\nα token'), (root / 'sub/.new file', 'token'),
                   (root / 'ok.tmp', 'token'), (self.work / (root.name + '2') / 'outside', 'token'),
                   (root / 'link/outside', 'token'), (root / 'ignored/new.txt', 'token'),
                   (root / 'sub/local.txt', 'token'), (root / 'other.tmp', 'token')]
        manifest = self.manifest(buffers)
        self.assertEqual(self.search('stale', manifest), [])
        for query in ('token', 'tkn'):
            hits = self.search(query, manifest)
            self.assertCountEqual([(os.fsdecode(base64.b64decode(m['path'])), m.get('bufnr'),
                                    m['line'], m['column']) for m in hits], [
                ('./' + name, 1, 2, 4), ('./sub/.new file', 2, 1, 1),
                ('./ok.tmp', 3, 1, 1), ('./unchanged', None, 1, 1)])

    def test_partial_rg_error_keeps_fuzzy_hits(self):
        unreadable = self.root / 'unreadable'
        unreadable.touch(mode=0)
        if os.access(unreadable, os.R_OK):
            self.skipTest('test user can read mode 000 files')
        (self.root / 'source').write_text('diskToken\n')
        self.assertEqual(len(self.search('dskTkn')), 1)

    def test_snapshot_ignore_parity(self):
        (self.work / '.gitignore').write_text('secret.txt\n')
        (self.root / '.gitignore').write_text('*.log\n')
        (self.root / 'sub').mkdir()
        (self.root / 'sub/.gitignore').write_text('!foo.log\n')
        names = [self.root / 'secret.txt', self.root / 'sub/foo.log']
        for path in names:
            path.write_text('parityToken')
        disk = self.search('parityToken')
        self.assertEqual([base64.b64decode(hit['path']) for hit in disk], [b'./sub/foo.log'])
        manifest = self.manifest([(path, 'parityToken updated') for path in names])
        self.assertEqual([hit.get('bufnr') for hit in self.search('parityToken', manifest)], [2])

    def test_excluded_disk_and_new_buffers_and_large_disk_file(self):
        buffers = []
        for directory in ['.git', '.cache', 'sub/node_modules', '.venv', '.local/share',
                          '.hermes', '.ssh', 'sub/build', 'dist', '__pycache__']:
            path = self.root / directory
            path.mkdir(parents=True)
            (path / 'disk').write_text('needle')
            buffers.append((path / 'draft', 'needle'))
        with (self.root / 'large').open('wb') as file:
            file.write(b'needle\n')
            file.truncate(8 * 1024 * 1024 + 1)
        self.assertEqual(self.search('needle', self.manifest(buffers)), [])

    def test_large_project_caps_results_but_keeps_late_phrase_and_cancels(self):
        for i in range(512):
            (self.root / str(i)).write_text('fileBufferReader\n' * 80)
        (self.root / 'z').write_text('fbr\n')
        hits = self.search('fbr')
        self.assertEqual(len(hits), 1000)
        self.assertEqual(base64.b64decode(hits[0]['path']), b'./z')

        with subprocess.Popen(['python3', SCRIPT, 'matches', 'file'], env=self.env,
                              start_new_session=True, stdout=subprocess.PIPE) as job:
            assert job.stdout is not None
            try:
                self.assertTrue(select.select([job.stdout], [], [], 3)[0], 'no early results')
                self.assertTrue(job.stdout.readline().startswith(b'{'))
            finally:
                os.killpg(job.pid, signal.SIGTERM)
                self.assertEqual(job.wait(timeout=2), -signal.SIGTERM)

    def test_binary_warning_cannot_corrupt_next_path(self):
        (self.root / 'binary').write_bytes(b'token\n' + b'x\n' * 50000 + b'\0')
        (self.root / 'source').write_bytes(b'\xff\x1btoken\n')
        last = self.search('token')[-1]
        self.assertEqual(base64.b64decode(last['path']), b'./source')
        self.assertEqual(last['column'], 3)

    def test_private_files_under_project_are_not_disk_hits(self):
        self.root = self.work
        manifest = self.manifest([(self.root / 'token.file', 'token')])
        self.assertEqual([hit.get('bufnr') for hit in self.search('token', manifest)], [1])

    def test_initials_win_over_earlier_letters_in_other_words(self):
        (self.root / 'source').write_text('fxsxr\nfunction findSearchResults()\n')
        hit = self.search('fsr')[0]
        self.assertEqual((hit['line'], hit['column']), (2, 10))

    def test_missing_snapshot_or_directory_never_falls_back_to_disk(self):
        name = self.root / 'source'
        name.write_text('stale')
        manifest = self.manifest([(name, 'new')])
        snapshot = self.work / 'snapshot 1'
        snapshot.unlink()
        self.assertEqual(self.search('stale', manifest), [])
        snapshot.mkdir()
        (snapshot / 'unrelated').write_text('stale')
        self.assertEqual(self.search('stale', manifest), [])


if __name__ == '__main__':
    unittest.main()
