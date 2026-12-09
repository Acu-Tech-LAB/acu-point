"""Derive unreviewed, textbook-constrained hand display candidates from named bones.

Never changes source catalog coordinates or anatomy buffers. Nail folds, skin colour
borders and wrist creases are not segmented in this model; those limits are explicit.
Run with the workspace Python (numpy and Pillow).
"""
import hashlib
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

PROJECT = Path(__file__).resolve().parents[1]
MODEL = PROJECT / "ContentSource/tcm-3d/public"
ATLAS = json.loads((MODEL / "models/atlas.json").read_text())
PARTS = {p["name"].lower(): p for p in ATLAS["parts"]}
LESSONS = json.loads((PROJECT / "Docs/CommercialHold/2026-10-24/textbook-lessons.json").read_text())
BOOK = {p["code"]: p for p in LESSONS["lessons"]}
CATALOG = json.loads((PROJECT / "App/Resources/Acupoints/jicio-acupoints.json").read_text())
CAT = {p["code"]: p for p in CATALOG["points"]}
CHUNKS = {}


def geometry(part):
    if part["chunk"] not in CHUNKS:
        CHUNKS[part["chunk"]] = (MODEL / ATLAS["chunks"][part["chunk"]]["url"].lstrip("/")).read_bytes()
    data = CHUNKS[part["chunk"]]
    vertices = np.frombuffer(data, dtype="<f4", count=part["vertexCount"] * 3, offset=part["positions"]).reshape(-1, 3).astype(float)
    faces = np.frombuffer(data, dtype="<u4", count=part["indexCount"], offset=part["indices"]).reshape(-1, 3)
    return vertices, faces


def unit(v):
    return v / np.linalg.norm(v)


class Bone:
    def __init__(self, name):
        self.part = PARTS[name.lower()]
        self.v, self.faces = geometry(self.part)
        self.c = self.v.mean(axis=0)
        _, vectors = np.linalg.eigh(np.cov((self.v - self.c).T))
        self.axis = vectors[:, -1]
        if self.axis[1] > 0:
            self.axis *= -1  # distal in this hanging-hand model
        d = (self.v - self.c) @ self.axis
        self.t = (d - d.min()) / (d.max() - d.min())
        self.length = d.max() - d.min()

    def section(self, t, width=0.05):
        chosen = self.v[np.abs(self.t - t) <= width]
        if not len(chosen):
            chosen = self.v[np.argsort(np.abs(self.t - t))[:8]]
        return (chosen.min(axis=0) + chosen.max(axis=0)) / 2

    def neck(self):
        # Geometric head/shaft candidate, not a palpated joint depression.
        sections = []
        for t in np.linspace(0.65, 0.88, 16):
            v = self.v[np.abs(self.t - t) < 0.035]
            if len(v) >= 5:
                c = v.mean(axis=0)
                r = v - c - np.outer((v - c) @ self.axis, self.axis)
                sections.append((np.quantile(np.linalg.norm(r, axis=1), .8), t))
        t = min(sections)[1] if sections else .8
        return self.section(t)


skin_part = next(p for p in ATLAS["parts"] if p["id"] == "FJ2810")
SKIN, FACES = geometry(skin_part)
SKIN_HASH = hashlib.sha256(SKIN.astype("<f4").tobytes() + FACES.astype("<u4").tobytes()).hexdigest()


def surface(seed, outward, side):
    """Cast from an internal named landmark onto only that hand's skin."""
    outward = unit(outward)
    tri = SKIN[FACES]
    hand = ((tri[:, :, 0] * side > .19).all(axis=1)
            & (tri[:, :, 1] > .70).all(axis=1) & (tri[:, :, 1] < .94).all(axis=1))
    ids = np.flatnonzero(hand)
    a, b, c = tri[hand].transpose(1, 0, 2)
    e1, e2 = b - a, c - a
    h = np.cross(np.broadcast_to(outward, e2.shape), e2)
    det = np.einsum("ij,ij->i", e1, h)
    inv = np.divide(1., det, out=np.zeros_like(det), where=np.abs(det) > 1e-10)
    s = seed - a
    u = np.einsum("ij,ij->i", s, h) * inv
    q = np.cross(s, e1)
    v = q @ outward * inv
    t = np.einsum("ij,ij->i", e2, q) * inv
    good = (np.abs(det) > 1e-10) & (u >= -1e-7) & (v >= -1e-7) & (u + v <= 1.0000001) & (t > -.00001) & (t < .03)
    if not good.any():
        raise ValueError(f"No local hand skin intersection for {seed} / {outward}; do not guess")
    k = np.flatnonzero(good)[np.argmin(t[good])]
    p = seed + outward * t[k]
    n = unit(np.cross(e1[k], e2[k]))
    if n @ outward < 0:
        n *= -1
    return p, n, int(ids[k])


WIKI = {
    "LU": "https://ja.wikipedia.org/wiki/手の太陰肺経",
    "LI": "https://ja.wikipedia.org/wiki/手の陽明大腸経",
    "HT": "https://ja.wikipedia.org/wiki/手の少陰心経",
    "SI": "https://ja.wikipedia.org/wiki/手の太陽小腸経",
    "PC": "https://ja.wikipedia.org/wiki/手の厥陰心包経",
    "TE": "https://ja.wikipedia.org/wiki/手の少陽三焦経",
}
NAMES = ["thumb", "index finger", "middle finger", "ring finger", "little finger"]
ORDINAL = ["first", "second", "third", "fourth", "fifth"]
records = []
diagnostics = []

for sign, side in [(1, "left"), (-1, "right")]:
    mc = [Bone(f"{side} {n} metacarpal bone") for n in ORDINAL]
    pp = [Bone(f"Proximal phalanx of {side} {n}") for n in NAMES]
    dp = [Bone(f"Distal phalanx of {side} {n}") for n in NAMES]
    scaphoid, triquetral, pisiform = [Bone(f"{side} {n}") for n in ["scaphoid", "triquetral", "pisiform"]]
    radius, ulna = [Bone(f"{side} {n}") for n in ["radius", "ulna"]]
    radial = unit(mc[1].section(.5) - mc[4].section(.5))
    radial[1] = 0; radial = unit(radial)
    distal = unit(np.mean([x.axis for x in mc[1:]], axis=0))
    palm = unit(np.cross(distal, radial))
    if palm[2] < 0:
        palm *= -1
    dorsal = -palm
    radial_styloid = radius.v[np.argmin(radius.v[:, 1])]
    ulnar_styloid = ulna.v[np.argmin(ulna.v[:, 1])]
    wrist_y = (scaphoid.section(.05)[1] + pisiform.section(.05)[1]) / 2

    def tendon(name, near_x=None):
        b = Bone(f"{side} {name}")
        triangles = b.v[b.faces]
        slices = []
        for j, k in [(0, 1), (1, 2), (2, 0)]:
            a, c = triangles[:, j], triangles[:, k]
            mask = (a[:, 1] - wrist_y) * (c[:, 1] - wrist_y) < 0
            a, c = a[mask], c[mask]
            t = (wrist_y - a[:, 1]) / (c[:, 1] - a[:, 1])
            slices.append(a + (c - a) * t[:, None])
        v = np.concatenate(slices)
        if near_x is not None:
            v = v[np.argsort(np.abs(v[:, 0] - near_x))[:max(4, len(v) // 4)]]
        if len(v) < 3:
            raise ValueError(f"No wrist tendon cross section: {side} {name}")
        return v.mean(axis=0), b

    def add(code, seed, direction, bones, summary, limitations, validation):
        seed = np.array(seed)
        p, n, face = surface(seed, direction, sign)
        book = BOOK[code]
        evidence = {
            "id": "hand-textbook-bone-v1:" + code,
            "summary": summary,
            "limitations": limitations,
            "textbookStartLine": book["startLine"], "textbookEndLine": book["endLine"],
            "textbookLocation": book["locationText"],
            "sources": [WIKI[code[:2]]],
            "landmarkIDs": [b.part["id"] for b in bones],
            "reviewStatus": "anatomicalCandidateUnreviewed",
            "region": "handWrist", "sourceSkinGeometrySHA256": SKIN_HASH,
            "validation": validation,
        }
        if code == "PC8":
            evidence["sourceConflict"] = "Wikipediaは第3・第4中手骨間と記載。提供教科書の第2・第3中手骨間を採用。"
        if code == "PC9":
            evidence["sourceConflict"] = "爪甲根部の別部位と混同せず、提供教科書の中指先端中央を採用。"
        target = {"position": p.tolist(), "normal": n.tolist(), "meshId": "FJ2810", "faceIndex": face, "registration": evidence}
        records.append({"key": f"{code}:{sign}", "target": target})
        old = next(x for x in CAT[code]["locations"] if x["side"] == side)["positionSource"]
        diagnostics.append({"code": code, "side": side, "old": old, "seed": seed.tolist(), "position": p.tolist(),
                            "normal": n.tolist(), "shiftMM": float(np.linalg.norm(p - old) * 1000), "evidence": evidence})

    # Nail-base corners cannot be located exactly without a nail segmentation.
    # This proximal distal-phalanx cross section is an explicitly provisional
    # correct-digit/side display candidate, never an authoritative F-cun offset.
    for code, digit, direction in [("LU11", 0, 1), ("LI1", 1, 1), ("HT9", 4, 1), ("SI1", 4, -1), ("TE1", 3, -1)]:
        b = dp[digit]
        local_palm = unit(palm - b.axis * (palm @ b.axis))
        local_radial = unit(radial - b.axis * (radial @ b.axis))
        add(code, b.section(.25), local_radial * direction - local_palm, [b],
            BOOK[code]["locationText"],
            "対応する指と橈・尺側を骨指標で修正。爪甲角・指寸1分はモデルで特定できず、爪周囲の3D位置は暫定。",
            {"digit": NAMES[digit], "surface": "radialNail" if direction == 1 else "ulnarNail"})

    add("PC9", dp[2].section(.95), dp[2].axis, [dp[2]], "中指先端中央を末節骨の長軸と指先皮膚から配置。",
        "指先皮膚の中心候補。モデルに固有の形状差があり、3D登録は未審査。", {"digit": "middle finger", "surface": "tip"})
    add("LU10", mc[0].section(.5), radial, [mc[0]], "第1中手骨中点の橈側。",
        "赤白肉際の色境界はモデルにないため、骨中点と橈側皮膚による候補。", {"surface": "radial", "bone": mc[0].part["id"]})
    add("LI2", pp[1].section(.05), radial, [mc[1], pp[1]], "第2中手指節関節の遠位・橈側。",
        "赤白肉際と触診による陥凹は未確認。", {"surface": "radial", "jointSide": "distal"})
    add("LI3", mc[1].neck(), radial + dorsal, [mc[1]], "第2中手指節関節の近位・橈側、手背。",
        "中手骨頭と骨幹の移行部から推定した陥凹候補。", {"surface": "dorsoradial", "jointSide": "proximal"})
    add("LI4", mc[1].section(.5), radial + dorsal, [mc[1]], "第2中手骨中点の橈側、手背。",
        "骨指標からの皮膚上候補。母指・示指の間というだけの配置は採用しない。", {"surface": "dorsoradial", "bone": mc[1].part["id"]})
    add("SI2", pp[4].section(.05), -radial, [mc[4], pp[4]], "第5中手指節関節の遠位・尺側。",
        "握拳時の横紋と赤白肉際は未確認。", {"surface": "ulnar", "jointSide": "distal"})
    add("SI3", mc[4].neck(), -radial, [mc[4]], "第5中手指節関節の近位・尺側。",
        "握拳時の横紋と赤白肉際は未確認。中手骨頭近位の候補。", {"surface": "ulnar", "jointSide": "proximal"})
    add("SI4", (mc[4].section(.05) + triquetral.section(.8)) / 2, -radial, [mc[4], triquetral],
        "第5中手骨底部と三角骨の間、尺側。", "赤白肉際の色境界はモデルにない。", {"surface": "ulnar"})
    add("SI5", (ulnar_styloid + triquetral.section(.05)) / 2, dorsal - radial, [ulna, triquetral],
        "尺骨茎状突起と三角骨の間、手関節後内側。", "手関節の肢位と触診による陥凹は未確認。", {"surface": "dorsoulnar"})
    add("HT8", (mc[3].neck() + mc[4].neck()) / 2, palm, [mc[3], mc[4]],
        "第4・第5中手骨間の手掌側、第5中手指節関節近位の高さ。", "握拳時の指尖接触は再現せず、骨指標を使用。", {"surface": "palmar", "between": [4, 5]})
    add("PC8", (mc[1].neck() + mc[2].neck()) / 2, palm, [mc[1], mc[2]],
        "第2・第3中手骨間、中手指節関節近位の手掌側。", "提供教科書を優先。握拳時の指尖接触は再現していない。", {"surface": "palmar", "between": [2, 3]})
    add("TE2", (pp[3].section(.05) + pp[4].section(.05)) / 2, dorsal, [pp[3], pp[4]],
        "薬指と小指の間、みずかきの近位、手背側。", "みずかきの皮膚縁は独立した指標として分割されていない。", {"surface": "dorsal", "between": [4, 5]})
    add("TE3", (mc[3].neck() + mc[4].neck()) / 2, dorsal, [mc[3], mc[4]],
        "第4・第5中手骨間、第4中手指節関節近位の手背側。", "握拳時の陥凹は再現していない。", {"surface": "dorsal", "between": [4, 5]})
    radial_wrist = (radial_styloid + scaphoid.v[np.argmin(np.linalg.norm(scaphoid.v - radial_styloid, axis=1))]) / 2
    add("LU9", radial_wrist, palm, [radius, scaphoid], "橈骨茎状突起と舟状骨の間、手関節前外側。",
        "橈骨動脈の拍動と手関節横紋は未確認。", {"surface": "palmar"})
    add("LI5", radial_wrist, dorsal + radial, [radius, scaphoid], "橈骨茎状突起遠位の手背橈側、タバコ窩。",
        "母指外転時の腱境界によるタバコ窩は未確認。", {"surface": "dorsoradial"})
    proximal_pisiform = pisiform.v[pisiform.v[:, 1] > np.quantile(pisiform.v[:, 1], .75)]
    shenmen_seed = proximal_pisiform[np.argmax(proximal_pisiform @ radial)]
    add("HT7", shenmen_seed, palm, [pisiform], "豆状骨上縁の橈側、手関節掌側。",
        "尺側手根屈筋腱と手関節横紋による最終照合は未完了。", {"surface": "palmar"})
    fcr, fcr_bone = tendon("flexor carpi radialis")
    pl, pl_bone = tendon("palmaris longus")
    add("PC7", (fcr + pl) / 2, palm, [fcr_bone, pl_bone], "長掌筋腱と橈側手根屈筋腱の間、手関節掌側。",
        "手関節横紋はモデルにないため、近位手根骨の高さを使用。", {"surface": "palmar"})
    ed, ed_bone = tendon("extensor digitorum", mc[3].section(.05)[0])
    edm, edm_bone = tendon("extensor digiti minimi")
    add("TE4", (ed + edm) / 2, dorsal, [ed_bone, edm_bone], "総指伸筋腱と小指伸筋腱の間、手関節背側。",
        "手関節横紋はモデルにないため、近位手根骨の高さを使用。", {"surface": "dorsal"})

output = {"schemaVersion": 1, "id": "hand-textbook-bone-v1", "reviewStatus": "unreviewed",
          "source": LESSONS["source"], "skinGeometrySHA256": SKIN_HASH,
          "method": "Textbook constraints mapped to named model bones/tendons; generated candidates, not supplied standard coordinates",
          "points": records}
(PROJECT / "ContentSource/tcm-3d/app/hand-landmark-anchors.json").write_text(json.dumps(output, ensure_ascii=False, indent=2) + "\n")
audit = {"source": LESSONS["source"], "handPlacements": diagnostics, "catalogAudit": []}
for p in CATALOG["points"]:
    book = BOOK.get(p["code"])
    audit["catalogAudit"].append({"code": p["code"], "textbookMatched": book is not None,
        "textbookStartLine": book["startLine"] if book else None,
        "geometryStatus": "textbookLandmarkCandidateUnreviewed" if p["code"] in {r["code"] for r in diagnostics} else "notIndividuallyRegistered",
        "sourceSideMismatch": [l["id"] for l in p["locations"] if not p["midline"] and l["positionSource"][0] * (1 if l["side"] == "left" else -1) < 0]})
(PROJECT / "Docs/HAND_PLACEMENT_AUDIT.json").write_text(json.dumps(audit, ensure_ascii=False, indent=2) + "\n")

# Three orthographic inspection panels show bone identity and before/after markers.
font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", 16)
small = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", 13)
canvas = Image.new("RGB", (1800, 1250), "#f5f8f8")
draw = ImageDraw.Draw(canvas)
views = [("Palmar / anterior", (0, 1), 2, 1), ("Dorsal / posterior", (0, 1), 2, -1), ("Radial side", (2, 1), 0, 1)]
left_records = [r for r in diagnostics if r["side"] == "left"]
hand_parts = [p for p in ATLAS["parts"] if p["system"] == "skeletal" and "left" in p["name"].lower() and any(s in p["name"].lower() for s in ["finger", "thumb", "metacarpal", "scaphoid", "triquetral", "pisiform"])]
for panel, (title, axes, depth, facing) in enumerate(views):
    ox = panel * 600
    xx, yy = axes
    lo = .19 if xx == 0 else -.02
    def project(v):
        horizontal = (.34 - v[xx]) if panel == 1 else (v[xx] - lo)
        return (ox + 45 + horizontal * 3400, 75 + (.925 - v[yy]) * 4500)
    draw.text((ox + 30, 25), title, font=font, fill="#163d3a")
    tri = SKIN[FACES]
    keep = (tri[:, :, 0] > .19).all(axis=1) & (tri[:, :, 1] > .70).all(axis=1) & (tri[:, :, 1] < .925).all(axis=1)
    faces = tri[keep]
    for tri3 in faces[np.argsort(faces[:, :, depth].mean(axis=1) * facing)]:
        normal = unit(np.cross(tri3[1] - tri3[0], tri3[2] - tri3[0]))
        shade = int(222 + 17 * abs(normal[depth]))
        draw.polygon([project(v) for v in tri3], fill=(shade, shade-10, shade-19), outline="#d3c9bd")
    for b in hand_parts:
        vs, fs = geometry(b)
        for f in fs[::4]:
            pts = [project(v) for v in vs[f]]
            draw.line(pts + [pts[0]], fill="#a4b7c3", width=1)
    for row in sorted(left_records, key=lambda r: r["position"][1], reverse=True):
        surface_kind = row["evidence"]["validation"]["surface"]
        if panel == 0 and (surface_kind.startswith("dorso") or surface_kind.endswith("Nail")):
            continue
        if panel == 1 and surface_kind == "palmar":
            continue
        p, old = project(row["position"]), project(row["old"])
        if ox + 10 < old[0] < ox + 590:
            draw.line([old, p], fill="#9da9ab", width=1)
            draw.line([(old[0]-3,old[1]-3),(old[0]+3,old[1]+3)], fill="#6f7777", width=2)
        draw.ellipse((p[0]-4,p[1]-4,p[0]+4,p[1]+4), fill="#b42635")
        draw.text((p[0]+5,p[1]-13), row["code"], font=small, fill="#7d1523")
draw.text((30, 1190), "Red: textbook/bone candidate   Grey cross: original source placement   All candidates remain unreviewed.", font=font, fill="#163d3a")
canvas.save(PROJECT / "Docs/Screenshots/hand-placement-anatomy-audit.png")
lines = ["# 手・手関節の位置照合（2026-10-20）", "",
    "基準はユーザー提供『新版 経絡経穴概論 第2版』。本文の部位・取り方を一穴ずつ照合し、対応するモデル内の指骨・中手骨・手根骨・腱へ登録した。原典にはこの人体モデルのXYZ座標はなく、以下は教科書の記述を満たすよう求めた3D配置候補であり、精密な取穴位置の審査完了を意味しない。", "",
    "- 対象：手・手関節23穴、左右46点。元の教科書・JICカタログ・解剖形状は変更していない。",
    "- 母指／示指／中指／薬指／小指、橈側／尺側、掌側／背側、関節の近位／遠位を検証した。骨の中点と腱の断面を使い、近い皮膚へ吸着するだけの方法を置き換えた。",
    "- 爪甲角、赤白肉際、横紋、握拳時の陥凹はモデルに明示されていない。これらの精密位置は未確定であり、アプリの『3D位置の根拠と確認状況』と学習画面に表示する。爪周囲5穴は指・側の修正に留まる暫定候補。",
    "- 労宮：Wikipediaに第3・第4中手骨間という記載があるが、提供教科書の第2・第3中手骨間を採用。中衝も爪根部の別部位と混同せず、提供教科書の中指先端中央を採用した。", "",
    "## 一穴ごとの根拠", "", "移動量は元の未審査カタログ座標からの距離であり、精度を表す数値ではない。", "",
    "| 経穴 | 教科書の部位 | 原文行 | 元データからの移動（左／右） | モデルで残る制限 |",
    "|---|---|---|---|---|"]
for row in left_records:
    code = row["code"]; other = next(r for r in diagnostics if r["code"] == code and r["side"] == "right")
    e = row["evidence"]
    lines.append(f"| {code} {CAT[code]['name']} | {BOOK[code]['locationText'].replace('|', '/')} | {e['textbookStartLine']}–{e['textbookEndLine']} | {row['shiftMM']:.1f}／{other['shiftMM']:.1f} mm | {e['limitations']} |")
lines += ["", "## 補助照合した資料", ""]
lines += [f"- [{name}]({url})" for name, url in zip(["手の太陰肺経", "手の陽明大腸経", "手の少陰心経", "手の太陽小腸経", "手の厥陰心包経", "手の少陽三焦経"], WIKI.values())]
lines += ["", "## 全身についての確認範囲", "",
    "362定義のうち358定義に提供教科書本文が対応する。BL64・KI2・SP4はOCRコード未確定、GV24+はカタログ版の差異があり、自動対応させていない。手23穴以外の339定義は今回一穴ごとの3D骨指標登録を行っていない。全身の取穴精度を確認済みとは表示しない。全件の照合状態と元データの左右矛盾は HAND_PLACEMENT_AUDIT.json に記録した。", "",
    "![モデル内の骨と配置候補](Screenshots/hand-placement-anatomy-audit.png)", ""]
(PROJECT / "Docs/HAND_PLACEMENT_REVIEW.md").write_text("\n".join(lines))
print(f"Generated {len(records)} hand/wrist candidates with source lines, bone IDs and limitations.")
