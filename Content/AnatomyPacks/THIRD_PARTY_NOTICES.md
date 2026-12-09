# Third-party anatomy asset notices

This notice is included with the anatomy-pack folder copied into the Acu-Point app bundle.

## Acu361 v1.0.1 — CC BY-SA 4.0

The 3D body comes from Acu361 v1.0.1 (https://github.com/Elwyn921/Acu361, tag `v1.0.1`, commit `9a5ccc1dd5b9458bf624e7be539d5cc87d81f33b`), licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

> Zhang Y, Reese TG, He Y, Zhu M. Acu361: Precise, Expert-Consensus Locations of the 361 WHO Standard Acupoints. Version 1.0.1, 2026. doi:10.5281/zenodo.24448101. Human Motion & Molecular Health Lab, Department of Statistics, Purdue University.

Acu361's body is adapted from Z-Anatomy, which is based on BodyParts3D:

- "Z-Anatomy - The libre 3D atlas of anatomy - CC-BY-SA 4.0" (https://github.com/Z-Anatomy/Models-of-human-anatomy)
- "BodyParts3D - The Database Center for Life Science - CC-BY-SA 2.1 Japan" (https://dbarchive.biosciencedbc.jp/en/bodyparts3d/download.html)
- Cranial nerves: "Cranial Nerves and Foramina - by University of Dundee, CAHID - CC-BY 4.0", as credited by Z-Anatomy.

## Changes made for Acu-Point

- Axes permuted into the app frame: X = x, Y = -z, Z = y (millimetres). No scaling, translation or simplification.
- External male genitalia removed: the penis, testes, epididymides, ductus deferentes, urethra and the vessels and nerves that run into them. The skin over them is cut out and the opening closed with a new smooth surface (Scripts/build_acu361_packs.py, smooth_crotch); the rest of the skin is unchanged.
- Left out: the kidneys, renal pelvis and intrarenal vessels (Z-Anatomy credits a CC BY-NC 4.0 kidney model); the cochlea and vestibule (CC BY-NC-SA 4.0 inner ear); the lung lobes (provenance not answered); the brain (the "Brainder" and "White matter" models have no stated license).
- Meshes split into seven regional packs; structures classified by tissue; Japanese names added (from BodyParts3D where the English name matches, otherwise translated with AI and not yet reviewed).

The adapted packs are shared under CC BY-SA 4.0 with the app source at https://github.com/Acu-Tech-LAB/acu-point .
