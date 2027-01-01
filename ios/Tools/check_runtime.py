"""Exercise a private installed engine tree without printing any dialogue."""
import ctypes as c
import json
from pathlib import Path
import sys
import tempfile
import shutil
import struct
import zlib

dll = c.CDLL(str(Path(sys.argv[1]).resolve()))
dll.woh_create_configured.restype = c.c_uint64
dll.woh_create_configured.argtypes = [c.c_char_p]*3
dll.woh_snapshot.restype = dll.woh_command.restype = c.c_char_p
dll.woh_snapshot.argtypes = dll.woh_destroy.argtypes = [c.c_uint64]
dll.woh_command.argtypes = [c.c_uint64, c.c_char_p, c.c_char_p]
dll.mh_validate_save.argtypes = [c.c_char_p]
dll.mh_merge_progress.argtypes = [c.c_char_p, c.c_char_p, c.c_int]
root = Path(sys.argv[2]).resolve()
with tempfile.TemporaryDirectory(dir="build") as temp:
    engine = Path(temp).resolve() / "engine"
    shutil.copytree(root, engine)
    def start(language):
        global handle
        handle = dll.woh_create_configured(bytes(engine), b"official", language.encode())
        return checked(dll.woh_snapshot(handle))
    def checked(raw):
        obj = json.loads(raw)
        if obj.get("error"):
            raise RuntimeError(obj["error"])
        return obj
    def send(cmd, value=""):
        return checked(dll.woh_command(handle, cmd.encode(), str(value).encode()))
    for lang in ["en", "zh-Hans", "zh-Hant", "ja", "ko"]:
        scene = start(lang)
        assert scene["scene"] == "title" and scene["language"] == lang
        layers = {r["id"]: r for r in scene["layers"]}
        assert layers[1]["x"] + layers[1]["w"]/2 == 960
        assert [a["id"] for a in scene["actions"]] == ["continue","start","load","settings","extra","exit"]
        for index, action in enumerate(scene["actions"]):
            item = layers[10+index]
            assert item["x"] + item["w"]/2 == 960
            assert all(item[k] == action[k] for k in ("x","y","w","h"))
            assert item["source"][1] == (2,0,1,3,4,5)[index]*89
        print(lang, "centered title, menu atlas and actions passed")
        if lang != "ko":
            dll.woh_destroy(handle)
    scene = send("action", "start")
    names = set()
    for i in range(2000):
        for r in scene["layers"] + scene["audio"]:
            names.add(r.get("image", r.get("path", "")))
        if scene["canSave"] and scene["text"] and scene["waiting"] == "input":
            break
        if scene["waiting"] == "transitionReady":
            scene = send("transitionReady", scene.get("alphaRulePrepareAck") or scene["transition"]["id"])
        elif scene["movie"]:
            scene = send("movieSkip", scene["movie"]["id"])
        elif scene["nextTickMs"]:
            scene = send("tick", 1000+i*50)
        else:
            scene = send("advance")
    print("First save point", i, scene["module"], scene["waiting"], scene["canSave"], len(names))
    assert scene["canSave"] and scene["text"]
    for number in (12,13,20,21,100,120):
        assert send("save",number)["notice"] == "Saved"
        assert send("load",number)["notice"] == "Loaded"
        assert send("steamInspect",number)["ok"]
    for action in ("save","load"):
        assert send(action,121)["notice"] == "Invalid save slot"
    assert not (engine.parent/"savedata/slot121.whs").exists()
    slot = send("save", 1)
    assert slot["notice"] == "Saved", slot["notice"]
    manual = engine.parent / "savedata/slot1.whs"
    before = manual.read_bytes()
    assert send("quickSave")["notice"] == "Saved"
    assert (manual.parent / "quick.whs").exists() and before == manual.read_bytes()
    assert send("load", 0)["notice"] == "Invalid save slot"
    assert send("quickLoad")["text"][0]["text"] == scene["text"][0]["text"]
    dll.woh_destroy(handle)
    start("ko")
    restored = send("load", 1)
    assert restored["text"][0]["text"] == scene["text"][0]["text"]
    assert restored["module"] == scene["module"]
    print("Save, destroy, reopen, load passed")
    send("pause")
    assert send("save", 2)["notice"] == "Saved"
    send("resume")
    assert send("language", "en")["language"] == "en"
    scene = send("language", "ko")
    assert scene["language"] == "ko"
    catalog = {line.split(" ")[0] for line in (engine/"meta/media.tsv").read_text().splitlines()}
    dialogue = transitions = 0
    for frame in range(4500):
        wait = scene["waiting"]
        for row in scene["layers"] + scene["audio"]:
            member = row.get("image", row.get("path", ""))
            assert not member or member in catalog, member
        if wait == "transitionReady":
            transitions += 1
            scene = send("transitionReady", scene.get("alphaRulePrepareAck") or scene["transition"]["id"])
        elif scene["movie"]:
            scene = send("movieSkip", scene["movie"]["id"])
        elif wait in ("input", "voice"):
            if wait == "input" and not scene["revealing"]:
                dialogue += 1
            if dialogue >= 120:
                break
            scene = send("advance")
        elif scene["nextTickMs"]:
            scene = send("tick", 100000 + frame*100)
        else:
            raise AssertionError(wait)
    assert dialogue == 120 and transitions > 0
    history = send("history")
    rows = history["history"]
    voices = sum(v["available"] for row in rows for v in row["voices"])
    assert rows and voices > 0
    print(dialogue, "dialogues,", transitions, "transitions,", len(rows), "history rows,", voices, "available voices")
    send("pause")
    first = next(i for i,row in enumerate(rows) if i and row["startsGroup"])
    rewind = send("historyRewind", f"{history['historyRevision']} 0 {first}")
    assert rewind["scene"] == "play" and "historyRewindError" not in rewind
    send("resume")
    send("title")
    for kind in ("archive","gallery","music"):
        page = send(kind + "Open")
        assert page["scene"] == kind
        token = page["musicRoom" if kind=="music" else kind]["id"]
        if kind == "archive":
            send("archiveBack", token)
        else:
            send(kind+"Action", f"{token} back")
    print("Language switch, rewind, archive, gallery and music room passed")
    # The same script reached via the Archive dispatcher has a different VM
    # instruction count. A Steam import must rewind from its own start point.
    imported = send("steamImport", "1DOT5_3.chs 1348 20484 hist.whs 8 1 8 1 0")
    assert imported["ok"]
    saves = engine.parent / "savedata"
    shutil.copyfile(saves/"steam-import-hist.whs", saves/"slot3.whs")
    assert send("load",3)["textLine"] == 1349
    for expected in (1348,1347):
        log = send("history")
        send("pause")
        start_row = log["history"][-2]["index"]
        key = f"{log['historyRevision']} {start_row} 1"
        replay = send("historyReplay",key)["historyReplay"]
        assert replay["clips"][0]["row"] == start_row
        assert not send("historyReplayStop",f"{replay['generation']} {replay['id']}")["historyReplay"]
        result = send("historyRewind",key)
        assert result["scene"] == "play" and result["textLine"] == expected, result.get("historyRewindError")
        send("resume")
    print("Steam-imported history playback, stop and successive rewinds passed")
    dll.woh_destroy(handle)
    slots = engine.parent / "savedata"
    assert dll.mh_validate_save(bytes(slots/"slot1.whs"))
    assert not dll.mh_validate_save(bytes(slots/"shared.whp"))
    def progress(path, payload):
        body = bytes(28) + struct.pack("<I", len(payload)) + payload
        path.write_bytes(b"WOHSAVE2" + struct.pack("<II",len(body),zlib.crc32(body)) + body)
    a, b = slots/"test-current", slots/"test-incoming"
    for kind, left, right, expected in [
        (1,b'WOHSEEN1\n"first.mzp"\n', b'WOHSEEN1\n"last.mzp"\n', b'WOHSEEN1\n"first.mzp"\n"last.mzp"\n'),
        (2,b'WOHTROPHY1 2\n1\n4\n', b'WOHTROPHY1 2\n2\n4\n', b'WOHTROPHY1 3\n1\n2\n4\n')]:
        progress(a,left)
        progress(b,right)
        assert dll.mh_merge_progress(bytes(a),bytes(b),kind)
        assert b.read_bytes()[48:] == expected and a.read_bytes()[48:] == left
    def shared(chapter, mask, flag):
        variables = [0] * 27
        variables[8], variables[26] = chapter, mask
        flags = bytearray(322)
        flags[flag] = 1
        return b"WOHSHARED1" + struct.pack("<QII27i",4,27,len(flags),*variables) + flags
    progress(a,shared(5,1,14))
    progress(b,shared(2,2,19))
    assert dll.mh_merge_progress(bytes(a),bytes(b),0)
    merged = b.read_bytes()[48:]
    assert struct.unpack_from("<i",merged,26+8*4)[0]==5
    assert struct.unpack_from("<i",merged,26+26*4)[0]==3
    assert merged[-322+14] == merged[-322+19] == 1
    b.write_bytes(b"broken")
    assert not dll.mh_merge_progress(bytes(a),bytes(b),0)
    print("Slot validation, unlock merges, local chapter preservation and corrupt import rejection passed")
