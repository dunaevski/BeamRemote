"""Stamp both unsigned bundles before packaging. The counter stays outside the repo."""
import fcntl
import plistlib
import sys
import time
from pathlib import Path


def stamp(root, state):
    files = [root / "Info.plist", root / "PlugIns/BeamWidgets.appex/Info.plist"]
    bundles = [plistlib.loads(p.read_bytes()) for p in files]
    version = bundles[0]["CFBundleShortVersionString"]
    if bundles[1]["CFBundleShortVersionString"] != version:
        raise ValueError("Widget version mismatch")
    state.parent.mkdir(parents=True, exist_ok=True)
    with state.open("a+") as counter:
        fcntl.flock(counter, fcntl.LOCK_EX)
        counter.seek(0)
        # One unit per ten seconds since 2020, with a local monotonic floor.
        index = max((int(time.time()) - 1577836800) // 10, int(counter.read() or 0) + 1)
        number = f"{index // 10000}.{index // 100 % 100}.{index % 100}"
        counter.seek(0)
        counter.truncate()
        counter.write(str(index))
    for path, info in zip(files, bundles):
        info["CFBundleVersion"] = number
        path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
    return f"Beam-{version}-{number}"


if __name__ == "__main__":
    print(stamp(Path(sys.argv[1]), Path.home() / "Library/Application Support/Beam/build-counter"))
