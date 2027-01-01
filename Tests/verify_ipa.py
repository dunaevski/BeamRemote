"""Check the unsigned product before handing it to the signing tool."""
import plistlib
import sys
import zipfile
from pathlib import Path


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def verify(path):
    base = "Payload/Beam.app/"
    extension = base + "PlugIns/BeamWidgets.appex/"
    with zipfile.ZipFile(path) as archive:
        def bundle(prefix, binary):
            info = plistlib.loads(archive.read(prefix + "Info.plist"))
            require(info["CFBundleExecutable"] == binary, "Wrong executable name")
            require(archive.getinfo(prefix + binary).file_size > 0, "Empty executable")
            return info

        app = bundle(base, "Beam")
        widget = bundle(extension, "BeamWidgets")
        expected = plistlib.loads((Path(__file__).resolve().parents[1] / "Info.plist").read_bytes())
        require(app["CFBundleShortVersionString"] == expected["CFBundleShortVersionString"], "Outdated IPA version")
        prompt = "Укажите IP Xiaomi в настройках виджета"
        binary = archive.read(extension + "BeamWidgets")
        require(all(prompt.encode(codec) not in binary for codec in ("utf-8", "utf-16le")), "Old widget IP prompt")
        require(archive.read(base + "BeamCatalog.dex").startswith(b"dex\n"), "Missing Android catalog reader")
        require(widget["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension",
                "Not a WidgetKit extension")
        app_id = app["CFBundleIdentifier"]
        require(app_id and "$(" not in app_id and widget["CFBundleIdentifier"] == app_id + ".widgets",
                "Incompatible app and widget identifiers")
        for key in ("CFBundleVersion", "CFBundleShortVersionString", "BeamGroup"):
            require(app[key] and app[key] == widget[key] and "$(" not in app[key], "Mismatch in " + key)


if __name__ == "__main__":
    verify(sys.argv[1])
    print("Beam.ipa содержит BeamWidgets.appex. Версии и идентификаторы совпадают.")
