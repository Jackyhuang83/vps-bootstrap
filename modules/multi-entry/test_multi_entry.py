import json
import unittest
from multi_entry import render, load_state, save_state
import tempfile
from pathlib import Path
import os
import subprocess
import sys

class NativeGroups(unittest.TestCase):
    nodes = ['HK-A', 'JP-B', '台湾 C']
    def test_surge(self):
        s = render('surge', self.nodes)
        self.assertEqual(len(s.splitlines()), 3)
        self.assertIn('smart, HK-A, JP-B, 台湾 C', s)
        self.assertIn('load-balance, HK-A, JP-B, 台湾 C', s)
        self.assertIn('fallback, HK-A, JP-B, 台湾 C', s)
        self.assertNotIn('test-timeout', s)
        self.assertEqual(s.count('evaluate-before-use=true'), 2)
        self.assertEqual(s.count('url=https://www.gstatic.com/generate_204, interval=30'), 2)
    def test_karing(self):
        s = json.loads(render('karing', self.nodes))
        self.assertEqual(s['format'], 'manual-setup-only')
        self.assertEqual(s['members'], self.nodes)
    def test_singbox(self):
        s = json.loads(render('sing-box', self.nodes))
        self.assertEqual(s['type'], 'urltest')
        self.assertEqual(s['outbounds'], self.nodes)
        self.assertFalse(s['interrupt_exist_connections'])
        self.assertNotIn('timeout', s)
    def test_mihomo(self):
        for ms in (250, 500, 1000, 2000, 3000):
            fragment = render('mihomo', self.nodes, ms)
            self.assertTrue(fragment.startswith('- '))
            s = json.loads(fragment[2:])
            self.assertEqual(s['timeout'], ms)
            self.assertEqual(s['strategy'], 'round-robin')
            self.assertEqual(s['proxies'], self.nodes)
            self.assertEqual(s['empty-fallback'], 'REJECT')
            self.assertFalse(s['lazy'])
    def test_invalid_members(self):
        for bad in ([], ['A'], ['A','a'], ['A','DIRECT'], ['A','VPS-Entry'], ['A','B\nC'], ['A','B, DIRECT'], ['A','B=proxy'], ['A','ss://example.invalid'], ['A','B\u202eC'], ['A',' B'], ['A','B'*65], ['A', 3], ['A']*33):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                render('surge', bad)
    def test_invalid_timeout(self):
        for t in (True, 1000.0, '1000', 0, 249, 3001):
            with self.subTest(t=t), self.assertRaises(ValueError):
                render('mihomo', self.nodes, t)
    def test_unknown_client(self):
        with self.assertRaises(ValueError): render('unknown', self.nodes)
    def test_no_input_mutation(self):
        n = list(self.nodes)
        for k in ('surge','karing','sing-box','mihomo'): render(k,n)
        self.assertEqual(n,self.nodes)

    def test_state_roundtrip(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(load_state(d), {'nodes': [], 'timeout_ms': 1000})
            s = {'nodes': self.nodes, 'timeout_ms': 500}
            save_state(d, s)
            self.assertEqual(load_state(d), s)
            self.assertEqual(os.stat(Path(d)/'multi-entry.json').st_mode & 0o777, 0o600)
            save_state(d, {'nodes': [], 'timeout_ms': 1000})
            self.assertEqual(load_state(d)['nodes'], [])
    def test_invalid_state_preserved(self):
        with tempfile.TemporaryDirectory() as d:
            s = {'nodes': self.nodes, 'timeout_ms': 500}
            save_state(d, s)
            with self.assertRaises(ValueError): save_state(d, {'nodes': ['DIRECT'], 'timeout_ms': 500})
            self.assertEqual(load_state(d), s)
    def test_insecure_dir(self):
        with tempfile.TemporaryDirectory() as d:
            os.chmod(d, 0o755)
            with self.assertRaises(ValueError): load_state(d)
    def test_symlink_blocked(self):
        with tempfile.TemporaryDirectory() as d:
            target = Path(d)/'other'
            target.write_text('unchanged')
            (Path(d)/'multi-entry.json').symlink_to(target)
            with self.assertRaises(OSError): save_state(d, {'nodes': [], 'timeout_ms': 1000})
            self.assertEqual(target.read_text(), 'unchanged')
    def test_noninteractive_blocked(self):
        with tempfile.TemporaryDirectory() as d:
            r = subprocess.run([sys.executable, str(Path(__file__).with_name('multi_entry.py')), d], input='', text=True, capture_output=True)
            self.assertEqual(r.returncode, 1)
            self.assertIn('BLOCKED', r.stderr)
            self.assertEqual(list(Path(d).iterdir()), [])

if __name__ == '__main__': unittest.main()
