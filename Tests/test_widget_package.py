"""Use small in-memory archives to check rejection of incomplete widget builds."""
import io
import tempfile
from stamp_build import stamp
import plistlib
import unittest
import zipfile
from pathlib import Path
from verify_ipa import verify


def fixture(widget=True, suffix=".widgets", version=None, widget_binary=b"fixture"):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as archive:
        archive.write("Android/catalog/BeamCatalog.dex","Payload/Beam.app/BeamCatalog.dex")
        for folder, executable, source, identifier in [
            ("", "Beam", "Info.plist", "local.beam.xiaomiremote"),
            ("PlugIns/BeamWidgets.appex/", "BeamWidgets", "Widgets/Info.plist", "local.beam.xiaomiremote" + suffix)
        ]:
            if folder and not widget:
                continue
            prefix = "Payload/Beam.app/" + folder
            info = plistlib.loads(Path(source).read_bytes())
            info.update(CFBundleIdentifier=identifier, CFBundleExecutable=executable, BeamGroup="group.local.beam.xiaomiremote")
            if version:
                info["CFBundleShortVersionString"]=version
            archive.writestr(prefix + "Info.plist", plistlib.dumps(info))
            archive.writestr(prefix + executable, widget_binary if folder else b"fixture")
    return buf


class TestPackaging(unittest.TestCase):
    def test_update(self):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            extension=root / "PlugIns/BeamWidgets.appex"
            extension.mkdir(parents=True)
            files=[root/"Info.plist",extension/"Info.plist"]
            for dest, source in zip(files, ["Info.plist","Widgets/Info.plist"]):
                dest.write_bytes(Path(source).read_bytes())
            previous=(0,)
            for _ in range(2):
                name=stamp(root,root/"counter")
                app, widget=[plistlib.loads(p.read_bytes()) for p in files]
                number=app["CFBundleVersion"]
                self.assertEqual(number,widget["CFBundleVersion"])
                self.assertTrue(name.endswith(number))
                current=tuple(map(int,number.split(".")))
                self.assertGreater(current,previous)
                previous=current

    def test_widget(self):
        verify(fixture())

    def test_old_widget(self):
        with self.assertRaisesRegex(ValueError, "Outdated IPA"):
            verify(fixture(version="3.14"))
        with self.assertRaisesRegex(ValueError, "Old widget IP prompt"):
            verify(fixture(widget_binary="Укажите IP Xiaomi в настройках виджета".encode()))

    def test_missing_extension(self):
        with self.assertRaises(KeyError):
            verify(fixture(widget=False))

    def test_incompatible_extension(self):
        with self.assertRaises(ValueError):
            verify(fixture(suffix=".wrong"))


if __name__ == "__main__":
    unittest.main()
