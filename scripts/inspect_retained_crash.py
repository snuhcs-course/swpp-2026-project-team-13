"""Read existing CI artifacts only. Never extract nested archive paths."""
import io, json, pathlib, re, sys, tarfile, zipfile
printed = 0
candidates = []
def inspect(name, data, depth=0):
    global printed
    lower = name.lower()
    if printed >= 12 or depth > 5:
        return
    if lower.endswith(".zip"):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for item in archive.infolist():
                if not item.is_dir() and item.file_size <= 128 * 1024 * 1024:
                    inspect(name + "!" + item.filename, archive.read(item), depth + 1)
        return
    if lower.endswith((".tar.gz", ".tgz", ".tar")):
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as archive:
            for item in archive:
                if item.isfile() and item.size <= 128 * 1024 * 1024:
                    inspect(name + "!" + item.name, archive.extractfile(item).read(), depth + 1)
        return
    if lower.endswith((".ips", ".crash", ".hang", ".spin")):
        candidates.append(name)
        if b"IPadApp" not in data and "ipadapp" not in lower:
            return
        printed += 1
        print("\n=== CRASH " + name + " ===")
        text = data.decode("utf-8", errors="replace")
        try:
            value, end = json.JSONDecoder().raw_decode(text.lstrip())
            if "threads" not in value:
                value = json.loads(text.lstrip()[end:].lstrip())
            print(json.dumps({k:value.get(k) for k in ["procName","exception","termination","asi","faultingThread"]}, ensure_ascii=False))
            images = value.get("usedImages", [])
            fault = value.get("faultingThread", 0)
            for n in dict.fromkeys([fault, 0]):
                if not isinstance(n, int) or n >= len(value.get("threads", [])):
                    continue
                print("THREAD", n, value["threads"][n].get("name"), value["threads"][n].get("queue"))
                for frame in value["threads"][n].get("frames", [])[:65]:
                    image = images[frame["imageIndex"]].get("name", "?") if isinstance(frame.get("imageIndex"), int) and frame["imageIndex"] < len(images) else "?"
                    print(image, json.dumps(frame,ensure_ascii=False))
        except (ValueError, TypeError, KeyError):
            print(text[:30000])
    elif lower.endswith((".log", ".txt")):
        text = data[:16*1024*1024].decode("utf-8", errors="replace")
        lines = text.splitlines()
        hits = [i for i,line in enumerate(lines) if re.search(r"Assertion failed|Fatal error|Terminating app|uncaught exception|SIGABRT|required condition is false|AVAEInternal", line, re.I)]
        if hits:
            printed += 1
            print("\n=== ASSERTION OUTPUT " + name + " ===")
            for i in hits[:12]:
                print("\n".join(lines[max(0,i-4):i+35])[:16000])
root = pathlib.Path(sys.argv[1])
for file in sorted(root.rglob("*")):
    if file.is_file() and file.stat().st_size <= 128*1024*1024:
        if file.suffix.lower() in {".zip",".tgz",".tar",".gz",".ips",".crash",".hang",".spin",".log",".txt"}:
            try:
                inspect(str(file.relative_to(root)), file.read_bytes())
            except (OSError, ValueError, tarfile.TarError, zipfile.BadZipFile) as e:
                print("Could not inspect", file.name, type(e).__name__)
print("Printed reports:", printed)
print("Crash candidates:", json.dumps(candidates[:80]))
print("Diagnostics top-level:", json.dumps([str(p.relative_to(root)) for p in root.rglob("*") if "diagnostic" in str(p).lower()][:80]))
