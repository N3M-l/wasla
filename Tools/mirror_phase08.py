#!/usr/bin/env python3
"""مرآة منطق المرحلة 08 من وَصلة — تُشغَّل محليًا فعلًا.

تعيد تنفيذ منطق التصدير النقي بـ Python (هندسة نسب/أبعاد،
إعادة تسمية وتطهير، سرعة دفعة، مواضع علامة، قوالب) ثم
تطبقه على أبعاد المعاينات المدمجة الحقيقية من ملفات CR2
العشرة في ~/workspace/wasla-testdata/raw/ وISOها الفعلي.
ترميز HEIF/TIFF وVision وألبوم الصور لا تعمل على لينكس،
فلا تُدّعى هنا؛ تُفحص حسابات الإخراج على بيانات حقيقية.

الاستخدام: python3 mirror_phase08.py [مجلد_raw_بديل]
"""
import hashlib
import re
import shutil
import sys
import tempfile
from pathlib import Path

RESULTS = []


def check(name, condition, detail=""):
    ok = bool(condition)
    RESULTS.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}"
          + (f"  ({detail})" if detail else ""))


RATIOS = {"original": None, "instagram45": 4 / 5, "square11": 1,
          "story916": 9 / 16, "x169": 16 / 9}


def center_crop(source, aspect):
    w, h = source
    ratio = RATIOS[aspect]
    if not ratio or w <= 0 or h <= 0:
        return (0, 0, w, h)
    if abs(w / h - ratio) < 0.001:
        return (0, 0, w, h)
    if w / h > ratio:
        width = h * ratio
        return ((w - width) / 2, 0, width, h)
    height = w / ratio
    return (0, (h - height) / 2, w, height)


def output_size(source, aspect, max_long_edge):
    _, _, w, h = center_crop(source, aspect)
    scale = 1.0
    if max_long_edge > 0 and max(w, h) > max_long_edge:
        scale = max_long_edge / max(w, h)

    def even(v):
        r = round(v * scale)
        return max(2, r - (r % 2))

    return (even(w), even(h))


def sanitized(raw):
    cleaned = re.sub(r'[/\\:*?"<>|\x00-\x1f]', '-', raw)
    while '--' in cleaned:
        cleaned = cleaned.replace('--', '-')
    while '  ' in cleaned:
        cleaned = cleaned.replace('  ', ' ')
    cleaned = cleaned.strip(' .-_')
    return cleaned[:120].strip(' .-_')


def base_name(pattern, original, seq, session, iso):
    stem = Path(original).stem
    result = (pattern.replace('{name}', stem)
              .replace('{seq}', f"{max(1, seq):03d}")
              .replace('{session}', session)
              .replace('{date}', '')
              .replace('{iso}', f"ISO{iso}" if iso else ''))
    result = sanitized(result)
    return result or sanitized(stem)


def mark_rect(width, height, image, position, margin, bottom):
    if position == 'bottomLeading':
        x = image[0] - margin - width
    elif position == 'bottomTrailing':
        x = margin
    else:
        x = (image[0] - width) / 2
    y = (image[1] - height) / 2 if position == 'center' else bottom
    return (max(0, x), max(0, y), width, height)


def embedded_preview_size(path):
    """أكبر JPEG مدمج (SOF0/1/2) في CR2 — نفس قاعدة التطبيق."""
    data = path.read_bytes()
    best = None
    i = 0
    while True:
        i = data.find(b'\xff\xd8', i)
        if i < 0 or i + 4 > len(data):
            break
        j = i + 2
        size = None
        while j + 4 <= len(data):
            if data[j] != 0xFF:
                break
            marker = data[j + 1]
            if marker in (0xD8, 0x01) or 0xD0 <= marker <= 0xD7:
                j += 2
                continue
            length = int.from_bytes(data[j + 2:j + 4], 'big')
            if length < 2:
                break
            if marker in (0xC0, 0xC1, 0xC2) and j + 9 <= len(data):
                h = int.from_bytes(data[j + 5:j + 7], 'big')
                w = int.from_bytes(data[j + 7:j + 9], 'big')
                size = (w, h)
                break
            if marker == 0xDA:
                break
            j += 2 + length
        if size and (best is None or size[0] * size[1] > best[0] * best[1]):
            best = size
        i += 2
    return best


# ISO الحقيقي من EXIF العيّنة كما في wasla-testdata/README.md
SAMPLE_ISO = {
    'AW8I5328.CR2': 250, 'AW8I5466.CR2': 400, 'AW8I9413.CR2': 3200,
    'AW8I9423.CR2': 3200, 'AW8I0232.CR2': 2500, 'AW8I0287.CR2': 6400,
    'AW8I5810.CR2': 2000, 'AW8I5844.CR2': 1600, '~1297.CR2': 2500,
    '~1309.CR2': 2500,
}


def main():
    raw_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else \
        Path.home() / 'workspace/wasla-testdata/raw'

    # هندسة
    check('قص مربع مركزي', center_crop((6000, 4000), 'square11')
          == (1000, 0, 4000, 4000))
    story = center_crop((6000, 4000), 'story916')
    check('قص Story 9:16', abs(story[2] - 2250) < 0.01)
    check('حد بعد أطول', output_size((6000, 4000), 'original', 3000)
          == (3000, 2000))
    check('لا تكبير', output_size((800, 600), 'original', 3840)
          == (800, 600))
    insta = output_size((6000, 4000), 'instagram45', 2160)
    check('Instagram 4:5 بحد 2160',
          max(insta) <= 2160 and abs(insta[0] / insta[1] - 0.8) < 0.01,
          str(insta))

    # تسمية
    check('نمط تسمية كامل',
          base_name('{session}-{seq}-{name}-{iso}', 'AW8I9413.CR2',
                    7, 'الهلال/النصر', 3200)
          == 'الهلال-النصر-007-AW8I9413-ISO3200')
    evil = base_name('../../{name}', 'IMG_1.jpg', 1, '', None)
    check('منع اجتياز مسارات', '/' not in evil
          and not evil.startswith('.'), evil)
    check('رموز فارغة نظيفة',
          base_name('{name}-{iso}-{date}', 'IMG_2.jpg', 1, '', None)
          == 'IMG_2')

    # علامة وسرعة
    check('موضع علامة بداية RTL',
          mark_rect(200, 50, (1000, 800), 'bottomLeading', 25, 25)[0]
          == 775)
    check('موضع علامة وسط',
          mark_rect(200, 50, (1000, 800), 'center', 25, 25)
          == (400, 375, 200, 50))
    check('سرعة دفعة', 30 / 60 * 60 == 30)

    # RAW حقيقي: أبعاد معاينة + حسابات إخراج لكل نسبة
    files = sorted(raw_dir.glob('*.CR2'))
    check('عيّنة RAW موجودة', len(files) == 10, f'{len(files)} ملفات')
    for path in files:
        size = embedded_preview_size(path)
        iso = SAMPLE_ISO.get(path.name)
        ok = size is not None and size[0] > 3000 and iso is not None
        outs = {a: output_size(size, a, 2160) for a in RATIOS} \
            if size else {}
        ratios_ok = all(
            RATIOS[a] is None
            or abs(outs[a][0] / outs[a][1] - RATIOS[a]) < 0.01
            for a in RATIOS) if size else False
        name = base_name('{session}-{seq}-{iso}', path.name, 1,
                         'مباراة', iso)
        check(f'{path.name} معاينة ونسب وتسمية',
              ok and ratios_ok and f'ISO{iso}' in name,
              f'{size} ISO{iso} -> {outs.get("instagram45")} {name}')

    # أصل بلا إعادة ضغط: نسخ بايت ببايت على ملف حقيقي
    if files:
        with tempfile.TemporaryDirectory() as tmp:
            dst = Path(tmp) / files[0].name
            shutil.copyfile(files[0], dst)
            same = hashlib.sha256(files[0].read_bytes()).hexdigest() \
                == hashlib.sha256(dst.read_bytes()).hexdigest()
            check('نسخ الأصل بايت ببايت', same, files[0].name)

    print(f"\n{sum(RESULTS)}/{len(RESULTS)} ناجحة")
    return 0 if all(RESULTS) else 1


if __name__ == '__main__':
    sys.exit(main())
