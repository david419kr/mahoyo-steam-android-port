"""Package public assets and inspect the final iPhoneOS executable."""
import json, plistlib, struct, subprocess, zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
out = root / "build/Mahoyo.ipa"
base = "Payload/Mahoyo.app/"
resources = root / "Resources"
shared = root.parent / "data"
release = json.loads((root.parent / "version.json").read_bytes())
with zipfile.ZipFile(root.parent / "build/xcross-ios/Mahoyo.ipa") as src, zipfile.ZipFile(out,"w",zipfile.ZIP_DEFLATED) as dest:
    for entry in src.infolist():
        data = src.read(entry)
        if entry.filename == base+"Info.plist":
            info = plistlib.loads(data)
            assert info["CFBundleIdentifier"] == "org.mahoyo.port.unofficial.ios"
            info.update(CFBundleDisplayName="마법사의 밤", CFBundleVersion=str(release["build"]),
                        CFBundleShortVersionString=release["version"], UIFileSharingEnabled=True,
                        LSSupportsOpeningDocumentsInPlace=True, UIStatusBarHidden=True,
                        CFBundleLocalizations=["ko","en","ja","zh-Hans","zh-Hant"],
                        UIDeviceFamily=[1,2], UIRequiresFullScreen=True,
                        CFBundleIcons={"CFBundlePrimaryIcon":{"CFBundleIconFiles":["AppIcon60x60"]}})
            for tail in ["","~ipad"]:
                info["UISupportedInterfaceOrientations"+tail] = ["UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight","UIInterfaceOrientationPortrait"]
            data = plistlib.dumps(info,fmt=plistlib.FMT_BINARY)
        dest.writestr(entry,data)
    dest.writestr(base+"Scene.metal",(resources/"Scene.metal").read_bytes())
    rules = root/"Resources/install-rules.txt"
    dest.writestr(base+rules.name,rules.read_bytes())
    for name in ["ui-text.json","steam12-source-profile.json"]:
        dest.writestr(base+name,(shared/name).read_bytes())
    for scale in (2,3):
        icon = subprocess.check_output(["magick",str(shared/"res/drawable/launcher_icon.png"),"-resize",str(60*scale),"-background","#0b1423","-alpha","remove","-alpha","off","PNG24:-"])
        dest.writestr(base+f"AppIcon60x60@{scale}x.png",icon)
    dest.writestr(base+"LICENSE.txt",(root.parent/"LICENSE").read_bytes())
    dest.writestr(base+"Steamwire-LICENSE.txt",(root/"Steam/LICENSE.steamwire").read_bytes())
    vorbis = (root/"Sources/Engine/Vendor/stb_vorbis.c").read_text()
    dest.writestr(base+"Vorbis-LICENSE.txt",vorbis[vorbis.rindex("ALTERNATIVE A"):])
with zipfile.ZipFile(out) as ipa:
    assert ipa.testzip() is None
    assert not any(n.lower().endswith((".hfa",".ctd",".chs",".hw",".mzp",".cbg",".whs",".exe")) for n in ipa.namelist())
    data = ipa.read(base+"Mahoyo")
    magic,cpu,_,kind,count = struct.unpack_from("<5I",data)
    p = 32
    platform = cryptid = None
    for _ in range(count):
        cmd,size = struct.unpack_from("<II",data,p)
        if cmd == 0x32: platform = struct.unpack_from("<I",data,p+8)[0]
        if cmd == 0x2c: cryptid = struct.unpack_from("<I",data,p+16)[0]
        p += size
    assert (magic,cpu,kind,platform,cryptid) == (0xfeedfacf,0x100000c,2,2,0)
    print(out, out.stat().st_size, "bytes, arm64 iPhoneOS, cryptid=0, version",
          info["CFBundleShortVersionString"], "build", info["CFBundleVersion"])
