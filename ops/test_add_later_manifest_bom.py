import importlib.util
import json
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE_PATH = ROOT / "ops" / "apply_add_later_candidates_guarded_strict.py"
spec = importlib.util.spec_from_file_location("guarded_add_later", MODULE_PATH)
guarded = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(guarded)


class ManifestBomTests(unittest.TestCase):
    def test_python_reader_accepts_bom_prefixed_manifest(self):
        manifest = {"filename": "backup.dump", "size_bytes": 123, "sha256": "a" * 64}
        fixture_dir = ROOT / "ops" / "test_fixtures"
        fixture_dir.mkdir(exist_ok=True)
        path = fixture_dir / "add-later-backup-manifest.bom.json"
        try:
            path.write_bytes(b"\xef\xbb\xbf" + json.dumps(manifest).encode("utf-8"))
            self.assertEqual(guarded.read_manifest(path), manifest)
        finally:
            path.unlink(missing_ok=True)

    def test_powershell_wrapper_has_explicit_bom_handling_and_parses(self):
        wrapper = (ROOT / "ops" / "apply_add_later_candidates.ps1").read_text(encoding="utf-8")
        self.assertIn("0xFEFF", wrapper)
        self.assertIn("ConvertFrom-Json", wrapper)
        command = (
            "$t=$null;$e=$null;"
            "[System.Management.Automation.Language.Parser]::ParseFile("
            "(Resolve-Path 'ops/apply_add_later_candidates.ps1'),[ref]$t,[ref]$e)|Out-Null;"
            "if($e){exit 1}else{exit 0}"
        )
        result = subprocess.run(
            ["powershell", "-NoProfile", "-Command", command],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
