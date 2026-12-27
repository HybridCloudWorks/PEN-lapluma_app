"""The app's addresses are set in one place, and every copy follows."""

import contextlib
import importlib
import io
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools"))
hosts = importlib.import_module("set-backend-hosts")


class BackendHostsTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for path in {path for path, *_ in hosts.slots()}:
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO_ROOT / path, self.root / path)

    def test_every_copy_in_the_repository_matches(self):
        self.assertEqual(hosts.problems(), [])

    def test_setting_a_value_updates_every_copy_and_nothing_else(self):
        before = hosts.current(self.root)
        hosts.write({"staging": "fc-gateway-staging-1a2b3c4d.uc.gateway.dev", "domain": "foliocliq.com"}, self.root)
        self.assertEqual(hosts.problems(self.root), [])
        after = hosts.current(self.root)
        self.assertEqual(after["development"], before["development"])
        project = (self.root / "apps/ios/ApertureApp.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        self.assertEqual(project.count("fc-gateway-staging-1a2b3c4d.uc.gateway.dev"), 2)
        self.assertEqual(project.count(before["development"]), 2)
        for path in {path for path, *_ in hosts.slots()}:
            self.assertNotIn(before["domain"], (self.root / path).read_text(encoding="utf-8"), path)

    def test_a_hand_edited_copy_is_reported(self):
        path = self.root / "apps/ios/ApertureApp/ApertureApp.entitlements"
        path.write_text(path.read_text(encoding="utf-8").replace("?mode=developer", ".other?mode=developer"), encoding="utf-8")
        self.assertEqual(len(hosts.problems(self.root)), 1)

    def test_accepts_the_address_terraform_prints_and_refuses_a_path(self):
        self.assertEqual(hosts.clean("https://Fc-Gateway.uc.gateway.dev/"), "fc-gateway.uc.gateway.dev")
        for bad in ("http://x.example", "https://x.example/auth", "localhost", 'a.b"; rm', ""):
            with self.assertRaises(hosts.HostError):
                hosts.clean(bad)

    def test_an_environment_that_is_not_built_yet_cannot_ship(self):
        built = not hosts.current()["staging"].endswith(".invalid")
        with contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(hosts.main(["--require-built", "staging"]), 0 if built else 1)


if __name__ == "__main__":
    unittest.main()
