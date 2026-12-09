#!/usr/bin/env python3
"""Read-only inventory for the unified human design; never rebuilds anatomy packs."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import struct
import zipfile


def sha(data):
    return hashlib.sha256(data).hexdigest()


def audit(project, packs):
    variants = defaultdict(list)
    pack_rows = []
    for path in sorted(packs.glob('*/manifest.json')):
        manifest_bytes = path.read_bytes()
        m = json.loads(manifest_bytes)
        compute = (path.parent / m['computeFile']).read_bytes()
        if sha(compute) != m['computeSHA256']:
            raise ValueError('Compute hash mismatch: ' + m['packID'])
        skin = None
        for s in m['structures']:
            ref = s['compute']
            vo, io = ref['vertexByteOffset'], ref['indexByteOffset']
            vn, tn = ref['vertexCount'] * 12, ref['triangleCount'] * 12
            if min(vo, io, vn, tn) < 0 or vo + vn > len(compute) or io + tn > len(compute):
                raise ValueError('Mesh buffer out of range: ' + s['structureID'])
            vertices, indices = compute[vo:vo + vn], compute[io:io + tn]
            row = {
                'packID': m['packID'], 'structureID': s['structureID'],
                'sourceID': s['sourceID'], 'sourceAssetIDs': s['sourceAssetIDs'],
                'storedGeometrySHA256': sha(vertices + indices),
                'vertexCount': ref['vertexCount'], 'triangleCount': ref['triangleCount'],
                'positionStatus': s['positionStatus'],
            }
            variants[s['structureID']].append(row)
            if s['structureID'] == m['contactSurfaceStructureID']:
                # AnatomyPack.load removes repeated-index triangles, preserving order.
                filtered = bytearray()
                for a, b, c in struct.iter_unpack('<III', indices):
                    if max(a, b, c) >= ref['vertexCount']:
                        raise ValueError('Skin index out of range')
                    if a != b and b != c and a != c:
                        filtered.extend(struct.pack('<III', a, b, c))
                skin = dict(row, runtimeFilteredGeometrySHA256=sha(vertices + filtered),
                            runtimeTriangleCount=len(filtered) // 12)
        if skin is None:
            raise ValueError('Missing skin: ' + m['packID'])
        pack_rows.append({
            'packID': m['packID'], 'packVersion': m['packVersion'],
            'manifestSHA256': sha(manifest_bytes), 'computeSHA256': m['computeSHA256'],
            'coordinateFrameID': m['coordinateFrameID'],
            'recordCount': len(m['structures']),
            'sourceCounts': dict(Counter(s['sourceID'] for s in m['structures'])),
            'skin': skin, 'knownGaps': m['knownGaps'],
            'registration': m.get('zAnatomyRegistration'),
        })
    if not pack_rows:
        raise ValueError('No pack manifests found')
    conflicts = {key: rows for key, rows in sorted(variants.items())
                 if len({row['storedGeometrySHA256'] for row in rows}) > 1}
    points = json.loads((project / 'App/Resources/Acupoints/jicio-acupoints.json').read_text())
    tcm = project / 'ContentSource/tcm-3d'
    paths = json.loads((tcm / 'app/meridian-surface.json').read_text())
    atlas = json.loads((tcm / 'public/models/atlas.json').read_text())
    archive_rows = []
    for folder in ('BodyParts3D',):
        for path in sorted((project / 'ContentSource' / folder).glob('*.zip')):
            with zipfile.ZipFile(path) as z:
                entries = z.namelist()
            archive_rows.append({'path': str(path.relative_to(project)),
                                 'entries': len(entries),
                                 'objFiles': sum(name.lower().endswith('.obj') for name in entries)})
    converter = tcm / 'scripts/convert-anatomy.py'
    return {
        'schemaVersion': 1,
        'scope': 'Design inventory of existing regional packs and locally stored source data; no merged dataset generated',
        'inputs': {'packs': 'Content/AnatomyPacks',
                   'sourceLock': 'ContentSource/sources.lock.json',
                   'sourceLockSHA256': sha((project / 'ContentSource/sources.lock.json').read_bytes())},
        'summary': {
            'packCount': len(pack_rows),
            'packStructureRecordCount': sum(p['recordCount'] for p in pack_rows),
            'uniqueLegacyStructureIDCount': len(variants),
            'repeatedLegacyStructureIDCount': sum(len(v) > 1 for v in variants.values()),
            'differentGeometryUnderSameLegacyIDCount': len(conflicts),
            'uniqueStoredSkinGeometryCount': len({p['skin']['storedGeometrySHA256'] for p in pack_rows}),
            'uniqueRuntimeSkinGeometryCount': len({p['skin']['runtimeFilteredGeometrySHA256'] for p in pack_rows}),
            'catalogDefinitionCount': len(points['points']),
            'catalogLocationCount': sum(len(p['locations']) for p in points['points']),
            'catalogMeridianCount': len({p['meridianID'] for p in points['points']}),
            'surfaceUnavailableCodes': [p['code'] for p in points['points'] if p['surfaceUnavailable']],
            'sourcePathCount': len(paths['paths']),
            'tcmAtlasPartCount': len(atlas['parts']),
        },
        'coordinateEvidence': {
            'sourceFile': str(converter.relative_to(project)), 'sha256': sha(converter.read_bytes()),
            'forward': 'JIC meters = (P.x * .001, P.z * .001 + .0781112, -P.y * .001 - .1), P = pack millimetres (acu361_mm)',
            'inverse': 'Pack millimetres = (1000 * JIC.x, -1000 * (JIC.z + .1), 1000 * (JIC.y - .0781112))',
            'status': 'Source conversion code evidence; modified teaching skin and individual point registration still require separate verification',
        },
        'archives': archive_rows, 'packs': pack_rows, 'conflictingGeometryVariants': conflicts,
    }


def main():
    project = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--packs', type=Path, default=project / 'Content/AnatomyPacks')
    parser.add_argument('--output', type=Path, default=project / 'Docs/ANATOMY_PACK_AUDIT_CURRENT.json')
    args = parser.parse_args()
    result = audit(project, args.packs)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps(result['summary'], ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
