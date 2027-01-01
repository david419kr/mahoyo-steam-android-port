"""Check the actual iOS-side preparation code against independently staged local files."""
import ctypes
import json
from pathlib import Path
import sys
import tempfile

lib=ctypes.CDLL(str(Path(sys.argv[1]).resolve()))
lib.mh_prepare_archive.argtypes=[ctypes.c_char_p,ctypes.c_char_p]
game=Path(sys.argv[2]).resolve()
profile=json.loads((Path(__file__).resolve().parents[2] / "data/steam12-source-profile.json").read_bytes())
archives=[str(Path(sys.argv[4]).parent/r["name"]) for r in profile["archives"]]
ref=game/"engine"
with tempfile.TemporaryDirectory(dir="build") as d:
    engine=Path(d).resolve()/"engine"
    meta=engine/"meta"
    meta.mkdir(parents=True)
    previous, current = Path(sys.argv[3]),Path(sys.argv[4])
    lib.mh_prepare_tables.argtypes=[ctypes.c_char_p]*4
    assert lib.mh_prepare_tables(bytes(previous),bytes(current),bytes(engine),b"Resources/install-rules.txt")==0
    for file in meta.iterdir():
        def content(f):
            if f.suffix==".tsv":
                return [line for line in f.read_bytes().splitlines() if not line.startswith(b"#")]
            return f.read_bytes()
        assert content(file)==content(ref/"meta"/file.name),file.name
    print("Validated",len(list(meta.iterdir())),"compatibility and language files")
    assert lib.mh_prepare_archive("\n".join(archives).encode(),bytes(engine))==1
    for sub in ["scripts","text","fonts"]:
        names={p.name for p in (ref/sub).iterdir()}
        assert names=={p.name for p in (engine/sub).iterdir()}
        for name in names:
            assert (ref/sub/name).read_bytes()==(engine/sub/name).read_bytes(),name
        print(sub,len(names),"identical")
    for name in ["game-edition.txt","image-dimensions.tsv","media.tsv","audio-loop-map.tsv","native-composite-geometry.tsv"]:
        def normalized(p):
            return sorted(line.split() for line in p.read_bytes().splitlines() if not line.startswith(b"#"))
        assert normalized(meta/name)==normalized(ref/"meta"/name),name
        print(name,"matched")
