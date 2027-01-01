"""Prepare a host reference from the owner's local Steam 1.2 files. No login or network access."""
import argparse
import csv
import hashlib
import io
import json
import shutil
import struct
import subprocess
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]
PROFILE = json.loads((PROJECT.parent / "data/steam12-source-profile.json").read_text())
EXE = "59ba31018c67aa022e78b6e42ab131440bed65f46e1eee645fe159d9b3694482"
TABLES = "archive-catalog.tsv bitmap-recipes.json checkpoint-map.tsv effects-properties.tsv effects-window.tsv effects.tsv gallery-catalog.tsv image-layout.tsv image-origins.tsv mask-map.tsv music-catalog.tsv music-map.tsv native-exact-layouts.tsv native-image-resources.tsv wik-choice-layout.tsv".split()

def menu_resource(path):
    """Read the pinned executable's TEXT/5 resource as data."""
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != EXE:
        raise ValueError("Expected the supported Steam 1.2 WoH.exe")
    def u32(at):
        return struct.unpack_from("<I", raw, at)[0]
    def u16(at):
        return struct.unpack_from("<H", raw, at)[0]
    pe = u32(60)
    sections = pe + 24 + u16(pe + 20)
    def position(address):
        for n in range(u16(pe + 6)):
            section = sections + n * 40
            offset = address - u32(section + 12)
            if 0 <= offset < u32(section + 16):
                return u32(section + 20) + offset
        raise ValueError("Missing resource")
    base = position(u32(pe + 24 + 112 + 16))
    entry = base
    for wanted in ("TEXT", 5, None):
        for i in range(u16(entry + 12) + u16(entry + 14)):
            at = entry + 16 + i * 8
            key = u32(at)
            if key >> 31:
                p = base + (key & 0x7fffffff)
                key = raw[p+2:p+2+2*u16(p)].decode("utf-16-le")
            if wanted is None or key == wanted:
                entry = base + (u32(at + 4) & 0x7fffffff)
                break
        else:
            raise ValueError("Missing menu catalogue")
    start = position(u32(entry))
    return raw[start:start+u32(entry+4)]

def members(stream):
    header = stream.read(16)
    magic, count = struct.unpack("<12sI", header)
    if magic != b"HUNEXGGEFA10" or count > 524288:
        raise ValueError(stream.name)
    start = 16 + count * 128
    length = Path(stream.name).stat().st_size
    for key, offset, size in struct.iter_unpack("<96sII24x", stream.read(count * 128)):
        name = key.split(b"\0")[0].decode("ascii").lower()
        if not name or name in (".", "..") or any(c in name for c in "/\\:\t\n\r") or start + offset + size > length:
            raise ValueError(f"Invalid member in {stream.name}")
        yield name, start + offset, size

def dimensions(f, pos, head):
    if head.startswith(b"CompressedBG_MT"):
        return struct.unpack_from("<II", head, 16)
    if not head.startswith(b"mrgd00"):
        raise ValueError(f"Unknown image at {pos} in {f.name}")
    entries, sector, offset = struct.unpack_from("<HHH", head, 6)
    f.seek(pos + 8 + entries * 8 + sector * 2048 + offset)
    w, h, nx, ny, border = struct.unpack("<HH4xHH3xB", f.read(16))
    return w - 2 * border * (nx - 1), h - 2 * border * (ny - 1)

def stage(source, previous, output, decoder, verify):
    if output.exists():
        raise FileExistsError(f"Choose a new output directory: {output}")
    if output.resolve().is_relative_to(source.resolve()):
        raise ValueError("Output must be outside the installed game")
    catalog = menu_resource(source / "WoH.exe")
    archives = PROFILE["archives"]
    for row in archives:
        path = source / row["name"]
        if path.stat().st_size != row["bytes"]:
            raise ValueError(f"Wrong size for {path}")
        if verify:
            with path.open("rb") as f:
                if hashlib.file_digest(f, "sha256").hexdigest() != row["sha256"]:
                    raise ValueError(f"Wrong digest for {path}")
    recipes = json.loads((previous/"bitmap-recipes.json").read_bytes())
    if recipes["target"] != "1a9bdcf53a9e6ff181c9312d1c9186cf97bee2db873e39f29ad6b81c1b8b540b":
        raise ValueError("Unsupported compatibility tables")
    meta = output / "engine" / "meta"
    meta.mkdir(parents=True)
    for name in TABLES:
        shutil.copyfile(previous / name, meta / name)
    for path in [*previous.glob("color*-rgb.bin"), *previous.glob("window-atlas-*.png")]:
        shutil.copyfile(path, meta / path.name)
    def write(name, lines):
        (meta / name).write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    def unpack(data):
        if data.startswith(b"LenZu"):
            return subprocess.run([decoder], input=data, stdout=subprocess.PIPE, check=True).stdout
        return data
    rows = [r for r in csv.reader(io.StringIO(unpack(catalog).decode("utf-8-sig"))) if r]
    if len(rows) != 380 or any(len(r) != 6 or not r[0].startswith("SYSMES_") for r in rows):
        raise ValueError("Invalid menu table")
    languages = ["ja", "en", "zh-Hans", "zh-Hant", "ko"]
    write("language-messages.tsv", ["WOHMESSAGES1"] + [
        f"{r[0]} {lang} " + '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'
        for r in sorted(rows) for lang, value in zip(languages, r[1:])])
    index, sizes, loops = {}, {}, {}
    for row in archives:
        path = source / row["name"]
        with path.open("rb") as f:
            for name, pos, length in members(f):
                ext = name.rpartition(".")[2]
                sub = {"chs":"scripts", "ctd":"text", "ccit":"fonts"}.get(ext)
                if sub:
                    f.seek(pos)
                    item = meta.parent / sub / (name + (".bin" if ext == "ccit" else ""))
                    item.parent.mkdir(exist_ok=True)
                    item.write_bytes(unpack(f.read(length)))
                elif ext in ("mzp", "cbg", "hw", "mp4"):
                    f.seek(pos)
                    head = f.read(68)
                    if ext == "hw":
                        if head[64:] != b"OggS":
                            raise ValueError(name)
                        loops[name] = struct.unpack_from("<6I", head, 12)
                        pos, length = pos + 64, length - 64
                    elif ext != "mp4":
                        sizes[name] = dimensions(f, pos, head)
                    index[name] = (path.name, pos, length)
        print(path.name, len(index), flush=True)
    geometry, pairs = [], []
    for recipe in recipes["records"]:
        name, base, alias = (recipe[k] for k in ("key", "primary", "alias"))
        if name not in sizes or base not in sizes:
            continue
        if alias:
            geometry.append(f'"{name}" %d %d %d %d' % (*sizes[name], *sizes[base]))
        sizes[name] = sizes[base]
        pairs.append(f"{name} {base} {alias or '-'}")
    authority = "abef1143c161fc1573f7c6478b9f0024cb32a766e72a5da087b54a3a8b9e0f2f"
    write("native-composite-geometry.tsv", [f'WOHCOMPOSITEGEOMETRY1 {recipes["target"]} {authority} {len(geometry)}'] + geometry)
    write("image-dimensions.tsv", ["WOH_IMAGE_DIMENSIONS1"] + [f"{n}\t{w}\t{h}" for n,(w,h) in sizes.items()])
    write("audio-loop-map.tsv", ["#name sampleCount sampleRate channels wrapperLoop loopStart loopEnd"] +
          [n + " " + " ".join(map(str,v)) for n,v in loops.items()])
    write("game-edition.txt", ["WOHEDITION1", "official"])
    write("pairs.tsv", pairs)
    write("media.tsv", [f"{n} {a} {offset} {size}" for n,(a,offset,size) in index.items()])
    (meta.parent / ".steam-ready").write_text('{"schema":1,"buildId":27223256}\n', encoding="utf-8")
    print(f"Prepared {len(index)} media entries. The host checks read the original archives in place.")

if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("steam", type=Path)
    cli.add_argument("meta", type=Path, help="Compatibility metadata directory from your previous installation")
    cli.add_argument("output", type=Path)
    cli.add_argument("--decoder", type=Path, default=PROJECT/"build/lenzu.exe")
    cli.add_argument("--verify", action="store_true", help="Also verify every HFA against the profile SHA-256")
    args = cli.parse_args()
    stage(args.steam, args.meta, args.output, args.decoder.resolve(), args.verify)
