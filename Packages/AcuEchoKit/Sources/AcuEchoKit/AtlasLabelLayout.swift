import CoreGraphics

/// Screen-space placement for point names. A label that finds no free spot is omitted rather than
/// overlapped, so everything drawn stays readable; zooming in gives the omitted ones room.
public enum AtlasLabelLayout {
    public struct Anchor: Sendable {
        public let id: String
        public let point: CGPoint
        public let size: CGSize
        public let isSelected: Bool
        public init(id: String, point: CGPoint, size: CGSize, isSelected: Bool = false) {
            self.id = id; self.point = point; self.size = size; self.isSelected = isSelected
        }
    }

    private static let gap: CGFloat = 2
    private static let dotRadius: CGFloat = 3
    private static let horizontalOffsets: [CGFloat] = [8, 24, 48, 80, 120]
    private static let verticalOffsets: [CGFloat] = [0, -18, 18, -36, 36, -54, 54]

    /// Returns each placed label's rectangle by anchor ID. Selected anchors are placed first, and
    /// labels grow away from the group's center so they leave the body rather than cover it.
    public static func place(_ anchors: [Anchor], in bounds: CGRect) -> [String: CGRect] {
        let inside = anchors.filter { bounds.contains($0.point) }
        guard !inside.isEmpty else { return [:] }
        let centerX = inside.map(\.point.x).reduce(0, +) / CGFloat(inside.count)
        let ordered = inside.sorted {
            if $0.isSelected != $1.isSelected { return $0.isSelected }
            if $0.point.y != $1.point.y { return $0.point.y < $1.point.y }
            return $0.id < $1.id
        }
        var placed: [String: CGRect] = [:]
        var occupied: [CGRect] = []
        for anchor in ordered {
            let others = inside.filter { $0.id != anchor.id }
            guard let rect = candidates(for: anchor, centerX: centerX).first(where: { rect in
                bounds.contains(rect) &&
                !occupied.contains { $0.insetBy(dx: -gap, dy: -gap).intersects(rect) } &&
                !others.contains { rect.insetBy(dx: -dotRadius, dy: -dotRadius).contains($0.point) }
            }) else { continue }
            placed[anchor.id] = rect
            occupied.append(rect)
        }
        return placed
    }

    /// Nearest spots first, on the outward side before the inward one.
    private static func candidates(for anchor: Anchor, centerX: CGFloat) -> [CGRect] {
        let outward: CGFloat = anchor.point.x >= centerX ? 1 : -1
        var spots: [(cost: CGFloat, rect: CGRect)] = []
        for side in [outward, -outward] {
            for dx in horizontalOffsets {
                for dy in verticalOffsets {
                    let x = side > 0 ? anchor.point.x + dx : anchor.point.x - dx - anchor.size.width
                    let rect = CGRect(x: x, y: anchor.point.y + dy - anchor.size.height / 2,
                                      width: anchor.size.width, height: anchor.size.height)
                    // Crossing to the far side of the body costs more than a longer leader.
                    spots.append((dx + abs(dy) * 1.5 + (side == outward ? 0 : 60), rect))
                }
            }
        }
        return spots.sorted { $0.cost < $1.cost }.map(\.rect)
    }
}
