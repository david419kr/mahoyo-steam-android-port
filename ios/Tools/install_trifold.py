"""Queue the packaged app in the selected iDroid iPhone guest on the TriFold."""
import base64
import argparse
import hashlib
import io
import plistlib
import struct
import subprocess
import tarfile
import time
import zipfile
from pathlib import Path

args = argparse.ArgumentParser()
args.add_argument('--check',action='store_true',help='Only inspect local IPA and guest readiness')
options=args.parse_args()
adb = ["adb", "-s", "127.0.0.1:17555", "shell"]
ipa = Path(__file__).resolve().parents[1] / "build/Mahoyo.ipa"
app = "Payload/Mahoyo.app/"
inbox = "files/root/private/var/mobile/Media/iDroidInbox"
entry = f"mahoyo-{time.time_ns()}"


def guest(cmd, payload=None):
    return subprocess.check_output(adb + [f"run-as dev.idroid.panel sh -c '{cmd}'"], input=payload).decode().strip()


if subprocess.check_output(adb + ["getprop", "ro.product.model"]).strip() != b"SM-F968N":
    raise SystemExit("Unexpected device")
if guest("if [ -f files/device ]; then cat files/device; fi") not in ("", "iPhone14,7"):
    raise SystemExit("Select the iPhone guest")
stream = io.BytesIO()
with zipfile.ZipFile(ipa) as archive, tarfile.open(fileobj=stream, mode="w") as tar:
    info = plistlib.loads(archive.read(app+"Info.plist"))
    if info["CFBundleIdentifier"] != "org.mahoyo.port.unofficial.ios":
        raise SystemExit("Unexpected bundle ID")
    binary = archive.read(app+"Mahoyo")
    magic, cpu, _, filetype, commands = struct.unpack_from("<5I", binary)
    platform = cryptid = None
    offset = 32
    for _ in range(commands):
        cmd, length = struct.unpack_from("<II", binary, offset)
        if cmd == 0x32:
            platform = struct.unpack_from("<I", binary, offset+8)[0]
        if cmd == 0x2c:
            cryptid = struct.unpack_from("<I", binary, offset+16)[0]
        offset += length
    if (magic, cpu, filetype, platform, cryptid) != (0xfeedfacf, 0x100000c, 2, 2, 0):
        raise SystemExit(f"Expected arm64 iPhoneOS executable, got {cpu=} {platform=} {cryptid=}")
    print(info["CFBundleIdentifier"], "arm64 iPhoneOS", info["MinimumOSVersion"], "cryptid=0")
    for path in archive.namelist():
        if not path.startswith(app) or ".." in Path(path).parts or path.endswith("/"):
            raise ValueError(path)
        item = tarfile.TarInfo(path)
        item.mode = 0o755 if path == app+"Mahoyo" else 0o644
        item.mtime = int(time.time())
        data = archive.read(path)
        item.size = len(data)
        tar.addfile(item, io.BytesIO(data))
processes = subprocess.check_output(adb+["ps -A -T"]).decode(errors="replace").splitlines()
ready = any(line.split()[-1:] == ["SpringBoard"] for line in processes) and guest(f"test -p {inbox}/.wake && echo ready")=="ready"
print("Build",info["CFBundleVersion"],"guest process and inbox",ready)
if options.check:
    raise SystemExit(0)
if not ready:
    raise SystemExit("Open the iDroid iPhone guest before installing.")
# Windows adb treats a binary 0x1A on stdin as EOF.
guest(f"set -e; cd {inbox}; test -p .wake; mkdir {entry}.part; "
      f"base64 -d | tar -C {entry}.part -xf -; mv {entry}.part {entry}; "
      "timeout 1 sh -c \"echo x > .wake\" || true", base64.b64encode(stream.getvalue()))
print("Queued", entry)
for _ in range(20):
    time.sleep(0.5)
    if guest(f"if [ ! -d {inbox}/{entry} ]; then echo processed; fi"):
        break
else:
    raise SystemExit("Still queued")
installed = guest("for dir in files/root/private/var/containers/Bundle/Application/*/Mahoyo.app; "
                  'do if [ -x "$dir/Mahoyo" ]; then echo "$dir"; fi; done')
if not installed:
    raise SystemExit("Mahoyo.app not found after processing")
with zipfile.ZipFile(ipa) as payload:
    expected = hashlib.sha256(payload.read(app+"Info.plist")).hexdigest()
if len(installed.splitlines()) != 1 or not installed.startswith("files/root/private/var/containers/Bundle/Application/"):
    raise SystemExit("Ambiguous installed bundle")
import re
if not re.fullmatch(r"files/root/private/var/containers/Bundle/Application/[a-zA-Z0-9-]+/Mahoyo\.app",installed):
    raise SystemExit("Unexpected bundle path")
digest = guest(f"sha256sum {installed}/Info.plist").split()[0]
if digest!=expected:
    raise SystemExit("Installed Info.plist differs. Verify the installed version before launching.")
print("Bundle and build metadata verified. Launch from the Home Screen.")
