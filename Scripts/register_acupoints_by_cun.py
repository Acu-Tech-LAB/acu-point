#!/usr/bin/env python3
"""Re-registers limb and trunk display anchors from anatomical landmarks and proportional cun.

Principle: a meridian is drawn point to point, and its positions hang on landmark points.
  1. Landmarks come from the model's own bones (malleoli, patella, olecranon, acromion, sternum, pubis)
     or from points defined at a joint crease, checked against those bones.
  2. A segment's length per cun is its span in the proportional table (骨度法) on this model.
  3. A point stated as "landmark + direction + cun" gets that height (or width), keeps its place around
     the limb, and is placed on the skin. A point stated to lie on a line between two points takes its
     place around the limb from those two points.
  4. A limb point whose statement names a face (前外側, 後内側...) and that lies on another face is turned
     to the stated face. Landmark points at the wrist and elbow are placed from the bones themselves.
  5. Hand and foot points name bones, not distances. Each is placed from those bones (metacarpal, phalanx,
     tarsal) on its own side: a point in or between the bones, then the skin along the stated direction.

Only `App/Resources/Acupoints/jicio-meridian-surface.json` changes. The standard catalog stays read-only
and keeps the source coordinates. Points with no measurable statement are not moved; they are listed.
Every result is a computed teaching position, unreviewed until a qualified reviewer signs it off.

Run from the Acu-Points directory. Input is always the backup, so a rerun is idempotent.
"""
import collections
import csv
import json
import math
import re
import shutil
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
PACKS = ROOT / "Content/AnatomyPacks"
CATALOG = ROOT / "App/Resources/Acupoints/jicio-acupoints.json"
SURFACE = ROOT / "App/Resources/Acupoints/jicio-meridian-surface.json"
BACKUP = ROOT / "Docs/CorrectionBackups/jicio-meridian-surface-before-cun-registration.json"
TEXTBOOK = ROOT / "Docs/CommercialHold/2026-10-24/textbook-lessons.json"
REPORT_CSV = ROOT / "Docs/ACUPOINT_POSITION_REGISTRATION.csv"
REPORT_JSON = ROOT / "Docs/ACUPOINT_POSITION_REGISTRATION.json"

MOVE_THRESHOLD_MM = 5.0
PATH_OFFSET_M = 0.0035
PATH_STEP_MM = 15.0
PATH_MAX_SNAP_MM = 30.0
OCR = str.maketrans({"侧": "側", "腾": "臍", "藤": "膝", "盖": "蓋"})
CLAUSE = re.compile(r"([぀-ヿ一-鿿]{2,14}?)の?(上方|下方|外方)(\d+(?:\.\d+)?寸(?:\d+分)?|\d+分)")
LANDMARKS = ["手関節掌側横紋", "手関節背側横紋", "肘窩横紋", "肘頭", "腋窩横紋前端", "腋窩横紋後端", "曲池", "犢鼻", "外果尖", "内果尖", "崑崙",
             "太渓", "陰陵泉", "膝窩横紋", "膝蓋骨底内端", "膝蓋骨底", "殿溝", "気衝", "臍中央", "胸骨体下端", "頸切痕", "頸窩", "肩峰角", "前正中線", "正中仙骨稜", "後正中線"]
# A statement that the point lies on the line between two points fixes its place around the limb.
# The same holds for points placed by the same tendons or the same edge of a bone along a segment.
LINE_POINTS = {**{f"LI{n}": ("LI5", "LI11") for n in range(6, 11)}, **{f"ST{n}": ("ST35", "ST41") for n in range(36, 40)}, "LU6": ("LU5", "LU9"),
               **{f"PC{n}": ("PC3", "PC7") for n in (4, 5, 6)}, **{f"HT{n}": ("HT3", "HT7") for n in (4, 5, 6)},
               "SI6": ("SI5", "SI8"), "SI7": ("SI5", "SI8"), **{f"TE{n}": ("TE4", "TE10") for n in (5, 6, 8, 9)},
               **{f"SP{n}": ("SP5", "SP9") for n in (6, 7, 8)}}
# Both records of KI3 sit on the opposite side in the source; each takes its mirror image.
MIRRORED_IN_SOURCE = {"KI3"}


def to_mm(p):
    return np.array([p[0] * 1000, -(p[2] + 0.1) * 1000, (p[1] - 0.0781112) * 1000])


def to_stage(p):
    return [float(p[0]) * 0.001, float(p[2]) * 0.001 + 0.0781112, float(-p[1]) * 0.001 - 0.1]


def normal_to_mm(n):
    return np.array([n[0], -n[2], n[1]])


def normal_to_stage(n):
    return [float(n[0]), float(n[2]), float(-n[1])]


def cun_value(text):
    match = re.fullmatch(r"(?:(\d+(?:\.\d+)?)寸)?(?:(\d+)分)?", text)
    return float(match.group(1) or 0) + int(match.group(2) or 0) / 10


def parse(text):
    found = []
    for words, direction, amount in CLAUSE.findall(text.translate(OCR)):
        known = next((name for name in LANDMARKS if words.endswith(name)), None)
        if known:
            found.append((known, direction, cun_value(amount)))
    return found


class Skin:
    def __init__(self):
        manifest = json.loads((PACKS / "right_lower_leg/manifest.json").read_text(encoding="utf8"))
        skin = next(s for s in manifest["structures"] if s["structureID"] == manifest["contactSurfaceStructureID"])
        ref = skin["compute"]
        data = (PACKS / "right_lower_leg" / manifest["computeFile"]).read_bytes()
        self.vertices = np.frombuffer(data, dtype="<f4", count=ref["vertexCount"] * 3, offset=ref["vertexByteOffset"]).reshape(-1, 3).astype(float)
        indices = np.frombuffer(data, dtype="<u4", count=ref["triangleCount"] * 3, offset=ref["indexByteOffset"]).reshape(-1, 3)
        self.triangles = indices[(indices[:, 0] != indices[:, 1]) & (indices[:, 1] != indices[:, 2]) & (indices[:, 0] != indices[:, 2])]
        self.corners = self.vertices[self.triangles]
        self.lowest = self.vertices[:, 2].min()

    def section(self, height, side):
        """Skin outline at a height on one side of the body, as segments in the horizontal plane."""
        corners = self.corners
        keep = (corners[:, :, 2].min(axis=1) < height) & (corners[:, :, 2].max(axis=1) >= height)
        segments, tris = [], np.nonzero(keep)[0]
        for index in tris:
            crossings = []
            for a, b in ((0, 1), (1, 2), (2, 0)):
                pa, pb = corners[index, a], corners[index, b]
                if (pa[2] < height) != (pb[2] < height):
                    t = (height - pa[2]) / (pb[2] - pa[2])
                    crossings.append((pa + (pb - pa) * t)[:2])
            if len(crossings) == 2:
                segments.append(crossings)
        segments = np.array(segments)
        sign = -1 if side == "right" else 1
        return segments[(segments[:, :, 0].mean(axis=1) * sign) > 0]

    def limb_section(self, height, side, near, radius):
        """The closed loop around `near`, so the torso or the other limb cannot take over."""
        segments = self.section(height, side)
        center = np.array(near[:2])
        chosen = segments
        for _ in range(4):
            mids = segments.mean(axis=1)
            chosen = segments[np.linalg.norm(mids - center, axis=1) < radius]
            if len(chosen) == 0:
                raise RuntimeError(f"no skin near {near} at {height}")
            lengths = np.linalg.norm(chosen[:, 1] - chosen[:, 0], axis=1)
            center = (chosen.mean(axis=1) * lengths[:, None]).sum(axis=0) / lengths.sum()
        return chosen, center

    def along_ray(self, segments, center, angle):
        """Outermost hit of a ray from the limb center."""
        direction = np.array([math.cos(angle), math.sin(angle)])
        best = None
        for a, b in segments:
            edge = b - a
            denominator = direction[0] * edge[1] - direction[1] * edge[0]
            if abs(denominator) < 1e-12:
                continue
            offset = a - center
            t = (offset[0] * edge[1] - offset[1] * edge[0]) / denominator
            u = (offset[0] * direction[1] - offset[1] * direction[0]) / denominator
            if t > 0 and -1e-6 <= u <= 1 + 1e-6 and (best is None or t > best):
                best = t
        return None if best is None else center + direction * best

    def closest(self, point, hint):
        """Nearest skin point near `point`, with an outward normal agreeing with `hint`."""
        centers = np.linalg.norm(self.corners.mean(axis=1) - point, axis=1)
        nearby = np.nonzero(centers < 45)[0]
        if len(nearby) == 0:
            nearby = np.nonzero(centers < 120)[0]
        best = (None, math.inf, None)
        for index in nearby:
            a, b, c = self.corners[index]
            ab, ac = b - a, c - a
            normal = np.cross(ab, ac)
            area = np.linalg.norm(normal)
            if area < 1e-9:
                continue
            normal = normal / area
            hit = point - normal * np.dot(point - a, normal)
            v0, v1, v2 = ab, ac, hit - a
            d00, d01, d11, d20, d21 = v0 @ v0, v0 @ v1, v1 @ v1, v2 @ v0, v2 @ v1
            denominator = d00 * d11 - d01 * d01
            v = (d11 * d20 - d01 * d21) / denominator
            w = (d00 * d21 - d01 * d20) / denominator
            v, w = max(0, min(1, v)), max(0, min(1 - max(0, min(1, v)), w))
            hit = a + ab * v + ac * w
            distance = np.linalg.norm(hit - point)
            if distance < best[1]:
                best = (hit, distance, normal if normal @ hint >= 0 else -normal)
        return best[0], best[2]

    def ray(self, origin, direction):
        """First skin hit along a ray, with the normal facing the ray's origin side outward."""
        direction = direction / np.linalg.norm(direction)
        a, ab, ac = self.corners[:, 0], self.corners[:, 1] - self.corners[:, 0], self.corners[:, 2] - self.corners[:, 0]
        p = np.cross(direction, ac)
        det = np.einsum("ij,ij->i", ab, p)
        with np.errstate(divide="ignore", invalid="ignore"):
            to_origin = origin - a
            u = np.einsum("ij,ij->i", to_origin, p) / det
            q = np.cross(to_origin, ab)
            v = q @ direction / det
            t = np.einsum("ij,ij->i", ac, q) / det
        hits = np.nonzero((np.abs(det) > 1e-9) & (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 0))[0]
        if len(hits) == 0:
            raise RuntimeError(f"no skin along {direction} from {origin}")
        index = hits[np.argmin(t[hits])]
        normal = np.cross(ab[index], ac[index])
        normal = normal / np.linalg.norm(normal)
        return origin + direction * t[index], normal if normal @ direction >= 0 else -normal, float(t[index])

    def front_or_back(self, x, height, near_y, facing_back):
        """First skin hit along the antero-posterior axis, from outside the body."""
        corners = self.corners
        keep = (corners[:, :, 2].min(axis=1) <= height) & (corners[:, :, 2].max(axis=1) >= height) & (corners[:, :, 0].min(axis=1) <= x) & (corners[:, :, 0].max(axis=1) >= x)
        hits = []
        for a, b, c in corners[keep]:
            denominator = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
            if abs(denominator) < 1e-9:
                continue
            u = ((b[2] - c[2]) * (x - c[0]) + (c[0] - b[0]) * (height - c[2])) / denominator
            v = ((c[2] - a[2]) * (x - c[0]) + (a[0] - c[0]) * (height - c[2])) / denominator
            if u >= 0 and v >= 0 and u + v <= 1:
                hits.append(u * a[1] + v * b[1] + (1 - u - v) * c[1])
        if not hits:
            return None
        return max(hits) if facing_back else min(hits)


def bone_vertices(pack, name):
    """Compute vertices of one named bone, for landmarks that bounds alone cannot give."""
    manifest = json.loads((PACKS / pack / "manifest.json").read_text(encoding="utf8"))
    structure = next((s for s in manifest["structures"] if (s.get("nameJA") or "") == name), None)
    if structure is None:
        return None
    ref = structure["compute"]
    data = (PACKS / pack / manifest["computeFile"]).read_bytes()
    return np.frombuffer(data, dtype="<f4", count=ref["vertexCount"] * 3, offset=ref["vertexByteOffset"]).reshape(-1, 3).astype(float)


class LongBone:
    """A metacarpal, metatarsal or phalanx: t runs from its proximal end (0) to its distal end (1)."""

    def __init__(self, vertices, toward):
        self.vertices = vertices
        self.center = vertices.mean(axis=0)
        self.axis = np.linalg.svd(vertices - self.center, full_matrices=False)[2][0]
        if self.axis @ (toward - self.center) < 0:
            self.axis = -self.axis
        self.along = (vertices - self.center) @ self.axis
        self.low, self.high = self.along.min(), self.along.max()

    def at(self, t):
        return self.center + self.axis * (self.low + (self.high - self.low) * t)

    def across(self, direction):
        """A direction made perpendicular to the bone, so a ray leaves it sideways."""
        flat = direction - self.axis * (direction @ self.axis)
        return flat / np.linalg.norm(flat)


def unit(vector):
    return vector / np.linalg.norm(vector)


def digit_bones(pack, prefix, palm_name, digit_names):
    """Palm or sole bone, proximal and distal phalanx of each digit, keyed by digit number."""
    found = {}
    for number, digit in digit_names.items():
        palm = bone_vertices(pack, f"{prefix}第{number}{palm_name}")
        proximal = bone_vertices(pack, f"{prefix}{digit}の基節骨")
        distal = bone_vertices(pack, f"{prefix}{digit}の末節骨")
        found[number] = {"palm": LongBone(palm, proximal.mean(axis=0)), "proximal": LongBone(proximal, distal.mean(axis=0)),
                         "distal": LongBone(distal, 2 * distal.mean(axis=0) - proximal.mean(axis=0))}
    return found


# What each hand and foot point is placed from, in the words of its statement.
HAND_FOOT_BASIS = {
    "LU9": "橈骨茎状突起の掌橈側（横紋の高さ）", "LU10": "第1中手骨中点の橈側", "LU11": "母指末節骨の橈側・爪甲角", "LI1": "示指末節骨の橈側・爪甲角",
    "LI2": "示指基節骨底の橈側", "LI3": "第2中手骨頭の近位橈側", "LI4": "第2中手骨中点の橈側", "PC7": "橈骨と尺骨の中央の掌側（横紋の高さ）",
    "PC8": "第2・3中手骨間（骨頭の近位）の掌側", "PC9": "中指末節骨の先端", "HT7": "尺骨の掌尺側（横紋の高さ）", "HT8": "第4・5中手骨間（第5骨頭の近位）の掌側",
    "HT9": "小指末節骨の橈側・爪甲角", "SI1": "小指末節骨の尺側・爪甲角", "SI2": "小指基節骨底の尺側", "SI3": "第5中手骨頭の近位尺側",
    "SI4": "第5中手骨底と三角骨の間の尺側", "TE1": "薬指末節骨の尺側・爪甲角", "TE2": "薬指・小指の基節骨底の間の背側", "TE3": "第4・5中手骨間（骨頭の近位）の背側",
    "TE4": "橈骨と尺骨の間の背側（横紋の高さ）", "ST41": "距骨滑車の前縁（内果と外果の中央）", "ST42": "第2中足骨底と中間楔状骨の間の背側", "ST43": "第2・3中足骨間（骨頭の近位）の背側",
    "ST44": "第2・3趾の基節骨底の間の背側", "ST45": "第2趾末節骨の外側・爪甲角", "SP1": "母趾末節骨の内側・爪甲角", "SP2": "母趾基節骨底の内側",
    "SP3": "第1中足骨頭の近位内側", "SP4": "第1中足骨底の前下方", "SP5": "舟状骨粗面と内果尖の中点", "KI1": "第2・3趾間と踵を結ぶ線の前3分の1（足底）",
    "KI2": "舟状骨粗面の下方", "KI4": "太渓と踵骨後上縁の中点", "KI5": "太渓の下方1寸", "KI6": "内果尖の下方1寸", "BL61": "崑崙の下方・踵骨外側", "BL63": "第5中足骨粗面の後方（立方骨の下方）", "BL64": "第5中足骨粗面の遠位",
    "BL65": "第5中足骨頭の近位外側", "BL66": "第5趾基節骨底の外側", "BL67": "第5趾末節骨の外側・爪甲角", "GB40": "腓骨下端の前下方", "GB41": "第4・5中足骨底の遠位の間の背側",
    "GB42": "第4・5中足骨間（骨頭の近位）の背側", "GB43": "第4・5趾の基節骨底の間の背側", "GB44": "第4趾末節骨の外側・爪甲角", "LR1": "母趾末節骨の外側・爪甲角",
    "LR2": "第1・2趾の基節骨底の間の背側", "LR3": "第1・2中足骨底の遠位の間の背側", "LR4": "脛骨下端（内果尖）の前方",
}


def spinous_process(name, pack):
    """Upper and lower edge of the spinous process: the vertebra's rearmost part near the midline."""
    vertices = bone_vertices(pack, name)
    if vertices is None:
        return None
    tip = vertices[(np.abs(vertices[:, 0]) < 8) & (vertices[:, 1] > vertices[:, 1].max() - 16)]
    return (float(tip[:, 2].max()), float(tip[:, 2].min())) if len(tip) else None


def rib_edges(number, x):
    """Height range of a rib and its cartilage at a distance from the midline, on the front of the chest."""
    heights = []
    for name in (f"右第{number}肋骨", f"右第{number}肋軟骨"):
        vertices = bone_vertices("thorax_back", name)
        if vertices is not None:
            near = vertices[(np.abs(np.abs(vertices[:, 0]) - x) < 6) & (vertices[:, 1] < -90)]
            heights.extend(near[:, 2].tolist())
    return (max(heights), min(heights)) if heights else None


def intercostal_height(number, x):
    """Middle of the gap below rib `number`. The upper ribs turn back before the outer lines,
    so where a rib does not reach this width the gap is read at the farthest width it does."""
    x = max(x, 22)
    while x >= 22:
        upper, lower = rib_edges(number, x), rib_edges(number + 1, x)
        if upper and lower:
            return (upper[1] + lower[0]) / 2
        x -= 8
    return None


def bones():
    found = {}
    wanted = {"脛骨": "tibia", "腓骨": "fibula", "膝蓋骨": "patella", "尺骨": "ulna", "橈骨": "radius", "上腕骨": "humerus", "肩甲骨": "scapula"}
    for pack in PACKS.iterdir():
        if not (pack / "manifest.json").exists():
            continue
        for s in json.loads((pack / "manifest.json").read_text(encoding="utf8"))["structures"]:
            name = s.get("nameJA") or ""
            if s["tissueKind"] == "bone":
                for ja, key in wanted.items():
                    if name in (f"右{ja}", f"左{ja}"):
                        found[(key, "right" if name[0] == "右" else "left")] = s["boundsMM"]
                if name in ("胸骨体", "胸骨柄"):
                    found[name] = s["boundsMM"]
                if name in ("右鎖骨", "左鎖骨"):
                    found[("clavicle", "right" if name[0] == "右" else "left")] = s["boundsMM"]
                if name in ("右恥骨", "左恥骨", "右寛骨", "左寛骨"):
                    found.setdefault(name, s["boundsMM"])
    return found


def anterior_axillary_fold(skin, side):
    """腋窩横紋前端: where the front of the hanging arm meets the chest.

    Its height is the lower edge of the pectoralis major where the muscle reaches the arm (the anterior
    axillary fold). Across, it is the crease on the front skin at that height: walking from the humerus
    toward the midline, the flat front of the arm turns into the slope of the chest.
    """
    prefix, medial = ("右", 1.0) if side == "right" else ("左", -1.0)
    pectoral = np.vstack([bone_vertices("thorax_back", f"{prefix}大胸筋の{part}") for part in ("腹部", "胸肋部")])
    humerus = bone_vertices(f"{side}_upper_limb", f"{prefix}上腕骨")
    height = None
    for _ in range(3):
        probe = height if height is not None else float(pectoral[:, 2].min() + pectoral[:, 2].max()) / 2
        level = humerus[np.abs(humerus[:, 2] - probe) < 6]
        inner = float(level[np.argmax(level[:, 0] * medial)][0])
        # The part of the muscle over the arm, not the chest wall.
        over_arm = pectoral[(pectoral[:, 0] - inner) * medial < 15]
        height = float(over_arm[:, 2].min())
    level = humerus[np.abs(humerus[:, 2] - height) < 6]
    inner = float(level[np.argmax(level[:, 0] * medial)][0])
    xs = [inner + medial * dx for dx in range(-15, 60, 2)]
    ys = [skin.front_or_back(x, height, 0, False) for x in xs]
    crease = None
    for i in range(len(xs) - 1):
        if ys[i] is not None and ys[i + 1] is not None and ys[i + 1] < ys[i] - 3 and (xs[i] - inner) * medial > -10:
            crease = i
            break
    if crease is None:
        raise RuntimeError(f"no axillary crease on the {side} side at {height:.0f} mm")
    seed = np.array([xs[crease], ys[crease], height])
    hit, normal = skin.closest(seed, np.array([medial * 0.3, -1.0, 0.0]))
    return hit, normal


def posterior_axillary_fold(skin, side, start, stop):
    """腋窩横紋後端: the top end of the crease between the back of the hanging arm and the back.

    The model has no latissimus dorsi, and teres major sits above the skin's crease, so the skin decides:
    walking from the humerus toward the midline on the back, the arm's back surface dips into a crease
    and rises onto the back. The fold's end is the highest level where that dip is 5 mm deep.
    """
    prefix, medial = ("右", 1.0) if side == "right" else ("左", -1.0)
    humerus = bone_vertices(f"{side}_upper_limb", f"{prefix}上腕骨")
    for height in np.arange(start, stop, -2.0):
        level = humerus[np.abs(humerus[:, 2] - height) < 6]
        if len(level) == 0:
            continue
        inner = float(level[np.argmax(level[:, 0] * medial)][0])
        xs = [inner + medial * dx for dx in range(-10, 60, 2)]
        ys = [skin.front_or_back(x, height, 0, True) for x in xs]
        for i in range(len(xs) - 1):
            if ys[i] is None or ys[i + 1] is None:
                break
            if ys[i + 1] > ys[i] + 3:
                arm = max(y for y in ys[:i + 1] if y is not None)
                if arm - ys[i] >= 5:
                    hit, normal = skin.closest(np.array([xs[i], ys[i], height]), np.array([medial * 0.3, 1.0, 0.0]))
                    return hit, normal
                break
    raise RuntimeError(f"no posterior axillary crease on the {side} side")


FACE_REGION = re.compile(r"^(前腕|上腕|肘|手関節|下腿|大腿部?|膝|足関節)(.{0,6})")
# Wide on purpose: a statement's first words name a broad face ("下腿外側"), and its later words can
# narrow it ("腓骨の前方"). Only a point plainly on another face is turned.
FACE_TOLERANCE_DEGREES = 70


def stated_direction(text, side):
    """The horizontal direction a limb statement names, or None if it names no face."""
    head = text.split("、")[0]
    match = FACE_REGION.match(head)
    if not match:
        return None
    words = match.group(2)
    medial_sign = 1 if side == "right" else -1
    vector = np.zeros(2)
    if "前" in words:
        vector[1] -= 1
    if "後" in words:
        vector[1] += 1
    if "内側" in words or "尺側" in words or "脛側" in words:
        vector[0] += medial_sign
    if "外側" in words or "橈側" in words:
        vector[0] -= medial_sign
    length = np.linalg.norm(vector)
    return None if length == 0 else vector / length


def main():
    BACKUP.parent.mkdir(parents=True, exist_ok=True)
    if not BACKUP.exists():
        shutil.copyfile(SURFACE, BACKUP)
    surface = json.loads(BACKUP.read_text(encoding="utf8"))
    catalog = json.loads(CATALOG.read_text(encoding="utf8"))["points"]
    textbook = {item["code"]: item for item in json.loads(TEXTBOOK.read_text(encoding="utf8"))["lessons"]}
    anchors = {item["key"]: item["target"] for item in surface["points"]}
    skin, bone = Skin(), bones()

    before, normals, point_by_code = {}, {}, {p["code"]: p for p in catalog}
    for point in catalog:
        for location in point["locations"]:
            target = anchors.get(location["id"])
            before[(point["code"], location["side"])] = to_mm(target["position"] if target else location["positionSource"])
            normals[(point["code"], location["side"])] = normal_to_mm(target["normal"] if target else location["normalSource"])
    # Heights do not depend on which side a record is filed under.
    position = dict(before)
    for code in MIRRORED_IN_SOURCE:
        position[(code, "right")], position[(code, "left")] = before[(code, "left")], before[(code, "right")]
        normals[(code, "right")], normals[(code, "left")] = normals[(code, "left")], normals[(code, "right")]

    moved, rows = {}, []
    face_changes = []

    def limb_radius(height):
        return 62 if height > 700 else 105

    def place_toward(code, side, height, direction=None, toward=None, near=None):
        """Puts a point on the limb's skin at a height, facing a direction or a bone position."""
        seed = near if near is not None else position[(code, side)]
        segments, center = skin.limb_section(height, side, seed, limb_radius(height))
        vector = direction if direction is not None else (np.array(toward[:2]) - center)
        angle = math.atan2(vector[1], vector[0])
        outline = skin.along_ray(segments, center, angle)
        hit, normal = skin.closest(np.array([outline[0], outline[1], height]), np.array([math.cos(angle), math.sin(angle), 0.0]))
        position[(code, side)], normals[(code, side)] = hit, normal
        moved[(code, side)] = (hit, normal)

    def lowest(vertices):
        return vertices[np.argmin(vertices[:, 2])]

    # Wrist and elbow landmarks from the bones. The source repeats one position for several of them.
    for side in ("right", "left"):
        pack, prefix = ("right_upper_limb", "右") if side == "right" else ("left_upper_limb", "左")
        medial = 1 if side == "right" else -1
        radius, ulna = bone_vertices(pack, f"{prefix}橈骨"), bone_vertices(pack, f"{prefix}尺骨")
        humerus = bone_vertices(pack, f"{prefix}上腕骨")
        biceps = bone_vertices(pack, f"{prefix}上腕二頭筋")
        near_elbow = humerus[humerus[:, 2] < 1075]
        lateral_epicondyle = near_elbow[np.argmin(near_elbow[:, 0] * medial)]
        medial_epicondyle = near_elbow[np.argmax(near_elbow[:, 0] * medial)]
        olecranon = ulna[np.argmax(ulna[:, 2])]
        crease = position[("LU5", side)][2]
        tendon_x = float(biceps[np.abs(biceps[:, 2] - crease) < 12][:, 0].mean()) if biceps is not None else (lateral_epicondyle[0] + medial_epicondyle[0]) / 2
        anterior = float(near_elbow[:, 1].min())
        center_seed = np.array([(lateral_epicondyle[0] + medial_epicondyle[0]) / 2, -80.0, crease])
        place_toward("LI5", side, position[("LI5", side)][2], toward=lowest(radius), near=lowest(radius))
        place_toward("SI5", side, position[("SI5", side)][2], direction=np.array([medial, 1.0]), near=lowest(ulna))
        place_toward("LU5", side, crease, toward=(tendon_x - medial * 14, anterior - 10), near=center_seed)
        place_toward("PC3", side, crease, toward=(tendon_x + medial * 14, anterior - 10), near=center_seed)
        place_toward("HT3", side, crease, toward=(medial_epicondyle[0], medial_epicondyle[1]), near=center_seed)
        place_toward("SI8", side, position[("SI8", side)][2], toward=((olecranon[0] + medial_epicondyle[0]) / 2, (olecranon[1] + medial_epicondyle[1]) / 2 + 12), near=center_seed)
        for code in ("TE10", "TE11"):
            place_toward(code, side, position[(code, side)][2], toward=(olecranon[0], olecranon[1] + 12), near=center_seed)
    # 曲泉 is the medial end of the popliteal crease, not the front of the knee.
    for side, medial in (("right", 1), ("left", -1)):
        place_toward("LR8", side, position[("LR8", side)][2], direction=np.array([float(medial), 0.0]))

    # Hands and feet from their own bones, each side separately: a finger's width of error is another finger.
    NAIL = 0.4  # along the distal phalanx: the height of the nail's base.
    placed_from_bones, placement_rays = set(), []

    def put(code, side, origin, direction):
        hit, normal, travel = skin.ray(origin, direction)
        position[(code, side)], normals[(code, side)] = hit, normal
        moved[(code, side)] = (hit, normal)
        placed_from_bones.add((code, side))
        placement_rays.append({"コード": code, "側": side, "骨から皮膚_mm": round(travel, 1)})

    for side in ("right", "left"):
        arm, foot, prefix = ("right_upper_limb", "right_lower_leg", "右") if side == "right" else ("left_upper_limb", "left_lower_leg", "左")
        fingers = digit_bones(arm, prefix, "中手骨", {1: "母指", 2: "示指", 3: "中指", 4: "薬指", 5: "小指"})
        radial = unit(fingers[2]["palm"].at(1) - fingers[5]["palm"].at(1))
        wrist_distal = unit(fingers[3]["palm"].center - (lowest(bone_vertices(arm, f"{prefix}橈骨")) + lowest(bone_vertices(arm, f"{prefix}尺骨"))) / 2)
        triquetrum = bone_vertices(arm, f"{prefix}三角骨").mean(axis=0)
        # The pisiform sits on the palm side of the triquetrum, which tells palm from back on either hand.
        palmar = bone_vertices(arm, f"{prefix}豆状骨").mean(axis=0) - triquetrum
        palmar = palmar - wrist_distal * (palmar @ wrist_distal) - radial * (palmar @ radial)
        palmar = unit(palmar)
        dorsal = -palmar
        ulnar = -radial
        thumb = fingers[1]
        # The thumb is turned. Its distal phalanx is flat, so its thinnest axis is the nail's direction.
        thumb_nail = np.linalg.svd(thumb["distal"].vertices - thumb["distal"].center, full_matrices=False)[2][2]
        thumb_nail = thumb_nail if thumb_nail @ radial > 0 else -thumb_nail
        thumb_radial = unit(np.cross(thumb["distal"].axis, thumb_nail))
        thumb_radial = thumb_radial if thumb_radial @ palmar > 0 else -thumb_radial

        def between(a, b, t, kind="palm"):
            return (fingers[a][kind].at(t) + fingers[b][kind].at(t)) / 2

        def flat(vector):
            return np.array([vector[0], vector[1]])

        put("LU10", side, thumb["palm"].at(0.5), thumb["palm"].across(thumb_radial))
        put("LU11", side, thumb["distal"].at(NAIL), thumb["distal"].across(thumb_radial + thumb_nail * 0.5))
        put("LI1", side, fingers[2]["distal"].at(NAIL), fingers[2]["distal"].across(radial + dorsal * 0.5))
        put("LI2", side, fingers[2]["proximal"].at(0.12), fingers[2]["proximal"].across(radial))
        put("LI3", side, fingers[2]["palm"].at(0.85), fingers[2]["palm"].across(radial))
        put("LI4", side, fingers[2]["palm"].at(0.5), fingers[2]["palm"].across(radial + dorsal * 0.5))
        put("PC8", side, between(2, 3, 0.85), palmar)
        put("PC9", side, fingers[3]["distal"].at(0.7), fingers[3]["distal"].axis)
        put("HT8", side, between(4, 5, 0.85), palmar)
        put("HT9", side, fingers[5]["distal"].at(NAIL), fingers[5]["distal"].across(radial + dorsal * 0.5))
        put("SI1", side, fingers[5]["distal"].at(NAIL), fingers[5]["distal"].across(ulnar + dorsal * 0.5))
        put("SI2", side, fingers[5]["proximal"].at(0.12), fingers[5]["proximal"].across(ulnar))
        put("SI3", side, fingers[5]["palm"].at(0.85), fingers[5]["palm"].across(ulnar))
        put("SI4", side, (fingers[5]["palm"].at(0) + triquetrum) / 2, ulnar)
        put("TE1", side, fingers[4]["distal"].at(NAIL), fingers[4]["distal"].across(ulnar + dorsal * 0.5))
        put("TE2", side, between(4, 5, 0.08, "proximal"), dorsal)
        put("TE3", side, between(4, 5, 0.8), dorsal)
        # The wrist crease keeps its height: the forearm's cun is measured from it.
        center = (lowest(bone_vertices(arm, f"{prefix}橈骨")) + lowest(bone_vertices(arm, f"{prefix}尺骨"))) / 2
        crease = np.mean([position[(code, side)][2] for code in ("LU9", "PC7", "HT7")])
        for code, direction in (("LU9", palmar * 0.7 + radial * 0.7), ("PC7", palmar), ("HT7", palmar * 0.8 + ulnar * 0.6), ("TE4", dorsal + ulnar * 0.2)):
            place_toward(code, side, crease if code != "TE4" else position[(code, side)][2], direction=flat(direction), near=center)
            placed_from_bones.add((code, side))

        toes = digit_bones(foot, prefix, "中足骨", {1: "母趾", 2: "第2趾", 3: "第3趾", 4: "第4趾", 5: "第5趾"})
        tibia, fibula = bone_vertices(foot, f"{prefix}脛骨"), bone_vertices(foot, f"{prefix}腓骨")
        talus, calcaneus = bone_vertices(foot, f"{prefix}距骨"), bone_vertices(foot, f"{prefix}踵骨")
        navicular = bone_vertices(foot, f"{prefix}舟状骨［足の］")
        cuneiform = bone_vertices(foot, f"{prefix}中間楔状骨")
        up = np.array([0.0, 0.0, 1.0])
        medial = unit(toes[1]["palm"].center - toes[5]["palm"].center)
        lateral = -medial
        forward = unit(toes[2]["palm"].axis * np.array([1, 1, 0]))
        sideways = unit(np.array([-forward[1], forward[0], 0.0]))
        sideways = sideways if sideways @ medial > 0 else -sideways
        sole_side = sideways * 0.95 - up * 0.3  # toward the border of the sole on the medial side
        outer_sole_side = -sideways * 0.95 - up * 0.3
        medial_tip, lateral_tip = lowest(tibia), lowest(fibula)

        def toe_gap(a, b, t, kind="palm"):
            return (toes[a][kind].at(t) + toes[b][kind].at(t)) / 2

        def dorsum(bone):
            return bone.across(up)

        # The dorsum slopes away, so the joint's front edge is carried up the slope to the crease.
        talus_front = talus[np.argmax(talus @ (up + forward))]
        put("ST41", side, np.array([(medial_tip[0] + lateral_tip[0]) / 2, talus_front[1], talus_front[2]]), forward + up)
        put("ST42", side, (toes[2]["palm"].at(0) + cuneiform.mean(axis=0)) / 2, dorsum(toes[2]["palm"]))
        put("ST43", side, toe_gap(2, 3, 0.8), dorsum(toes[2]["palm"]))
        put("ST44", side, toe_gap(2, 3, 0.08, "proximal"), dorsum(toes[2]["proximal"]))
        put("ST45", side, toes[2]["distal"].at(NAIL), toes[2]["distal"].across(lateral + up))
        put("SP1", side, toes[1]["distal"].at(NAIL), toes[1]["distal"].across(medial + up))
        put("SP2", side, toes[1]["proximal"].at(0.12), toes[1]["proximal"].across(sole_side))
        put("SP3", side, toes[1]["palm"].at(0.85), toes[1]["palm"].across(sole_side))
        put("SP4", side, toes[1]["palm"].at(0.12), toes[1]["palm"].across(medial - up * 0.6))
        tuberosity = navicular[np.argmax(navicular @ sideways)]
        put("SP5", side, (tuberosity + medial_tip) / 2 - sideways * 20, sideways)
        put("KI2", side, tuberosity - up * 10 - sideways * 20, sideways)
        web = toe_gap(2, 3, 0.0, "proximal")
        heel = calcaneus[np.argmax(calcaneus[:, 1] - calcaneus[:, 2])]
        sole = web + (heel - web) / 3
        put("KI1", side, np.array([sole[0], sole[1], skin.lowest + 25]), -up)
        # 太渓 and 崑崙 are halfway from the malleolus to the Achilles tendon.
        section = skin.section(medial_tip[2], side)
        near = section[np.linalg.norm(section.mean(axis=1) - medial_tip[:2], axis=1) < 90].reshape(-1, 2)
        rear = near[np.argmax(near[:, 1])]
        taixi = np.array([(medial_tip[0] + rear[0]) / 2, (medial_tip[1] + rear[1]) / 2, medial_tip[2]])
        calcaneus_top = calcaneus[np.argmax(calcaneus[:, 1] + calcaneus[:, 2] * 0.5)]
        # The heel points straight back, unlike the forefoot, so its rays run across the body.
        heel_medial = np.array([1.0 if side == "right" else -1.0, 0.0, 0.0])
        put("KI4", side, (taixi + calcaneus_top) / 2 - heel_medial * 15, heel_medial)
        # Both are one cun straight below: 水泉 under 太渓, 照海 under the malleolus apex.
        heel_cun = (medial_tip[2] - skin.lowest) / 3
        put("KI5", side, taixi - up * heel_cun - heel_medial * 15, heel_medial)
        put("KI6", side, medial_tip - up * heel_cun - heel_medial * 15, heel_medial)
        section = skin.section(lateral_tip[2], side)
        near = section[np.linalg.norm(section.mean(axis=1) - lateral_tip[:2], axis=1) < 90].reshape(-1, 2)
        rear = near[np.argmax(near[:, 1])]
        kunlun = np.array([(lateral_tip[0] + rear[0]) / 2, (lateral_tip[1] + rear[1]) / 2])
        put("BL61", side, np.array([kunlun[0] + heel_medial[0] * 20, kunlun[1], calcaneus[:, 2].min() + 10]), -heel_medial)
        fifth = toes[5]["palm"]
        base = fifth.vertices[fifth.along < fifth.low + (fifth.high - fifth.low) * 0.25]
        tuberosity5 = base[np.argmax(base @ -sideways)]
        put("BL63", side, tuberosity5 - forward * 10 + sideways * 20, outer_sole_side)
        put("BL64", side, tuberosity5 + forward * 8 + sideways * 20, outer_sole_side)
        put("BL65", side, toes[5]["palm"].at(0.85), toes[5]["palm"].across(outer_sole_side))
        put("BL66", side, toes[5]["proximal"].at(0.12), toes[5]["proximal"].across(outer_sole_side))
        put("BL67", side, toes[5]["distal"].at(NAIL), toes[5]["distal"].across(lateral + up))
        outward = unit(forward - sideways)
        put("GB40", side, lateral_tip + forward * 15 - up * 8 - outward * 15, outward)
        put("GB41", side, toe_gap(4, 5, 0.25), dorsum(toes[4]["palm"]))
        put("GB42", side, toe_gap(4, 5, 0.8), dorsum(toes[4]["palm"]))
        put("GB43", side, toe_gap(4, 5, 0.08, "proximal"), dorsum(toes[4]["proximal"]))
        put("GB44", side, toes[4]["distal"].at(NAIL), toes[4]["distal"].across(lateral + up))
        put("LR1", side, toes[1]["distal"].at(NAIL), toes[1]["distal"].across(lateral * 0.5 + up))
        put("LR2", side, toe_gap(1, 2, 0.08, "proximal"), dorsum(toes[1]["proximal"]))
        put("LR3", side, toe_gap(1, 2, 0.25), dorsum(toes[1]["palm"]))
        inward = unit(forward + sideways)
        put("LR4", side, medial_tip + forward * 15 - inward * 15, inward)

    # Limb points on the wrong face according to their own statement.
    for point in catalog:
        if point["sourceRegion"] not in ("arm", "leg"):
            continue
        # The right side decides, so a point never ends up on different faces left and right.
        for location in sorted(point["locations"], key=lambda item: item["side"] != "right"):
            key = (point["code"], location["side"])
            if key not in position or key in moved:
                continue
            if key[1] == "left":
                if (point["code"], "right") in moved:
                    other = position[(point["code"], "right")]
                    hit, normal = skin.closest(other * np.array([-1, 1, 1]), normals[(point["code"], "right")] * np.array([-1, 1, 1]))
                    position[key], normals[key] = hit, normal
                    moved[key] = (hit, normal)
                continue
            direction = stated_direction(point["locationDescription"], key[1])
            if direction is None:
                continue
            current = position[key]
            segments, center = skin.limb_section(current[2], key[1], current, limb_radius(current[2]))
            actual = (current[:2] - center) / np.linalg.norm(current[:2] - center)
            difference = math.degrees(math.acos(max(-1, min(1, float(actual @ direction)))))
            if difference > FACE_TOLERANCE_DEGREES:
                face_changes.append({"コード": point["code"], "経穴名": point["name"], "側": key[1], "記述の面": point["locationDescription"].split("、")[0], "ずれ_度": round(difference)})
                place_toward(point["code"], key[1], current[2], direction=direction, near=current)

    def z(code, side):
        return (position.get((code, side)) if (code, side) in position else position[(code, "midline")])[2]

    def mean_z(codes, side):
        return float(np.mean([z(code, side) for code in codes]))

    marks, landmark_checks = {}, []
    sternum_bottom = bone["胸骨体"]["min"][2]
    pubis_top = max(bone[k]["max"][2] for k in bone if isinstance(k, str) and "恥骨" in k) if any(isinstance(k, str) and "恥骨" in k for k in bone) else z("CV2", "midline")
    navel = z("CV8", "midline")
    folds = {side: anterior_axillary_fold(skin, side) for side in ("right", "left")}
    # The back crease starts no higher than the front fold and within the upper arm's top third.
    back_folds = {side: posterior_axillary_fold(skin, side, folds[side][0][2] + 20, folds[side][0][2] - 120) for side in ("right", "left")}
    for side in ("right", "left"):
        elbow = mean_z(("LU5", "PC3", "HT3", "LI11"), side)
        fold = folds[side][0][2]
        # 腋窩横紋前端〜肘窩横紋 9寸, measured from the fold itself rather than from the acromion.
        upper_from_fold = (fold - elbow) / 9
        wrist_palm, wrist_back = mean_z(("LU9", "PC7", "HT7"), side), mean_z(("LI5", "TE4", "SI5"), side)
        forearm = (elbow - (wrist_palm + wrist_back) / 2) / 12
        acromion = bone[("scapula", side)]["max"][2]
        upper = (acromion - elbow) / 12
        medial, lateral = bone[("tibia", side)]["min"][2], bone[("fibula", side)]["min"][2]
        popliteal, patella_base = z("BL40", side), bone[("patella", side)]["max"][2]
        lower = (popliteal - lateral) / 16
        marks[side] = {
            "手関節掌側横紋": (wrist_palm, forearm, forearm), "手関節背側横紋": (wrist_back, forearm, forearm),
            "肘窩横紋": (elbow, upper, forearm), "曲池": (z("LI11", side), upper, forearm),
            "肘頭": (bone[("ulna", side)]["max"][2], upper, forearm),
            "腋窩横紋前端": (fold, upper_from_fold, upper_from_fold), "腋窩横紋後端": (back_folds[side][0][2], upper_from_fold, upper_from_fold),
            "犢鼻": (z("ST35", side), lower, (z("ST35", side) - lateral) / 16),
            "外果尖": (lateral, lower, lower), "崑崙": (lateral, lower, lower),
            "内果尖": (medial, lower, (medial - skin.lowest) / 3), "太渓": (medial, lower, (medial - skin.lowest) / 3),
            "陰陵泉": (z("SP9", side), lower, lower),
            "膝窩横紋": (popliteal, (z("BL36", side) - popliteal) / 14, lower),
            "殿溝": (z("BL36", side), (z("BL36", side) - popliteal) / 14, (z("BL36", side) - popliteal) / 14),
            "膝蓋骨底": (patella_base, (pubis_top - patella_base) / 18, 0), "膝蓋骨底内端": (patella_base, (pubis_top - patella_base) / 18, 0),
            "気衝": (z("ST30", side), 0, (pubis_top - patella_base) / 18),
        }
        for label, code, reference in (("手関節・橈骨遠位端", "LI5", bone[("radius", side)]["min"][2]), ("手関節・尺骨遠位端", "SI5", bone[("ulna", side)]["min"][2]),
                                       ("肘窩・上腕骨遠位端", "LU5", bone[("humerus", side)]["min"][2]), ("膝窩・大腿骨遠位端", "BL40", popliteal),
                                       ("犢鼻・膝蓋骨尖", "ST35", bone[("patella", side)]["min"][2]), ("崑崙・外果尖", "BL60", lateral), ("太渓・内果尖", "KI3", medial)):
            landmark_checks.append({"基準": label, "側": side, "経穴": code, "経穴の高さ_mm": round(z(code, side), 1), "骨の高さ_mm": round(reference, 1), "差_mm": round(z(code, side) - reference, 1)})
    above_navel, below_navel = (sternum_bottom - navel) / 8, (navel - pubis_top) / 5
    # 鎖骨中線 is the 4-cun line; the medial end of the scapula is the 3-cun line (肩甲棘内端間6寸).
    clavicle = bone[("clavicle", "right")]
    chest_width = abs(clavicle["min"][0] + clavicle["max"][0]) / 2 / 4
    back_width = abs(bone[("scapula", "right")]["max"][0]) / 3
    notch = bone["胸骨柄"]["max"][2]
    sternum_scale = (notch - sternum_bottom) / 9

    # Compute targets.
    targets = collections.defaultdict(dict)
    spine = {}
    for number in range(1, 13):
        spine[f"胸椎{number}"] = spinous_process(f"第{number}胸椎", "thorax_back")
    for number in range(1, 6):
        spine[f"腰椎{number}"] = spinous_process(f"第{number}腰椎", "abdomen_pelvis")
    for number in (5, 6, 7):
        spine[f"頸椎{number}"] = spinous_process(f"第{number}頸椎", "thorax_back") or spinous_process(f"第{number}頸椎", "head_neck")
    following = {f"胸椎{n}": f"胸椎{n + 1}" for n in range(1, 12)} | {"胸椎12": "腰椎1"} | {f"腰椎{n}": f"腰椎{n + 1}" for n in range(1, 5)} | {"頸椎7": "胸椎1"}
    for point in catalog:
        for landmark, direction, cun in parse(point["locationDescription"]):
            for location in point["locations"]:
                side = location["side"]
                key = (point["code"], side)
                if key not in position:
                    continue
                current = position[key]
                if direction == "外方" and landmark not in ("前正中線", "後正中線", "正中仙骨稜", "臍中央"):
                    continue
                if landmark in ("前正中線", "後正中線", "正中仙骨稜") or (landmark == "臍中央" and direction == "外方"):
                    # Head and neck widths use other spans and curved surfaces; they are not moved here.
                    if current[2] > 1360:
                        continue
                    is_back = landmark in ("後正中線", "正中仙骨稜")
                    scale = back_width if is_back else chest_width
                    targets[key]["x"] = (cun * scale, landmark, direction, cun, "肩甲棘内端間6寸" if is_back else "両乳頭間8寸（鎖骨中線）")
                elif landmark == "胸骨体下端":
                    scale = above_navel if direction == "下方" else sternum_scale
                    targets[key]["z"] = (sternum_bottom + cun * scale * (1 if direction == "上方" else -1), landmark, direction, cun, "胸骨体下端〜臍8寸")
                elif landmark in ("頸切痕", "頸窩"):
                    targets[key]["z"] = (notch + cun * sternum_scale * (1 if direction == "上方" else -1), landmark, direction, cun, "頸切痕〜胸骨体下端9寸")
                elif landmark == "肩峰角":
                    reference, _, _ = marks[side]["肘窩横紋"]
                    upper_scale = marks[side]["肘窩横紋"][1]
                    targets[key]["z"] = (reference + 12 * upper_scale + cun * upper_scale * (1 if direction == "上方" else -1), landmark, direction, cun, "肩峰〜肘窩12寸")
                elif landmark == "臍中央":
                    scale = above_navel if direction == "上方" else below_navel
                    span = "胸骨体下端〜臍8寸" if direction == "上方" else "臍〜恥骨結合上縁5寸"
                    targets[key]["z"] = (navel + cun * scale * (1 if direction == "上方" else -1), landmark, direction, cun, span)
                elif side != "midline":
                    reference, up, down = marks[side][landmark]
                    scale = up if direction == "上方" else down
                    if scale:
                        targets[key]["z"] = (reference + cun * scale * (1 if direction == "上方" else -1), landmark, direction, cun, f"1寸 {scale:.1f} mm")
    # Statements that give a bone instead of a distance.
    for point in catalog:
        text = point["locationDescription"]
        for location in point["locations"]:
            key = (point["code"], location["side"])
            if key not in position:
                continue
            spinous = re.search(r"第(\d+)(胸椎|腰椎|頸椎)棘突起(下縁と同じ高さ|下方の陥凹部|上縁と同じ高さ|上方の陥凹部)", text)
            if spinous:
                bone_id = f"{spinous.group(2)}{spinous.group(1)}"
                edges = spine.get(bone_id)
                if edges:
                    kind = spinous.group(3)
                    if kind.startswith("下縁"):
                        height = edges[1]
                    elif kind.startswith("上縁"):
                        height = edges[0]
                    elif kind.startswith("上方"):
                        height = edges[0] + 4
                    else:
                        below = spine.get(following.get(bone_id, ""))
                        height = (edges[1] + below[0]) / 2 if below else edges[1] - 4
                    targets[key]["z"] = (height, f"第{spinous.group(1)}{spinous.group(2)}棘突起", kind[:2], 0.0, "椎骨の棘突起")
            rib = re.search(r"第(\d+)肋間", text)
            if rib:
                width = targets[key]["x"][0] if "x" in targets[key] else abs(position[key][0])
                # Ribs fall steeply toward the side of the chest, where the front reading no longer holds.
                height = intercostal_height(int(rib.group(1)), width) if width <= 120 else None
                if height is not None:
                    targets[key]["z"] = (height, f"第{rib.group(1)}肋間", "同高", 0.0, "肋骨・肋軟骨")
    targets[("CV16", "midline")]["z"] = (sternum_bottom, "胸骨体下端", "同高", 0.0, "胸骨体")
    targets[("CV22", "midline")]["z"] = (notch, "頸切痕", "同高", 0.0, "胸骨柄")
    # The parenthesis in this statement stops the clause parser.
    targets[("CV21", "midline")]["z"] = (notch - sternum_scale, "頸切痕", "下方", 1.0, "頸切痕〜胸骨体下端9寸")
    for side in ("right", "left"):
        targets[("ST17", side)]["x"] = (4 * chest_width, "前正中線", "外方", 4.0, "両乳頭間8寸（鎖骨中線）")
        # 風市 is stated as the height the middle fingertip reaches with the arm hanging.
        targets[("GB31", side)]["z"] = (z("PC9", side), "中指先端", "同高", 0.0, "下垂した上肢の中指尖")
        targets[("BL60", side)]["z"] = (marks[side]["外果尖"][0], "外果尖", "同高", 0.0, "腓骨下端")
        targets[("KI3", side)]["z"] = (marks[side]["内果尖"][0], "内果尖", "同高", 0.0, "脛骨下端")

    def angle_at(pos, side):
        segments, center = skin.limb_section(pos[2], side, pos, limb_radius(pos[2]))
        return math.atan2(pos[1] - center[1], pos[0] - center[0])

    # Points set from a bone position itself rather than from a height around the limb.
    def bone_point(pack, name, side):
        vertices = bone_vertices(pack, f"{'右' if side == 'right' else '左'}{name}")
        return vertices[np.argmin(vertices[:, 2])]

    fixed_seeds = {}
    for side in ("right", "left"):
        for code, bone_name in (("KI3", "脛骨"), ("BL60", "腓骨")):
            apex = bone_point("right_lower_leg" if side == "right" else "left_lower_leg", bone_name, side)
            section = skin.section(apex[2], side)
            near = section[np.linalg.norm(section.mean(axis=1) - apex[:2], axis=1) < 90]
            rear = near.reshape(-1, 2)[np.argmax(near.reshape(-1, 2)[:, 1])]
            # Halfway between the malleolus apex and the Achilles tendon, on the skin.
            fixed_seeds[(code, side)] = (np.array([(apex[0] + rear[0]) / 2, (apex[1] + rear[1]) / 2, apex[2]]), f"{bone_name}下端とアキレス腱の中点")
        fibula = bone_point("right_lower_leg" if side == "right" else "left_lower_leg", "腓骨", side)
        fixed_seeds[("BL62", side)] = (fibula - np.array([0, 0, 12.0]), "腓骨下端の直下")
    for code, name in (("LR13", "第11肋骨"), ("GB25", "第12肋骨")):
        vertices = bone_vertices("thorax_back", f"右{name}")
        # The rib's free end is its lowest, most lateral part.
        tip = vertices[np.argmax(np.abs(vertices[:, 0]) * 0.3 - vertices[:, 2])]
        fixed_seeds[(code, "right")] = (tip - np.array([0, 0, 4.0]), f"{name}端の下縁")
        fixed_seeds[(code, "left")] = (tip * np.array([-1, 1, 1]) - np.array([0, 0, 4.0]), f"{name}端の下縁")
    for key, (seed, label) in fixed_seeds.items():
        targets[key].setdefault("z", (seed[2], label, "同高", 0.0, "骨の位置"))
        hint = (seed - np.array([(-1 if key[1] == "right" else 1) * 85.0 if key[0] != "LR13" and key[0] != "GB25" else 0.0, -80.0 if key[0] not in ("LR13", "GB25") else -80.0, seed[2]]))
        hit, normal = skin.closest(seed, hint / np.linalg.norm(hint))
        moved[key] = (hit, normal)

    for key in placed_from_bones:
        targets.pop(key, None)

    processed = set()
    # Line ends first, so every line point is measured from where its ends finally are.
    for key, wanted in sorted(targets.items(), key=lambda item: (item[0][1] != "right", item[0][0] in LINE_POINTS)):
        code, side = key
        if key in fixed_seeds:
            continue
        if side == "left" and (code, "right") in processed:
            hit, normal = moved[(code, "right")]
            mirrored_hit, mirrored_normal = skin.closest(hit * np.array([-1, 1, 1]), normal * np.array([-1, 1, 1]))
            moved[key] = (mirrored_hit, mirrored_normal)
            position[key], normals[key] = mirrored_hit, mirrored_normal
            continue
        current = position[key].copy()
        target = current.copy()
        if "z" in wanted:
            target[2] = wanted["z"][0]
        if "x" in wanted:
            target[0] = math.copysign(wanted["x"][0], current[0] if abs(current[0]) > 1 else (-1 if side == "right" else 1))
        error = np.linalg.norm(target - current)
        forced = code in MIRRORED_IN_SOURCE or code in LINE_POINTS
        if error < MOVE_THRESHOLD_MM and not forced:
            continue
        is_limb = point_by_code[code]["sourceRegion"] in ("arm", "leg")
        hint = normals[key]
        if is_limb and side != "midline" and "z" in wanted:
            line = LINE_POINTS.get(code)
            if line:
                a, b = position[(line[0], side)], position[(line[1], side)]
                fraction = (target[2] - a[2]) / (b[2] - a[2])
                start, end = angle_at(a, side), angle_at(b, side)
                delta = (end - start + math.pi) % (2 * math.pi) - math.pi
                angle = start + delta * fraction
                seed = a + (b - a) * fraction
            else:
                angle, seed = angle_at(current, side), current
            segments, center = skin.limb_section(target[2], side, seed, limb_radius(target[2]))
            outline = skin.along_ray(segments, center, angle)
            if outline is None:
                raise RuntimeError(f"no outline for {key}")
            seed3 = np.array([outline[0], outline[1], target[2]])
            hint = np.array([math.cos(angle), math.sin(angle), 0.0])
        else:
            facing_back = hint[1] > 0
            y = skin.front_or_back(target[0], target[2], current[1], facing_back)
            if y is None:
                rows.append({"コード": code, "経穴名": point_by_code[code]["name"], "側": side, "判定": "未修正（皮膚に投影できない）"})
                continue
            seed3 = np.array([target[0], y, target[2]])
        hit, normal = skin.closest(seed3, hint)
        if hit is None:
            rows.append({"コード": code, "経穴名": point_by_code[code]["name"], "側": side, "判定": "未修正（皮膚に投影できない）"})
            continue
        moved[key] = (hit, normal)
        position[key], normals[key] = hit, normal
        if side == "right":
            processed.add(key)

    # 極泉 is the center of the axilla: on the arm's medial side at the height of the axillary fold.
    for side, pack, prefix, medial in (("right", "right_upper_limb", "右", 1.0), ("left", "left_upper_limb", "左", -1.0)):
        # The axilla's center lies above the fold's front end, so it keeps its own height: 3 of 12 cun
        # below the acromion on the acromion-to-elbow scale.
        height = marks[side]["肘窩横紋"][0] + 9 * marks[side]["肘窩横紋"][1]
        humerus = bone_vertices(pack, f"{prefix}上腕骨")
        level = humerus[np.abs(humerus[:, 2] - height) < 6]
        inner = level[np.argmax(level[:, 0] * medial)]
        # The arm and chest meet here, so the nearest skin to the bone's inner edge is the fold itself.
        hit, normal = skin.closest(inner, np.array([medial, 0.0, -0.3]))
        position[("HT1", side)], normals[("HT1", side)] = hit, normal
        moved[("HT1", side)] = (hit, normal)

    # 肩貞 is 1 cun straight above the posterior axillary fold's end, on the back of the shoulder.
    for side in ("right", "left"):
        fold, _ = back_folds[side]
        medial = 1.0 if side == "right" else -1.0
        seed = fold + np.array([0.0, 0.0, marks[side]["腋窩横紋後端"][1]])
        hit, normal = skin.closest(seed, np.array([-medial * 0.3, 1.0, 0.0]))
        position[("SI9", side)], normals[("SI9", side)] = hit, normal
        moved[("SI9", side)] = (hit, normal)
        # 臑兪 is straight above the same fold, in the hollow below the scapular spine: its height is kept.
        above = np.array([fold[0], fold[1], position[("SI10", side)][2]])
        hit, normal = skin.closest(above, np.array([-medial * 0.3, 1.0, 0.0]))
        if np.linalg.norm(hit - position[("SI10", side)]) > MOVE_THRESHOLD_MM:
            position[("SI10", side)], normals[("SI10", side)] = hit, normal
            moved[("SI10", side)] = (hit, normal)

    # 会宗 is on the radial edge of the ulna, on the level of 支溝; the source gives them one position.
    for side, pack, prefix in (("right", "right_upper_limb", "右"), ("left", "left_upper_limb", "左")):
        ulna = bone_vertices(pack, f"{prefix}尺骨")
        height = position[("TE7", side)][2]
        slice_ = ulna[np.abs(ulna[:, 2] - height) < 6]
        medial = 1 if side == "right" else -1
        # On the dorsal surface: the ulna's rearmost part, on its radial side.
        rear = slice_[np.argmax(slice_[:, 1])]
        place_toward("TE7", side, height, toward=(rear[0] - medial * 3, rear[1] + 10), near=position[("TE6", side)])

    # Mirror-source points still need their record swapped even if the height barely changes.
    final = dict(position)
    final_normals = dict(normals)
    for key, (hit, normal) in moved.items():
        final[key] = hit
        final_normals[key] = normal

    # Write anchors.
    keyed = {(point["code"], location["side"]): location["id"] for point in catalog for location in point["locations"]}
    output_points = []
    by_id = {item["key"]: item for item in surface["points"]}
    for key, location_id in keyed.items():
        item = by_id.get(location_id)
        if item is None:
            continue
        if key in moved or key[0] in MIRRORED_IN_SOURCE:
            item = {"key": location_id, "target": {"position": to_stage(final[key]), "normal": normal_to_stage(final_normals[key])}}
        output_points.append(item)

    # A meridian connects consecutive points. Where it does not run in numeric order, the classical
    # route is written out: ST branches at ST5 to ST9, and BL's outer back line rejoins at BL40.
    links_removed = {("ST8", "ST9"), ("BL40", "BL41"), ("BL54", "BL55")}
    links_added = {"ST": [("ST5", "ST9")], "BL": [("BL54", "BL40"), ("BL40", "BL55")]}
    order = collections.defaultdict(list)
    for point in catalog:
        if not point["surfaceUnavailable"] and point["pointOrder"] is not None:
            order[point["meridianID"]].append(point["code"])
    output_paths, path_changes = [], 0
    for meridian, codes in order.items():
        codes.sort(key=lambda code: point_by_code[code]["pointOrder"])
        pairs = [pair for pair in zip(codes, codes[1:]) if pair not in links_removed] + links_added.get(meridian, [])
        for side in (("midline",) if meridian in ("GV", "CV") else ("right", "left")):
            vertices = []
            for a, b in pairs:
                ends = [(a, side) if (a, side) in final else (a, "midline"), (b, side) if (b, side) in final else (b, "midline")]
                if all(end in final for end in ends):
                    # A straight chord between two points runs inside the limb, so it is laid on the skin piece by piece.
                    start, end = [final[e] + final_normals[e] * PATH_OFFSET_M * 1000 for e in ends]
                    pieces = max(1, int(np.linalg.norm(end - start) // PATH_STEP_MM))
                    trail = [start]
                    for step in range(1, pieces):
                        t = step / pieces
                        chord = start + (end - start) * t
                        hint = unit(final_normals[ends[0]] * (1 - t) + final_normals[ends[1]] * t + np.array([0, 0, 1e-6]))
                        hit, normal = skin.closest(chord, hint)
                        # A distant hit is another body part, across the gap between arm and trunk or between the thighs.
                        trail.append(chord if hit is None or np.linalg.norm(hit - chord) > PATH_MAX_SNAP_MM else hit + normal * PATH_OFFSET_M * 1000)
                    trail.append(end)
                    for a_mm, b_mm in zip(trail, trail[1:]):
                        vertices.extend(to_stage(a_mm)); vertices.extend(to_stage(b_mm))
            output_paths.append({"id": meridian, "vertices": vertices})
            path_changes += len(vertices) // 6
    unmatched_ends, missing_links = [], []

    # Landmarks with no point of their own, so the app can start a scale where the text measures from.
    output_landmarks = [{"name": "腋窩横紋前端", "side": side, "position": to_stage(hit), "normal": normal_to_stage(normal)}
                        for side, (hit, normal) in folds.items()]
    output_landmarks += [{"name": "腋窩横紋後端", "side": side, "position": to_stage(hit), "normal": normal_to_stage(normal)}
                         for side, (hit, normal) in back_folds.items()]
    SURFACE.write_text(json.dumps({"points": output_points, "paths": output_paths, "landmarks": output_landmarks}, ensure_ascii=False, separators=(",", ":")), encoding="utf8")

    # Report.
    for key, wanted in targets.items():
        code, side = key
        current_mm = before[key]
        final_mm = final[key]
        clause = wanted.get("z") or wanted.get("x")
        rows.append({
            "コード": code, "経穴名": point_by_code[code]["name"], "経絡": point_by_code[code]["meridianName"], "側": side,
            "基準": " / ".join(f"{w[1]}{w[2]}{w[3]:g}寸" for w in wanted.values()), "寸の根拠": " / ".join(w[4] for w in wanted.values()),
            "判定": "修正" if key in moved or code in MIRRORED_IN_SOURCE else "変更なし（5mm未満）",
            "修正前_x": round(current_mm[0], 1), "修正前_y": round(current_mm[1], 1), "修正前_z": round(current_mm[2], 1),
            "修正後_x": round(final_mm[0], 1), "修正後_y": round(final_mm[1], 1), "修正後_z": round(final_mm[2], 1),
            "移動量_mm": round(float(np.linalg.norm(final_mm - current_mm)), 1),
            "教科書_抽出行": textbook.get(code, {}).get("startLine", ""), "監修結果": "", "修正案": "",
        })
    faces = {(item["コード"], item["側"]) for item in face_changes}
    for key in moved:
        if key in targets:
            continue
        rows.append({"コード": key[0], "経穴名": point_by_code[key[0]]["name"], "経絡": point_by_code[key[0]]["meridianName"], "側": key[1],
                     "基準": "記述の面" if key in faces else HAND_FOOT_BASIS.get(key[0], "骨の位置"), "寸の根拠": "面の修正" if key in faces else "骨格からの配置", "判定": "修正",
                     "修正前_x": round(before[key][0], 1), "修正前_y": round(before[key][1], 1), "修正前_z": round(before[key][2], 1),
                     "修正後_x": round(final[key][0], 1), "修正後_y": round(final[key][1], 1), "修正後_z": round(final[key][2], 1),
                     "移動量_mm": round(float(np.linalg.norm(final[key] - before[key])), 1),
                     "教科書_抽出行": textbook.get(key[0], {}).get("startLine", ""), "監修結果": "", "修正案": ""})
    rows.sort(key=lambda r: (r.get("判定") != "修正", -float(r.get("移動量_mm") or 0), r["コード"], r["側"]))
    fields = ["コード", "経穴名", "経絡", "側", "判定", "移動量_mm", "基準", "寸の根拠", "修正前_x", "修正前_y", "修正前_z", "修正後_x", "修正後_y", "修正後_z", "教科書_抽出行", "監修結果", "修正案"]
    with REPORT_CSV.open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, restval="")
        writer.writeheader()
        writer.writerows(rows)
    measured = {key[0] for key in targets} | {key[0] for key in placed_from_bones}
    summary = {
        "movedLocations": len(moved) + sum(1 for key in keyed if key[0] in MIRRORED_IN_SOURCE and key not in moved),
        "movedCodes": sorted({key[0] for key in moved} | MIRRORED_IN_SOURCE),
        "pathVerticesChanged": path_changes, "unmatchedPathEnds": unmatched_ends, "unlinkedNeighbors": missing_links,
        "measuredCodes": len(measured), "catalogCodes": len(catalog),
        "notMeasuredCodes": sorted(p["code"] for p in catalog if p["code"] not in measured),
        "millimetersPerCun": {"forearm": round(marks["right"]["手関節掌側横紋"][1], 1), "upperArm": round(marks["right"]["肘窩横紋"][1], 1),
                               "lowerLeg": round(marks["right"]["外果尖"][1], 1), "thigh": round(marks["right"]["膝蓋骨底"][1], 1),
                               "aboveNavel": round(above_navel, 1), "belowNavel": round(below_navel, 1), "chestWidth": round(chest_width, 1), "backWidth": round(back_width, 1)},
        "anteriorAxillaryFold": {side: [round(float(v), 1) for v in hit] for side, (hit, _) in folds.items()},
        "posteriorAxillaryFold": {side: [round(float(v), 1) for v in hit] for side, (hit, _) in back_folds.items()},
        "heights": {"sternumBottom": sternum_bottom, "navel": round(navel, 1), "pubisTop": round(pubis_top, 1)},
        "landmarkChecks": landmark_checks, "faceChanges": face_changes, "placementRays": placement_rays,
    }
    REPORT_JSON.write_text(json.dumps({"summary": summary, "rows": rows}, ensure_ascii=False, indent=1), encoding="utf8")
    print(json.dumps({k: v for k, v in summary.items() if k not in ("notMeasuredCodes", "movedCodes", "landmarkChecks", "faceChanges", "placementRays")}, ensure_ascii=False))
    print("face changes", len(face_changes), [(c["コード"], c["側"][0], c["ずれ_度"]) for c in face_changes if c["側"] == "right"])
    print("moved codes", len(summary["movedCodes"]), "not measured", len(summary["notMeasuredCodes"]))


if __name__ == "__main__":
    main()
