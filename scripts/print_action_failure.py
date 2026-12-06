import json, pathlib, re, sys
value=json.loads(pathlib.Path(sys.argv[1]).read_text())
seen=set()
pattern=re.compile(r"fatal error|assertion|terminat|crash|sigabrt|abrt|exception|AVAE|AURemote|failed to|AudioUnit|CoreAudio",re.I)
def walk(v):
    if isinstance(v,dict):
        for k,x in v.items():
            if k not in ("buildCommand","commandLine"):
                walk(x)
    elif isinstance(v,list):
        for x in v:walk(x)
    elif isinstance(v,str) and v not in seen:
        seen.add(v)
        lines=v.splitlines()
        if len(v)>500 and ("IPadApp" in v or "Test Case" in v):
            print("\n=== PROCESS START ===\n"+v[:10000])
        hits=[i for i,line in enumerate(lines) if pattern.search(line)]
        for i in hits[:50]:
            print("\n=== RELEVANT EXECUTION RECORD ===")
            print("\n".join(lines[max(0,i-4):i+28])[:16000])
walk(value)
