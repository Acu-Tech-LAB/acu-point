import CoreGraphics
import Testing
@testable import AcuEchoKit

struct AtlasLabelLayoutTests {
    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
    private let size = CGSize(width: 34, height: 18)

    private func column(count: Int, spacing: CGFloat, x: CGFloat = 200) -> [AtlasLabelLayout.Anchor] {
        (0..<count).map { .init(id: "p\($0)", point: CGPoint(x: x, y: 40 + CGFloat($0) * spacing), size: size) }
    }

    @Test func placedLabelsNeverOverlapOrLeaveTheBounds() {
        let placed = AtlasLabelLayout.place(column(count: 40, spacing: 6), in: bounds)
        #expect(!placed.isEmpty)
        let rects = Array(placed.values)
        for (i, a) in rects.enumerated() {
            #expect(bounds.contains(a))
            for b in rects[(i + 1)...] { #expect(!a.intersects(b)) }
        }
    }

    @Test func labelsDoNotCoverOtherPoints() {
        let anchors = column(count: 12, spacing: 12)
        let placed = AtlasLabelLayout.place(anchors, in: bounds)
        for (id, rect) in placed {
            for anchor in anchors where anchor.id != id { #expect(!rect.contains(anchor.point)) }
        }
    }

    @Test func spacedPointsAreAllPlacedBesideTheirAnchors() {
        let anchors = column(count: 5, spacing: 60)
        let placed = AtlasLabelLayout.place(anchors, in: bounds)
        #expect(placed.count == 5)
        for anchor in anchors {
            let rect = placed[anchor.id]!
            #expect(abs(rect.midY - anchor.point.y) < 1)
        }
    }

    @Test func selectedPointWinsInACrowd() {
        var anchors = (0..<80).map { AtlasLabelLayout.Anchor(id: "p\($0)", point: CGPoint(x: 195 + CGFloat($0 % 10), y: 40 + CGFloat($0) * 0.5), size: size) }
        anchors.append(.init(id: "selected", point: CGPoint(x: 200, y: 60), size: size, isSelected: true))
        #expect(AtlasLabelLayout.place(anchors, in: bounds)["selected"] != nil)
    }

    @Test func pointsOutsideTheBoundsGetNoLabel() {
        let anchor = AtlasLabelLayout.Anchor(id: "out", point: CGPoint(x: -20, y: 40), size: size)
        #expect(AtlasLabelLayout.place([anchor], in: bounds).isEmpty)
    }

    @Test func labelsGrowAwayFromTheCenter() {
        let anchors = [AtlasLabelLayout.Anchor(id: "left", point: CGPoint(x: 150, y: 100), size: size),
                       AtlasLabelLayout.Anchor(id: "right", point: CGPoint(x: 250, y: 100), size: size)]
        let placed = AtlasLabelLayout.place(anchors, in: bounds)
        #expect(placed["left"]!.maxX <= 150)
        #expect(placed["right"]!.minX >= 250)
    }

    @Test func sameInputGivesTheSameLayout() {
        let anchors = column(count: 30, spacing: 8)
        #expect(AtlasLabelLayout.place(anchors, in: bounds) == AtlasLabelLayout.place(anchors.reversed(), in: bounds))
    }
}
