import Foundation

/// A study unit defined by named acupoints, never by a pack's bounding box. Limits come only from
/// the projected positions of the points themselves, so no anatomical coordinate is invented.
/// Limb ranges overlap on purpose: a point on a boundary stays with its neighbours in both ranges.
public struct LearningRegion: Identifiable, Hashable, Sendable {
    public enum Group: String, CaseIterable, Sendable {
        case upperLimb = "上肢", lowerLimb = "下肢", trunk = "体幹・頭頸部"
    }
    /// A height limit along the body's superior axis (BodyParts3D +Z).
    public indirect enum Limit: Hashable, Sendable {
        case membersMinimum, membersMaximum
        case anchors(Set<String>)
        case midpoint(Limit, Limit)
    }

    public let id: String
    public let title: String
    public let group: Group
    /// Limb ranges exist once per side; trunk ranges keep both sides and the midline together.
    public let isLateral: Bool
    public let sourceRegions: Set<String>
    public let extraCodes: Set<String>
    public let lower: Limit
    public let upper: Limit
    public let toleranceMM: Double
    public let viewsFromBack: Bool
    public let viewsFromAbove: Bool

    init(id: String, title: String, group: Group, isLateral: Bool = true, sourceRegions: Set<String>, extraCodes: Set<String> = [],
         lower: Limit = .membersMinimum, upper: Limit = .membersMaximum, toleranceMM: Double,
         viewsFromBack: Bool = false, viewsFromAbove: Bool = false) {
        self.id = id; self.title = title; self.group = group; self.isLateral = isLateral
        self.sourceRegions = sourceRegions; self.extraCodes = extraCodes; self.lower = lower; self.upper = upper
        self.toleranceMM = toleranceMM; self.viewsFromBack = viewsFromBack; self.viewsFromAbove = viewsFromAbove
    }

    private static let wrist = Limit.anchors(["LI5", "LU9", "PC7", "HT7", "TE4", "SI5"])
    private static let elbow = Limit.anchors(["LI11", "LU5", "PC3", "HT3", "SI8"])
    private static let forearmMiddle = Limit.midpoint(wrist, elbow)
    private static let upperArmMiddle = Limit.midpoint(elbow, .anchors(["LI15"]))
    private static let ankle = Limit.anchors(["ST41", "SP5", "KI3", "BL60", "GB40", "LR4"])
    private static let knee = Limit.anchors(["ST35", "SP9", "KI10", "BL40", "LR8"])
    private static let lowerLegMiddle = Limit.midpoint(ankle, knee)
    private static let thighMiddle = Limit.midpoint(knee, .anchors(["GB30"]))
    private static let armSources: Set<String> = ["arm"]
    // 肩髃 and 肩髎 are catalogued under "shoulder" but belong to the upper arm's study range.
    private static let armExtras: Set<String> = ["LI15", "TE14"]
    private static let legSources: Set<String> = ["leg"]
    private static let armTolerance = 8.0, legTolerance = 16.0
    // 解渓 sits on the crease above the malleoli, about 22 mm over the mean height of the ankle points.
    private static let footTolerance = 24.0

    public static let all: [LearningRegion] = [
        .init(id: "hand", title: "手・指", group: .upperLimb, sourceRegions: armSources, upper: wrist, toleranceMM: armTolerance),
        .init(id: "fingertip_forearm", title: "指先〜前腕中点", group: .upperLimb, sourceRegions: armSources, upper: forearmMiddle, toleranceMM: armTolerance),
        .init(id: "wrist_elbow", title: "手首〜肘", group: .upperLimb, sourceRegions: armSources, lower: wrist, upper: elbow, toleranceMM: armTolerance),
        .init(id: "forearm_upperarm", title: "前腕中点〜上腕中点", group: .upperLimb, sourceRegions: armSources, extraCodes: armExtras, lower: forearmMiddle, upper: upperArmMiddle, toleranceMM: armTolerance),
        .init(id: "elbow_shoulder", title: "肘〜肩", group: .upperLimb, sourceRegions: armSources, extraCodes: armExtras, lower: elbow, toleranceMM: armTolerance),
        .init(id: "foot", title: "足・趾", group: .lowerLimb, sourceRegions: legSources, upper: ankle, toleranceMM: footTolerance, viewsFromAbove: true),
        .init(id: "toe_lowerleg", title: "足先〜下腿中点", group: .lowerLimb, sourceRegions: legSources, upper: lowerLegMiddle, toleranceMM: legTolerance),
        .init(id: "ankle_knee", title: "足首〜膝", group: .lowerLimb, sourceRegions: legSources, lower: ankle, upper: knee, toleranceMM: legTolerance),
        .init(id: "lowerleg_thigh", title: "下腿中点〜大腿中点", group: .lowerLimb, sourceRegions: legSources, lower: lowerLegMiddle, upper: thighMiddle, toleranceMM: legTolerance),
        .init(id: "knee_hip", title: "膝〜股関節", group: .lowerLimb, sourceRegions: legSources, lower: knee, toleranceMM: legTolerance),
        .init(id: "head_neck", title: "頭頸部", group: .trunk, isLateral: false, sourceRegions: ["head"], toleranceMM: 0),
        .init(id: "shoulder", title: "肩・上背部", group: .trunk, isLateral: false, sourceRegions: ["shoulder"], toleranceMM: 0),
        .init(id: "chest", title: "胸部", group: .trunk, isLateral: false, sourceRegions: ["abdomen"], lower: .anchors(["CV15"]), toleranceMM: 0),
        .init(id: "abdomen", title: "腹部", group: .trunk, isLateral: false, sourceRegions: ["abdomen"], upper: .anchors(["CV15"]), toleranceMM: 0),
        .init(id: "upper_back", title: "背部", group: .trunk, isLateral: false, sourceRegions: ["waist"], lower: .anchors(["GV5"]), toleranceMM: 0, viewsFromBack: true),
        .init(id: "low_back", title: "腰仙部", group: .trunk, isLateral: false, sourceRegions: ["waist"], upper: .anchors(["GV5"]), toleranceMM: 0, viewsFromBack: true),
    ]
}

/// One projected body-surface instance, as supplied by the app's point catalog.
public struct LearningRegionPoint: Sendable {
    public let locationID: String
    public let code: String
    public let side: String
    public let sourceRegion: String
    public let positionMM: SIMD3<Double>
    public init(locationID: String, code: String, side: String, sourceRegion: String, positionMM: SIMD3<Double>) {
        self.locationID = locationID; self.code = code; self.side = side
        self.sourceRegion = sourceRegion; self.positionMM = positionMM
    }
}

public struct ResolvedLearningRegion: Identifiable, Hashable, Sendable {
    public let region: LearningRegion
    /// nil for trunk ranges, which include both sides and the midline.
    public let side: String?
    public let locationIDs: Set<String>
    public let codes: Set<String>
    public let minimumMM: SIMD3<Double>
    public let maximumMM: SIMD3<Double>
    public var id: String { "\(region.id)|\(side ?? "both")" }

    /// Returns nil when an anchor has no projected point; a range is never guessed.
    public static func resolve(_ region: LearningRegion, side: String?, points: [LearningRegionPoint]) -> Self? {
        guard region.isLateral == (side != nil) else { return nil }
        let candidates = points.filter { point in
            (side == nil || point.side == side) &&
            (region.sourceRegions.contains(point.sourceRegion) || region.extraCodes.contains(point.code))
        }
        guard !candidates.isEmpty else { return nil }
        let heights = candidates.map(\.positionMM.z)
        func height(_ limit: LearningRegion.Limit) -> Double? {
            switch limit {
            case .membersMinimum: return heights.min()
            case .membersMaximum: return heights.max()
            case let .anchors(codes):
                let values = points.filter { (side == nil || $0.side == side) && codes.contains($0.code) }.map(\.positionMM.z)
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            case let .midpoint(a, b):
                guard let a = height(a), let b = height(b) else { return nil }
                return (a + b) / 2
            }
        }
        guard let lower = height(region.lower), let upper = height(region.upper), lower < upper else { return nil }
        let members = candidates.filter {
            $0.positionMM.z >= lower - region.toleranceMM && $0.positionMM.z <= upper + region.toleranceMM
        }
        guard !members.isEmpty else { return nil }
        var lo = SIMD3<Double>(repeating: .infinity), hi = SIMD3<Double>(repeating: -.infinity)
        for member in members {
            for axis in 0..<3 {
                lo[axis] = min(lo[axis], member.positionMM[axis]); hi[axis] = max(hi[axis], member.positionMM[axis])
            }
        }
        return Self(region: region, side: side, locationIDs: Set(members.map(\.locationID)), codes: Set(members.map(\.code)),
                    minimumMM: lo, maximumMM: hi)
    }
}
