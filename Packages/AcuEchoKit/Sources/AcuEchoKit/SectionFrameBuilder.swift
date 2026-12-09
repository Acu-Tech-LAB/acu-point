import Foundation

/// Per-structure summary of what one section frame contains.
public struct SectionStructureStat: Sendable, Identifiable, Hashable {
    public let index: Int
    public var id: Int { index }
    public let pixelCount: Int
    public let linePixelCount: Int
    public let minDepthMM: Double
    public let maxDepthMM: Double
    /// Pixel inside the structure closest to its centroid (label anchor).
    public let anchorX: Int
    public let anchorY: Int
}

/// One immutable section computed for exactly one probe state/revision.
/// Pixel (x, y): x = 0 at the image left (−width/2), y = 0 at the skin contact depth.
public struct SectionFrame: Sendable {
    public let revision: Int
    public let state: ProbeState
    public let axes: ProbeAxes
    public let columns: Int
    public let rows: Int
    public let mmPerPixel: Double
    /// Structure index owning each pixel after the overlap rule, or -1.
    public let owner: [Int32]
    /// Inside the outer skin surface (skin layer + body interior).
    public let insideBody: [Bool]
    /// Structure index of a section outline passing through the pixel (highest priority), or -1.
    public let line: [Int32]
    /// Pixels where two structures overlapped and the overlap rule decided the owner.
    public let overlapResolvedCount: Int
    /// Columns where a structure's crossings were unpaired (open surface / beyond range); left unfilled.
    public let unpairedCrossingCount: Int
    public let stats: [SectionStructureStat]
    public let computeMilliseconds: Double

    public var widthMM: Double { Double(columns) * mmPerPixel }
    public var depthMM: Double { Double(rows) * mmPerPixel }

    public func ownerIndex(x: Int, y: Int) -> Int? {
        guard (0..<columns).contains(x), (0..<rows).contains(y) else { return nil }
        let o = owner[y * columns + x]
        if o >= 0 { return Int(o) }
        let l = line[y * columns + x]
        return l >= 0 ? Int(l) : nil
    }

    /// World (mm) position of a pixel centre — used for anatomically anchored texture.
    public func worldPoint(x: Int, y: Int) -> SIMD3<Double> {
        let u = -widthMM * 0.5 + (Double(x) + 0.5) * mmPerPixel
        let d = (Double(y) + 0.5) * mmPerPixel
        return state.contactMM + axes.width * u + axes.depth * d
    }
}

public enum SectionFrameBuilder {
    public static func build(pack: AnatomyPack, state: ProbeState, revision: Int, mmPerPixel: Double = 0.1, marginMM: Double = 150) -> SectionFrame {
        let started = Date()
        let plane = ProbeKinematics.plane(pack: pack, state: state)
        let axes = ProbeKinematics.axes(pack: pack, state: state)
        let columns = max(1, Int((state.apertureMM / mmPerPixel).rounded()))
        let rows = max(1, Int((state.depthMM / mmPerPixel).rounded()))
        let result = SectionEngine.intersect(meshes: pack.sectionMeshes, plane: plane, toleranceMM: 1e-4, windowMarginMM: marginMM)

        let indexByID = Dictionary(uniqueKeysWithValues: pack.structures.map { ($0.id, $0.index) })
        let structures = pack.structures
        // Smaller structures win ties within the same tissue priority (vessel inside a muscle envelope, etc.).
        let volume = structures.map { s -> Double in let e = s.boundsMax - s.boundsMin; return max(1e-6, e.x * e.y * e.z) }
        func beats(_ a: Int, _ b: Int) -> Bool {
            let pa = structures[a].tissue.overlapPriority, pb = structures[b].tissue.overlapPriority
            return pa != pb ? pa > pb : volume[a] < volume[b]
        }

        // Bucket column crossings: per column, (structure, depth) for segments spanning that column centre.
        var crossings = [[(Int32, Double)]](repeating: [], count: columns)
        var line = [Int32](repeating: -1, count: columns * rows)
        let halfWidth = plane.widthMM * 0.5
        for segment in result.segments {
            guard let s = indexByID[segment.structureID] else { continue }
            let (a, b) = (segment.start, segment.end)
            // column crossings (half-open in u so shared endpoints count once)
            let u0 = min(a.uMM, b.uMM), u1 = max(a.uMM, b.uMM)
            if u1 > u0 {
                let firstColumn = max(0, Int(ceil((u0 + halfWidth) / mmPerPixel - 0.5)))
                let lastColumn = min(columns - 1, Int(ceil((u1 + halfWidth) / mmPerPixel - 0.5)) - 1)
                if firstColumn <= lastColumn {
                    for x in firstColumn...lastColumn {
                        let uc = -halfWidth + (Double(x) + 0.5) * mmPerPixel
                        let t = (uc - a.uMM) / (b.uMM - a.uMM)
                        crossings[x].append((Int32(s), a.depthMM + t * (b.depthMM - a.depthMM)))
                    }
                }
            }
            // outline raster (inside the window only)
            let length = hypot(b.uMM - a.uMM, b.depthMM - a.depthMM)
            let steps = max(1, Int(length / (mmPerPixel * 0.5)))
            for k in 0...steps {
                let t = Double(k) / Double(steps)
                let u = a.uMM + (b.uMM - a.uMM) * t, d = a.depthMM + (b.depthMM - a.depthMM) * t
                let x = Int((u + halfWidth) / mmPerPixel), y = Int(d / mmPerPixel)
                guard (0..<columns).contains(x), (0..<rows).contains(y) else { continue }
                let p = y * columns + x
                if line[p] < 0 || beats(s, Int(line[p])) { line[p] = Int32(s) }
            }
        }

        var owner = [Int32](repeating: -1, count: columns * rows)
        var inside = [Bool](repeating: false, count: columns * rows)
        var overlapCount = 0
        var unpaired = 0
        let skin = pack.skinIndex
        for x in 0..<columns {
            var list = crossings[x]
            list.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
            var i = 0
            while i < list.count {
                let s = Int(list[i].0)
                var j = i
                while j < list.count && Int(list[j].0) == s { j += 1 }
                let depths = list[i..<j].map(\.1)
                let fillable = structures[s].geometryKind != "sheet" && structures[s].geometryKind != "centerline"
                if s == skin {
                    // Count only skin surfaces from just above the contact: higher up the column may pass
                    // through another body part (the other leg) and break the parity.
                    // k crossings above a pixel: k % 4 in 1...3 => inside the body (skin layer, interior, far skin layer)
                    let near = depths.filter { $0 > -15 }
                    for y in 0..<rows {
                        let depth = (Double(y) + 0.5) * mmPerPixel
                        let k = near.reduce(0) { $0 + ($1 < depth ? 1 : 0) }
                        if k % 4 != 0 { inside[y * columns + x] = true }
                    }
                }
                // An odd count means the column passed through a gap in the surface; pairing the crossings would fill
                // from the wrong one down to the bottom of the image, so the column keeps only the outline.
                if fillable && depths.count % 2 == 1 { unpaired += 1 }
                if fillable && depths.count % 2 == 0 {
                    var p = 0
                    while p + 1 < depths.count {
                        let y0 = max(0, Int(ceil(depths[p] / mmPerPixel - 0.5)))
                        let y1 = min(rows - 1, Int(floor(depths[p + 1] / mmPerPixel - 0.5)))
                        if y0 <= y1 {
                            for y in y0...y1 {
                                let q = y * columns + x
                                let current = owner[q]
                                if current < 0 { owner[q] = Int32(s) }
                                else if Int(current) != s {
                                    overlapCount += 1
                                    if beats(s, Int(current)) { owner[q] = Int32(s) }
                                }
                            }
                        }
                        p += 2
                    }
                }
                i = j
            }
        }

        // Stats per structure (filled pixels + outline-only sheets).
        var count = [Int](repeating: 0, count: structures.count)
        var lineCount = [Int](repeating: 0, count: structures.count)
        var sumX = [Double](repeating: 0, count: structures.count), sumY = sumX
        var minY = [Int](repeating: Int.max, count: structures.count), maxY = [Int](repeating: -1, count: structures.count)
        for y in 0..<rows {
            for x in 0..<columns {
                let p = y * columns + x
                let o = Int(owner[p])
                if o >= 0 {
                    count[o] += 1; sumX[o] += Double(x); sumY[o] += Double(y)
                    minY[o] = min(minY[o], y); maxY[o] = max(maxY[o], y)
                }
                let l = Int(line[p])
                if l >= 0 {
                    lineCount[l] += 1
                    if count[l] == 0 && (structures[l].geometryKind == "sheet") {
                        minY[l] = min(minY[l], y); maxY[l] = max(maxY[l], y)
                    }
                }
            }
        }
        var stats: [SectionStructureStat] = []
        for s in structures.indices where s != skin {
            let isSheet = structures[s].geometryKind == "sheet"
            guard count[s] >= 4 || (isSheet && lineCount[s] >= 4) else { continue }
            var ax = 0, ay = 0
            if count[s] > 0 {
                let cx = sumX[s] / Double(count[s]), cy = sumY[s] / Double(count[s])
                var best = Double.infinity
                // nearest owned pixel to the centroid (concave shapes)
                for y in minY[s]...maxY[s] {
                    for x in 0..<columns where owner[y * columns + x] == Int32(s) {
                        let d = (Double(x) - cx) * (Double(x) - cx) + (Double(y) - cy) * (Double(y) - cy)
                        if d < best { best = d; ax = x; ay = y }
                    }
                }
            } else {
                for p in line.indices where line[p] == Int32(s) { ax = p % columns; ay = p / columns; break }
            }
            stats.append(SectionStructureStat(index: s, pixelCount: count[s], linePixelCount: lineCount[s],
                                              minDepthMM: Double(max(0, minY[s])) * mmPerPixel, maxDepthMM: Double(maxY[s] + 1) * mmPerPixel,
                                              anchorX: ax, anchorY: ay))
        }
        stats.sort { $0.anchorY != $1.anchorY ? $0.anchorY < $1.anchorY : $0.anchorX < $1.anchorX }
        return SectionFrame(revision: revision, state: state, axes: axes, columns: columns, rows: rows, mmPerPixel: mmPerPixel,
                            owner: owner, insideBody: inside, line: line, overlapResolvedCount: overlapCount,
                            unpairedCrossingCount: unpaired, stats: stats,
                            computeMilliseconds: Date().timeIntervalSince(started) * 1000)
    }
}
