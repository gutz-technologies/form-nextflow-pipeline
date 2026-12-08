#!/usr/bin/env python3
"""Offline checks for dnanexus/cache_snapshot.py and its embedding in code.sh."""

import os
import subprocess
import sys
import tempfile
import shutil
import unittest
from unittest.mock import patch
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "dnanexus"))
import cache_snapshot as cs  # noqa: E402

UUID = "0b9e2a4e-7c1d-4f5e-9a3b-5d6c7e8f9a0b"


def make_session(root):
    db = root / "cache" / UUID / "db"
    db.mkdir(parents=True)
    (db / "CURRENT").write_bytes(b"MANIFEST-000002\n")
    (db / "MANIFEST-000002").write_bytes(b"edit" + bytes(60))
    (db / "000003.log").write_bytes(b"put" + bytes(60))
    (root / "cache" / UUID / "index.run").write_bytes(b"idx")
    (root / "history").write_text(f"x\t{UUID}\tnextflow run\n")


class SnapshotTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.src = self.tmp / "src"
        make_session(self.src)
        self.dst = self.tmp / "out" / ".nextflow"
        self.dst.parent.mkdir()
        self.log = []

    def run_snapshot(self):
        return cs.snapshot(str(self.src), str(self.dst), UUID, attempts=2, pause=0, log=self.log.append)

    def test_publishes_identical_copy(self):
        self.assertTrue(self.run_snapshot())
        self.assertEqual(cs.inventory(str(self.dst)), cs.inventory(str(self.src)))
        self.assertEqual(os.listdir(self.dst.parent), [".nextflow"])  # no temp left

    def test_rejects_in_place_write_with_same_size_and_mtime(self):
        # Like an mmap append into iq80's preallocated log: stat does not change.
        log = self.src / "cache" / UUID / "db" / "000003.log"
        real_copy = shutil.copytree

        def copy_then_mutate(src, dst, *args, **kwargs):
            real_copy(src, dst, *args, **kwargs)
            if Path(src) != self.src:
                return
            st = log.stat()
            with open(log, "r+b") as fh:
                fh.seek(10)
                fh.write(os.urandom(8))
            os.utime(log, ns=(st.st_atime_ns, st.st_mtime_ns))

        with patch.object(shutil, "copytree", copy_then_mutate):
            self.assertFalse(self.run_snapshot())
        self.assertFalse(os.path.lexists(self.dst))
        self.assertEqual(len(self.log), 2)
        self.assertIn("source changed during copy", self.log[0])

    def test_refuses_existing_destination_without_touching_it(self):
        self.dst.mkdir()
        (self.dst / "keep").write_text("mine")
        with self.assertRaises(FileExistsError):
            self.run_snapshot()
        self.assertEqual((self.dst / "keep").read_text(), "mine")

    def test_requires_session_cache_index_and_history(self):
        for victim in ["cache/%s/db/CURRENT" % UUID, "cache/%s/db/MANIFEST-000002" % UUID,
                       "cache/%s/index.run" % UUID, "history"]:
            with self.subTest(victim=victim):
                path = self.src / victim
                saved = path.read_bytes()
                path.unlink()
                self.assertFalse(self.run_snapshot())
                self.assertFalse(os.path.lexists(self.dst))
                path.write_bytes(saved)

    @unittest.skipIf(os.geteuid() == 0, "root can read mode-000 files")
    def test_read_error_fails_closed(self):
        path = self.src / "cache" / UUID / "index.run"
        path.chmod(0)
        try:
            self.assertFalse(self.run_snapshot())
        finally:
            path.chmod(0o644)
        self.assertFalse(os.path.lexists(self.dst))


class PatchTest(unittest.TestCase):
    CODE = (
        "#!/bin/bash\nWAIT_INTERVAL=15\n"
        "upload_session_cache_file() {\n  :\n}\n"
        "restore() {\n  x=$(dx find data --json \\\n"
        "      '{\"visibility\": \"either\",\n        \"name\":\"cache.tar\",\n        \"folder\":\"/\"}')\n}\n"
        "on_exit() {\n"
        "    echo \"=== Execution completed — caching current session to $DX_CACHEDIR/$NXF_UUID\"\n"
        "    upload_session_cache_file\n}\n"
        "main() {\n  \"${NEXTFLOW_CMD[@]}\" & NXF_EXEC_PID=$!\n}\n"
    )

    def test_patch_embeds_helper_and_is_idempotent(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        (tmp / "src").mkdir()
        code = tmp / "src" / "code.sh"
        code.write_text(self.CODE)
        patch = [sys.executable, str(ROOT / "dnanexus" / "patch_cache_checkpoint.py"), str(tmp)]
        subprocess.run(patch, check=True, stdout=subprocess.DEVNULL)
        text = code.read_text()
        subprocess.run(["bash", "-n", str(code)], check=True)
        self.assertIn((ROOT / "dnanexus" / "cache_snapshot.py").read_text(), text)
        self.assertIn('--session "$NXF_UUID"', text)
        self.assertIn('"state":"closed"', text)
        subprocess.run(patch, check=True, stdout=subprocess.DEVNULL)
        self.assertEqual(code.read_text(), text)


if __name__ == "__main__":
    unittest.main()
