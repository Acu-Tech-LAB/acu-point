#!/usr/bin/env python3
"""Build an auditable candidate research dataset from Acu_mark point CSVs.

The generated files are content-authoring artifacts, not app resources. Records stay
explicitly unreviewed until their condition and intervention-group assignments have
been checked against the source paper.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import re
from urllib.parse import unquote
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


DEFAULT_SOURCE = Path("/Volumes/256SD_card/Acu_mark")
DEFAULT_OUTPUT = Path(__file__).resolve().parents[1] / "ContentSource" / "Research" / "generated"
PILOT_POINTS = ["ST36", "GV20", "PC6", "LI4", "SP6"]
REQUIRED_EVIDENCE_FIELDS = {
    "doi", "year", "title", "journal", "study_type", "main_summary",
    "evidence_appraisal", "tags", "acupoints", "triage_label", "quality_flags",
}
REQUIRED_COOCCURRENCE_FIELDS = {
    "co_acupoint_code", "doi", "year", "title", "journal", "study_type",
    "pattern_codes", "pattern_size", "raw_acupoints",
}
EXPLICIT_CODE_ALIASES = {"P5": "PC5", "P6": "PC6", "LV3": "LR3"}


def stable_id(*parts: str) -> str:
    value = "\x1f".join(p.strip().casefold() for p in parts)
    return hashlib.sha256(value.encode("utf-8")).hexdigest()[:24]


def read_csv(path: Path) -> tuple[list[dict[str, str]], list[str]]:
    raw = path.read_bytes()
    issues: list[str] = []
    try:
        text = raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        text = raw.decode("cp1252", errors="replace")
        issues.append("decoded_with_cp1252_fallback")
    if "\x00" in text:
        text = text.replace("\x00", "")
        issues.append("nul_bytes_removed")
    reader = csv.DictReader(io.StringIO(text, newline=""))
    if not reader.fieldnames:
        return [], issues + ["missing_header"]
    reader.fieldnames = [name.lstrip("\ufeff").strip() if name else "" for name in reader.fieldnames]
    rows: list[dict[str, str]] = []
    for index, row in enumerate(reader, start=2):
        if None in row:
            issues.append(f"row_{index}_extra_columns")
        normalized = {str(key).strip(): (value or "").strip() for key, value in row.items() if key is not None}
        rows.append(normalized)
    return rows, issues


def pipe_values(value: str) -> list[str]:
    return [part.strip() for part in value.split("|") if part.strip()]


def source_relative(path: Path, source_root: Path) -> str:
    try:
        return path.relative_to(source_root).as_posix()
    except ValueError:
        return path.name


def canonical_code(raw: str, catalog_codes: set[str]) -> tuple[str | None, str]:
    compact = re.sub(r"\s+", "", raw.strip().upper())
    if compact in catalog_codes:
        return compact, "exact_after_whitespace_normalization"
    aliases = dict(EXPLICIT_CODE_ALIASES)
    if compact.startswith("SJ") and compact[2:].isdigit():
        aliases[compact] = "TE" + compact[2:]
    if compact in aliases and aliases[compact] in catalog_codes:
        return aliases[compact], "known_alias"
    match = re.fullmatch(r"([A-Z]+)(0+)([0-9]+)", compact)
    if match:
        normalized = match.group(1) + str(int(match.group(3)))
        if normalized in catalog_codes:
            return normalized, "leading_zero_normalized"
    return None, "unmatched_or_nonstandard"


def load_catalog_codes() -> set[str]:
    catalog_path = Path(__file__).resolve().parents[1] / "App" / "Resources" / "Acupoints" / "jicio-acupoints.json"
    data = json.loads(catalog_path.read_text(encoding="utf-8"))
    return {str(point["code"]).upper() for point in data.get("points", []) if point.get("code")}


def normalize_doi(raw: str) -> str:
    value = unquote(raw.strip()).casefold()
    value = re.sub(r"^https?://(dx\.)?doi\.org/", "", value)
    value = re.sub(r"^doi\s*:\s*", "", value)
    return value.strip().strip(" .;,)")


def build_article_index(source_root: Path) -> dict[str, list[str]]:
    index: dict[str, list[str]] = defaultdict(list)
    for year_dir in sorted(source_root.glob("20[0-9][0-9]")):
        if not year_dir.is_dir():
            continue
        for path in year_dir.glob("*.md"):
            if path.name.startswith("._"):
                continue
            index[path.stem.casefold()].append(path.relative_to(source_root).as_posix())
    return index


def article_source(doi: str, article_index: dict[str, list[str]]) -> tuple[list[str], str]:
    normalized = normalize_doi(doi)
    if not normalized or normalized in {"not provided", "not reported"}:
        return [], "no_source_doi"
    # The year folders use DOI-shaped filenames with '/' converted to '_'.
    candidates = article_index.get(normalized.replace("/", "_").casefold(), [])
    if len(candidates) == 1:
        return candidates, "matched_filename_by_doi"
    if candidates:
        return candidates, "ambiguous_filename_match"
    return [], "no_doi_filename_match"


def point_csvs(source_root: Path, selected: set[str]) -> list[tuple[str, Path]]:
    result = []
    for path in sorted((source_root / "data" / "processed" / "acupoints_evidence").glob("*.csv")):
        if path.name.startswith("._"):
            continue
        code = path.stem.split("_", 1)[0].upper()
        if code in selected:
            result.append((code, path))
    return result


def build(source_root: Path, output_dir: Path, points: list[str]) -> dict[str, Any]:
    selected = {p.strip().upper() for p in points if p.strip()}
    catalog_codes = load_catalog_codes()
    article_index = build_article_index(source_root)
    evidence: list[dict[str, Any]] = []
    co_use: list[dict[str, Any]] = []
    errors: list[dict[str, str]] = []
    source_issues: Counter[str] = Counter()
    evidence_article_match_statuses: Counter[str] = Counter()
    co_use_article_match_statuses: Counter[str] = Counter()
    per_point_rows: Counter[str] = Counter()
    point_code_match_methods: Counter[str] = Counter()
    unmatched_point_codes: Counter[str] = Counter()
    unmatched_co_point_codes: Counter[str] = Counter()
    co_point_match_methods: Counter[str] = Counter()
    covered_points: set[str] = set()

    evidence_files = point_csvs(source_root, selected)
    if not evidence_files:
        raise SystemExit(f"No evidence CSVs found for requested points: {', '.join(sorted(selected))}")
    for code, _ in evidence_files:
        canonical, method = canonical_code(code, catalog_codes)
        point_code_match_methods[method] += 1
        if canonical is None:
            unmatched_point_codes[code] += 1

    evidence_identity_counts: Counter[str] = Counter()
    for code, path in evidence_files:
        covered_points.add(code)
        rows, issues = read_csv(path)
        source_issues.update(issues)
        missing_fields = REQUIRED_EVIDENCE_FIELDS - set(rows[0].keys() if rows else [])
        if missing_fields:
            errors.append({"source": source_relative(path, source_root), "error": "missing_fields:" + ",".join(sorted(missing_fields))})
            continue
        for row_number, row in enumerate(rows, start=2):
            doi = row["doi"].strip()
            title = row["title"].strip()
            year = row["year"].strip()
            key = doi if doi and doi.casefold() not in {"not provided", "not reported"} else f"{title}|{year}"
            record_id = stable_id(code, source_relative(path, source_root), str(row_number), key, title)
            canonical, match_status = canonical_code(code, catalog_codes)
            article_paths, article_status = article_source(doi, article_index)
            evidence_article_match_statuses[article_status] += 1
            evidence_identity_counts[f"{code}:{key.casefold()}"] += 1
            per_point_rows[code] += 1
            evidence.append({
                "id": record_id,
                "pointCode": code,
                "pointCodeCanonicalCode": canonical,
                "pointCodeMatchStatus": match_status,
                "doiRaw": doi,
                "yearRaw": year,
                "title": title,
                "journalRaw": row["journal"],
                "studyTypeRaw": row["study_type"],
                "summaryCandidate": row["main_summary"],
                "appraisalCandidate": row["evidence_appraisal"],
                "sourceTagsRaw": pipe_values(row["tags"]),
                "acupointsMentionedRaw": row["acupoints"],
                "triageLabelRaw": row["triage_label"],
                "qualityFlagsRaw": pipe_values(row["quality_flags"]),
                "conditionAssignments": [],
                "interventionPointSets": [],
                "reviewStatus": "candidate_unreviewed",
                "sourceFile": source_relative(path, source_root),
                "sourceRow": row_number,
                "sourceArticlePathCandidates": article_paths,
                "sourceArticlePathMatchStatus": article_status,
            })

    cooccurrence_files = sorted((source_root / "acupoints").glob("*/*_cooccurring_acupoints_detailed.csv"))
    for path in cooccurrence_files:
        if path.name.startswith("._"):
            continue
        code_match = re.match(r"([A-Za-z0-9-]+)_cooccurring_acupoints_detailed\.csv$", path.name)
        if not code_match:
            continue
        point_code = code_match.group(1).upper()
        if point_code not in selected:
            continue
        rows, issues = read_csv(path)
        source_issues.update(issues)
        missing_fields = REQUIRED_COOCCURRENCE_FIELDS - set(rows[0].keys() if rows else [])
        if missing_fields:
            errors.append({"source": source_relative(path, source_root), "error": "missing_fields:" + ",".join(sorted(missing_fields))})
            continue
        for row_number, row in enumerate(rows, start=2):
            co_code = re.sub(r"\s+", "", row["co_acupoint_code"].upper())
            canonical, match_status = canonical_code(co_code, catalog_codes)
            co_point_match_methods[match_status] += 1
            if canonical is None:
                unmatched_co_point_codes[co_code] += 1
            doi = row["doi"].strip()
            title = row["title"].strip()
            year = row["year"].strip()
            article_paths, article_status = article_source(doi, article_index)
            co_use_article_match_statuses[article_status] += 1
            co_use.append({
                "id": stable_id(point_code, source_relative(path, source_root), str(row_number), co_code,
                                 doi or f"{title}|{year}", row["pattern_codes"], row["raw_acupoints"]),
                "pointCode": point_code,
                "coPointCodeRaw": co_code,
                "coPointCanonicalCode": canonical,
                "coPointCodeMatchStatus": match_status,
                "coPointNameRaw": row.get("co_acupoint_name", ""),
                "doiRaw": doi,
                "yearRaw": year,
                "title": title,
                "journalRaw": row["journal"],
                "studyTypeRaw": row["study_type"],
                "patternCodesRaw": row["pattern_codes"],
                "patternSizeRaw": row["pattern_size"],
                "acupointContextsRaw": row["raw_acupoints"],
                "relationshipType": "same_paper_pattern_candidate",
                "reviewStatus": "candidate_unreviewed",
                "sourceFile": source_relative(path, source_root),
                "sourceRow": row_number,
                "sourceArticlePathCandidates": article_paths,
                "sourceArticlePathMatchStatus": article_status,
            })

    output_dir.mkdir(parents=True, exist_ok=True)
    dataset = {
        "schemaVersion": 1,
        "datasetId": "acupoint-research-candidates-v1",
        "generatedAtUTC": datetime.now(timezone.utc).isoformat(),
        "sourceDataset": "Acu_mark",
        "scope": {
            "pointCodes": sorted(covered_points),
            "requestedPointCodes": sorted(selected),
            "evidenceFiles": len(evidence_files),
            "notice": "Candidate extraction only. Conditions and intervention-group point sets are intentionally empty until source-verified.",
        },
        "evidenceCandidates": evidence,
        "coUseCandidates": co_use,
    }
    dataset_path = output_dir / "acupoint-research-candidates.json"
    dataset_path.write_text(json.dumps(dataset, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    queue_path = output_dir / "research-review-queue.csv"
    queue_fields = [
        "record_id", "point_code_source", "point_code_app_candidate", "doi_source", "year_source",
        "title", "journal_source", "study_type_source", "source_article_path_candidate",
        "raw_acupoints_mentioned", "summary_candidate", "tags_candidate", "condition_original",
        "condition_normalized", "condition_role", "population_type", "intervention_method",
        "point_use_role", "intervention_arm", "intervention_point_codes", "condition_review_status",
        "point_set_review_status", "reviewer_notes",
    ]
    with queue_path.open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=queue_fields)
        writer.writeheader()
        for row in evidence:
            writer.writerow({
                "record_id": row["id"],
                "point_code_source": row["pointCode"],
                "point_code_app_candidate": row["pointCodeCanonicalCode"] or "",
                "doi_source": row["doiRaw"],
                "year_source": row["yearRaw"],
                "title": row["title"],
                "journal_source": row["journalRaw"],
                "study_type_source": row["studyTypeRaw"],
                "source_article_path_candidate": " | ".join(row["sourceArticlePathCandidates"]),
                "raw_acupoints_mentioned": row["acupointsMentionedRaw"],
                "summary_candidate": row["summaryCandidate"],
                "tags_candidate": " | ".join(row["sourceTagsRaw"]),
                "condition_original": "",
                "condition_normalized": "",
                "condition_role": "",
                "population_type": "",
                "intervention_method": "",
                "point_use_role": "",
                "intervention_arm": "",
                "intervention_point_codes": "",
                "condition_review_status": "pending",
                "point_set_review_status": "pending",
                "reviewer_notes": "",
            })

    co_use_queue_path = output_dir / "co-use-review-queue.csv"
    co_use_queue_fields = [
        "record_id", "point_code_source", "co_point_code_source", "co_point_code_app_candidate",
        "co_point_code_match_status", "doi_source", "year_source", "title", "journal_source",
        "study_type_source", "pattern_codes_raw", "pattern_size_raw", "acupoint_contexts_raw",
        "source_article_path_candidate", "condition_normalized", "intervention_arm",
        "confirmed_joint_use", "relationship_review_status", "reviewer_notes",
    ]
    with co_use_queue_path.open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=co_use_queue_fields)
        writer.writeheader()
        for row in co_use:
            writer.writerow({
                "record_id": row["id"],
                "point_code_source": row["pointCode"],
                "co_point_code_source": row["coPointCodeRaw"],
                "co_point_code_app_candidate": row["coPointCanonicalCode"] or "",
                "co_point_code_match_status": row["coPointCodeMatchStatus"],
                "doi_source": row["doiRaw"],
                "year_source": row["yearRaw"],
                "title": row["title"],
                "journal_source": row["journalRaw"],
                "study_type_source": row["studyTypeRaw"],
                "pattern_codes_raw": row["patternCodesRaw"],
                "pattern_size_raw": row["patternSizeRaw"],
                "acupoint_contexts_raw": row["acupointContextsRaw"],
                "source_article_path_candidate": " | ".join(row["sourceArticlePathCandidates"]),
                "condition_normalized": "",
                "intervention_arm": "",
                "confirmed_joint_use": "",
                "relationship_review_status": "pending",
                "reviewer_notes": "",
            })

    repeated_keys = {key: count for key, count in evidence_identity_counts.items() if count > 1}
    report = {
        "schemaVersion": 1,
        "datasetFile": dataset_path.name,
        "generatedAtUTC": dataset["generatedAtUTC"],
        "requestedPointCodes": sorted(selected),
        "coveredPointCodes": sorted(covered_points),
        "missingPointCodes": sorted(selected - covered_points),
        "evidenceFiles": len(evidence_files),
        "evidenceRows": len(evidence),
        "reviewQueueFile": queue_path.name,
        "coUseFiles": len({row["sourceFile"] for row in co_use}),
        "coUseRows": len(co_use),
        "coUseReviewQueueFile": co_use_queue_path.name,
        "evidenceRowsByPoint": dict(sorted(per_point_rows.items())),
        "possibleDuplicateEvidenceKeys": len(repeated_keys),
        "possibleDuplicateSamples": dict(list(sorted(repeated_keys.items()))[:20]),
        "pointCodeMatchMethods": dict(sorted(point_code_match_methods.items())),
        "unmatchedPointCodes": dict(sorted(unmatched_point_codes.items())),
        "coPointCodeMatchMethods": dict(sorted(co_point_match_methods.items())),
        "unmatchedCoPointCodes": dict(sorted(unmatched_co_point_codes.items())),
        "sourceDecodeOrFormatIssues": dict(sorted(source_issues.items())),
        "evidenceSourceArticlePathMatchStatuses": dict(sorted(evidence_article_match_statuses.items())),
        "coUseSourceArticlePathMatchStatuses": dict(sorted(co_use_article_match_statuses.items())),
        "errors": errors,
        "productionReadiness": "blocked_pending_condition_and_intervention_group_review",
    }
    (output_dir / "acupoint-research-candidates-report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    return report


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE, help="Acu_mark root directory")
    parser.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--points", default=",".join(PILOT_POINTS), help="Comma-separated point codes; defaults to the five-point pilot")
    parser.add_argument("--all-points", action="store_true", help="Include all point CSVs found under data/processed/acupoints_evidence")
    args = parser.parse_args()
    points = sorted({code.upper().strip() for code in args.points.split(",") if code.strip()})
    if args.all_points:
        points = sorted({path.stem.split("_", 1)[0].upper() for path in (args.source / "data" / "processed" / "acupoints_evidence").glob("*.csv") if not path.name.startswith("._")})
    report = build(args.source, args.output_dir, points)
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
