"""One authorized Android TV at a time. Never print addresses, titles, keys or text."""
import argparse
import getpass
import os
from pathlib import Path
import re
import shutil
import subprocess
import time
import uuid

DEX = Path(__file__).resolve().parents[1] / "Android/catalog/BeamCatalog.dex"


def summary(data):
    flags = []
    for line in data.splitlines():
        fields = line.strip().split()
        if len(fields) == 8 and fields[0] == "BEAM_MEDIA":
            player = "YouTube" if fields[7] == "com.google.android.youtube.tv" else "other"
            duration = fields[3] if re.fullmatch(r"[1-9][0-9]{0,8}", fields[3]) else "unknown"
            flags.append(f"{player} duration_ms={duration}")
        elif len(fields) == 3 and fields[0] in ("BEAM_PANEL", "BEAM_YT_PANEL"):
            if all(re.fullmatch(r"(?:[0-9]{1,3}:){1,2}[0-9]{2}|-", t) for t in fields[1:]):
                flags.append("panel=" + "/".join(fields[1:]))
        elif fields and fields[0] == "BEAM_PANEL_UNAVAILABLE":
            flags.append("panel unavailable")
    return ", ".join(flags) or "no timing markers"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device", choices=["stick", "projector"])
    args = parser.parse_args()
    adb = os.getenv("ADB") or shutil.which("adb") or str(Path.home() / "Downloads/platform-tools/adb")
    target = getpass.getpass("Адрес устройства и порт ADB (ввод скрыт) > ").strip()
    if not re.fullmatch(r"[0-9.]+:[0-9]{1,5}", target):
        raise SystemExit("Нужен IPv4:порт")
    prefix = [adb, "-P", "5047"]

    def run(*cmd):
        try:
            r = subprocess.run(prefix + list(cmd), capture_output=True, timeout=15, check=True)
            return r.stdout.decode("utf8", errors="replace")
        except (OSError, subprocess.SubprocessError):
            raise SystemExit("Ошибка ADB. Проверьте путь к adb, разрешение на ТВ и доступность устройства.")

    def device(*cmd):
        return run("-s", target, *cmd)

    remote = "/data/local/tmp/beam-test-" + uuid.uuid4().hex + ".dex"
    pushed = False
    try:
        run("connect", target)
        if device("get-state").strip() != "device":
            raise SystemExit("Устройство не авторизовано")
        sdk = device("shell", "getprop ro.build.version.sdk").strip()
        print("SDK", sdk if sdk.isdecimal() else "?")
        start = time.monotonic()
        device("push", str(DEX), remote)
        pushed = True
        device("shell", "chmod 400 " + remote)
        print("DEX upload + chmod ms", round((time.monotonic() - start) * 1000))
        mode = "youtube" if args.device == "stick" else "panel"
        for phase in ["видео идёт, панель скрыта", "панель времени открыта", "пауза с панелью"]:
            input(phase + " → Enter ")
            start = time.monotonic()
            data = device("shell", "CLASSPATH=" + remote + " app_process /system/bin BeamCatalog " + mode + " 2>/dev/null")
            print("probe ms", round((time.monotonic() - start) * 1000), summary(data))
        if args.device == "projector":
            input("Откройте поле поиска на проекторе без личного текста → Enter ")
            result = device("shell", "dumpsys input_method | grep -q 'mInputShown=true' && echo IME || echo NONE")
            print("keyboard visible", result.strip() == "IME")
    finally:
        try:
            if pushed:
                device("shell", "rm -f " + remote)
        finally:
            run("disconnect", target)


if __name__ == "__main__":
    main()
