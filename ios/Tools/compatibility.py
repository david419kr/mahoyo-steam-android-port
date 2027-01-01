"""Compile numeric playback rules from the developer's existing port metadata.
Only control IDs and archive dispatch mappings go into the private build.
Graphics, scripts, dialogue, sounds and localized labels are not inputs to the IPA.
"""
from pathlib import Path
import shlex

def compile_rules(meta:Path):
    loops={}
    for line in (meta/"effects.tsv").read_text().splitlines()[1:]:
        row=line.split()
        if int(row[10]):
            loops[int(row[0])]=int(row[10])
    records=[f"L {k} {v}" for k,v in loops.items()]
    for line in (meta/"gallery-catalog.tsv").read_text().splitlines():
        if line.startswith("V "):
            v=line.split()
            if v[-1]!="-":
                records.append(f"G {v[1]} {v[2]} {v[-1]}")
    for line in (meta/"archive-catalog.tsv").read_text(encoding="utf-8").splitlines():
        if line.startswith("E "):
            v=shlex.split(line)
            if len(v)!=12:
                raise ValueError("Archive row")
            # Leave out the translated chapter title. The device loads it from the owner's menu resource.
            records.append("A "+" ".join(v[1:6]+v[7:]))
    if sum(r.startswith("A ") for r in records)!=73:
        raise ValueError("Expected 73 archive branches")
    return ("\n".join(records)+"\n").encode("ascii")

if __name__=="__main__":
    import sys
    Path(sys.argv[2]).write_bytes(compile_rules(Path(sys.argv[1])))
