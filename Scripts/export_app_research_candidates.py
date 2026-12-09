#!/usr/bin/env python3
"""Export the current unreviewed research candidates to a compact app bundle."""

from __future__ import annotations

import argparse
import json
import re
from pathlib import Path


def normalized_doi(value: str | None) -> str | None:
    if not value:
        return None
    match = re.search(r"10\.\d{4,9}/[^\s<>\]\[)]+", value, re.I)
    if not match:
        return None
    return match.group(0).rstrip(".,;:").casefold()


def extract_abstract(text: str) -> str | None:
    lines = text.splitlines()
    start = None
    for index, line in enumerate(lines):
        match = re.search(r"\babstract\b\s*:?[ \t]*$", line, re.I)
        if match:
            start = index + 1
            break
    if start is None:
        return None
    content: list[str] = []
    for line in lines[start:]:
        stripped = line.strip()
        folded = stripped.casefold().strip("# ").rstrip(":")
        if (stripped.startswith("#") or folded in {"background", "introduction", "keywords", "key words", "key points"}
                or re.match(r"^(©|copyright|received:|published:)", stripped, re.I)):
            break
        content.append(stripped)
    abstract = " ".join(part for part in content if part)
    abstract = re.sub(r"\s+", " ", abstract).strip()
    return abstract if len(abstract) >= 80 else None


def reusable_license(text: str) -> tuple[str, str, str] | None:
    candidates = [line.strip() for line in text.splitlines()
                  if re.search(r"creative commons|creativecommons\.org|\bcc[- ]?by\b", line, re.I)]
    for statement in candidates:
        folded = statement.casefold()
        # Translations are adaptations. Only include explicit licenses allowing derivatives
        # and commercial use; NC, ND, and SA variants are left out of the bundle.
        if any(token in folded for token in ("noncommercial", "non-commercial", "by-nc", "by nd", "by-nd", "by-sa", "share alike", "share-alike")):
            continue
        version = re.search(
            r"(?:creativecommons\.org/licenses/by/|creative commons attribution\s+|cc[- ]?by[- ]?)(\d+\.\d+)",
            folded,
        )
        if version:
            version_number = version.group(1)
            return (
                f"CC BY {version_number}",
                statement[:500],
                f"https://creativecommons.org/licenses/by/{version_number}/",
            )
    return None


def export_open_abstracts(source_rows: list[dict], source_root: Path) -> list[dict]:
    # Index only exact DOI filename matches already identified by the corpus importer.
    by_doi: dict[str, dict] = {}
    for row in source_rows:
        doi = normalized_doi(row.get("doiRaw"))
        if not doi:
            continue
        for relative in row.get("sourceArticlePathCandidates") or []:
            if row.get("sourceArticlePathMatchStatus") != "matched_filename_by_doi":
                continue
            path = source_root / relative
            if not path.is_file():
                continue
            try:
                text = path.read_text(encoding="utf-8", errors="replace")
            except OSError:
                continue
            license_info = reusable_license(text)
            abstract = extract_abstract(text)
            if not license_info or not abstract:
                continue
            first_line = next((line.strip() for line in text.splitlines()[:12]
                               if line.strip() and not line.lstrip().startswith(("#", "!", "<"))), "")
            record = {
                "doi": doi,
                "title": row.get("title"),
                "year": row.get("yearRaw"),
                "journal": row.get("journalRaw"),
                "abstract": abstract,
                "abstractJapanese": PRETRANSLATED_ABSTRACTS.get(doi),
                "license": license_info[0],
                "licenseStatement": license_info[1],
                "licenseURL": license_info[2],
                "attribution": first_line[:500],
                "sourcePath": relative,
                "translationNote": "日本語訳は端末内の自動翻訳で作成。原文の意味を確認してください。",
            }
            existing = by_doi.get(doi)
            if existing is None or len(abstract) > len(existing["abstract"]):
                by_doi[doi] = record
    return sorted(by_doi.values(), key=lambda item: item["doi"])


# Human-readable Japanese translation for the BL13 asthma protocol shown in the
# app's simulator walkthrough. The source article is CC BY; attribution and the
# adaptation note are displayed with this derivative.
PRETRANSLATED_ABSTRACTS = {
    "10.1186/s13063-015-0947-z": (
        "背景：喘息の症状は一時的にコントロールできる場合がありますが、喘息管理を大きく前進させるには、低リスクで有効な非薬物療法が望まれます。鍼治療は従来から喘息に用いられてきましたが、有効性を示す根拠はまだ十分ではありません。これまでの喘息に対する鍼治療の臨床試験には方法論上の問題があり、質の高い研究が必要です。\n\n"
        "方法・デザイン：本試験は、多施設、無作為化、二重盲検、並行群間比較試験として計画されています。軽度から中等度の喘息患者を、実鍼と必要時のサルブタモール吸入薬および／またはプレドニゾン錠を併用する群、または偽鍼と同じ必要時薬を併用する群に無作為に割り付けます。実鍼群ではGV14（大椎）、BL12（風門）、BL13（肺兪）を、偽鍼群ではDU08（筋縮）、BL18（肝兪）、BL19（胆兪）を使用します。1週間のベースライン期間後、両群で実鍼または偽鍼を隔日で行い、6週間に計20回治療し、その後3か月間追跡します。主要評価項目は喘息コントロールテストです。副次評価項目には、症状のない日数の割合、サルブタモール吸入薬および／またはプレドニゾン錠の平均使用量、肺機能、毎日の喘息症状スコア、喘息QOL質問票などを用います。\n\n"
        "考察：本試験は喘息に対する鍼治療の効果を評価し、その有効性に関する信頼できる臨床的根拠を得ることを目的とします。試験登録：ClinicalTrials.gov NCT01931696（2013年8月26日登録）。キーワード：鍼治療、慢性喘息、有効性、無作為化比較試験、研究計画。"
    ),
    "10.1186/s13020-025-01119-9": (
        "背景：アレルギー性喘息ではTh2細胞を介した気道炎症がみられ、樹状細胞（DC）が重要な役割を担います。鍼治療は免疫応答を調整する可能性が示されていますが、アレルギー性喘息における作用機序は十分に明らかではありません。本研究では、肺のCD11b陽性DCを調整することで、鍼治療がTh2気道炎症を軽減する仕組みを検討しました。\n\n"
        "方法：雌のBALB/cマウスを対照群と喘息モデル群に割り付け、一部のマウスに大椎（GV14）、風門（BL12）、肺兪（BL13）への鍼治療を行いました。気道過敏性（AHR）、免疫細胞浸潤、組織学的変化、Th2サイトカイン産生、血清IgE値を評価しました。鍼治療群の血清がT細胞活性化と骨髄由来樹状細胞（BMDC）に及ぼす影響も調べました。CD11b陽性DCの役割は、フローサイトメトリー、サイトカイン測定、養子移入実験で解析しました。上皮由来アラーミンと2型自然リンパ球（ILC2）も検討しました。\n\n"
        "結果：ハウスダストマイト（HDM）誘発アレルギー性喘息マウスでは、鍼治療によってAHR、免疫細胞浸潤、杯細胞過形成、血清IgE値が有意に低下しました。Th2サイトカイン産生とTh2細胞への分化も抑制されました。鍼治療群の血清はT細胞活性化に直接影響しませんでしたが、BMDCの活性を調整しました。鍼治療を受けた肺DCを喘息マウスに養子移入すると、Th2細胞の集積が減少し、気道炎症が軽減しました。鍼治療は肺CD11b陽性DCの細胞数を減らし、CD86やOX40Lなどの活性化マーカー、Th2応答を促進するケモカインCCL17・CCL22の発現を低下させました。またCCR7、CCL2、CCL8の発現を調整し、CD11b陽性DCの移動にも影響しました。鍼治療は上皮由来アラーミンIL-25、IL-33、TSLPを抑制し、ILC2の集積と活性化を弱めました。これらを介してCD11b陽性DCとTh2応答に間接的な影響を及ぼしました。\n\n"
        "結論：鍼治療は肺CD11b陽性DCの活性を調整することで、アレルギー性喘息に伴うTh2気道炎症を軽減しました。本研究は、喘息に対する鍼治療を基盤とする治療戦略に新たな知見をもたらします。キーワード：アレルギー性喘息、鍼治療、Th2細胞、樹状細胞、2型自然リンパ球、気道上皮、アラーミンサイトカイン、免疫調節。"
    )
}


def main() -> None:
    project = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--input",
        type=Path,
        default=project / "ContentSource/Research/generated/all-points/acupoint-research-candidates.json",
    )
    parser.add_argument(
        "--article-root", type=Path, default=Path("/Volumes/256SD_card/Acu_mark"),
        help="Article corpus root used to find license-compatible abstracts.",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=project / "App/Resources/Research/acupoint-research-candidates-v1.json",
    )
    args = parser.parse_args()
    source = json.loads(args.input.read_text(encoding="utf-8"))

    evidence_fields = {
        "id": "id",
        "pointCode": "pointCodeCanonicalCode",
        "rawPointCode": "pointCode",
        "doi": "doiRaw",
        "year": "yearRaw",
        "title": "title",
        "journal": "journalRaw",
        "studyType": "studyTypeRaw",
        "tags": "sourceTagsRaw",
        "pointContext": "acupointsMentionedRaw",
        "triageLabel": "triageLabelRaw",
        "qualityFlags": "qualityFlagsRaw",
        "reviewStatus": "reviewStatus",
        "sourceFile": "sourceFile",
        "sourceRow": "sourceRow",
        "sourceArticlePaths": "sourceArticlePathCandidates",
        "sourceArticlePathMatchStatus": "sourceArticlePathMatchStatus",
    }
    co_use_fields = {
        "id": "id",
        "pointCode": "pointCode",
        "coPointCode": "coPointCanonicalCode",
        "rawCoPointCode": "coPointCodeRaw",
        "coPointName": "coPointNameRaw",
        "doi": "doiRaw",
        "year": "yearRaw",
        "title": "title",
        "journal": "journalRaw",
        "studyType": "studyTypeRaw",
        "patternCodes": "patternCodesRaw",
        "patternSize": "patternSizeRaw",
        "contexts": "acupointContextsRaw",
        "relationshipType": "relationshipType",
        "reviewStatus": "reviewStatus",
        "sourceFile": "sourceFile",
        "sourceRow": "sourceRow",
        "sourceArticlePaths": "sourceArticlePathCandidates",
        "sourceArticlePathMatchStatus": "sourceArticlePathMatchStatus",
    }

    def map_rows(rows: list[dict], fields: dict[str, str]) -> list[dict]:
        return [{key: row.get(value) for key, value in fields.items()} for row in rows]

    # The commercial candidate intentionally excludes all research content until
    # attribution, corpus rights, and publisher exceptions are resolved item by item.
    app_data = {
        "schemaVersion": 1,
        "datasetId": "acupoint-commercial-research-excluded",
        "scope": {"notice": "Research content excluded pending rights and attribution review."},
        "evidenceCandidates": [],
        "coUseCandidates": [],
        "openAbstracts": [],
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(
        json.dumps(app_data, ensure_ascii=False, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(f"Wrote {args.output} (research content excluded from commercial candidate)")


if __name__ == "__main__":
    main()
