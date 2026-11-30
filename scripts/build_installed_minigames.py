"""Build a small, versioned dependency closure for the fixed minigame stages.

Published question files and the original catalogs are never rewritten. The
installed Rhythm subset has its own server-known version for play receipts.
"""
import copy
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "frontend/IPadApp/IPadApp/Resources"
CONTENT = ROOT / "backend/content"
INDEX = "installed-minigames-v1.json"


def read(name):
    return json.loads((RES / name).read_text(encoding="utf-8"))


def encoded(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"))+"\n").encode("utf-8")


def build():
    course = read("drill-stage-sets-v3.json")
    memory_ids = {q["catalog_id"] for s in course["stages"] if s["game"] == "memoryRun" for q in s["questions"]}
    rhythm_ids = {q["catalog_id"] for s in course["stages"] if s["game"] == "rhythmPuzzle" for q in s["questions"]}
    memory = copy.deepcopy(read("memory-run-v3.json"))
    memory["excerpts"] = [e for e in memory["excerpts"] if e["id"] in memory_ids]
    if {e["id"] for e in memory["excerpts"]} != memory_ids:
        raise ValueError("Missing fixed Memory excerpt")
    source_ids = {e["sourceId"] for e in memory["excerpts"]}
    memory["sources"] = [s for s in memory["sources"] if s["id"] in source_ids]
    memory_bytes = encoded(memory)
    groove = copy.deepcopy(read("memory-groove-v2.json"))
    groove["catalogSha256"] = hashlib.sha256(memory_bytes).hexdigest()
    groove["excludedExcerptIds"] = [i for i in groove["excludedExcerptIds"] if i in memory_ids]
    rhythm = copy.deepcopy(read("rhythm-puzzle-v4.json"))
    rhythm["version"] = "rhythm-puzzle-installed-v1"
    rhythm["rounds"] = [r for r in rhythm["rounds"] if r["id"] in rhythm_ids]
    if {r["id"] for r in rhythm["rounds"]} != rhythm_ids:
        raise ValueError("Missing fixed Rhythm round")
    tile_ids = {p["tile_id"] for r in rhythm["rounds"] for p in r["solution"]}
    tile_ids.update(t for r in rhythm["rounds"] for t in r["choices"])
    rhythm["tiles"] = [t for t in rhythm["tiles"] if t["id"] in tile_ids]
    rhythm["exceptions"] = []
    rhythm_bytes = encoded(rhythm)
    engraving = copy.deepcopy(read("rhythm-engraving-v4.json"))
    engraving["catalog_sha256"] = hashlib.sha256(rhythm_bytes).hexdigest()
    engraving["tiles"] = {k:v for k,v in engraving["tiles"].items() if k in tile_ids}
    files = {
        "drill-stage-sets-v3.json": ("installed-drill-course-v1.json", (RES / "drill-stage-sets-v3.json").read_bytes()),
        "memory-run-v3.json": ("installed-memory-run-v1.json", memory_bytes),
        "memory-groove-v2.json": ("installed-memory-policy-v1.json", encoded(groove)),
        "rhythm-puzzle-v4.json": ("rhythm-puzzle-installed-v1.json", rhythm_bytes),
        "rhythm-engraving-v4.json": ("installed-rhythm-engraving-v1.json", encoded(engraving)),
    }
    for source in memory["sources"]:
        data = (RES / source["file"]).read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        if digest != source["sha256"]:
            raise ValueError("Memory source hash mismatch")
        files[source["file"]] = ("installed-source-"+digest+".xml", data)
    # Validate every immutable destination before writing anything, including the
    # app copy. A changed curriculum must publish a new pack/catalog version.
    published = CONTENT / "rhythm-puzzle-installed-v1.json"
    outputs = {RES / name:data for name,data in files.values()}
    outputs[published] = rhythm_bytes
    index = {"version":1,"course_version":course["version"],"assets":{}}
    for logical,(name,data) in sorted(files.items()):
        if Path(name).name != name:
            raise ValueError("Pack files must be basenames")
        index["assets"][logical] = {"file":name,"sha256":hashlib.sha256(data).hexdigest(),"size_bytes":len(data)}
    outputs[RES / INDEX] = encoded(index)
    for path,data in outputs.items():
        if path.exists() and path.read_bytes() != data:
            raise ValueError(f"Installed assets are immutable; publish a new version: {path.name}")
    for path,data in outputs.items():
        if not path.exists():
            path.write_bytes(data)
    manifest_path = CONTENT / "client-content-manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    digest = hashlib.sha256(rhythm_bytes).hexdigest()
    entry = {"sha256":digest,"size_bytes":len(rhythm_bytes),"content_type":"application/json"}
    manifest["assets"][published.name] = entry
    manifest["files"][digest] = {"path":published.name,**entry}
    manifest_path.write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(json.dumps({"files":len(files),"bytes":sum(len(data) for _,data in files.values()),
        "memory_excerpts":len(memory_ids),"memory_sources":len(source_ids),"rhythm_rounds":len(rhythm_ids),"tiles":len(tile_ids)}))
    return index


if __name__ == "__main__":
    build()
