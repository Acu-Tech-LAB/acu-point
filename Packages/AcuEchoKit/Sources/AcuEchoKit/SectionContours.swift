import Foundation

public enum SectionContourState: String, Codable, CaseIterable, Sendable {
    case closed, open, branchAmbiguous = "branch_ambiguous"
}

/// A stitched line path. Closed paths are not yet classified as outer boundaries or holes.
public struct SectionContour: Codable, Hashable, Sendable {
    public let structureID: String
    public let componentID: String
    public let state: SectionContourState
    /// The first point is not repeated at the end when state is `closed`.
    public let points: [SectionPoint2D]

    public init(structureID: String, componentID: String, state: SectionContourState, points: [SectionPoint2D]) {
        self.structureID = structureID
        self.componentID = componentID
        self.state = state
        self.points = points
    }
}

public enum SectionContourStitcher {
    public static func stitch(_ input: [SectionSegment], toleranceMM: Double = 1e-6) -> [SectionContour] {
        guard toleranceMM.isFinite, toleranceMM > 0 else { return [] }
        let groups = Dictionary(grouping: input, by: { GroupKey(structureID: $0.structureID, componentID: $0.componentID) })
        var results: [SectionContour] = []

        for group in groups.keys.sorted(by: { ($0.structureID, $0.componentID) < ($1.structureID, $1.componentID) }) {
            guard let sourceSegments = groups[group] else { continue }
            let segments = sourceSegments.filter { distance($0.start, $0.end) > toleranceMM }
                .sorted { segmentKey($0, tolerance: toleranceMM) < segmentKey($1, tolerance: toleranceMM) }
            let endpoints = segments.map { (key($0.start, tolerance: toleranceMM), key($0.end, tolerance: toleranceMM)) }
            var pointsByNode: [NodeKey: SectionPoint2D] = [:]
            var adjacency: [NodeKey: [Int]] = [:]
            for (edgeIndex, pair) in endpoints.enumerated() {
                pointsByNode[pair.0] = pointsByNode[pair.0] ?? segments[edgeIndex].start
                pointsByNode[pair.1] = pointsByNode[pair.1] ?? segments[edgeIndex].end
                adjacency[pair.0, default: []].append(edgeIndex)
                adjacency[pair.1, default: []].append(edgeIndex)
            }
            for node in adjacency.keys {
                adjacency[node]?.sort { otherNode(for: $0, at: node, endpoints: endpoints) < otherNode(for: $1, at: node, endpoints: endpoints) }
            }

            var visited = Set<Int>()
            let irregularNodes = adjacency.keys.filter { (adjacency[$0]?.count ?? 0) != 2 }.sorted()
            for startNode in irregularNodes {
                for edge in adjacency[startNode] ?? [] where !visited.contains(edge) {
                    results.append(walk(
                        start: startNode,
                        firstEdge: edge,
                        group: group,
                        segments: segments,
                        endpoints: endpoints,
                        pointsByNode: pointsByNode,
                        adjacency: adjacency,
                        visited: &visited
                    ))
                }
            }

            for edge in segments.indices where !visited.contains(edge) {
                let start = min(endpoints[edge].0, endpoints[edge].1)
                results.append(walk(
                    start: start,
                    firstEdge: edge,
                    group: group,
                    segments: segments,
                    endpoints: endpoints,
                    pointsByNode: pointsByNode,
                    adjacency: adjacency,
                    visited: &visited
                ))
            }
        }
        return results.sorted {
            if $0.structureID != $1.structureID { return $0.structureID < $1.structureID }
            if $0.componentID != $1.componentID { return $0.componentID < $1.componentID }
            let a = $0.points.first ?? .init(uMM: 0, depthMM: 0)
            let b = $1.points.first ?? .init(uMM: 0, depthMM: 0)
            return (a.uMM, a.depthMM) < (b.uMM, b.depthMM)
        }
    }

    private struct GroupKey: Hashable {
        let structureID: String
        let componentID: String
    }

    private struct NodeKey: Hashable, Comparable {
        let u: Int64
        let depth: Int64
        static func < (lhs: NodeKey, rhs: NodeKey) -> Bool { (lhs.u, lhs.depth) < (rhs.u, rhs.depth) }
    }

    private static func key(_ point: SectionPoint2D, tolerance: Double) -> NodeKey {
        NodeKey(u: Int64((point.uMM / tolerance).rounded()), depth: Int64((point.depthMM / tolerance).rounded()))
    }

    private static func segmentKey(_ segment: SectionSegment, tolerance: Double) -> (Int64, Int64, Int64, Int64) {
        let a = key(segment.start, tolerance: tolerance), b = key(segment.end, tolerance: tolerance)
        return a < b ? (a.u, a.depth, b.u, b.depth) : (b.u, b.depth, a.u, a.depth)
    }

    private static func otherNode(for edge: Int, at node: NodeKey, endpoints: [(NodeKey, NodeKey)]) -> NodeKey {
        endpoints[edge].0 == node ? endpoints[edge].1 : endpoints[edge].0
    }

    private static func walk(
        start: NodeKey,
        firstEdge: Int,
        group: GroupKey,
        segments: [SectionSegment],
        endpoints: [(NodeKey, NodeKey)],
        pointsByNode: [NodeKey: SectionPoint2D],
        adjacency: [NodeKey: [Int]],
        visited: inout Set<Int>
    ) -> SectionContour {
        var node = start
        var edge = firstEdge
        var nodes = [start]
        var branched = (adjacency[start]?.count ?? 0) > 2
        var closed = false
        while !visited.contains(edge) {
            visited.insert(edge)
            let next = otherNode(for: edge, at: node, endpoints: endpoints)
            if next == start {
                closed = true
                break
            }
            nodes.append(next)
            let neighbors = adjacency[next] ?? []
            if neighbors.count != 2 {
                branched = branched || neighbors.count > 2
                break
            }
            guard let nextEdge = neighbors.first(where: { !visited.contains($0) }) else { break }
            node = next
            edge = nextEdge
        }
        let state: SectionContourState = branched ? .branchAmbiguous : (closed ? .closed : .open)
        return SectionContour(
            structureID: group.structureID,
            componentID: group.componentID,
            state: state,
            points: nodes.compactMap { pointsByNode[$0] }
        )
    }

    private static func distance(_ a: SectionPoint2D, _ b: SectionPoint2D) -> Double {
        let du = a.uMM - b.uMM, dd = a.depthMM - b.depthMM
        return sqrt(du * du + dd * dd)
    }
}
