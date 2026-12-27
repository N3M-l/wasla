#!/usr/bin/env python3
"""مرآة منطق المرحلة 07 من وَصلة — تُشغَّل محليًا فعلًا.

تعيد تنفيذ منطق الفرز النقي بـ Python (قرار أوتو، حدة/اهتزاز،
درجة جودة، dHash وتشابه، دفعات وأفضل لقطة، قص ذكي، عيون)
ثم تطبقه على المعاينات المدمجة الحقيقية المستخرجة من ملفات
CR2 العشرة في ~/workspace/wasla-testdata/raw/ بنفس قاعدة
EmbeddedPreviewExtractor (SOF0/1/2 فقط، 8-بت، 3 مكوّنات،
الترتيب بالمساحة لا الحجم — أضخم مقطع هو RAW الخام SOF3).
Vision (أشخاص/وجوه/تقسيم قناع) لا يعمل على لينكس، فلا يُدّعى
هنا؛ يُفحص منطق الإحصاءات والقرار على بكسلات حقيقية.

الاستخدام: python3 mirror_phase07.py [مجلد_raw_بديل]
"""
import io
import math
import sys
from datetime import datetime, timedelta
from pathlib import Path

from PIL import Image

RESULTS = []


def check(name, condition, detail=""):
    ok = bool(condition)
    RESULTS.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}"
          + (f"  ({detail})" if detail else ""))
    return ok


def clamp(v, lo, hi):
    return min(hi, max(lo, v))


# ---------------------------------------------------------- منطق نقي
def sharpness_score(raw):
    return clamp(math.log10(raw * 1000 + 1) / 2.2, 0, 1) if raw > 0 else 0


def blur_confidence(stats, iso):
    score = sharpness_score(stats["sharpness"])
    if iso and iso > 1600:
        score -= min(0.18, (iso - 1600) / 4800 * 0.18)
    if stats["median"] < 0.06:
        return 0.4
    return clamp((0.42 - score) / 0.42, 0, 0.95)


def auto_decision(stats, iso, horizon=0):
    edit, findings = {}, []
    median = max(stats["median"], 0.01)
    edit["exposure"] = clamp(math.log2(0.42 / median) * 0.75, -1.4, 1.4)
    if stats["median"] < 0.22:
        findings.append("dark")
    elif stats["median"] > 0.62:
        findings.append("bright")
    if stats["highlight_clip"] > 0.02:
        edit["highlights"] = -clamp(stats["highlight_clip"] * 900, 15, 70)
        findings.append("clipped_highlights")
    else:
        edit["highlights"] = -12
    if stats["shadow_clip"] > 0.08:
        edit["shadows"] = clamp(stats["shadow_clip"] * 260, 15, 60)
        findings.append("clipped_shadows")
    else:
        edit["shadows"] = 28 if stats["median"] < 0.35 else 10
    dyn = max(0, stats["p95"] - stats["p5"])
    if dyn < 0.45:
        edit["contrast"] = clamp((0.45 - dyn) * 90, 8, 35)
        findings.append("low_contrast")
    else:
        edit["contrast"] = 10
    g = max(stats["g"], 0.01)
    warm = (stats["r"] - stats["b"]) / g
    edit["temperature"] = clamp(-warm * 1100, -800, 800)
    if abs(warm) > 0.28:
        findings.append("warm_cast" if warm > 0 else "cool_cast")
    green = (stats["g"] - (stats["r"] + stats["b"]) / 2) / g
    edit["tint"] = clamp(green * 80, -35, 35)
    edit["vibrance"] = 24 if stats["saturation"] < 0.22 else (
        14 if stats["saturation"] < 0.35 else 5)
    sharp = sharpness_score(stats["sharpness"])
    edit["clarity"] = clamp(6 + sharp * 16, 6, 22)
    edit["sharpness"] = clamp(18 + sharp * 42, 18, 60)
    if blur_confidence(stats, iso) >= 0.55:
        findings.append("blurry")
    edit["straighten"] = clamp(-horizon, -8, 8) if abs(horizon) <= 8 else 0
    conf = 0.85 - min(0.25, stats["highlight_clip"] * 1.5) \
        - min(0.2, stats["shadow_clip"])
    if stats["median"] < 0.08 or stats["median"] > 0.85:
        conf -= 0.15
    return edit, clamp(conf, 0.3, 0.95), findings


def quality_score(stats, closed_eye=None, person_area=0):
    score = sharpness_score(stats["sharpness"]) * 42
    score += (1 - min(1, abs(stats["median"] - 0.42) / 0.42)) * 24
    score += (1 - min(1, stats["highlight_clip"] * 6)) * 10
    score += (1 - min(1, stats["shadow_clip"] * 3)) * 8
    score += clamp(max(0, stats["p95"] - stats["p5"]) / 0.8, 0, 1) * 8
    score += clamp(person_area / 0.25, 0, 1) * 8
    if closed_eye and closed_eye > 0.6:
        score -= (closed_eye - 0.6) * 22
    return clamp(score, 0, 100)


def dhash(rows):
    if len(rows) != 8 or any(len(r) != 9 for r in rows):
        return 0
    h = bit = 0
    for row in rows:
        for x in range(8):
            if row[x] > row[x + 1]:
                h |= 1 << bit
            bit += 1
    return h


def hamming(a, b):
    return bin(a ^ b).count("1")


def similarity_groups(items, threshold=7):
    remaining = [i for i in items if i["hash"] != 0]
    groups = []
    while remaining:
        first = remaining.pop(0)
        group, idx = [first], 0
        while idx < len(remaining):
            cand = remaining[idx]
            if any(hamming(g["hash"], cand["hash"]) <= threshold
                   for g in group):
                group.append(cand)
                remaining.pop(idx)
            else:
                idx += 1
        if len(group) > 1:
            groups.append(group)
    return groups


def burst_groups(items, max_gap=1.6):
    dated = sorted((i for i in items if i["date"]),
                   key=lambda i: i["date"])
    groups, current = [], []
    for entry in dated:
        if current and (entry["date"] - current[-1]["date"]
                        ).total_seconds() > max_gap:
            if len(current) > 1:
                groups.append(current)
            current = []
        current.append(entry)
    if len(current) > 1:
        groups.append(current)
    return groups


def smart_crop(subjects, aspect, image_aspect, padding=0.12):
    if not subjects or aspect <= 0 or image_aspect <= 0:
        return None
    min_x = min(s[0] for s in subjects)
    min_y = min(s[1] for s in subjects)
    max_x = max(s[0] + s[2] for s in subjects)
    max_y = max(s[1] + s[3] for s in subjects)
    pad_x, pad_y = (max_x - min_x) * padding, (max_y - min_y) * padding
    min_x -= pad_x; max_x += pad_x; min_y -= pad_y; max_y += pad_y
    width, height = max_x - min_x, max_y - min_y
    needed_h = width * image_aspect / aspect
    if needed_h > height:
        min_y -= (needed_h - height) / 2
        height = needed_h
    else:
        needed_w = height * aspect / image_aspect
        min_x -= (needed_w - width) / 2
        width = needed_w
    min_x, min_y = max(min_x, 0), max(min_y, 0)
    width, height = min(width, 1 - min_x), min(height, 1 - min_y)
    if width <= 0.05 or height <= 0.05:
        return None
    return (clamp(min_x, 0, 1), clamp(min_y, 0, 1),
            clamp(width, 0.05, 1), clamp(height, 0.05, 1))


def eye_openness(points):
    if len(points) < 4:
        return None
    xs = [p[0] for p in points]; ys = [p[1] for p in points]
    if max(xs) <= min(xs):
        return None
    return (max(ys) - min(ys)) / (max(xs) - min(xs))


def closed_eye_confidence(left, right):
    values = [v for v in (left, right) if v is not None]
    if not values:
        return None
    worst = max(values)
    if worst >= 0.22:
        return 0.05
    if worst <= 0.12:
        return 0.9 if len(values) == 2 else 0.55
    return clamp((0.22 - worst) / 0.1 * 0.6, 0.1, 0.6)


# ------------------------------------------------- معاينة CR2 مدمجة
def extract_preview(data):
    """نفس قاعدة التطبيق: SOF0/1/2، 8-بت، 3 مكوّنات، بالمساحة."""
    candidates, i, n = [], 0, len(data)
    while i + 3 < n:
        if data[i] == 0xFF and data[i + 1] == 0xD8 and data[i + 2] == 0xFF:
            parsed = _parse_jpeg(data, i)
            if parsed:
                end, w, h = parsed
                candidates.append((w * h, i, end, w, h))
                i = end
                continue
        i += 1
    if not candidates:
        return None
    _, start, end, w, h = max(candidates)
    return data[start:end], w, h


def _parse_jpeg(b, start):
    i, width, height, displayable = start + 2, 0, 0, False
    n = len(b)
    while i + 3 < n:
        if b[i] != 0xFF:
            return None
        marker = b[i + 1]
        while marker == 0xFF:
            i += 1
            if i + 1 >= n:
                return None
            marker = b[i + 1]
        if marker == 0xD9:
            return (i + 2, width, height) if displayable else None
        if marker == 0xDA:
            if not displayable:
                return None
            j = i + 2
            while j + 1 < n:
                if b[j] == 0xFF and b[j + 1] == 0xD9:
                    return j + 2, width, height
                j += 2 if (b[j] == 0xFF and b[j + 1] == 0x00) else 1
            return None
        length = (b[i + 2] << 8) | b[i + 3]
        if length < 2 or i + 2 + length > n:
            return None
        if marker in (0xC0, 0xC1, 0xC2):
            precision = b[i + 4]
            height = (b[i + 5] << 8) | b[i + 6]
            width = (b[i + 7] << 8) | b[i + 8]
            displayable = precision == 8 and b[i + 9] == 3
        i += 2 + length
    return None


def image_stats(image):
    small = image.convert("RGB")
    small.thumbnail((256, 256))
    w, h = small.size
    px = list(small.getdata())
    count = len(px)
    hist = [0] * 256
    gray = []
    sr = sg = sb = ssat = 0.0
    for r, g, b in px:
        r, g, b = r / 255, g / 255, b / 255
        sr += r; sg += g; sb += b
        lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        gray.append(lum)
        hist[min(255, int(lum * 255))] += 1
        mx, mn = max(r, g, b), min(r, g, b)
        ssat += (mx - mn) / mx if mx > 0 else 0

    def pct(frac):
        target, seen = int(count * frac), 0
        for bin_ in range(256):
            seen += hist[bin_]
            if seen >= target:
                return bin_ / 255
        return 1.0

    # تباين لابلاسيان
    responses = []
    for y in range(1, h - 1):
        for x in range(1, w - 1):
            i = y * w + x
            responses.append(gray[i - w] + gray[i + w] + gray[i - 1]
                             + gray[i + 1] - 4 * gray[i])
    mean = sum(responses) / len(responses)
    variance = sum(r * r for r in responses) / len(responses) - mean ** 2

    tiny = image.convert("L").resize((9, 8))
    rows = [[tiny.getpixel((x, y)) for x in range(9)] for y in range(8)]
    return {
        "median": pct(0.5), "p5": pct(0.05), "p95": pct(0.95),
        "shadow_clip": sum(hist[:6]) / count,
        "highlight_clip": sum(hist[250:]) / count,
        "r": sr / count, "g": sg / count, "b": sb / count,
        "saturation": ssat / count,
        "sharpness": max(0, variance),
    }, dhash(rows)


# توثيق العيّنة من wasla-testdata/README.md (المصدر مصرّح)
EXPECTED = {
    "AW8I5328.CR2": (250, "2026-11-26 16:10"),
    "AW8I5466.CR2": (400, "2026-11-26 16:14"),
    "AW8I9413.CR2": (3200, "2026-12-09 19:11"),
    "AW8I9423.CR2": (3200, "2026-12-09 19:12"),
    "AW8I0232.CR2": (2500, "2026-10-12 21:23"),
    "AW8I0287.CR2": (6400, "2026-10-12 21:40"),
    "AW8I5810.CR2": (2000, "2026-06-18 03:14"),
    "AW8I5844.CR2": (1600, "2026-06-18 03:16"),
    "~1297.CR2": (2500, "2025-09-19 21:15"),
    "~1309.CR2": (2500, "2025-09-19 21:15"),
}


def test_logic():
    base = {"median": 0.42, "p5": 0.05, "p95": 0.9,
            "shadow_clip": 0.01, "highlight_clip": 0.005,
            "r": 0.42, "g": 0.42, "b": 0.42,
            "saturation": 0.3, "sharpness": 0.004}
    dark = dict(base, median=0.1, p95=0.5, shadow_clip=0.2)
    edit, conf, findings = auto_decision(dark, 3200)
    check("auto: dark raises exposure + flags",
          edit["exposure"] > 0.5 and "dark" in findings
          and "clipped_shadows" in findings, f"ev={edit['exposure']:.2f}")
    bright = dict(base, median=0.8, p5=0.4, highlight_clip=0.08)
    edit, _, findings = auto_decision(bright, 250)
    check("auto: bright clipped lowers exposure/highlights",
          edit["exposure"] < 0 and edit["highlights"] < -15
          and "bright" in findings)
    warm = dict(base, r=0.62, b=0.24)
    edit, _, findings = auto_decision(warm, 400)
    check("auto: warm cast cools within cap",
          -800 <= edit["temperature"] < 0 and "warm_cast" in findings)
    check("auto: straighten cap",
          auto_decision(base, None, 2.5)[0]["straighten"] == -2.5
          and auto_decision(base, None, 20)[0]["straighten"] == 0)
    check("blur: low sharpness flagged, ISO discount",
          blur_confidence(dict(base, sharpness=0.00005), 400) >= 0.55
          and blur_confidence(dict(base, sharpness=0.001), 6400)
          > blur_confidence(dict(base, sharpness=0.001), 400))
    good = quality_score(dict(base, sharpness=0.01), 0.05, 0.3)
    poor = quality_score(dict(base, median=0.1, shadow_clip=0.25,
                              sharpness=0.00005), 0.9, 0)
    check("quality: sharp exposed >> blurry dark",
          good > poor + 25, f"{good:.0f} vs {poor:.0f}")
    desc = [[9 - x for x in range(9)] for _ in range(8)]
    asc = [[x for x in range(9)] for _ in range(8)]
    check("dhash: opposite gradients distance 64",
          hamming(dhash(desc), dhash(asc)) == 64
          and dhash([[1, 2]]) == 0)
    items = [{"name": "a", "hash": dhash(desc)},
             {"name": "a2", "hash": dhash(desc) ^ 0b101},
             {"name": "b", "hash": dhash(asc)},
             {"name": "none", "hash": 0}]
    groups = similarity_groups(items)
    check("similarity: one group a/a2",
          len(groups) == 1
          and {i["name"] for i in groups[0]} == {"a", "a2"})
    t0 = datetime(2026, 1, 1)
    burst = [{"name": "1", "date": t0},
             {"name": "2", "date": t0 + timedelta(seconds=0.4)},
             {"name": "3", "date": t0 + timedelta(seconds=0.9)},
             {"name": "far", "date": t0 + timedelta(seconds=60)},
             {"name": "nodate", "date": None}]
    groups = burst_groups(burst)
    check("burst: gap grouping, nodate excluded",
          len(groups) == 1
          and [i["name"] for i in groups[0]] == ["1", "2", "3"])
    crop = smart_crop([(0.55, 0.15, 0.3, 0.7)], 4 / 5, 1.5)
    check("smart crop: preserves subject in frame",
          crop is not None and crop[0] <= 0.55
          and crop[0] + crop[2] >= 0.85 - 0.001
          and crop[0] + crop[2] <= 1.001
          and smart_crop([], 1, 1.5) is None,
          str(crop))
    open_eye = [(0, 0.5), (0.5, 0.85), (1, 0.5), (0.5, 0.15)]
    closed_eye = [(0, 0.5), (0.5, 0.55), (1, 0.5), (0.5, 0.45)]
    check("eyes: closed both high, wink low",
          closed_eye_confidence(eye_openness(closed_eye),
                                eye_openness(closed_eye)) > 0.8
          and closed_eye_confidence(eye_openness(closed_eye),
                                    eye_openness(open_eye)) < 0.2)


def test_raw(raw_dir):
    print(f"-- RAW حقيقي: {raw_dir} (معاينة مدمجة مستخرجة، "
          "إحصاءات وقرار أوتو على بكسلات فعلية)")
    items = []
    for name, (iso, when) in sorted(EXPECTED.items()):
        path = raw_dir / name
        if not path.exists():
            check(f"raw {name}", False, "missing")
            continue
        extracted = extract_preview(path.read_bytes())
        if not extracted:
            check(f"raw {name}", False, "no embedded preview")
            continue
        jpeg, w, h = extracted
        image = Image.open(io.BytesIO(jpeg))
        image.load()
        stats, phash = image_stats(image)
        edit, conf, findings = auto_decision(stats, iso)
        quality = quality_score(stats)
        blur = blur_confidence(stats, iso)
        items.append({"name": name, "hash": phash,
                      "date": datetime.strptime(when, "%Y-%m-%d %H:%M"),
                      "quality": quality})
        sane = (image.size == (w, h) and w >= 1000
                and 0 <= stats["median"] <= 1
                and -1.4 <= edit["exposure"] <= 1.4
                and 0.3 <= conf <= 0.95 and 0 <= quality <= 100)
        check(f"raw {name}", sane,
              f"{w}x{h} ISO{iso} median={stats['median']:.2f} "
              f"ev={edit['exposure']:+.2f} q={quality:.0f} "
              f"blur={blur:.2f} findings={findings}")
    if len(items) == len(EXPECTED):
        groups = similarity_groups(items)
        print(f"   مجموعات تشابه في العيّنة: "
              f"{[[i['name'] for i in g] for g in groups]}")
        bursts = burst_groups(items)
        print(f"   دفعات (فجوة ≤1.6ث من أوقات README بالدقيقة): "
              f"{[[i['name'] for i in g] for g in bursts]}")
        best = max(items, key=lambda i: i["quality"])
        check("raw: best-quality pick exists",
              best["quality"] > 0,
              f"{best['name']} q={best['quality']:.0f}")
        # صورتا الفلاش بنفس الدقيقة والمشهد تقريبًا: بصمتاهما
        # أقرب لبعضهما من صورة نهارية بعيدة المشهد عادة
        by_name = {i["name"]: i for i in items}
        flash_pair = hamming(by_name["~1297.CR2"]["hash"],
                             by_name["~1309.CR2"]["hash"])
        print(f"   مسافة بصمة زوج الفلاش: {flash_pair}/64")


def main():
    raw_dir = (Path(sys.argv[1]).expanduser() if len(sys.argv) > 1
               else Path(__file__).resolve().parents[2]
               / "wasla-testdata" / "raw")
    test_logic()
    test_raw(raw_dir)
    passed = sum(RESULTS)
    print(f"\n{passed}/{len(RESULTS)} ناجحة")
    sys.exit(0 if passed == len(RESULTS) else 1)


if __name__ == "__main__":
    main()
