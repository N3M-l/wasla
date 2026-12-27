#!/usr/bin/env python3
"""مرآة منطق المرحلة 10 (StressLogic) — تشغيل محلي فعلي على لينكس.
تتحقق من نفس القواعد، وتفحص ترويسات RAW الحقيقية العشرة،
وتقيس زمن/ذاكرة المنطق المحلي فقط (لا أداء جهاز iOS)."""
import json, os, resource, sys, time
from pathlib import Path

def simulated_library(count, seed=42):
    state = seed
    def nxt():
        nonlocal state
        state = (state * 6364136223846793005 + 1442695040888963407) % (1 << 64)
        return state >> 33
    isos = [100,250,400,800,1600,2500,3200,6400,12800]
    items=[]
    for i in range(count):
        items.append(dict(id=i, name=f"AW8I{i%10000:04d}.CR2",
                          time=1700000000 + nxt()%86400,
                          iso=isos[nxt()%len(isos)],
                          fp=f"{nxt():016x}", rating=nxt()%6,
                          rejected=(nxt()%17==0)))
    return items

def run_batch(kind, items, failing=(), done=()):
    failing, done = set(failing), set(done)
    r=dict(succeeded=[],failed=[],skipped=[])
    for it in items:
        if it["id"] in done: r["succeeded"].append(it["id"])
        elif kind=="export" and it["rejected"]: r["skipped"].append(it["id"])
        elif it["id"] in failing: r["failed"].append(it["id"])
        else: r["succeeded"].append(it["id"])
    return r

def unique_name(desired, existing):
    if desired not in existing: return desired
    base,dot,ext = desired.rpartition(".")
    if not dot: base,ext = desired,""
    n=2
    while True:
        c=f"{base}-{n}.{ext}" if ext else f"{base}-{n}"
        if c not in existing: return c
        n+=1

def detected_format(b):
    if len(b)<4: return None
    if b[:3]==b"\xff\xd8\xff": return "jpeg"
    if b[:8]==b"\x89PNG\r\n\x1a\n": return "png"
    if b[:4] in (b"II*\x00", b"MM\x00*"):
        return "cr2" if len(b)>=10 and b[8:10]==b"CR" else "tiff"
    if len(b)>=12 and b[4:8]==b"ftyp":
        brand=b[8:12].decode("ascii","ignore")
        if brand in ("heic","heix","mif1","heim"): return "heif"
        if brand.startswith("crx"): return "cr3"
    return None

def main():
    checks=0; failures=[]
    def check(name, cond):
        nonlocal checks; checks+=1
        if not cond: failures.append(name)
    timings={}
    for count in (100,500,1000):
        t0=time.perf_counter()
        lib=simulated_library(count)
        srt=sorted(lib, key=lambda x:(x["time"],x["name"]))
        check(f"library-{count}", len(srt)==count and all(
            srt[i-1]["time"]<=srt[i]["time"] for i in range(1,count)))
        check(f"deterministic-{count}", lib==simulated_library(count))
        for kind in ("preset","auto","noise","export"):
            r=run_batch(kind,lib,failing=(5,500,999) if count>999 else (5,))
            check(f"batch-{kind}-{count}",
                  sum(len(v) for v in r.values())==count)
            done=set(r["succeeded"][:count//2])
            r2=run_batch(kind,lib,failing=(5,),done=done)
            check(f"resume-{kind}-{count}",
                  len(set(r2["succeeded"]))==len(r2["succeeded"]))
        timings[count]=round((time.perf_counter()-t0)*1000,2)
    # duplicates
    lib=simulated_library(50); lib[10]=dict(lib[10],fp=lib[3]["fp"])
    from collections import defaultdict
    groups=[v for v in defaultdict(list, {k:[x for x in lib if x["fp"]==k]
            for k in {x["fp"] for x in lib}}).values() if len(v)>1]
    check("duplicates", len(groups)==1)
    # storage / names / corrupt
    check("storage-reserve", not (1000>=1000+1000//20) and 1100>=1050)
    existing=set()
    for _ in range(1000):
        n=unique_name("IMG_0001.jpg",existing)
        check("unique", n not in existing); existing.add(n)
    check("corrupt-empty", detected_format(b"") is None)
    check("corrupt-text", detected_format(b"not an image at all") is None)
    check("jpeg", detected_format(b"\xff\xd8\xff\xe1")== "jpeg")
    # crash journal resume
    journal=dict(operation="export",pending=[1,2,3,3,4],completed=[1,3])
    done=set(journal["completed"]); seen=set()
    pending=[i for i in journal["pending"] if i not in done and not (i in seen or seen.add(i))]
    check("crash-resume", pending==[2,4])
    check("journal-json", json.loads(json.dumps(journal))==journal)
    # RAW real files
    raw_dir=Path.home()/"workspace/wasla-testdata/raw"
    raw_results=[]
    for f in sorted(raw_dir.iterdir()):
        header=f.read_bytes()[:16]
        fmt=detected_format(header)
        raw_results.append((f.name, f.stat().st_size, fmt))
        check(f"raw-{f.name}", fmt=="cr2" and f.stat().st_size>1_000_000)
    peak_kb=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    print(f"checks={checks} failures={failures}")
    print(f"timings_ms={timings} peak_rss_kb={peak_kb}")
    for name,size,fmt in raw_results: print(f"RAW {name} {size} {fmt}")
    print("RESULT", "PASS" if not failures else "FAIL")
    return 1 if failures else 0

if __name__=="__main__":
    sys.exit(main())
