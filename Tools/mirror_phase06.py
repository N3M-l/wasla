#!/usr/bin/env python3
"""مرآة منطق المرحلة 06 من وَصلة — تُشغَّل محليًا فعلًا.

تعيد تنفيذ منطق المحرر الجديد بـ Python للتحقق منه دون Xcode:
استيفاء نقاط المنحنى، قص النسب وهندسته، تحويل HSL/التدرج،
تحليل XMP نموذجي (crs:)، قصّ قيم البريست وجولته، ونسخ مجموعات
التعديل. ثم تتحقق من ملفات RAW الحقيقية العشرة في
~/workspace/wasla-testdata/raw/: ترويسة CR2 والحجم، وEXIF
(الموديل وISO) مقروءًا مباشرة من TIFF IFD داخل كل ملف،
ومقارنًا بجدول ~/workspace/wasla-testdata/README.md (المصدر مصرّح).

الاستخدام: python3 mirror_phase06.py [مجلد_raw_بديل]
تطبع PASS/FAIL لكل فحص وتخرج برمز غير صفري عند أي فشل.
"""

import colorsys
import copy
import json
import math
import re
import struct
import sys
from pathlib import Path

RESULTS = []


def check(name, condition, detail=""):
    ok = bool(condition)
    RESULTS.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}" + (f"  ({detail})" if detail else ""))
    return ok


def approx(a, b, tol=1e-6):
    return abs(a - b) <= tol


# ---------------------------------------------------------------- منحنى

def curve_value(points, x):
    """استيفاء خطي بين نقاط منحنى (x,y) في 0...1؛ فارغ = هوية."""
    if not points:
        return min(1.0, max(0.0, x))
    pts = sorted((min(1.0, max(0.0, px)), min(1.0, max(0.0, py)))
                 for px, py in points)
    x = min(1.0, max(0.0, x))
    if x <= pts[0][0]:
        return pts[0][1]
    if x >= pts[-1][0]:
        return pts[-1][1]
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        if x0 <= x <= x1:
            if x1 == x0:
                return y1
            t = (x - x0) / (x1 - x0)
            return y0 + t * (y1 - y0)
    return pts[-1][1]


def test_curve():
    identity = [(0.0, 0.0), (1.0, 1.0)]
    check("curve: identity endpoints/midpoint",
          approx(curve_value(identity, 0), 0)
          and approx(curve_value(identity, 0.37), 0.37)
          and approx(curve_value(identity, 1), 1))
    check("curve: empty points = identity",
          approx(curve_value([], 0.42), 0.42))
    s_curve = [(0.0, 0.0), (0.25, 0.15), (0.5, 0.5), (0.75, 0.85), (1.0, 1.0)]
    check("curve: S-curve darkens shadows, lifts highlights",
          curve_value(s_curve, 0.25) < 0.25
          and curve_value(s_curve, 0.75) > 0.75
          and approx(curve_value(s_curve, 0.5), 0.5))
    samples = [curve_value(s_curve, i / 20) for i in range(21)]
    check("curve: monotonic non-decreasing",
          all(b >= a for a, b in zip(samples, samples[1:])))
    check("curve: interpolation between points",
          approx(curve_value([(0.0, 0.0), (0.5, 0.8), (1.0, 1.0)], 0.25), 0.4))
    check("curve: input clamped outside 0...1",
          approx(curve_value(s_curve, -0.5), 0.0)
          and approx(curve_value(s_curve, 1.5), 1.0))


# ---------------------------------------------------------------- قص

def crop_rect_for_aspect(aspect, size):
    """أكبر مستطيل بنسبة aspect (عرض/ارتفاع) متمركز داخل size."""
    w, h = size
    if w / h > aspect:
        cw, ch = h * aspect, h
    else:
        cw, ch = w, w / aspect
    return ((w - cw) / 2, (h - ch) / 2, cw, ch)


def clamp_rect(rect, size):
    x, y, w, h = rect
    w = min(w, size[0])
    h = min(h, size[1])
    x = min(max(x, 0.0), size[0] - w)
    y = min(max(y, 0.0), size[1] - h)
    return (x, y, w, h)


def straighten_inscribed_scale(degrees, aspect):
    """تصغير مستطيل بنسبة aspect ليبقى داخل إطاره بعد تدويره."""
    theta = math.radians(abs(degrees))
    a = max(aspect, 1.0 / aspect)
    return 1.0 / (math.cos(theta) + a * math.sin(theta))


def crop_output_size(crop, image_size):
    w = round(crop["width"] * image_size[0])
    h = round(crop["height"] * image_size[1])
    if crop.get("quarterTurns", 0) % 2 == 1:
        w, h = h, w
    return (w, h)


def test_crop():
    image = (4000, 3000)
    check("crop: square in 4000x3000 centered",
          crop_rect_for_aspect(1.0, image) == (500.0, 0.0, 3000.0, 3000.0),
          str(crop_rect_for_aspect(1.0, image)))
    wide = crop_rect_for_aspect(16 / 9, image)
    check("crop: 16:9 in 4000x3000",
          approx(wide[0], 0) and approx(wide[1], 375)
          and approx(wide[2], 4000) and approx(wide[3], 2250), str(wide))
    check("crop: native aspect = full frame",
          crop_rect_for_aspect(4 / 3, image) == (0.0, 0.0, 4000.0, 3000.0))
    check("crop: clamp oversized rect",
          clamp_rect((-100, -50, 5000, 4000), image) == (0.0, 0.0, 4000, 3000))
    corner = clamp_rect((3900, 2900, 500, 500), image)
    check("crop: clamp corner rect inside",
          corner[0] + corner[2] <= 4000 and corner[1] + corner[3] <= 3000
          and corner[0] >= 0 and corner[1] >= 0, str(corner))
    check("crop: clamp leaves inside rect unchanged",
          clamp_rect((100, 100, 800, 600), image) == (100, 100, 800, 600))
    check("straighten: 0 degrees = scale 1",
          approx(straighten_inscribed_scale(0, 1.5), 1.0))
    small = straighten_inscribed_scale(3, 1.5)
    large = straighten_inscribed_scale(12, 1.5)
    check("straighten: larger angle shrinks more",
          1.0 > small > large > 0.5, f"3deg={small:.4f} 12deg={large:.4f}")
    check("straighten: sign-insensitive",
          approx(straighten_inscribed_scale(-12, 1.5), large))
    half = {"x": 0, "y": 0, "width": 0.5, "height": 0.5, "quarterTurns": 0}
    check("crop: output size half frame",
          crop_output_size(half, image) == (2000, 1500))
    check("crop: quarter turn swaps output size",
          crop_output_size({**half, "quarterTurns": 1}, image) == (1500, 2000)
          and crop_output_size({**half, "quarterTurns": 2}, image) == (2000, 1500))


# ---------------------------------------------------------------- لون

HSL_CHANNELS = {  # مركز كل قناة بالدرجات
    "red": 0, "orange": 30, "yellow": 60, "green": 120,
    "aqua": 180, "blue": 240, "purple": 270, "magenta": 300,
}


def _channel_weight(hue_deg, center_deg):
    dist = abs((hue_deg - center_deg + 180) % 360 - 180)
    return max(0.0, 1.0 - dist / 60.0)


def color_transform(rgb, hsl=None, grading=None):
    """مرآة ColorCubeEngine.transform: HSL قنوات + تدرج ظلال/وسط/إضاءة.

    hsl: {قناة: {hue, saturation, luminance}} بقيم -100...100 (0 محايد).
    grading: {shadows|midtones|highlights: {hue درجات, saturation 0...100}}.
    """
    hsl = hsl or {}
    grading = grading or {}
    r, g, b = rgb
    h, lightness, sat = colorsys.rgb_to_hls(r, g, b)
    hue_deg = h * 360.0
    hue_shift = sat_adj = lum_adj = 0.0
    for channel, center in HSL_CHANNELS.items():
        adj = hsl.get(channel) or {}
        weight = _channel_weight(hue_deg, center)
        hue_shift += adj.get("hue", 0) * weight
        sat_adj += adj.get("saturation", 0) * weight
        lum_adj += adj.get("luminance", 0) * weight
    if hue_shift or sat_adj or lum_adj:
        h = (h + hue_shift / 360.0) % 1.0
        sat = min(1.0, max(0.0, sat * (1.0 + sat_adj / 100.0)))
        lightness = min(1.0, max(0.0, lightness * (1.0 + lum_adj / 200.0)))
        r, g, b = colorsys.hls_to_rgb(h, lightness, sat)

    luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    weights = {
        "shadows": max(0.0, 1.0 - 2.0 * luminance),
        "midtones": 1.0 - abs(2.0 * luminance - 1.0),
        "highlights": max(0.0, 2.0 * luminance - 1.0),
    }
    for zone, weight in weights.items():
        wheel = grading.get(zone) or {}
        strength = wheel.get("saturation", 0) / 100.0 * weight
        if strength:
            tint = colorsys.hls_to_rgb((wheel.get("hue", 0) % 360) / 360.0,
                                        0.5, 1.0)
            r += (tint[0] - 0.5) * strength * 0.5
            g += (tint[1] - 0.5) * strength * 0.5
            b += (tint[2] - 0.5) * strength * 0.5
    return tuple(min(1.0, max(0.0, c)) for c in (r, g, b))


def _spread(rgb):
    return max(rgb) - min(rgb)


def test_color():
    samples = [(0, 0, 0), (1, 1, 1), (0.5, 0.5, 0.5),
               (0.8, 0.3, 0.2), (0.1, 0.6, 0.9)]
    check("color: neutral HSL+grading = identity",
          all(all(approx(o, i, 1e-9) for o, i in zip(color_transform(s), s))
              for s in samples))
    red_pixel = (0.8, 0.3, 0.3)
    boosted = color_transform(red_pixel, hsl={"red": {"saturation": 100}})
    check("color: red saturation raises red pixel saturation",
          _spread(boosted) > _spread(red_pixel) + 0.05,
          f"{_spread(red_pixel):.3f} -> {_spread(boosted):.3f}")
    muted = color_transform(red_pixel, hsl={"red": {"saturation": -100}})
    check("color: red desaturation lowers saturation",
          _spread(muted) < _spread(red_pixel))
    blue_pixel = (0.3, 0.3, 0.8)
    check("color: red channel barely touches blue pixel",
          _spread(color_transform(blue_pixel,
                                  hsl={"red": {"saturation": 100}}))
          < _spread(blue_pixel) + 0.05)
    grading = {"shadows": {"hue": 220, "saturation": 80}}

    def shift(value):
        out = color_transform((value,) * 3, grading=grading)
        return sum(abs(o - value) for o in out)

    dark, light = shift(0.1), shift(0.9)
    check("color: shadow grading tints dark more than light",
          dark > 0.02 and dark > light * 2,
          f"dark={dark:.3f} light={light:.3f}")
    out = color_transform((0.95, 0.1, 0.1),
                          hsl={"red": {"saturation": 100, "hue": 100}},
                          grading=grading)
    check("color: output stays in 0...1",
          all(0.0 <= c <= 1.0 for c in out), str(out))


# ---------------------------------------------------------------- XMP

NEUTRAL_KELVIN = 5500  # حياد الحرارة: XMP مطلق، والوصفة إزاحة عنه


def parse_xmp(data):
    """تحليل XMP نموذجي crs: إلى قيم وصفة؛ فارغ/بلا crs يرمي ValueError."""
    text = data.decode("utf-8", errors="strict") if isinstance(data, bytes) else data
    attrs = dict(re.findall(r'crs:(\w+)="([+-]?[\d.]+)"', text))
    if not attrs:
        raise ValueError("لا إعدادات crs في ملف XMP")
    edit = {}
    if "Exposure2012" in attrs:
        edit["exposure"] = float(attrs["Exposure2012"])
    if "Contrast2012" in attrs:
        edit["contrast"] = float(attrs["Contrast2012"])
    if "Temperature" in attrs:
        edit["temperature"] = float(attrs["Temperature"]) - NEUTRAL_KELVIN
    if "Tint" in attrs:
        edit["tint"] = float(attrs["Tint"])
    return edit


SAMPLE_XMP = """<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
    crs:Exposure2012="+0.70" crs:Contrast2012="+25"
    crs:Temperature="6500" crs:Tint="+10"/>
 </rdf:RDF>
</x:xmpmeta>"""


def test_xmp():
    edit = parse_xmp(SAMPLE_XMP.encode())
    check("xmp: exposure/contrast mapped",
          approx(edit["exposure"], 0.7) and approx(edit["contrast"], 25),
          str(edit))
    check("xmp: absolute temperature -> warm offset",
          approx(edit["temperature"], 1000) and approx(edit["tint"], 10))
    for label, payload in [("empty", b""), ("garbage", "ليس XMP".encode())]:
        try:
            parse_xmp(payload)
            check(f"xmp: {label} input raises", False)
        except ValueError:
            check(f"xmp: {label} input raises", True)


# ------------------------------------------------------- بريست ومجموعات

CLAMP_RANGES = {
    "exposure": (-3, 3), "contrast": (-100, 100), "highlights": (-100, 100),
    "shadows": (-100, 100), "whites": (-100, 100), "blacks": (-100, 100),
    "temperature": (-2000, 2000), "tint": (-100, 100),
    "vibrance": (-100, 100), "saturation": (-100, 100),
    "clarity": (-100, 100), "dehaze": (-100, 100), "texture": (-100, 100),
    "vignette": (-100, 100), "sharpness": (0, 100),
    "noiseReduction": (0, 100), "colorNoiseReduction": (0, 100),
    "noiseDetail": (0, 100), "chromaticAberration": (0, 100),
    "straighten": (-15, 15),
}

EDIT_GROUPS = {
    "light": ["exposure", "contrast", "highlights", "shadows",
              "whites", "blacks"],
    "color": ["temperature", "tint", "vibrance", "saturation",
              "hsl", "grading"],
    "curve": ["curvePoints"],
    "effects": ["clarity", "dehaze", "texture", "vignette"],
    "detail": ["sharpness"],
    "noise": ["noiseReduction", "colorNoiseReduction",
              "noiseDetail", "noiseMode"],
    "crop": ["crop", "straighten"],
    "optics": ["lensCorrection", "chromaticAberration"],
}


def clamp_edit(edit):
    out = copy.deepcopy(edit)
    for key, (low, high) in CLAMP_RANGES.items():
        if key in out:
            out[key] = min(high, max(low, out[key]))
    if "curvePoints" in out:
        out["curvePoints"] = [
            {"x": min(1.0, max(0.0, p["x"])), "y": min(1.0, max(0.0, p["y"]))}
            for p in out["curvePoints"]]
    if "crop" in out:
        for key in ("x", "y", "width", "height"):
            if key in out["crop"]:
                out["crop"][key] = min(1.0, max(0.0, out["crop"][key]))
    return out


def export_preset(name, edit):
    return json.dumps({"name": name, "edit": edit},
                      ensure_ascii=False).encode("utf-8")


def import_preset(data):
    payload = json.loads(data.decode("utf-8"))
    return payload["name"], clamp_edit(payload["edit"])


def applying_groups(groups, source, target):
    out = copy.deepcopy(target)
    for group in groups:
        for key in EDIT_GROUPS[group]:
            if key in source:
                out[key] = copy.deepcopy(source[key])
    return out


def test_preset_and_groups():
    edit = {"exposure": 0.45, "contrast": 20, "texture": 30,
            "hsl": {"orange": {"saturation": 25}},
            "curvePoints": [{"x": 0, "y": 0.05}, {"x": 1, "y": 0.95}],
            "lensCorrection": True}
    name, imported = import_preset(export_preset("ملعب ليلي 06", edit))
    check("preset: export/import round trip",
          name == "ملعب ليلي 06" and imported == edit)

    wild = {"exposure": 99, "contrast": 500, "saturation": -500,
            "sharpness": 999, "noiseReduction": -50, "straighten": 90,
            "texture": 500, "vignette": -500, "chromaticAberration": 500,
            "curvePoints": [{"x": -1, "y": 2}],
            "crop": {"x": 0, "y": 0, "width": 5, "height": -1}}
    clamped = clamp_edit(wild)
    check("preset: clamp clips outliers",
          clamped["exposure"] == 3 and clamped["contrast"] == 100
          and clamped["saturation"] == -100 and clamped["sharpness"] == 100
          and clamped["noiseReduction"] == 0 and clamped["straighten"] == 15
          and abs(clamped["texture"]) <= 100
          and abs(clamped["vignette"]) <= 100
          and clamped["chromaticAberration"] <= 100
          and clamped["curvePoints"] == [{"x": 0.0, "y": 1.0}]
          and clamped["crop"]["width"] == 1
          and clamped["crop"]["height"] == 0, str(clamped))
    sane = {"exposure": 0.5, "contrast": -20}
    check("preset: clamp leaves sane values", clamp_edit(sane) == sane)

    source = {"exposure": 0.8, "contrast": 30, "saturation": 25,
              "temperature": 500, "texture": 45, "vignette": -30,
              "sharpness": 70, "noiseReduction": 60, "noiseMode": "سريع",
              "straighten": 2.5, "crop": {"width": 0.75},
              "curvePoints": [{"x": 0, "y": 0.1}],
              "lensCorrection": True, "chromaticAberration": 65,
              "hsl": {"red": {"saturation": 50}}, "grading": {}}
    target = {"exposure": -0.2, "saturation": -10, "texture": 5,
              "noiseReduction": 10, "crop": {"width": 0.9}}
    light = applying_groups(["light"], source, target)
    check("groups: light only copies light, keeps rest",
          light["exposure"] == 0.8 and light["contrast"] == 30
          and light["saturation"] == -10 and light["texture"] == 5
          and light["crop"] == target["crop"])
    rest = applying_groups(
        ["color", "curve", "effects", "detail", "noise", "crop", "optics"],
        source, target)
    check("groups: color/curve/effects/detail/noise/crop/optics copy",
          rest["saturation"] == 25 and rest["hsl"] == source["hsl"]
          and rest["curvePoints"] == source["curvePoints"]
          and rest["texture"] == 45 and rest["sharpness"] == 70
          and rest["noiseReduction"] == 60 and rest["crop"]["width"] == 0.75
          and rest["lensCorrection"] is True
          and rest["exposure"] == -0.2)
    check("groups: empty = target, all = source",
          applying_groups([], source, target) == target
          and applying_groups(list(EDIT_GROUPS), source, target) == source)


# ---------------------------------------------------------------- RAW

# من جدول wasla-testdata/README.md (EXIF قُرئ هناك من الملفات نفسها):
# الاسم: (الحجم MB عشري، الموديل، ISO)
EXPECTED_RAW = {
    "AW8I5328.CR2": (22.9, "Canon EOS-1D X Mark II", 250),
    "AW8I5466.CR2": (25.4, "Canon EOS-1D X Mark II", 400),
    "AW8I9413.CR2": (25.4, "Canon EOS-1D X Mark II", 3200),
    "AW8I9423.CR2": (25.5, "Canon EOS-1D X Mark II", 3200),
    "AW8I0232.CR2": (27.2, "Canon EOS-1D X Mark II", 2500),
    "AW8I0287.CR2": (26.7, "Canon EOS-1D X Mark II", 6400),
    "AW8I5810.CR2": (24.1, "Canon EOS-1D X Mark II", 2000),
    "AW8I5844.CR2": (24.0, "Canon EOS-1D X Mark II", 1600),
    "~1297.CR2": (37.9, "Canon EOS 5D Mark IV", 2500),
    "~1309.CR2": (37.6, "Canon EOS 5D Mark IV", 2500),
}

TIFF_TYPE_SIZES = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 7: 1, 9: 4, 10: 8}


def _read_ifd(handle, offset, endian):
    handle.seek(offset)
    (count,) = struct.unpack(endian + "H", handle.read(2))
    entries = {}
    for _ in range(count):
        tag, typ, num, value = struct.unpack(endian + "HHI4s", handle.read(12))
        size = TIFF_TYPE_SIZES.get(typ, 1) * num
        if size <= 4:
            raw = value[:size]
        else:
            (pointer,) = struct.unpack(endian + "I", value)
            here = handle.tell()
            handle.seek(pointer)
            raw = handle.read(size)
            handle.seek(here)
        entries[tag] = (typ, num, raw)
    return entries


def _ascii(entry):
    return entry[2].split(b"\x00")[0].decode("ascii", errors="replace").strip()


def _shorts(entry, endian):
    typ, num, raw = entry
    fmt = {3: "H", 4: "I", 9: "i"}.get(typ, "H")
    return list(struct.unpack(endian + fmt * num, raw[:struct.calcsize(fmt) * num]))


def read_cr2_exif(path):
    """ترويسة CR2 + موديل (IFD0 0x0110) + ISO (Exif IFD 0x8827)."""
    with open(path, "rb") as handle:
        header = handle.read(16)
        if header[:4] not in (b"II*\x00", b"MM\x00*"):
            raise ValueError("ترويسة TIFF غير صالحة")
        endian = "<" if header[:2] == b"II" else ">"
        (ifd0_offset,) = struct.unpack(endian + "I", header[4:8])
        is_cr2 = header[8:10] == b"CR"
        ifd0 = _read_ifd(handle, ifd0_offset, endian)
        model = _ascii(ifd0[0x0110]) if 0x0110 in ifd0 else None
        iso = None
        if 0x8769 in ifd0:  # مؤشر Exif IFD
            (exif_offset,) = struct.unpack(endian + "I", ifd0[0x8769][2][:4])
            exif = _read_ifd(handle, exif_offset, endian)
            if 0x8827 in exif:
                iso = _shorts(exif[0x8827], endian)[0]
        return is_cr2, model, iso


def test_raw(raw_dir):
    print(f"-- RAW: {raw_dir} (EXIF من TIFF IFD داخل الملف، "
          f"والمتوقع من wasla-testdata/README.md)")
    files = sorted(p.name for p in raw_dir.glob("*.CR2"))
    check("raw: exactly 10 CR2 files", files == sorted(EXPECTED_RAW),
          f"found={len(files)}")
    for name, (size_mb, model, iso) in sorted(EXPECTED_RAW.items()):
        path = raw_dir / name
        if not path.exists():
            check(f"raw {name}", False, "missing")
            continue
        actual_mb = path.stat().st_size / 1_000_000
        try:
            is_cr2, actual_model, actual_iso = read_cr2_exif(path)
        except Exception as error:  # ملف تالف = فشل صريح لا انهيار
            check(f"raw {name}", False, f"parse error: {error}")
            continue
        check(f"raw {name}",
              is_cr2 and abs(actual_mb - size_mb) <= 0.15
              and actual_model == model and actual_iso == iso,
              f"{actual_mb:.2f}MB {actual_model} ISO{actual_iso}")


def main():
    if len(sys.argv) > 1:
        raw_dir = Path(sys.argv[1]).expanduser()
    else:
        # Tools/ داخل wasla-phase06-work داخل workspace بجانب wasla-testdata
        raw_dir = Path(__file__).resolve().parents[2] / "wasla-testdata" / "raw"
    test_curve()
    test_crop()
    test_color()
    test_xmp()
    test_preset_and_groups()
    test_raw(raw_dir)
    passed = sum(RESULTS)
    print(f"== {passed}/{len(RESULTS)} checks passed ==")
    return 0 if passed == len(RESULTS) else 1


if __name__ == "__main__":
    sys.exit(main())
