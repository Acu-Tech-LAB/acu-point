#!/usr/bin/env python3
"""Builds the app's anatomy packs from the full development packs, keeping only sources cleared for sale.

Geometry of a kept structure is copied byte for byte; nothing is moved, simplified or refitted. Presets that land on
a removed structure are dropped. To add a source once its license is cleared, add its sourceID to ALLOWED_SOURCES,
rerun this script, then Scripts/build_anatomy_map.py. Run from anywhere.
"""
import hashlib
import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT.parent / "Acu-Echo/Content/AnatomyPacks"
OUTPUT = ROOT / "Content/AnatomyPacks"
NOTICES = ROOT / "Docs/ANATOMY_THIRD_PARTY_NOTICES.md"
ALLOWED_SOURCES = {"bodyparts3d"}
SOURCE_SPECIFIC_KEYS = ("zAnatomyFit", "zAnatomyRegistration")
# Sections that show no structure once the removed sources are gone.
EMPTY_PRESETS = {"arm-medial"}
# Titles that promise a structure the kept sources do not have.
TITLE_CHANGES = (("斜角筋間（腕神経叢）", "斜角筋間"), ("（大腿動静脈・神経）", "（大腿動静脈）"), ("大腿後面・坐骨神経短軸", "大腿後面・ハムストリング短軸"),
                 ("内果後方・脛骨神経短軸", "内果後方・短軸"), ("肘内側後方・尺骨神経短軸", "肘内側後方・短軸"))
STATUS = "commercial candidate; BodyParts3D geometry only; not medically reviewed"
GAPS = ("Only BodyParts3D structures are included. Most peripheral nerves, the whole liver, thyroid, parotid glands, sigmoid colon and "
        "some muscles (for example rectus abdominis, latissimus dorsi, masseter, temporalis) are not in the model.",
        "BodyParts3D does not include the heart or brain as whole organs.",
        "The BodyParts3D skin has no eyelid surface (open at the eyes), so the eyeball cannot be scanned from the skin; eye presets are omitted.")


def build(pack_dir, out_dir):
    manifest = json.loads((pack_dir / "manifest.json").read_text(encoding="utf8"))
    blob = (pack_dir / manifest["computeFile"]).read_bytes()
    kept = [s for s in manifest["structures"] if s["sourceID"] in ALLOWED_SOURCES]
    kept_ids = {s["structureID"] for s in kept}
    if manifest["contactSurfaceStructureID"] not in kept_ids:
        raise SystemExit(f"{manifest['packID']}: the contact surface comes from a removed source")

    out = bytearray()
    for s in kept:
        r = s["compute"]
        vertices = blob[r["vertexByteOffset"]:r["vertexByteOffset"] + r["vertexCount"] * 12]
        indices = blob[r["indexByteOffset"]:r["indexByteOffset"] + r["triangleCount"] * 12]
        moved = dict(r, vertexByteOffset=len(out), indexByteOffset=len(out) + len(vertices))
        out += vertices + indices
        s["compute"] = moved
        s["display"] = dict(moved)

    digest = hashlib.sha256(out).hexdigest()
    presets = [p for p in manifest["presets"] if p["landmarkStructureID"] in kept_ids and p["id"] not in EMPTY_PRESETS]
    for preset in presets:
        for old, new in TITLE_CHANGES:
            preset["title"] = preset["title"].replace(old, new)
    counts = {}
    for s in kept:
        counts[s["tissueKind"]] = counts.get(s["tissueKind"], 0) + 1
    for key in SOURCE_SPECIFIC_KEYS:
        manifest.pop(key, None)
    manifest.update(packVersion=f"v2-{digest[:12]}", status=STATUS, computeSHA256=digest, displaySHA256=digest, presets=presets,
                    tissueCounts=counts, knownGaps=list(GAPS), structures=kept)
    manifest["excluded"] = [e for e in manifest.get("excluded", []) if "Z-Anatomy" not in json.dumps(e, ensure_ascii=False)]

    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / manifest["computeFile"]).write_bytes(out)
    (out_dir / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=1) + "\n", encoding="utf8")
    return manifest["packID"], len(kept), len(manifest["presets"]), len(out)


def main():
    if OUTPUT.exists():
        shutil.rmtree(OUTPUT)
    for pack_dir in sorted(p for p in SOURCE.iterdir() if p.is_dir()):
        print(build(pack_dir, OUTPUT / pack_dir.name))
    shutil.copy(NOTICES, OUTPUT / "THIRD_PARTY_NOTICES.md")


if __name__ == "__main__":
    main()
