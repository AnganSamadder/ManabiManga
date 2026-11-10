"""Check resolved platform entitlements without building or contacting an account."""

import functools
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
MAC_ENTITLEMENTS = {
    "com.apple.security.app-sandbox",
    "com.apple.security.files.user-selected.read-only",
    "com.apple.security.files.user-selected.read-write",
}


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("xcodebuild"), "requires Xcode")
class SigningConfigurationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.output = tempfile.TemporaryDirectory(prefix="manabimanga-signing-check-")
        cls.addClassCleanup(cls.output.cleanup)

    @classmethod
    @functools.lru_cache(maxsize=None)
    def settings(cls, configuration, sdk):
        platform = "iOS" if sdk == "iphoneos" else "macOS"
        result = subprocess.run(
            [
                "xcodebuild", "-showBuildSettings", "-json",
                "-project", str(ROOT / "ManabiManga.xcodeproj"),
                "-scheme", "ManabiManga", "-configuration", configuration,
                "-sdk", sdk, "-destination", f"generic/platform={platform}",
                "-derivedDataPath", cls.output.name, "-jobs", "2",
            ],
            check=True, capture_output=True, text=True,
        )
        targets = json.loads(result.stdout)
        return next(t["buildSettings"] for t in targets if t["target"] == "ManabiManga")

    @classmethod
    def entitlements(cls, configuration, sdk):
        import plistlib

        setting = cls.settings(configuration, sdk).get("CODE_SIGN_ENTITLEMENTS", "")
        if not setting:
            return {}
        with (ROOT / setting).open("rb") as source:
            return plistlib.load(source)

    def test_iphoneos_does_not_request_macos_entitlements(self):
        for configuration in ("Debug", "Release"):
            with self.subTest(configuration=configuration):
                requested = self.entitlements(configuration, "iphoneos")
                self.assertFalse(
                    MAC_ENTITLEMENTS.intersection(requested),
                    "The iPhoneOS signing configuration requests macOS-only entitlements",
                )

    def test_macos_preserves_sandbox_and_selected_file_access(self):
        for configuration in ("Debug", "Release"):
            with self.subTest(configuration=configuration):
                requested = self.entitlements(configuration, "macosx")
                for entitlement in MAC_ENTITLEMENTS:
                    self.assertIs(requested.get(entitlement), True, entitlement)


if __name__ == "__main__":
    unittest.main()
