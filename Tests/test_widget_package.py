"""Use small in-memory archives to check rejection of incomplete widget builds."""
import io
import plistlib
import unittest
import zipfile
from pathlib import Path
from verify_ipa import verify


def fixture(widget=True, suffix=".widgets"):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as archive:
        for folder, executable, source, identifier in [
            ("", "Beam", "Info.plist", "local.beam.xiaomiremote"),
            ("PlugIns/BeamWidgets.appex/", "BeamWidgets", "Widgets/Info.plist", "local.beam.xiaomiremote" + suffix)
        ]:
            if folder and not widget:
                continue
            prefix = "Payload/Beam.app/" + folder
            info = plistlib.loads(Path(source).read_bytes())
            info.update(CFBundleIdentifier=identifier, CFBundleExecutable=executable, BeamGroup="group.local.beam.xiaomiremote")
            archive.writestr(prefix + "Info.plist", plistlib.dumps(info))
            archive.writestr(prefix + executable, b"fixture")
    return buf


class TestPackaging(unittest.TestCase):
    def test_widget(self):
        verify(fixture())

    def test_missing_extension(self):
        with self.assertRaises(KeyError):
            verify(fixture(widget=False))

    def test_incompatible_extension(self):
        with self.assertRaises(ValueError):
            verify(fixture(suffix=".wrong"))


if __name__ == "__main__":
    unittest.main()
