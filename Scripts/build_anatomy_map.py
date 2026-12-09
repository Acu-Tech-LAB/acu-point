#!/usr/bin/env python3
"""Builds the tables behind 筋の地図 and 重なりスルー: which points the texts tie to which muscle, tendon, nerve or vessel.

The answer always comes from text: the catalog's location statement, or the textbook's anatomy field. The model
only vets it. A point the text ties to a muscle that lies far from the point on this model is not asked, because
the body on screen would contradict the answer; those pairs go to the report for review. Wrong answers are points
with an anatomy field that does not name the muscle, that lie clear of it on the model, and that belong to the same
part of the body as an answer, so that the part alone does not give the answer away.

Every entry is an unreviewed teaching candidate. Anatomy packs are only read.
Run from the Acu-Points directory.
"""
import collections
import csv
import glob
import json
import os
import re
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
PACKS = ROOT / "Content/AnatomyPacks"
CATALOG = ROOT / "App/Resources/Acupoints/jicio-acupoints.json"
SURFACE = ROOT / "App/Resources/Acupoints/jicio-meridian-surface.json"
LESSONS = ROOT / "App/Resources/Acupoints/textbook-lessons.json"
OUTPUT = ROOT / "App/Resources/Acupoints/anatomy-map.json"
REPORT = ROOT / "Docs/ANATOMY_MAP_REPORT.csv"
LAYER_OUTPUT = ROOT / "App/Resources/Acupoints/layer-map.json"
LAYER_REPORT = ROOT / "Docs/LAYER_MAP_REPORT.csv"

NEAR_MM = 30.0     # a point this close to the muscle agrees with the text
CLEAR_MM = 35.0    # a wrong answer must lie at least this far from it
DECOY_MAX_MM = 220.0  # and close enough that the region alone does not give it away
MIN_ANSWERS = 2

CORRECTIONS = [("侧", "側"), ("脲", "脈"), ("颜", "顔"), ("顏", "顔"), ("榜骨", "橈骨"), ("肼骨", "腓骨"), ("问", "間"), ("肋問", "肋間"), ("骨問", "骨間"),
               ("带", "帯"), ("头", "頭"), ("颈", "頸"), ("单", "単"), ("了キレス", "アキレス"), ("神经", "神経"), ("输", "輸")]
# Catalog and textbook spelling -> the model's.
ALIASES = {"アキレス腱": "踵骨腱", "長指伸筋": "長趾伸筋", "長指屈筋": "長趾屈筋", "短指伸筋": "短趾伸筋", "短指屈筋": "短趾屈筋", "広頸筋": "広頚筋",
           "菱形筋": "大菱形筋|小菱形筋", "上腕二頭筋": "上腕二頭筋の長頭|上腕二頭筋の短頭", "腸脛靭帯": "腸脛靱帯"}
# Muscles too broad or layered to teach as "this muscle": a sheet that covers half the trunk answers nothing.
SKIP = {"肋間筋", "仙棘筋", "脊柱起立筋", "腰背腱膜", "白線", "帽状腱膜", "棘上靱帯", "棘間靱帯", "項靱帯"}
GROUP_BY_REGION = {"arm": "upper", "leg": "lower"}
SKIN_NERVES = ["伏在神経", "浅腓骨神経", "外側前腕皮神経", "内側前腕皮神経", "後前腕皮神経", "橈骨神経浅枝", "外側腓腹皮神経", "後大腿皮神経", "外側大腿皮神経", "内側腓腹皮神経", "腓腹神経", "後上腕皮神経"]
BETWEEN = re.compile(r"([^、。の]{2,12}?(?:筋腱|筋|腱|靭帯|頭))と([^、。の]{2,12}?(?:筋腱|筋|腱|靭帯|頭)(?:外縁)?)の間")


def clean(text):
    for wrong, right in CORRECTIONS:
        text = text.replace(wrong, right)
    return text.replace("（", "(").replace("）", ")").replace("靭", "靭")


def muscle_terms(text):
    text = re.sub(r"[(\{][^)\}]*[)\}]?", "", clean(text))
    found = []
    for part in re.split(r"[，,、·・.。;；/]", text):
        term = part.strip()
        if len(term) >= 2 and term.endswith(("筋", "腱")) and term not in found:
            found.append(term)
    return found


def named_terms(text, endings):
    text = re.sub(r"[(\{][^)\}]*[)\}]?", "", clean(text))
    found = []
    for part in re.split(r"[，,、·・.。;；/]", text):
        term = part.strip().removesuffix("の枝")
        if len(term) >= 2 and term.endswith(endings) and term not in found:
            found.append(term)
    return found


class Model:
    def __init__(self):
        self.structures = {}
        for path in glob.glob(str(PACKS / "*/manifest.json")):
            manifest = json.load(open(path, encoding="utf8"))
            for s in manifest["structures"]:
                if s["tissueKind"] in ("muscle", "tendon", "nerve", "artery", "vein") and s["structureID"] not in self.structures:
                    s["_file"] = os.path.join(os.path.dirname(path), manifest["displayFile"])
                    self.structures[s["structureID"]] = s
        self.vertex_cache = {}

    def vertices(self, sid):
        if sid not in self.vertex_cache:
            s = self.structures[sid]
            r = s["display"]
            data = open(s["_file"], "rb").read()
            self.vertex_cache[sid] = np.frombuffer(data, "<f4", r["vertexCount"] * 3, r["vertexByteOffset"]).reshape(-1, 3).astype(float)
        return self.vertex_cache[sid]

    def match(self, term):
        """Structure ids per side. A muscle with parts takes all of them; a named head takes that head."""
        term = term.removesuffix("外縁")
        wanted = ALIASES.get(term, term)
        if wanted.endswith("筋腱"):
            wanted = wanted[:-1]
        head = re.fullmatch(r"(.+筋)((?:長|短|内側|外側)頭)", wanted)
        if head:
            wanted = f"{head.group(1)}の{head.group(2)}"
        result = {"right": [], "left": []}
        for option in wanted.split("|"):
            for sid, s in self.structures.items():
                name = s.get("nameJA") or ""
                side = "right" if name.startswith("右") else "left" if name.startswith("左") else None
                if side and (name[1:] == option or name[1:].startswith(option + "の")):
                    result[side].append(sid)
        return result if result["right"] and result["left"] else None

    def distance(self, position, ids):
        return min(float(np.linalg.norm(self.vertices(sid) - position, axis=1).min()) for sid in ids)


def build_layers(model, by_code, positions, fields, ties):
    """For each point, what the texts list at it, by kind. A listed structure far from the point on the model is
    left out, since the screen would contradict it. The order of kinds is by tissue and says nothing about depth."""
    listed = collections.defaultdict(lambda: collections.defaultdict(set))
    for term, codes in ties.items():
        if term not in SKIP:
            for code in codes:
                listed[code]["muscle"].add(term)
    for code, kinds in fields.items():
        for kind, field, endings in (("skinNerve", "cutaneousNerve", ("神経", "枝")), ("vessel", "vessel", ("動脈", "静脈")), ("motorNerve", "motorNerve", ("神経", "枝"))):
            for text in kinds[field]:
                listed[code][kind].update(named_terms(text, endings))
    # A term that occurs once is more often an OCR error than a structure.
    counts = collections.Counter((kind, term) for code in listed for kind, terms in listed[code].items() for term in terms)
    matched = {}
    def ids_of(term):
        if term not in matched:
            matched[term] = model.match(term)
        return matched[term]

    report, near = [], collections.defaultdict(lambda: collections.defaultdict(dict))
    for code, kinds in listed.items():
        if code not in by_code or code not in positions:
            continue
        for kind, terms in kinds.items():
            for term in sorted(terms):
                ids = ids_of(term)
                if not ids or counts[(kind, term)] < 2:
                    report.append([by_code[code]["name"], kind, term, "", "モデルに構造なし、または1回のみ"])
                    continue
                distance = model.distance(positions[code], ids["right"])
                kept = distance <= NEAR_MM
                report.append([by_code[code]["name"], kind, term, round(distance, 1), "出題" if kept else "距離が遠く除外"])
                if kept:
                    near[code][kind][term] = ids

    points = []
    for code, kinds in sorted(near.items()):
        region = by_code[code]["sourceRegion"]
        layers = []
        for kind in ("skinNerve", "muscle", "vessel", "motorNerve"):
            if not kinds.get(kind):
                continue
            pool = {term for other, others in near.items() if by_code[other]["sourceRegion"] == region for term in others.get(kind, {})}
            wrong = [t for t in sorted(pool - listed[code][kind]) if model.distance(positions[code], ids_of(t)["right"]) >= CLEAR_MM]
            if len(wrong) >= 3:
                layers.append({"kind": kind, "terms": [{"term": t, "structures": i} for t, i in sorted(kinds[kind].items())], "wrong": wrong})
        if len(layers) >= 2:
            points.append({"code": code, "group": GROUP_BY_REGION.get(region, "trunk"), "layers": layers})

    LAYER_OUTPUT.write_text(json.dumps({"status": "unreviewed", "points": points}, ensure_ascii=False, separators=(",", ":")), encoding="utf8")
    with open(LAYER_REPORT, "w", newline="", encoding="utf-8-sig") as handle:
        writer = csv.writer(handle)
        writer.writerow(["経穴", "種類", "構造", "モデル上の距離mm", "扱い", "監修結果"])
        writer.writerows(row + [""] for row in report)
    print("layers: points", len(points), collections.Counter(p["group"] for p in points),
          collections.Counter(l["kind"] for p in points for l in p["layers"]),
          "kept", sum(1 for r in report if r[4] == "出題"), "far", sum(1 for r in report if r[4].startswith("距離")), "unmatched", sum(1 for r in report if r[4].startswith("モデル")))
    for point in points[::9]:
        print(by_code[point["code"]]["name"], {l["kind"]: [t["term"] for t in l["terms"]] for l in point["layers"]})


def main():
    model = Model()
    catalog = [p for p in json.load(open(CATALOG, encoding="utf8"))["points"] if p["name"]]
    by_code = {p["code"]: p for p in catalog}
    positions = {}
    for item in json.load(open(SURFACE, encoding="utf8"))["points"]:
        code, side = item["key"].split(":")
        x, y, z = item["target"]["position"]
        if side == "-1" or code not in positions:
            positions[code] = np.array([x * 1000, -(z + 0.1) * 1000, (y - 0.0781112) * 1000])
    fields = collections.defaultdict(lambda: collections.defaultdict(list))
    for lesson in json.load(open(LESSONS, encoding="utf8"))["lessons"]:
        for field in lesson["anatomyFields"]:
            fields[lesson["code"]][field["kind"]].append(clean(field["text"]))

    # Text ties: muscle term -> code -> source.
    ties = collections.defaultdict(dict)
    for code, kinds in fields.items():
        for text in kinds["muscleTendon"]:
            for term in muscle_terms(text):
                ties[term.removesuffix("腱") if term.endswith("筋腱") else term][code] = "textbook"
    for point in catalog:
        for term in re.findall(r"[一-鿿ァ-ヶー]{2,10}?筋(?=腱|の|外|内|と|間|下|前|後|隆|$)", point["locationDescription"]):
            if point["code"] in ties[term] and ties[term][point["code"]] == "textbook":
                ties[term][point["code"]] = "both"
            else:
                ties[term].setdefault(point["code"], "location")

    known_field = {code for code, kinds in fields.items() if kinds["muscleTendon"]}
    entries, report = [], []
    for term, codes in sorted(ties.items()):
        if term in SKIP:
            continue
        ids = model.match(term)
        if not ids:
            continue
        answers = []
        for code, source in sorted(codes.items()):
            if code not in by_code or code not in positions:
                continue
            distance = model.distance(positions[code], ids["right"])
            kept = distance <= NEAR_MM
            report.append([term, code, by_code[code]["name"], source, round(distance, 1), "出題" if kept else "距離が遠く除外"])
            if kept:
                answers.append(code)
        if len(answers) < MIN_ANSWERS:
            continue
        regions = collections.Counter(by_code[c]["sourceRegion"] for c in answers)
        wrong = []
        for code in known_field:
            if code in codes or code not in positions or code not in by_code or by_code[code]["sourceRegion"] not in regions:
                continue
            if CLEAR_MM <= model.distance(positions[code], ids["right"]) <= DECOY_MAX_MM:
                wrong.append(code)
        if len(wrong) < 3:
            continue
        entries.append({"id": f"muscle-{term}", "kind": "muscle", "title": term, "names": [term], "group": GROUP_BY_REGION.get(regions.most_common(1)[0][0], "trunk"),
                        "structures": ids, "answers": answers, "wrong": sorted(wrong)})

    # Points the location text places between two named structures.
    pairs = collections.defaultdict(list)
    for point in catalog:
        match = BETWEEN.search(point["locationDescription"])
        if match:
            pairs[(match.group(1), match.group(2))].append(point["code"])
    for (a, b), codes in sorted(pairs.items()):
        first, second = model.match(a), model.match(b)
        if not first or not second:
            report.append([f"{a}|{b}", ",".join(codes), "", "location", "", "モデルに構造なし"])
            continue
        ids = {side: first[side] + second[side] for side in first}
        regions = {by_code[c]["sourceRegion"] for c in codes}
        wrong = []
        for code in known_field:
            if code in codes or code not in positions or code not in by_code or by_code[code]["sourceRegion"] not in regions:
                continue
            if CLEAR_MM <= model.distance(positions[code], ids["right"]) <= DECOY_MAX_MM:
                wrong.append(code)
        answers = [c for c in codes if model.distance(positions[c], ids["right"]) <= NEAR_MM]
        for code in codes:
            report.append([f"{a}|{b}", code, by_code[code]["name"], "location", round(model.distance(positions[code], ids["right"]), 1), "出題" if code in answers else "距離が遠く除外"])
        if answers and len(wrong) >= 3:
            region = by_code[answers[0]]["sourceRegion"]
            entries.append({"id": f"between-{a}-{b}", "kind": "between", "title": f"{a}と{b}", "names": [a, b], "group": GROUP_BY_REGION.get(region, "trunk"),
                            "structures": ids, "answers": answers, "wrong": sorted(wrong)})

    # Skin nerves: the field names the area, so the model is not asked to agree. The distance would mean little.
    for nerve in SKIN_NERVES:
        ids = model.match(nerve)
        answers = sorted(code for code, kinds in fields.items() if code in by_code and any(nerve in text for text in kinds["cutaneousNerve"]))
        wrong = sorted(code for code, kinds in fields.items() if code in by_code and code not in answers and kinds["cutaneousNerve"]
                       and by_code[code]["sourceRegion"] in {by_code[a]["sourceRegion"] for a in answers})
        if not ids or len(answers) < MIN_ANSWERS or len(wrong) < 3:
            report.append([nerve, ",".join(answers), "", "textbook", "", "モデルに構造なし、または出題不足"])
            continue
        entries.append({"id": f"nerve-{nerve}", "kind": "nerve", "title": nerve, "names": [nerve], "group": "nerve",
                        "structures": ids, "answers": answers, "wrong": wrong})

    build_layers(model, by_code, positions, fields, ties)

    OUTPUT.write_text(json.dumps({"status": "unreviewed", "entries": entries}, ensure_ascii=False, separators=(",", ":")), encoding="utf8")
    with open(REPORT, "w", newline="", encoding="utf-8-sig") as handle:
        writer = csv.writer(handle)
        writer.writerow(["筋・神経", "経穴コード", "経穴", "根拠", "モデル上の距離mm", "扱い", "監修結果"])
        writer.writerows(row + [""] for row in report)
    kinds = collections.Counter(e["kind"] for e in entries)
    print(kinds, "answers", sum(len(e["answers"]) for e in entries), "excluded", sum(1 for r in report if r[5].startswith("距離")), "of", len(report))
    for entry in entries:
        print(entry["group"], entry["kind"], entry["title"], [by_code[c]["name"] for c in entry["answers"]], len(entry["wrong"]))
    print([r for r in report if not r[5].startswith(("出題", "距離"))][:20])


if __name__ == "__main__":
    main()
