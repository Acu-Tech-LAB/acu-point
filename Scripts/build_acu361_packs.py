#!/usr/bin/env python3
"""Builds the app's anatomy packs from Acu361 v1.0.1 (Z-Anatomy body, CC BY-SA 4.0).

Geometry is copied unchanged except for one axis permutation into the app's mm frame
(anterior -Y, superior +Z, body right -X): X = x, Y = -z, Z = y. No scaling, translation,
deformation or simplification. Structures whose license forbids commercial use or is unknown
are left out (see EXCLUDED_* below and Docs/OPEN_SOURCE_PLAN.md).

Regional boxes, section presets and Japanese names are carried over from the previous
BodyParts3D packs (Content/AnatomyPacks before this script ran, kept in
ContentSource/AnatomyPacks-bodyparts3d-v2): each region box is moved by the median offset of the
bones the two bodies share, and Japanese names are taken from BodyParts3D structures with
the same English name. Other names come from ContentSource/acu361-names-ja.json; any left over stay English ("untranslated").

Run from anywhere. Writes Content/AnatomyPacks and Docs/ACU361_PACK_REPORT.json.
"""
import hashlib
import json
import re
import shutil
import struct
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "ContentSource/Acu361"
PREVIOUS = ROOT / "ContentSource/AnatomyPacks-bodyparts3d-v2"
OUTPUT = ROOT / "Content/AnatomyPacks"
REPORT = ROOT / "Docs/ACU361_PACK_REPORT.json"
FRAME_ID = "acu361_mm"
LAYERS = ("skin", "bone", "ligament", "muscle", "organ", "vessel", "nerve")
SKIN_ID = "a361:Skin"

# Lissie Cowley kidney (CC BY-NC 4.0); the renal pelvis and intrarenal vessels are left out with it
# because their origin is not recorded (Z-Anatomy issues #5, #12).
EXCLUDED_NAMES = {"Kidney.l", "Kidney.r", "Renal pelvis.l", "Renal pelvis.r",
                  "Intrarenal arteries of left kidney", "Intrarenal arteries of right kidney",
                  "Intrarenal veins of left kidney", "Intrarenal veins of right kidney",
                  # University of Dundee inner ear (CC BY-NC-SA 4.0).
                  "Cochlea.l", "Cochlea.r", "Vestibule.l", "Vestibule.r",
                  # Lung lobes: provenance asked in Z-Anatomy issue #6, unanswered.
                  "Superior lobe of right lung", "Middle lobe of right lung", "Inferior lobe of right lung",
                  "Superior lobe of left lung", "Inferior lobe of left lung"}
# Brainder / "White matter" models: license unknown (Z-Anatomy issues #7, #10). The whole brain is left out.
EXCLUDED_GROUPS = {"Basal forebrain", "Brainstem", "Central mesencephalic structures", "Cerebellum", "Cerebral peduncle",
                   "Commissural fibres of telencephalon", "Corpus striatum", "Diencephalon", "Dorsal striatum", "Frontal lobe",
                   "Grey matter of medulla oblongata.", "Grey matter of pontine tegmentum", "Grey matter of tegmentum of midbrain",
                   "Inferior frontal sulcus.r", "Insula", "Interlobar sulci", "Limbic lobe", "Medulla oblongata.l",
                   "Medulla oblongata.r", "Midbrain", "Occipital lobe", "Oculomotor complex", "Parietal lobe",
                   "Projection fibres of telencephalon", "Tectum of midbrain", "Telencephalon", "Temporal lobe",
                   "Walls of lateral ventricle", "White matter of diencephalon", "White matter of telencephalon.l", "Cranial pia"}
EXCLUDED_NAME_PATTERN = re.compile(r"white matter of telencephalon|cerebr(al|um) |gyrus|sulcus", re.I)
# External male genitalia, and the parts that run into the penis or scrotum: the owner asked for them to be
# taken out (2026-12-10). The skin over them is replaced by a smooth surface (smooth_crotch below).
GENITAL_NAMES = {"Glans penis", "Corpus cavernosum of penis", "Corpus spongiosum of penis", "Urethra",
                 "Testis.l", "Testis.r", "Epididymis.l", "Epididymis.r", "Ductus deferens.l", "Ductus deferens.r",
                 "Deep artery of penis.l", "Deep artery of penis.r", "Dorsal artery of penis.l", "Dorsal artery of penis.r",
                 "Deep dorsal vein of penis", "Superficial dorsal veins of penis",
                 "Left testicular artery", "Right testicular artery.r", "Left testicular vein", "Right testicular vein",
                 "Superficial external pudendal artery.l", "Superficial external pudendal artery.r",
                 "Deep external pudendal artery.l", "Deep external pudendal artery.r",
                 "External pudendal veins.l", "External pudendal veins.r",
                 "Genital branch of genitofemoral nerve.l", "Genital branch of genitofemoral nerve.r"}

STATUS = "Acu361 v1.0.1 geometry (Z-Anatomy, CC BY-SA 4.0); NC and unlicensed parts removed; not medically reviewed"
GAPS = ("The kidneys, inner ear, lung lobes and brain are left out because their licenses forbid commercial use or are unknown.",
        "Japanese names are taken from BodyParts3D structures with the same English name; the rest are shown in English.")
TISSUE_JA = {"skin": "皮膚", "bone": "骨", "muscle": "筋", "tendon": "腱・靱帯", "fascia": "筋膜", "cartilage": "軟骨",
             "artery": "動脈", "vein": "静脈", "nerve": "神経", "organ": "臓器", "air": "気道", "fluid": "液体", "unknown": "不明"}


def read_glb(path):
    data = path.read_bytes()
    json_len = struct.unpack("<I", data[12:16])[0]
    doc = json.loads(data[20:20 + json_len])
    binary = data[20 + json_len + 8:]
    for node in doc["nodes"]:
        prim = doc["meshes"][node["mesh"]]["primitives"][0]

        def array(accessor_index, dtype, width):
            acc = doc["accessors"][accessor_index]
            view = doc["bufferViews"][acc["bufferView"]]
            offset = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
            return np.frombuffer(binary, dtype=dtype, count=acc["count"] * width, offset=offset).reshape(-1, width)

        positions = array(prim["attributes"]["POSITION"], "<f4", 3)
        indices = array(prim["indices"], "<u4", 1).reshape(-1, 3)
        yield node["name"], (node.get("extras") or {}).get("group_en", ""), positions, indices


def to_app_frame(p):
    return np.stack([p[:, 0], -p[:, 2], p[:, 1]], axis=1).astype("<f4")


def smooth_crotch(vertices, indices):
    """Cut the penis and scrotum out of the skin (app frame, mm) and close the opening with a smooth patch.

    The genitals are a finely meshed bag (edges under 11.5 mm, against 13-25 mm around it) that meets the rest of
    the skin along one loop at their root. The bag is removed, the loop is closed with rings shrinking to its
    centre, and the patch and the loop are faired (bi-Laplacian) with the surrounding skin held fixed, so the
    surface runs smoothly from the pubis to the perineum."""
    from collections import defaultdict
    from scipy.sparse import csr_matrix
    from scipy.sparse.linalg import spsolve

    v = vertices.astype(np.float64)
    edges = np.concatenate([indices[:, [0, 1]], indices[:, [1, 2]], indices[:, [2, 0]]])
    length = np.linalg.norm(v[edges[:, 0]] - v[edges[:, 1]], axis=1)
    total, count = np.zeros(len(v)), np.zeros(len(v))
    for column in (0, 1):
        np.add.at(total, edges[:, column], length)
        np.add.at(count, edges[:, column], 1)
    fine = total / np.maximum(count, 1) < 11.5
    in_zone = fine & (np.abs(v[:, 0]) < 45) & (v[:, 2] > 650) & (v[:, 2] < 818)
    cut = in_zone[indices].all(axis=1)

    # The opening: edges used by one cut triangle, turned to run the way the kept skin runs.
    removed = indices[cut]
    half = np.concatenate([removed[:, [0, 1]], removed[:, [1, 2]], removed[:, [2, 0]]])
    present = set(map(tuple, half))
    following = {}
    for a, b in half:
        if (b, a) not in present:
            assert b not in following, "the genital region must meet the skin along a single simple loop"
            following[b] = a
    loop = [next(iter(following))]
    while following[loop[-1]] != loop[0]:
        loop.append(following[loop[-1]])
    if len(loop) != len(following):
        raise SystemExit(f"expected one loop around the genital region, found {len(following)} edges in a loop of {len(loop)}")

    ring_count = 6
    loop = np.array(loop)
    centre = v[loop].mean(axis=0)
    rings, added = [loop], []
    for r in range(1, ring_count):
        f = r / ring_count
        rings.append(np.arange(len(v) + len(added), len(v) + len(added) + len(loop)))
        added += list(v[loop] * (1 - f) + centre * f)
    centre_index = len(v) + len(added)
    added.append(centre)
    patch = []
    n = len(loop)
    for r in range(ring_count - 1):
        outer, inner = rings[r], rings[r + 1]
        for i in range(n):
            j = (i + 1) % n
            patch += [(outer[j], outer[i], inner[i]), (outer[j], inner[i], inner[j])]
    for i in range(n):
        patch.append((rings[-1][(i + 1) % n], rings[-1][i], centre_index))

    v = np.vstack([v, np.array(added)])
    faces = np.vstack([indices[~cut], np.array(patch)])
    neighbours = defaultdict(set)
    for a, b, c in faces:
        neighbours[a] |= {b, c}
        neighbours[b] |= {a, c}
        neighbours[c] |= {a, b}
    rows, cols, vals = [], [], []
    for i, ns in neighbours.items():
        rows.append(i); cols.append(i); vals.append(-1.0)
        for j in ns:
            rows.append(i); cols.append(j); vals.append(1.0 / len(ns))
    laplacian = csr_matrix((vals, (rows, cols)), shape=(len(v), len(v)))
    bilaplacian = (laplacian @ laplacian).tocsr()
    free = np.concatenate([loop, np.arange(len(vertices), len(v))])
    held = np.setdiff1d(np.arange(len(v)), free)
    system = bilaplacian[free][:, free].tocsc()
    rhs = -(bilaplacian[free][:, held] @ v[held])
    for axis in range(3):
        v[free, axis] = spsolve(system, rhs[:, axis])

    used = np.unique(faces)
    renumber = np.full(len(v), -1)
    renumber[used] = np.arange(len(used))
    return v[used].astype("<f4"), renumber[faces].astype("<u4")


# Preset rays made more anterior for Acu361's posture: preset id -> medial component of the unit ray.
STEEPER_RAY = {"femoral-triangle": 0.258819}


def excluded(layer, name, group):
    if name in EXCLUDED_NAMES or name in GENITAL_NAMES or group in EXCLUDED_GROUPS:
        return True
    return layer == "nerve" and group != "Cranial nerves" and bool(EXCLUDED_NAME_PATTERN.search(name))


def english_key(name):
    """'Hip bone.r' -> 'right hip bone'; BodyParts3D names are already 'right hip bone'."""
    name = name.strip()
    side = ""
    if name.endswith(".r"):
        side, name = "right ", name[:-2]
    elif name.endswith(".l"):
        side, name = "left ", name[:-2]
    name = re.sub(r"\s*\([^)]*\)", "", name).replace("_", " ").lower()
    name = re.sub(r"\s+muscle$", "", name)
    return re.sub(r"\s+", " ", side + name).strip()


NAMES_JA = json.loads((ROOT / "ContentSource/acu361-names-ja.json").read_text(encoding="utf8"))["names"]


def dictionary_name(name):
    """Japanese name from ContentSource/acu361-names-ja.json, with 右/左 for a sided structure."""
    entry = NAMES_JA.get(name[:-2] if name.endswith((".r", ".l")) else name)
    if entry is None:
        return None, "untranslated"
    prefix = {"right": "右", "left": "左"}.get(laterality(name), "")
    return (entry["ja"] if entry["ja"].startswith(("右", "左")) else prefix + entry["ja"]), entry["status"]


def laterality(name):
    return "right" if name.endswith(".r") else "left" if name.endswith(".l") else "midline"


def tissue(layer, name, group):
    text = f"{name} {group}".lower()
    if layer == "skin":
        return "skin"
    if layer == "bone":
        return "bone"
    if layer == "ligament":
        return "cartilage" if re.search(r"cartilag|menisc|disc|labrum", text) else "tendon"
    if layer == "muscle":
        if re.search(r"tendon|aponeuros|retinacul|sheath", text):
            return "tendon"
        return "fascia" if "fascia" in text else "muscle"
    if layer == "vessel":
        if re.search(r"\bvein|venous|sinus|vena|plexus", text):
            return "vein"
        return "artery" if re.search(r"arter|aorta|arch|trunk|circle", text) else "vein" if "lymph" not in text else "organ"
    if layer == "nerve":
        return "organ" if re.search(r"eye|lens|retina|cornea|lacrimal|ear|tympan|ossicle|auditory|dura|pia", text) else "nerve"
    if re.search(r"trachea|bronch", text):
        return "air"
    return "organ"


def open_edge_length(vertices, indices):
    """Total length (mm) of edges used by only one triangle, once coincident vertices are welded (0.001 mm)."""
    rounded = np.round(vertices, 3)
    welded, weld = np.unique(rounded, axis=0, return_inverse=True)
    t = weld.reshape(-1)[indices.reshape(-1, 3)]
    edges = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), axis=1)
    unique, counts = np.unique(edges, axis=0, return_counts=True)
    border = unique[counts == 1]
    return float(np.linalg.norm(welded[border[:, 0]] - welded[border[:, 1]], axis=1).sum())


# A solid with small gaps (Humerus 4 mm, Mandible 3 mm, Sacrum 27 mm) still fills almost everywhere; a sheet
# such as Fascia lata (2,300 mm of open edge) or the antebrachial fascia (350 mm) does not.
MAX_OPEN_EDGE_MM = 40


def geometry_kind(layer, tissue_kind, closed):
    """The echo section fills a structure between pairs of surface crossings, which only works for a closed
    surface. Z-Anatomy's fasciae, retinacula and most tendon sheaths are open sheets that wrap a limb, so they
    would fill over the muscles: they are drawn as outlines ("sheet"). Vessel and nerve tubes are open only at
    their ends, so a cut across them still closes."""
    if layer == "skin":
        return "contactSurface"
    if layer in ("vessel", "nerve") and tissue_kind in ("artery", "vein", "nerve"):
        return "tubeSurface"
    return "solid" if closed else "sheet"


def previous_packs():
    for pack_dir in sorted(p for p in PREVIOUS.iterdir() if p.is_dir()):
        manifest = json.loads((pack_dir / "manifest.json").read_text(encoding="utf8"))
        blob = (pack_dir / manifest["computeFile"]).read_bytes()
        yield pack_dir.name, manifest, blob


def vertices_of(blob, ref):
    return np.frombuffer(blob, dtype="<f4", count=ref["vertexCount"] * 3, offset=ref["vertexByteOffset"]).reshape(-1, 3)


def main():
    if not PREVIOUS.exists():
        raise SystemExit(f"Keep the BodyParts3D packs at {PREVIOUS} first; they supply region boxes, presets and Japanese names.")

    structures, removed = [], []
    for layer in LAYERS:
        for name, group, positions, indices in read_glb(SOURCE / f"data/body/{layer}.glb"):
            if excluded(layer, name, group):
                removed.append({"layer": layer, "name": name, "group": group})
                continue
            kind = tissue(layer, name, group)
            v = to_app_frame(positions)
            if layer == "skin":
                v, indices = smooth_crotch(v, indices)
            structures.append({"id": SKIN_ID if layer == "skin" else f"a361:{name}", "name": name, "group": group, "layer": layer,
                               "tissue": kind, "vertices": v, "indices": indices.astype("<u4"), "closed": open_edge_length(v, indices) <= MAX_OPEN_EDGE_MM,
                               "min": v.min(axis=0), "max": v.max(axis=0)})
    by_key = {}
    for s in structures:
        by_key.setdefault(english_key(s["name"]), s)

    # Japanese names and the per-region offset from the BodyParts3D packs.
    japanese, region_info = {}, {}
    for pack_id, manifest, blob in previous_packs():
        offsets = []
        for old in manifest["structures"]:
            key = english_key(old["nameEN"])
            match = by_key.get(key)
            if match is None:
                continue
            if old.get("nameJA"):
                japanese.setdefault(match["id"], (old["nameJA"], old.get("nameJAStatus", "source")))
            if old["tissueKind"] == "bone" and match["tissue"] == "bone":
                offsets.append(match["vertices"].mean(axis=0) - vertices_of(blob, old["compute"]).mean(axis=0))
        offset = np.median(np.array(offsets), axis=0) if offsets else np.zeros(3)
        region_info[pack_id] = (manifest, offset, len(offsets))

    report = {"source": "Acu361 v1.0.1 (9a5ccc1dd5b9458bf624e7be539d5cc87d81f33b)", "frame": FRAME_ID,
              "transform": "X = x, Y = -z, Z = y (mm); no other change", "kept": len(structures),
              "removed": removed, "japaneseNamed": len(japanese), "packs": {}}
    skin = next(s for s in structures if s["id"] == SKIN_ID)
    skin_tree = None
    old_output = OUTPUT
    if old_output.exists():
        shutil.rmtree(old_output)
    OUTPUT.mkdir(parents=True)

    for pack_id, (old, offset, bone_matches) in region_info.items():
        lo = np.array(old["regionBoxMM"]["min"]) + offset - 20
        hi = np.array(old["regionBoxMM"]["max"]) + offset + 20
        # A limb pack holds only that side's structures, as the BodyParts3D packs did.
        side = old.get("side") if old.get("side") in ("left", "right") else None
        members = [skin] + [s for s in structures if s is not skin
                            and (side is None or laterality(s["name"]) == side)
                            and np.all((s["min"] + s["max"]) / 2 >= lo) and np.all((s["min"] + s["max"]) / 2 <= hi)]
        out, records = bytearray(), []
        for s in members:
            vertex_bytes, index_bytes = s["vertices"].tobytes(), s["indices"].tobytes()
            ref = {"vertexCount": len(s["vertices"]), "triangleCount": len(s["indices"]),
                   "vertexByteOffset": len(out), "indexByteOffset": len(out) + len(vertex_bytes)}
            out += vertex_bytes + index_bytes
            name_ja, ja_status = japanese.get(s["id"]) or dictionary_name(s["name"])
            if s is skin:
                name_ja, ja_status = "皮膚", "manual"
            records.append({"structureID": s["id"], "sourceID": "acu361", "sourceAssetIDs": [s["name"]], "nameEN": s["name"],
                            "nameJA": name_ja, "nameJAStatus": ja_status, "tissueKind": s["tissue"], "tissueJA": TISSUE_JA[s["tissue"]],
                            "geometryKind": geometry_kind(s["layer"], s["tissue"], s["closed"]), "laterality": laterality(s["name"]),
                            "positionStatus": "source", "geometrySource": "acu361", "zAnatomyGroup": s["group"],
                            "compute": ref, "display": dict(ref),
                            "boundsMM": {"min": [round(float(x), 2) for x in s["min"]], "max": [round(float(x), 2) for x in s["max"]]}})

        # Presets: same landmark structure by English name, landmark moved by the region offset.
        kept_by_key = {english_key(r["nameEN"]): r["structureID"] for r in records}
        old_names = {o["structureID"]: o["nameEN"] for o in old["structures"]}
        old_bounds = {o["structureID"]: o["boundsMM"] for o in old["structures"]}
        new_bounds = {r["structureID"]: r["boundsMM"] for r in records}
        presets, dropped = [], []
        for p in old["presets"]:
            target = kept_by_key.get(english_key(old_names.get(p["landmarkStructureID"], "")))
            if target is None:
                dropped.append(p["id"])
                continue
            # Keep the landmark at the same place within its structure: the bodies differ in posture (neck, hips), so a
            # single shift per region can put a neck preset onto the clavicle.
            o_lo, o_hi = (np.array(old_bounds[p["landmarkStructureID"]][k]) for k in ("min", "max"))
            n_lo, n_hi = (np.array(new_bounds[target][k]) for k in ("min", "max"))
            fraction = np.clip((np.array(p["landmarkMM"]) - o_lo) / np.maximum(o_hi - o_lo, 1e-6), 0, 1)
            landmark = n_lo + fraction * (n_hi - n_lo)
            preset = dict(p, landmarkStructureID=target, landmarkMM=[round(float(x), 3) for x in landmark])
            if p["id"] in STEEPER_RAY:
                # Acu361's thighs sit closer together: a 45° medial ray from the femur crosses the groin to the other side.
                x = STEEPER_RAY[p["id"]] * np.sign(p["rayDirection"][0])
                preset["rayDirection"] = [round(float(x), 6), round(-float(np.sqrt(1 - x * x)), 6), 0.0]
            presets.append(preset)

        digest = hashlib.sha256(out).hexdigest()
        counts = {}
        for r in records:
            counts[r["tissueKind"]] = counts.get(r["tissueKind"], 0) + 1
        manifest = {k: v for k, v in old.items() if k not in ("structures", "presets", "humanAtlasReference", "excluded")}
        manifest.update(packVersion=f"a361-{digest[:12]}", status=STATUS, coordinateFrameID=FRAME_ID,
                        regionBoxMM={"min": [round(float(x), 1) for x in lo], "max": [round(float(x), 1) for x in hi]},
                        computeSHA256=digest, displaySHA256=digest, geometryPolicy="acu361_fixed",
                        sourceReference={"repository": "https://github.com/Elwyn921/Acu361", "tag": "v1.0.1",
                                         "commit": "9a5ccc1dd5b9458bf624e7be539d5cc87d81f33b", "license": "CC BY-SA 4.0",
                                         "transform": "X = x, Y = -z, Z = y (mm)"},
                        contactSurfaceStructureID=SKIN_ID, presets=presets, tissueCounts=counts, knownGaps=list(GAPS),
                        structures=records)
        pack_dir = OUTPUT / pack_id
        pack_dir.mkdir()
        (pack_dir / manifest["computeFile"]).write_bytes(out)
        (pack_dir / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=1) + "\n", encoding="utf8")
        report["packs"][pack_id] = {"structures": len(records), "bytes": len(out), "boneMatches": bone_matches,
                                    "offsetMM": [round(float(x), 1) for x in offset], "presetsKept": len(presets), "presetsDropped": dropped}
        print(pack_id, len(records), "structures", f"{len(out) / 1e6:.1f} MB", "offset", np.round(offset, 1), "presets", len(presets), "dropped", dropped)

    shutil.copy(ROOT / "Docs/ACU361_THIRD_PARTY_NOTICES.md", OUTPUT / "THIRD_PARTY_NOTICES.md")
    REPORT.write_text(json.dumps(report, ensure_ascii=False, indent=1) + "\n", encoding="utf8")
    print("kept", len(structures), "removed", len(removed), "japanese", len(japanese))


if __name__ == "__main__":
    main()
