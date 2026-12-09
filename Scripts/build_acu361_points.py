#!/usr/bin/env python3
"""Writes App/Resources/Acupoints/jicio-meridian-surface.json from Acu361 v1.0.1.

The app reads this file in the JIC stage frame (metres, glTF axes, offset origin). Acu361 uses the
same axes in millimetres, so stage = (x / 1000, y / 1000 + 0.0781112, z / 1000 - 0.1); the app's
JICStageFrame.pointMM then gives the pack frame X = x, Y = -z, Z = y used by build_acu361_packs.py.

Point positions are Acu361's expert-consensus locations, unchanged. Normals are the skin normal at the
nearest skin vertex. Meridian lines are Acu361's own surface lines. Keys follow the catalog:
"CODE:-1" right, "CODE:1" left (midline points use ":1"). GV24+ is not in Acu361 and gets no entry.
Replaces the BodyParts3D registration made by Scripts/register_acupoints_by_cun.py (kept as
ContentSource/jicio-meridian-surface-bodyparts3d-v2.json).
"""
import json
import struct
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "ContentSource/Acu361/data"
OUTPUT = ROOT / "App/Resources/Acupoints/jicio-meridian-surface.json"
STAGE_Y, STAGE_Z = 0.0781112, -0.1
SIDE_KEY = {"R": -1, "L": 1, "M": 1}
SIDE_NAME = {"R": "right", "L": "left"}
# Acu361 ruler landmarks the training screens use, by the app's Japanese landmark name.
LANDMARKS = {"ant_axillary_fold": "腋窩横紋前端"}


def stage(p):
    return [p[0] / 1000, p[1] / 1000 + STAGE_Y, p[2] / 1000 + STAGE_Z]


def skin():
    data = (SOURCE / "body/skin.glb").read_bytes()
    n = struct.unpack("<I", data[12:16])[0]
    doc = json.loads(data[20:20 + n])
    binary = data[20 + n + 8:]
    prim = doc["meshes"][doc["nodes"][0]["mesh"]]["primitives"][0]

    def array(index):
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        return np.frombuffer(binary, dtype="<f4", count=acc["count"] * 3,
                             offset=view.get("byteOffset", 0) + acc.get("byteOffset", 0)).reshape(-1, 3)

    return array(prim["attributes"]["POSITION"]), array(prim["attributes"]["NORMAL"])


def main():
    vertices, normals = skin()

    def normal_at(p):
        n = normals[np.argmin(((vertices - np.array(p)) ** 2).sum(axis=1))]
        return (n / np.linalg.norm(n)).tolist()

    points = json.loads((SOURCE / "points.json").read_text(encoding="utf8"))["points"]
    anchors = [{"key": f"{p['code']}:{SIDE_KEY[p['side']]}",
                "target": {"position": stage(p["pos"]), "normal": normal_at(p["pos"])}} for p in points]

    paths = []
    for code, meridian in json.loads((SOURCE / "meridians.json").read_text(encoding="utf8"))["meridians"].items():
        for side, segments in meridian["lines"].items():
            flat = []
            for segment in segments:
                samples = [stage(q) for q in segment["points"]]
                for a, b in zip(samples, samples[1:]):
                    flat += a + b
            paths.append({"id": code, "side": SIDE_NAME.get(side, "midline"), "vertices": flat})

    rulers = json.loads((SOURCE / "rulers.json").read_text(encoding="utf8"))
    landmarks = []
    for key, mark in rulers["landmarks"].items():
        base, _, side = key.rpartition("_")
        if base in LANDMARKS and side in SIDE_NAME:
            landmarks.append({"name": LANDMARKS[base], "side": SIDE_NAME[side], "position": stage(mark["pos"]), "normal": normal_at(mark["pos"])})

    OUTPUT.write_text(json.dumps({"source": "Acu361 v1.0.1 (CC BY-SA 4.0), 9a5ccc1dd5b9458bf624e7be539d5cc87d81f33b",
                                  "points": anchors, "paths": paths, "landmarks": landmarks}, ensure_ascii=False) + "\n", encoding="utf8")
    print(len(anchors), "points", len(paths), "paths", sum(len(p["vertices"]) // 6 for p in paths), "segments", len(landmarks), "landmarks")


if __name__ == "__main__":
    main()
