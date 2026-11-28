#!/usr/bin/env python3
"""sync_kit.py: the vendored kit matches its lock, and a changed or missing file is caught."""
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(TOOLS))
import sync_kit  # noqa: E402


class SyncKit(unittest.TestCase):
    def test_check_passes(self):
        self.assertEqual(sync_kit.check(), 0)

    def test_lock_lists_the_kit(self):
        lock = sync_kit.load_lock()
        self.assertEqual(sorted(lock["files"]), sorted(sync_kit.KIT))
        for rel in sync_kit.KIT:
            self.assertTrue((sync_kit.PLUGIN / rel).is_file(), rel)

    def test_a_changed_file_fails(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            for rel in sync_kit.KIT + ["tools/kit.lock.json"]:
                (root / rel).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(sync_kit.PLUGIN / rel, root / rel)
            old = (sync_kit.PLUGIN, sync_kit.LOCK)
            sync_kit.PLUGIN, sync_kit.LOCK = root, root / "tools" / "kit.lock.json"
            try:
                self.assertEqual(sync_kit.check(), 0)
                (root / "src" / "60_skin.lua").write_bytes(b"-- changed\n")
                self.assertEqual(sync_kit.check(), 1)
                (root / "src" / "60_skin.lua").unlink()
                self.assertEqual(sync_kit.check(), 1)
            finally:
                sync_kit.PLUGIN, sync_kit.LOCK = old


if __name__ == "__main__":
    unittest.main()
