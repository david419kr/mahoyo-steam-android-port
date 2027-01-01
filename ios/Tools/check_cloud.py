"""Exercise both converters using the local Android port fixtures. Never contacts Steam."""
from pathlib import Path
import subprocess
import ctypes as c
import json
import shutil
import sys
import tempfile
import zipfile

engine=Path(sys.argv[1]).resolve()
samples=Path(sys.argv[2]).resolve()
lib=c.CDLL(str(Path("build/cloud.dll").resolve()))
text=c.c_char_p
def bind(name,args,result=c.c_int):
    f=getattr(lib,"mh_"+name)
    f.restype=result
    f.argtypes=args
    return f
inspect=bind("checkpoint",[text]*5,text)
info=bind("slot_info",[text],text)
export=bind("slot_export",[text]*3+[c.c_int]*4+[c.c_int64,text])
matches=bind("slot_matches",[text,text,c.c_int64])
merge=bind("cloud_progress",[text]*3)
def data(p):return bytes(p)
def compare(result,reference):
    if len(sys.argv)>3:
        subprocess.run(["java","-cp",sys.argv[3],"org.mahoyo.port.ComparePort",str(result),str(reference)],check=True)
def parse(p):
    v=info(data(p))
    assert v,p.name
    return json.loads(v)
with tempfile.TemporaryDirectory(dir="build") as d:
    work=Path(d).resolve()
    for pc in (samples/"pc").glob("*.sud"): parse(pc)
    print("PC slots parsed",len(list((samples/"pc").glob("*.sud"))))
    with zipfile.ZipFile(samples/"phone.zip") as z:
        for slot in (1,2,12):
            local=work/f"slot{slot}.whs"
            local.write_bytes(z.read("saves/"+local.name))
            pc=samples/f"export{slot}.sud"
            a=parse(pc)
            result=inspect(data(engine),data(work),b"ko",b"steamInspect",str(slot).encode())
            assert result,slot
            position=json.loads(result)
            assert position['modulePc']==a['pc'] and position['textId']==a['text']
            output=work/"output.sud"
            payload=pc.read_bytes()[512:512+248*140*3]
            assert export(data(local),data(output),a['module'].encode(),a['pc'],a['text'],a['section'],a['page'],a['millis'],payload),slot
            assert parse(output)==a
            assert matches(data(local),data(pc),a['millis'])
            assert matches(data(local),data(output),a['millis'])
            # Header, thumbnail and timestamp must match the Android exporter.
            assert output.read_bytes()[:512+248*140*3]==pc.read_bytes()[:512+248*140*3]
            args=f"{a['module']} {a['text']} {a['pc']} replay{slot}.whs{a['context']}"
            replay=inspect(data(engine),data(work),b"ko",b"steamImport",args.encode())
            assert replay,slot
            checkpoint=json.loads(replay)
            for key in ('modulePc','textId','section','page'):
                assert checkpoint[key]==position[key],(slot,key)
            print("slot",slot,"matched Android export, replay and PC VM")
            compare(output,pc)
            bad=bytearray(output.read_bytes());bad[512+248*140*3+48]^=1
            output.write_bytes(bad)
            assert not info(data(output))
    for name in ["shared.whp","seen-images.whp"]:shutil.copyfile(samples/"common"/name,work/name)
    out=work/"out";out.mkdir()
    assert merge(data(samples/"Witch.gdb"),data(work),data(out))
    changed=out/"Witch.gdb"
    if changed.exists():
        compare(changed,samples/"common"/"merged.bin")
        second=work/"again";second.mkdir()
        assert merge(data(changed),data(work),data(second))
        assert not (second/"Witch.gdb").exists()
    print("Common unlock merge and repeat passed")
