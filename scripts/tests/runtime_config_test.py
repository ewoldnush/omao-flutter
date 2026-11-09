"""Configuration content must never be copied into the cached workspace."""

import importlib.util
import io
import os
from pathlib import Path
import stat
import tarfile
import tempfile
import unittest


SPEC = importlib.util.spec_from_file_location('runtime_config', Path(__file__).resolve().parents[2] / 'docker/runtime_config.py')
CONFIG = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CONFIG)


class RuntimeConfigTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='omao-config-test-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.workspace = self.root / 'workspace'
        self.workspace.mkdir()
        self.memory = self.root / 'memory'
        self.archive = self.root / 'runtime-config.tar'

    def archive_files(self, records):
        with tarfile.open(self.archive, 'w') as bundle:
            for name, data in records:
                member = tarfile.TarInfo(name)
                member.size = len(data)
                bundle.addfile(member, io.BytesIO(data))

    def prepare(self):
        CONFIG.prepare(self.archive, self.memory, self.workspace, os.getuid(), os.getgid())

    def test_workspace_contains_links_and_read_only_content_stays_outside(self):
        self.archive_files([('.env.staging', b'\xef\xbb\xbfPASSWORD="test # = value"\r\nEMPTY=\r\n'), ('scripts/fixture.env', b'PROFILE=test\n')])
        self.prepare()
        CONFIG.link_workspace(self.memory, self.workspace)
        for relative in ('.env.staging', 'scripts/fixture.env'):
            link = self.workspace / relative
            self.assertTrue(link.is_symlink())
            self.assertEqual(link.resolve(), self.memory / relative)
            self.assertEqual(stat.S_IMODE(link.stat().st_mode), 0o440)
        self.assertEqual((self.workspace / '.env.staging').read_bytes(), b'PASSWORD="test # = value"\nEMPTY=\n')

    def test_next_selection_removes_old_files_and_legacy_persisted_copies(self):
        (self.workspace / '.env.release').write_text('legacy sensitive copy')
        cache = self.workspace / '.dart_tool'
        cache.mkdir()
        (cache / 'keep').write_text('cached')
        self.archive_files([('.env.staging', b'PASSWORD=test\n')])
        self.prepare()
        CONFIG.link_workspace(self.memory, self.workspace)
        self.assertFalse((self.workspace / '.env.release').exists())
        self.archive.unlink()
        self.prepare()
        self.assertFalse((self.workspace / '.env.staging').is_symlink())
        self.assertEqual(list(self.memory.iterdir()), [])
        self.assertEqual((cache / 'keep').read_text(), 'cached')

    def test_archive_traversal_and_non_config_paths_are_rejected(self):
        for name in ('../../outside', '/tmp/outside', '.env.folder/secret', 'scripts/build.config'):
            with self.subTest(name=name):
                self.archive_files([(name, b'sensitive')])
                with self.assertRaises(ValueError):
                    self.prepare()
                self.assertEqual(list(self.memory.iterdir()), [])

    def test_archive_links_are_rejected(self):
        with tarfile.open(self.archive, 'w') as bundle:
            member = tarfile.TarInfo('.env.staging')
            member.type = tarfile.SYMTYPE
            member.linkname = '/etc/passwd'
            bundle.addfile(member)
        with self.assertRaises(ValueError):
            self.prepare()


if __name__ == '__main__':
    unittest.main()
