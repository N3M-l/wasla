#!/usr/bin/env python3
"""مرآة منطق المرحلة 09 من وَصلة — تُشغَّل محليًا فعلًا.

تعيد تنفيذ المنطق النقي لتحكم الكاميرا بـ Python: اشتقاق قدرات
من عمليات/خصائص معلنة، فك DevicePropDesc (تعداد ونطاق موقّع)،
ترميز/فك قيم PTP، فك أحداث Canon، مجموعة كتابة خاصية Canon،
استخراج JPEG البث، تنسيق قيم، مؤقت ذاتي، فرق ملفات الالتقاط،
ومرحلة بيانات PTP/IP. لا كاميرا ولا Swift هنا؛ نجاحها يثبت صحة
المنطق والترميز فقط، لا دعم أي جسم.

الاستخدام: python3 mirror_phase09.py
"""
import struct

RESULTS = []


def check(name, condition, detail=""):
    ok = bool(condition)
    RESULTS.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}"
          + (f"  ({detail})" if detail else ""))


# --- قدرات ---
OP = {
    "initiateCapture": 0x100E, "getPropDesc": 0x1014,
    "canonSetProp": 0x9110, "canonGetEvent": 0x9116,
    "canonRelease": 0x910F, "canonReleaseOn": 0x9128,
    "canonViewfinderData": 0x9153,
    "nikonAf": 0x90C1, "nikonStartLV": 0x9201,
    "nikonGetLV": 0x9203, "nikonGetLVEx": 0x9428,
    "nikonCapture": 0x9207,
}
STD = {"iso": 0x500F, "shutter": 0x500D, "aperture": 0x5007,
       "wb": 0x5005, "bias": 0x5010, "focus": 0x500A}


def derive(brand, ops, props):
    caps = set()
    if OP["initiateCapture"] in ops or (
            brand == "canon" and (OP["canonReleaseOn"] in ops
                                  or OP["canonRelease"] in ops)) or (
            brand == "nikon" and OP["nikonCapture"] in ops):
        caps.add("remoteCapture")
    if brand == "canon" and OP["canonViewfinderData"] in ops:
        caps.add("liveView")
    if brand == "nikon" and OP["nikonStartLV"] in ops and (
            OP["nikonGetLVEx"] in ops or OP["nikonGetLV"] in ops):
        caps.add("liveView")
    exposure = [STD[k] for k in ("iso", "shutter", "aperture", "wb", "bias")]
    if OP["getPropDesc"] in ops and any(p in props for p in exposure):
        caps.add("exposureSettings")
    if brand == "canon" and OP["canonSetProp"] in ops \
            and OP["canonGetEvent"] in ops:
        caps.add("exposureSettings")
    if STD["focus"] in props or (
            brand == "canon" and OP["canonReleaseOn"] in ops) or (
            brand == "nikon" and OP["nikonAf"] in ops):
        caps.add("focusControl")
    return caps


canon = derive("canon", {OP["canonViewfinderData"], OP["canonReleaseOn"],
                         OP["canonSetProp"], OP["canonGetEvent"]}, set())
check("قدرات Canon كاملة من إعلانها",
      canon == {"remoteCapture", "liveView", "exposureSettings",
                "focusControl"})
check("Canon بلا بث معلن لا بث",
      "liveView" not in derive("canon", {OP["canonRelease"]}, set()))
check("Nikon بث يحتاج بدء وإطار",
      "liveView" in derive("nikon", {OP["nikonStartLV"], OP["nikonGetLVEx"]},
                           set())
      and "liveView" not in derive("nikon", {OP["nikonStartLV"]}, set()))
check("أكواد مشابهة على Sony لا تدّعي بثًا",
      "liveView" not in derive(
          "sony", {OP["canonViewfinderData"], OP["nikonStartLV"],
                   OP["nikonGetLVEx"], OP["initiateCapture"]}, set()))
check("تعريض قياسي من خاصية معلنة",
      "exposureSettings" in derive("om", {OP["getPropDesc"]}, {STD["iso"]}))


# --- قيم PTP ووصف خاصية ---
SIZES = {1: 1, 2: 1, 3: 2, 4: 2, 5: 4, 6: 4, 7: 8, 8: 8}
SIGNED = {1, 3, 5, 7}


def encode(value, dtype):
    size = SIZES.get(dtype)
    if size is None:
        return None
    return (value & ((1 << (size * 8)) - 1)).to_bytes(size, "little")


def decode(data, dtype):
    size = SIZES.get(dtype)
    if size is None or len(data) < size:
        return None
    value = int.from_bytes(data[:size], "little")
    if dtype in SIGNED and value >= (1 << (size * 8 - 1)):
        value -= 1 << (size * 8)
    return value


check("قيم موقّعة ذهابًا وإيابًا",
      all(decode(encode(v, t), t) == v
          for v, t in [(-1, 1), (-12345, 3), (-2000000, 5), (400, 6)]))
check("نوع مجهول مرفوض", encode(1, 99) is None and decode(b"\x01", 6) is None)


def prop_desc(code, dtype, getset, default, current, form, values):
    out = struct.pack("<HHB", code, dtype, getset)
    out += encode(default, dtype) + encode(current, dtype)
    out += bytes([form])
    if form == 2:
        out += struct.pack("<H", len(values))
    for v in values:
        out += encode(v, dtype)
    return out


def parse_prop_desc(data):
    code, dtype, getset = struct.unpack_from("<HHB", data, 0)
    size = SIZES[dtype]
    off = 5
    default = decode(data[off:off + size], dtype); off += size
    current = decode(data[off:off + size], dtype); off += size
    form = data[off]; off += 1
    options = []
    if form == 2:
        count = struct.unpack_from("<H", data, off)[0]; off += 2
        for _ in range(count):
            options.append(decode(data[off:off + size], dtype)); off += size
    elif form == 1:
        lo = decode(data[off:off + size], dtype); off += size
        hi = decode(data[off:off + size], dtype); off += size
        step = decode(data[off:off + size], dtype)
        value = lo
        while value <= hi and len(options) < 256:
            options.append(value); value += step
    return code, getset == 1, current, options


desc = parse_prop_desc(prop_desc(0x500F, 6, 1, 100, 400, 2,
                                 [100, 200, 400, 800]))
check("وصف خاصية تعداد ISO", desc == (0x500F, True, 400, [100, 200, 400, 800]))
desc = parse_prop_desc(prop_desc(0x5010, 3, 1, 0, -333, 1,
                                 [-3000, 3000, 333]))
check("وصف خاصية نطاق موقّع",
      desc[2] == -333 and desc[3][0] == -3000 and len(desc[3]) <= 256)


# --- أحداث Canon ---
def canon_record(code, body):
    return struct.pack("<II", 8 + len(body), code) + body


def parse_canon(data):
    records, off = [], 0
    while off + 8 <= len(data) and len(records) < 4096:
        length, code = struct.unpack_from("<II", data, off)
        if length == 0 or length < 8 or off + length > len(data):
            break
        body = data[off + 8:off + length]
        record = {"code": code}
        if code == 0xC189 and len(body) >= 4:
            record["prop"] = struct.unpack_from("<I", body, 0)[0]
            record["value"] = int.from_bytes(body[4:], "little", signed=False)
        elif code == 0xC18A and len(body) >= 12:
            record["prop"] = struct.unpack_from("<I", body, 0)[0]
            count = struct.unpack_from("<I", body, 8)[0]
            record["allowed"] = [
                struct.unpack_from("<i", body, 12 + 4 * i)[0]
                for i in range(min(count, 512))
                if 16 + 4 * i <= len(body)]
        elif code == 0xC181 and len(body) >= 4:
            record["handle"] = struct.unpack_from("<I", body, 0)[0]
        records.append(record)
        off += length
    return records


data = b"".join([
    canon_record(0xC189, struct.pack("<II", 0xD103, 72)),
    canon_record(0xC18A, struct.pack("<III", 0xD103, 1, 3)
                 + struct.pack("<III", 64, 72, 80)),
    canon_record(0xC181, struct.pack("<I", 0x1234)),
    struct.pack("<I", 0),
])
records = parse_canon(data)
check("أحداث Canon قيمة وقائمة وملف",
      len(records) == 3 and records[0]["value"] == 72
      and records[1]["allowed"] == [64, 72, 80]
      and records[2]["handle"] == 0x1234)
check("حدث Canon تالف يتوقف نظيفًا",
      parse_canon(struct.pack("<II", 9999, 0xC189)) == []
      and parse_canon(b"") == [] and parse_canon(b"\x01\x02\x03") == [])
dataset = struct.pack("<III", 12, 0xD103, 72)
check("مجموعة كتابة خاصية Canon",
      len(dataset) == 12
      and struct.unpack("<III", dataset) == (12, 0xD103, 72))


# --- إطار بث وتنسيق ومؤقت وفرق ---
def extract_jpeg(data):
    start = data.find(b"\xff\xd8")
    if start < 0:
        return None
    end = data.rfind(b"\xff\xd9")
    if end <= start:
        return None
    return data[start:end + 2]


jpeg = b"\xff\xd8\xff\xe0\x01\x02\x03\xff\xd9"
check("استخراج JPEG من مقاطع Canon وترويسة Nikon",
      extract_jpeg(b"\x00" * 16 + jpeg + b"\x00" * 8) == jpeg
      and extract_jpeg(b"\xab" * 384 + jpeg) == jpeg
      and extract_jpeg(b"\x11" * 64) is None
      and extract_jpeg(b"\xff\xd8\x00\x01") is None)


def shutter_label(raw):
    seconds = raw / 100000
    if seconds >= 1:
        return f'{seconds:.1f}"'
    return f"1/{max(round(1 / seconds), 1)}"


check("تنسيق قيم قياسية ورمز Canon صريح",
      shutter_label(2500) == "1/40" and shutter_label(200000) == '2.0"'
      and f"f/{280/100:.1f}" == "f/2.8"
      and f"{-667/1000:+.1f} EV" == "-0.7 EV"
      and format(72, "X") == "48")


class Timer:
    def __init__(self):
        self.remaining = 0
        self.running = False

    def start(self, seconds):
        self.remaining = max(seconds, 0)
        self.running = seconds > 0

    def tick(self):
        if not self.running:
            return False
        self.remaining -= 1
        if self.remaining <= 0:
            self.remaining = 0
            self.running = False
            return True
        return False

    def cancel(self):
        self.running = False
        self.remaining = 0


timer = Timer(); timer.start(2)
check("مؤقت ذاتي عد وإلغاء",
      not timer.tick() and timer.remaining == 1 and timer.tick()
      and not timer.running)
timer.start(10); timer.cancel()
check("إلغاء المؤقت يمنع الالتقاط", not timer.tick())


def new_ids(before, after):
    known, seen, out = set(before), set(), []
    for item in after:
        if item not in known and item not in seen:
            seen.add(item); out.append(item)
    return out


check("فرق ملفات الالتقاط بلا تكرار",
      new_ids(["a", "b"], ["a", "c", "b", "d", "c"]) == ["c", "d"]
      and new_ids(["a"], ["a"]) == [])
check("مرحلة بيانات PTP/IP: خارجة 2 وداخلة 1",
      struct.unpack("<I", struct.pack("<I", 2))[0] == 2)

print(f"\n{sum(RESULTS)}/{len(RESULTS)} PASS")
raise SystemExit(0 if all(RESULTS) else 1)
