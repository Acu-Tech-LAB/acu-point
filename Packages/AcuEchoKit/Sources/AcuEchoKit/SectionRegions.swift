import Foundation

public enum SectionFillIssueCode: String, Codable, Sendable {
    case geometryKindUnknown = "geometry_kind_unknown"
    case openContour = "open_contour"
    case branchAmbiguous = "branch_ambiguous"
    case sheetOrCenterline = "sheet_or_centerline"
    case nestedLoopsNotTriangulated = "nested_loops_not_triangulated"
    case selfIntersection = "self_intersection"
    case triangulationFailed = "triangulation_failed"
}

public struct SectionFillIssue: Codable, Hashable, Sendable {
    public let structureID: String
    public let componentID: String
    public let code: SectionFillIssueCode
}

public struct SectionFilledRegion: Sendable {
    public let structureID: String
    public let componentID: String
    public let vertices: [SectionPoint2D]
    /// Flattened triples indexing `vertices`.
    public let triangleIndices: [Int]

    public init(structureID: String, componentID: String, vertices: [SectionPoint2D], triangleIndices: [Int]) {
        self.structureID = structureID
        self.componentID = componentID
        self.vertices = vertices
        self.triangleIndices = triangleIndices
    }
}

public struct SectionFillResult: Sendable {
    public let regions: [SectionFilledRegion]
    public let nonFilledContours: [SectionContour]
    public let issues: [SectionFillIssue]
}

/// Triangulates simple, non-nested closed loops. Unsupported topology remains an outline.
public enum SectionRegionBuilder {
    public static func build(_ contours: [SectionContour], geometryKindByComponentID: [String: AnatomyGeometryKind]) -> SectionFillResult {
        var regions: [SectionFilledRegion] = []
        var nonFilled: [SectionContour] = []
        var issues: [SectionFillIssue] = []
        let groups = Dictionary(grouping: contours, by: { GroupKey(structureID: $0.structureID, componentID: $0.componentID) })

        for group in groups.keys.sorted(by: { ($0.structureID, $0.componentID) < ($1.structureID, $1.componentID) }) {
            let all = groups[group] ?? []
            let kind = geometryKindByComponentID[group.componentID] ?? .unknown
            let closed = all.filter { $0.state == .closed }
            for contour in all where contour.state != .closed {
                nonFilled.append(contour)
                issues.append(.init(structureID: group.structureID, componentID: group.componentID, code: contour.state == .branchAmbiguous ? .branchAmbiguous : .openContour))
            }
            guard kind == .solid || kind == .tubeSurface else {
                for contour in closed { nonFilled.append(contour) }
                let code: SectionFillIssueCode = kind == .sheet || kind == .centerline ? .sheetOrCenterline : .geometryKindUnknown
                if !closed.isEmpty { issues.append(.init(structureID: group.structureID, componentID: group.componentID, code: code)) }
                continue
            }

            let selfIntersecting = Set(closed.indices.filter { hasSelfIntersection(closed[$0].points) })
            for index in selfIntersecting {
                nonFilled.append(closed[index])
                issues.append(.init(structureID: group.structureID, componentID: group.componentID, code: .selfIntersection))
            }
            let eligibleIndices = closed.indices.filter { !selfIntersecting.contains($0) }
            var nested = Set<Int>()
            for i in eligibleIndices {
                for j in eligibleIndices where j > i {
                    let aContainsB = contains(closed[i].points, point: closed[j].points[0])
                    let bContainsA = contains(closed[j].points, point: closed[i].points[0])
                    if aContainsB || bContainsA { nested.insert(i); nested.insert(j) }
                }
            }
            for index in nested {
                nonFilled.append(closed[index])
                issues.append(.init(structureID: group.structureID, componentID: group.componentID, code: .nestedLoopsNotTriangulated))
            }

            for index in eligibleIndices where !nested.contains(index) {
                guard let region = triangulate(closed[index]) else {
                    nonFilled.append(closed[index])
                    issues.append(.init(structureID: group.structureID, componentID: group.componentID, code: .triangulationFailed))
                    continue
                }
                regions.append(region)
            }
        }
        return SectionFillResult(regions: regions, nonFilledContours: nonFilled, issues: issues)
    }

    private struct GroupKey: Hashable {
        let structureID: String
        let componentID: String
    }

    private static func triangulate(_ contour: SectionContour) -> SectionFilledRegion? {
        var points = contour.points
        guard points.count >= 3 else { return nil }
        points = removeCollinearVertices(points)
        guard points.count >= 3, abs(signedArea(points)) > 1e-12 else { return nil }
        if signedArea(points) < 0 { points.reverse() }

        var remaining = Array(points.indices)
        var indices: [Int] = []
        var attempts = 0
        while remaining.count > 3 && attempts < points.count * points.count {
            attempts += 1
            var clipped = false
            for position in remaining.indices {
                let previous = remaining[(position + remaining.count - 1) % remaining.count]
                let current = remaining[position]
                let next = remaining[(position + 1) % remaining.count]
                guard cross2(points[previous], points[current], points[next]) > 1e-12 else { continue }
                let containsAnother = remaining.contains { candidate in
                    candidate != previous && candidate != current && candidate != next && pointInTriangle(points[candidate], points[previous], points[current], points[next])
                }
                guard !containsAnother else { continue }
                indices.append(contentsOf: [previous, current, next])
                remaining.remove(at: position)
                clipped = true
                break
            }
            if !clipped { return nil }
        }
        guard remaining.count == 3 else { return nil }
        indices.append(contentsOf: remaining)
        return SectionFilledRegion(structureID: contour.structureID, componentID: contour.componentID, vertices: points, triangleIndices: indices)
    }

    private static func removeCollinearVertices(_ input: [SectionPoint2D]) -> [SectionPoint2D] {
        var points = input
        var changed = true
        while changed && points.count > 3 {
            changed = false
            for index in points.indices {
                let previous = points[(index + points.count - 1) % points.count]
                let current = points[index]
                let next = points[(index + 1) % points.count]
                if abs(cross2(previous, current, next)) <= 1e-12 {
                    points.remove(at: index)
                    changed = true
                    break
                }
            }
        }
        return points
    }

    private static func signedArea(_ points: [SectionPoint2D]) -> Double {
        var area = 0.0
        for index in points.indices {
            let a = points[index], b = points[(index + 1) % points.count]
            area += a.uMM * b.depthMM - b.uMM * a.depthMM
        }
        return area * 0.5
    }

    private static func hasSelfIntersection(_ points: [SectionPoint2D]) -> Bool {
        guard points.count >= 4 else { return false }
        for i in points.indices {
            let iNext = (i + 1) % points.count
            for j in points.indices where j > i {
                let jNext = (j + 1) % points.count
                if i == j || iNext == j || jNext == i { continue }
                if segmentsIntersect(points[i], points[iNext], points[j], points[jNext]) { return true }
            }
        }
        return false
    }

    private static func segmentsIntersect(_ a: SectionPoint2D, _ b: SectionPoint2D, _ c: SectionPoint2D, _ d: SectionPoint2D) -> Bool {
        let abC = cross2(a, b, c), abD = cross2(a, b, d)
        let cdA = cross2(c, d, a), cdB = cross2(c, d, b)
        return abC * abD < -1e-12 && cdA * cdB < -1e-12
    }

    private static func contains(_ polygon: [SectionPoint2D], point: SectionPoint2D) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.depthMM > point.depthMM) != (b.depthMM > point.depthMM),
               point.uMM < (b.uMM - a.uMM) * (point.depthMM - a.depthMM) / (b.depthMM - a.depthMM) + a.uMM {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    private static func pointInTriangle(_ p: SectionPoint2D, _ a: SectionPoint2D, _ b: SectionPoint2D, _ c: SectionPoint2D) -> Bool {
        let ab = cross2(a, b, p), bc = cross2(b, c, p), ca = cross2(c, a, p)
        return ab >= -1e-12 && bc >= -1e-12 && ca >= -1e-12
    }

    private static func cross2(_ a: SectionPoint2D, _ b: SectionPoint2D, _ c: SectionPoint2D) -> Double {
        (b.uMM - a.uMM) * (c.depthMM - a.depthMM) - (b.depthMM - a.depthMM) * (c.uMM - a.uMM)
    }
}
