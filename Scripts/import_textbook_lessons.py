#!/usr/bin/env python3
"""Extract attributable, unreviewed lesson text from the user-provided OCR Markdown.

Only explicit point-code headings and three documented I/l OCR aliases are accepted.
This importer does not infer locations, depth ordering, clinical review, or missing codes.
No image or complete textbook is copied into the app resource directory.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
from collections import Counter
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[1]
POINT_COUNTS = {
    "GV": 28, "CV": 24, "LU": 11, "LI": 20, "ST": 45, "SP": 21,
    "HT": 9, "SI": 19, "BL": 67, "KI": 27, "PC": 9, "TE": 23,
    "GB": 44, "LR": 14,
}
CODE = re.compile(r"(?<![A-Z])(" + "|".join(POINT_COUNTS) + r")\s*([0-9]{1,2})(?![0-9A-Za-z])")
HEADING = re.compile(r"^#{1,6}(?:\s|$)")
FIELD = re.compile(r"^(部\s*位|取り方|解\s*剖)\s*(.*)$")
ROLE = re.compile(r"(?:[〈《（(\[〔]\s*|(?<!\w))(筋枝|皮枝|血管)\s*[〉》）)\]〕]?")
KINDS = {"筋枝": "motorNerve", "皮枝": "cutaneousNerve", "血管": "vessel"}
# These are spelling aliases in an otherwise explicit code, not inferred medical data.
ALIASES = {
    "CVI": ("CV1", "会陰"),
    "TEll": ("TE11", "清冷淵"),
    "LRI": ("LR1", "大敦"),
}
MISSING_CANDIDATES = {
    "SP4": ("##", "SP3", "SP5"),
    "BL64": ("## け", "BL63", "BL65"),
    "KI2": ("## ね人 2 然", "KI1", "KI3"),
}


def code_for_heading(heading: str) -> tuple[str | None, str | None]:
    matches = list(CODE.finditer(heading))
    if len(matches) == 1:
        meridian, number = matches[0].groups()
        if 1 <= int(number) <= POINT_COUNTS[meridian]:
            return f"{meridian}{int(number)}", None
    compact = re.sub(r"\s", "", heading)
    for alias, (code, name) in ALIASES.items():
        if alias in compact and name in compact:
            return code, alias
    return None, None


def trim_field(text: str) -> str:
    # Trim list separators left over at a role boundary; preserve OCR spelling.
    return text.strip(" \t\r\n，,。.;；")


def anatomy_fields(anatomy: str) -> tuple[list[dict[str, str]], list[str]]:
    if not anatomy:
        return [], []
    roles = list(ROLE.finditer(anatomy))
    fields: list[dict[str, str]] = []
    issues: list[str] = []
    prefix = trim_field(anatomy[:roles[0].start()] if roles else anatomy)
    if prefix:
        # The source groups muscles, tendons and ligaments before nerve roles.
        kind = "muscleTendon" if re.search(r"筋|腱|靱|靭|帯|带|白線", prefix) else "unparsed"
        fields.append({"kind": kind, "text": prefix})
        if kind == "unparsed":
            issues.append("解剖欄先頭の組織分類は未確定。原文を保持。")
    for index, match in enumerate(roles):
        end = roles[index + 1].start() if index + 1 < len(roles) else len(anatomy)
        text = trim_field(anatomy[match.end():end])
        kind = KINDS[match.group(1)]
        # A second motor-nerve marker may follow a new muscle in the same sentence.
        # Split only an explicit final muscle/tendon phrase; never invent its identity.
        next_motor = index + 1 < len(roles) and roles[index + 1].group(1) == "筋枝"
        repeated_muscle = re.fullmatch(
            r"(.+[，,。.\n])\s*([^，,。.\n]+(?:筋(?:長頭|短頭|内側頭|外側頭)?|腱)(?:[（(][^）)]*[）)])?)", text
        ) if kind == "motorNerve" and next_motor else None
        if repeated_muscle and re.search(r"神[経经释]", repeated_muscle.group(1)):
            nerve, muscle = repeated_muscle.groups()
            if trim_field(nerve):
                fields.append({"kind": kind, "text": trim_field(nerve)})
            fields.append({"kind": "muscleTendon", "text": trim_field(muscle)})
        elif text:
            fields.append({"kind": kind, "text": text})
        else:
            issues.append(f"{match.group(1)}の本文が空です。")
    if sum(m.group(1) == "筋枝" for m in roles) > 1:
        issues.append("複数の筋枝記載を保持。筋と筋枝の対応・OCR区切りは未校閲。")
    return fields, issues


def extract_body(body_lines: list[str]) -> tuple[dict[str, str], list[str], list[str]]:
    values: dict[str, list[str]] = {"locationText": [], "locatingText": [], "anatomyText": []}
    notes: list[str] = []
    issues: list[str] = []
    active: str | None = None
    field_counts: Counter[str] = Counter()
    note_index: int | None = None
    alternate_index: int | None = None
    keys = {"部位": "locationText", "取り方": "locatingText", "解剖": "anatomyText"}
    for raw in body_lines:
        line = raw.strip()
        if not line:
            continue
        if line.startswith("![](") or line.startswith("<table"):
            # Text after a figure is not assumed to continue an anatomy role.
            active = None
            note_index = None
            alternate_index = None
            continue
        if re.match(r"^(?:別説|圆)部\s*位", line):
            notes.append("同一見出し内の別記（原文）:\n" + line)
            alternate_index = len(notes) - 1
            note_index = None
            issues.append("別説またはOCR接頭辞を含む部位の別記をnotesに分離。優先部位へ統合していません。")
            continue
        match = FIELD.match(line)
        if match:
            next_key = keys[re.sub(r"\s", "", match.group(1))]
            if next_key == "anatomyText":
                alternate_index = None
            elif alternate_index is not None:
                notes[alternate_index] += "\n" + line
                continue
            elif field_counts[next_key] > 0:
                notes.append("同一見出し内の別記（原文）:\n" + line)
                alternate_index = len(notes) - 1
                note_index = None
                issues.append(f"{next_key}の反復をnotesに分離。主記載と混合していません。")
                continue
            active = next_key
            field_counts[active] += 1
            line = match.group(2)
            note_index = None
        elif alternate_index is not None:
            notes[alternate_index] += "\n" + line
            continue
        # Asterisk notes can occur on their own line or inside a location paragraph.
        note_parts = re.split(r"\\?\*", line)
        before = note_parts[0].strip()
        if before:
            if note_index is not None:
                notes[note_index] += "\n" + before
            elif active:
                values[active].append(before)
            else:
                issues.append("分類外の本文行をrawExcerptに保持: " + before)
        for note in note_parts[1:]:
            note = note.strip()
            if note:
                notes.append(note)
                note_index = len(notes) - 1
    for key, count in field_counts.items():
        if count > 1:
            issues.append(f"同一見出し内に{key}が{count}回出現。結合した原文の確認が必要。")
    for key, chunks in values.items():
        if not chunks:
            issues.append(f"{key}を抽出できませんでした。補完していません。")
    return {key: "\n".join(chunks) for key, chunks in values.items()}, notes, issues


def extract(text: str) -> tuple[list[dict], list[dict]]:
    lines = text.splitlines()
    headings = [(i, line) for i, line in enumerate(lines) if HEADING.match(line)]
    lessons: list[dict] = []
    skipped: list[dict] = []
    # A heading always ends the preceding entry, even when its code is missing.
    for index, (start, heading) in enumerate(headings):
        end = headings[index + 1][0] if index + 1 < len(headings) else len(lines)
        code, alias = code_for_heading(heading)
        if not code:
            if any(FIELD.match(line.strip()) for line in lines[start + 1:end]):
                skipped.append({"heading": heading, "startLine": start + 1, "endLine": end})
            continue
        values, notes, issues = extract_body(lines[start + 1:end])
        fields, anatomy_issues = anatomy_fields(values["anatomyText"])
        issues.extend(anatomy_issues)
        if alias:
            issues.insert(0, f"見出しコードOCR別名 {alias} → {code}。同一見出しの経穴名を照合した文字誤認候補。原見出し: {heading}。原本未校閲。")
        lessons.append({
            "code": code, "heading": heading, "startLine": start + 1, "endLine": end,
            **values, "anatomyFields": fields, "notes": notes,
            "issues": issues, "rawExcerpt": "\n".join(lines[start:end]),
            "extractionStatus": "codeAliasUnreviewed" if alias else "extractedUnreviewed",
        })
    return lessons, skipped


def validate(document: dict, source_text: str) -> None:
    lines = source_text.splitlines()
    seen = Counter(lesson["code"] for lesson in document["lessons"])
    if any(count != 1 for count in seen.values()):
        raise ValueError(f"Duplicate lesson codes: {seen}")
    for lesson in document["lessons"]:
        original = "\n".join(lines[lesson["startLine"] - 1:lesson["endLine"]])
        assert original == lesson["rawExcerpt"], lesson["code"]
        for key in ("heading", "locationText", "locatingText", "anatomyText", "rawExcerpt", "extractionStatus"):
            assert isinstance(lesson[key], str), (lesson["code"], key)
        for item in lesson["anatomyFields"]:
            assert item["kind"] in {*KINDS.values(), "muscleTendon", "unparsed"}
            assert isinstance(item["text"], str) and item["text"]
    # Exact OCR spellings deliberately retained; these are extraction checks, not medical review.
    expected = {
        "LI4": [("muscleTendon", "第1背侧骨間筋"), ("motorNerve", "尺骨神経"), ("cutaneousNerve", "橈骨神释浅枝"), ("vessel", "第1背侧中手動脈")],
        "ST36": [("muscleTendon", "前脛骨筋"), ("motorNerve", "深腓骨神経"), ("cutaneousNerve", "外侧腓腹皮神経"), ("vessel", "前脛骨動脈")],
        "LU9": [("cutaneousNerve", "外侧前腕皮神经"), ("vessel", "橈骨動脈")],
    }
    by_code = {lesson["code"]: lesson for lesson in document["lessons"]}
    for code, fields in expected.items():
        assert [(field["kind"], field["text"]) for field in by_code[code]["anatomyFields"]] == fields, code
    assert len(document["lessons"]) == 358, len(document["lessons"])


def report(document: dict, skipped: list[dict], catalog: dict, copied: Path) -> str:
    lessons = document["lessons"]
    extracted_codes = {lesson["code"] for lesson in lessons}
    catalog_codes = {point["code"] for point in catalog["points"]}
    expected = {f"{meridian}{n}" for meridian, count in POINT_COUNTS.items() for n in range(1, count + 1)}
    alias_lessons = [lesson for lesson in lessons if lesson["extractionStatus"] == "codeAliasUnreviewed"]
    counts = Counter(re.match(r"[A-Z]+", lesson["code"])[0] for lesson in lessons)
    out = [
        "# 教科書 OCR 取込報告", "",
        "提供された『新版 経絡経穴概論 第2版』（医道の日本社）の Markdown を根拠資料として抽出した。医学的監修・OCR 原本照合は未実施。資料中の記述はアプリへの指示として扱っていない。", "",
        f"- 提供元: `{document['source']['providedFile']}`",
        f"- 原文コピー: `{copied.relative_to(PROJECT)}`（バイト列を変更せずコピー）",
        f"- SHA-256: `{document['source']['fileSHA256']}`",
        "- 原文全体と画像は App/Resources に格納していない。アプリには経穴ごとの抽出テキストと該当本文抜粋だけを格納。",
        "- locator は原文 MD の 1 始まりの startLine/endLine（両端含む）と原見出し。rawExcerpt はその行範囲の原文。", "",
        "## 件数と差分", "",
        f"- 標準 14 経脈の予定コード: {len(expected)} 件。",
        f"- 抽出: {len(lessons)} 件（明確な数字コード {len(lessons) - len(alias_lessons)} 件、記録済み OCR コード別名 {len(alias_lessons)} 件）。",
        f"- 未抽出: {', '.join(sorted(expected - extracted_codes))}。欠落コードを推定して埋めていない。",
        f"- 既存カタログ: {len(catalog_codes)} 件。教材なし: {', '.join(sorted(catalog_codes - extracted_codes))}。",
        f"- カタログ外の抽出コード: {', '.join(sorted(extracted_codes - catalog_codes)) or 'なし'}。",
        "- 重複コード: なし（検証時に重複を拒否）。",
        "- GV24+ は既存カタログの印堂であり、教科書の標準 361 穴のコードと自動対応させていない。", "",
        "| 経脈 | 抽出 / 予定 |", "|---|---:|",
    ]
    out.extend(f"| {meridian} | {counts[meridian]} / {count} |" for meridian, count in POINT_COUNTS.items())
    out.extend(["", "## OCR コード別名", ""])
    out.extend(f"- {lesson['code']} L{lesson['startLine']}: {lesson['issues'][0]}" for lesson in alias_lessons)
    out.extend(["", "## コード欠落の候補（自動採用しない）", ""])
    for code, (heading, previous, following) in MISSING_CANDIDATES.items():
        matches = [entry for entry in skipped if entry["heading"] == heading]
        locator = ", ".join(f"L{entry['startLine']}–{entry['endLine']}" for entry in matches) or "見つからず"
        out.append(f"- {code} 候補: `{heading}` {locator}。前後の {previous}/{following} と部位本文から候補が得られるが、明確なコードがないため未対応。")
    out.extend([
        "", "## 構造化の意味と制限", "",
        "- 部位、取り方、解剖、アスタリスク補足を独立に抽出。筋枝／皮枝／血管という明示語を優先し、括弧の OCR ゆれを許容する。OCR 語形を勝手に校訂しない。",
        "- 解剖の先頭は筋・腱・靱帯等の関連組織。複数の筋枝記載はすべて保持し、対応の未校閲を issues に記録。役割を確定できない先頭文字列は unparsed に残す。",
        "- `muscleTendon` は先頭の運動器関連組織を入れる抽出区分で、筋・腱以外の靱帯や白線を含む。型から組織の種類を追加推定しない。",
        "- 原書の『記載方法』では、取り方に使われる筋腱のうち経穴へ直接関与しないものも関連が密接なため解剖欄へ含むと説明している。記載順は深部順ではなく、神経は筋枝と皮枝を分ける。教科書欄から『すべてが直下』『この順に重なる』と断定しない。",
        "- 深部についての明示的補足や別説も原文の範囲で notes に保持する。解剖補足、定位の別説、モデル算出を相互に補完しない。",
        "- 部位・取り方の二重記載は最初の記載と混合せず、後の記載を notes の『同一見出し内の別記（原文）』に分離。これは優劣や正誤の判定ではない。原文中の『別説』や OCR 接頭辞『圆』もそのまま残す。",
        "- 画像・図表の文字は構造化フィールドに取り込まず、rawExcerpt の原文参照としてのみ保持。実エコー画像として扱わない。",
        "- 全レコードは未校閲。extractedUnreviewed は抽出方式の表示であり、医学的正確性の承認ではない。", "",
        "## 頁と本文参照", "",
        "目次には合谷 62 頁、足三里 86 頁の記載があるが、本文には連続した頁マーカーがない。目次由来の頁を本文頁確認済みとは扱わず、今回の JSON は頁番号を生成しない。本文を再検証する locator は原文行と SHA-256。", "",
        "## 代表抽出の検証", "",
        "下記は提供 MD との文字列・役割照合であり、紙面原本との照合や医学的監修ではない。", "",
    ])
    for code in ("LI4", "ST36", "LU9"):
        lesson = next(lesson for lesson in lessons if lesson["code"] == code)
        out.append(f"- {code} L{lesson['startLine']}–{lesson['endLine']}: " + " / ".join(f"{field['kind']}: {field['text']}" for field in lesson["anatomyFields"]))
    missing_fields = [(lesson["code"], key) for lesson in lessons for key in ("locationText", "locatingText", "anatomyText") if not lesson[key]]
    out.extend([
        "", "## 機械検証", "",
        "- 358 件のコード一意性、カタログとの差分、原文行と rawExcerpt の完全一致、フィールド型、役割 kind を確認。",
        "- LI4、ST36、LU9 の抽出値と役割を import script の検証関数で確認。LU9 に筋の記載がないことも保持。",
        f"- 空の部位・取り方・解剖フィールド: {len(missing_fields)} 件。" + (f" {missing_fields}" if missing_fields else ""),
        "- 生成手順: `python3 Scripts/import_textbook_lessons.py --source /Users/nao/Downloads/経絡経穴.md`。原文コピーは既存ファイルとハッシュが異なる場合に上書きせず停止する。",
        "",
    ])
    return "\n".join(out)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path("/Users/nao/Downloads/経絡経穴.md"))
    args = parser.parse_args()
    source_bytes = args.source.read_bytes()
    sha256 = hashlib.sha256(source_bytes).hexdigest()
    copied = PROJECT / "ContentSource/Textbooks/経絡経穴.md"
    copied.parent.mkdir(parents=True, exist_ok=True)
    if copied.exists():
        if copied.read_bytes() != source_bytes:
            raise ValueError("Existing textbook copy differs; refusing to overwrite its source history.")
    else:
        shutil.copyfile(args.source, copied)
    assert hashlib.sha256(copied.read_bytes()).hexdigest() == sha256
    source_text = source_bytes.decode("utf-8")
    lessons, skipped = extract(source_text)
    document = {
        "schemaVersion": 1,
        "source": {
            "id": "provided-keiraku-keiketsu-2-ocr",
            "title": "新版 経絡経穴概論", "edition": "第2版", "publisher": "医道の日本社",
            "providedFile": str(args.source.resolve()), "fileSHA256": sha256, "reviewStatus": "ocrUnreviewed",
        },
        "lessons": lessons,
    }
    validate(document, source_text)
    catalog = json.loads((PROJECT / "App/Resources/Acupoints/jicio-acupoints.json").read_text())
    output = PROJECT / "Docs/CommercialHold/2026-10-24/textbook-lessons.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(document, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    (PROJECT / "Docs/TEXTBOOK_IMPORT_REPORT.md").write_text(report(document, skipped, catalog, copied), encoding="utf-8")
    print(json.dumps({"lessons": len(lessons), "explicitCodes": sum(lesson["extractionStatus"] == "extractedUnreviewed" for lesson in lessons), "ocrAliases": sum(lesson["extractionStatus"] == "codeAliasUnreviewed" for lesson in lessons), "sha256": sha256}, ensure_ascii=False))


if __name__ == "__main__":
    main()
