"""Focused private capture-tool checks; no benchmark timing assertions."""
import hashlib
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest


CAPTURE = pathlib.Path(__file__).with_name("capture.py")


class CaptureTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = pathlib.Path(self.directory.name)
        (self.root / "source.lin").write_text("fixture source\n")
        (self.root / "runtime.a").write_bytes(b"archive fixture")
        self.manifest = {
            "version": 1,
            "executable": sys.executable,
            "compiler": sys.executable,
            "runtime": "runtime.a",
            "sources": ["source.lin"],
            "shaders": [],
            "build_argv": ["linea", "build", "-O3", "source.lin"],
            "cwd": ".",
            "machine": {"description": "test fixture"},
            "device": {"kind": "cpu", "description": "test CPU"},
            "tools": [{"path": sys.executable, "version_argv": ["--version"]}],
            "conditions": "test only; no performance claim",
        }

    def run_capture(self, body, arguments=()):
        (self.root / "child.py").write_text(body)
        self.manifest["sources"] = ["source.lin", "child.py"]
        (self.root / "input.json").write_text(json.dumps(self.manifest))
        result = subprocess.run(
            [sys.executable, str(CAPTURE), "--manifest", str(self.root / "input.json"),
             "--output", str(self.root / "run"), "--", "child.py", *arguments],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
        record = self.root / "run" / "provenance.json"
        return result, json.loads(record.read_text()) if record.exists() else None

    def test_exact_argv_and_raw_output_are_linked_without_shell(self):
        argument = "$(touch injected); with spaces"
        result, record = self.run_capture(
            "import sys,json\nprint(json.dumps(sys.argv[1:]))\n"
            "sys.stderr.buffer.write(bytes([0xff, 0x00]))\n", [argument])
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual([argument], json.loads((self.root / "run/stdout").read_text()))
        self.assertFalse((self.root / "injected").exists())
        self.assertEqual(b"\xff\x00", (self.root / "run/stderr").read_bytes())
        self.assertEqual("complete", record["state"])
        self.assertTrue(record["inputs_unchanged"])
        self.assertEqual(0, record["child_exit"])
        for name in ["stdout", "stderr"]:
            self.assertEqual(hashlib.sha256((self.root / "run" / name).read_bytes()).hexdigest(),
                             record["outputs"][name]["sha256"])
        self.assertEqual(argument, record["argv"][-1])
        self.assertEqual(self.manifest["build_argv"], record["manifest"]["build_argv"])

    def test_failed_child_keeps_exit_and_output(self):
        result, record = self.run_capture("print('failure output')\nraise SystemExit(7)\n")
        self.assertEqual(7, result.returncode)
        self.assertEqual(7, record["child_exit"])
        self.assertEqual("failure output\n", (self.root / "run/stdout").read_text())

    def test_changed_input_invalidates_successful_run(self):
        result, record = self.run_capture("from pathlib import Path\nPath('source.lin').write_text('changed')\n")
        self.assertEqual(2, result.returncode)
        self.assertEqual(0, record["child_exit"])
        self.assertFalse(record["inputs_unchanged"])
        self.assertIn(str((self.root / "source.lin").resolve()), record["changed_inputs"])

    def test_missing_runtime_is_refused_before_child(self):
        self.manifest.pop("runtime")
        result, record = self.run_capture("from pathlib import Path\nPath('ran').touch()\n")
        self.assertNotEqual(0, result.returncode)
        self.assertIsNone(record)
        self.assertFalse((self.root / "ran").exists())
        self.assertIn(b"runtime", result.stderr)

    def test_gpu_requires_explicit_driver_and_shader_identities(self):
        self.manifest["device"] = {"kind": "gpu", "description": "test GPU"}
        result, record = self.run_capture("raise AssertionError('must not run')\n")
        self.assertEqual(2, result.returncode)
        self.assertIsNone(record)
        self.assertIn(b"GPU capture requires", result.stderr)


if __name__ == "__main__":
    unittest.main()
