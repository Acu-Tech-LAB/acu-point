import Foundation

/// Sorts the structures under a point into kinds of tissue, with the ones worth showing first.
/// A structure the textbook's anatomy field names comes before any other, then the one nearest the skin.
/// This orders a list. It says nothing about which structure lies directly under the point.
public enum VicinityGroups {
    public enum Group: String, CaseIterable, Sendable {
        case muscle = "筋・腱", nerve = "神経", vessel = "血管", other = "骨・その他"

        public init(tissueKind: String) {
            switch tissueKind {
            case "muscle", "tendon": self = .muscle
            case "nerve": self = .nerve
            case "artery", "vein": self = .vessel
            default: self = .other
            }
        }
    }

    public struct Item: Identifiable, Equatable, Sendable {
        public let id: Int
        public let group: Group
        public let isNamedInTextbook: Bool
        public let depthMM: Double
        public init(id: Int, group: Group, isNamedInTextbook: Bool, depthMM: Double) {
            self.id = id; self.group = group; self.isNamedInTextbook = isNamedInTextbook; self.depthMM = depthMM
        }
    }

    public struct Section: Identifiable, Equatable, Sendable {
        public let group: Group
        public let top: [Item]
        public let rest: [Item]
        public var id: Group { group }
    }

    /// Groups without a structure are left out.
    public static func sections(_ items: [Item], topCount: Int = 2) -> [Section] {
        Group.allCases.compactMap { group in
            let ordered = items.filter { $0.group == group }.sorted {
                $0.isNamedInTextbook != $1.isNamedInTextbook ? $0.isNamedInTextbook : $0.depthMM < $1.depthMM
            }
            guard !ordered.isEmpty else { return nil }
            return Section(group: group, top: Array(ordered.prefix(topCount)), rest: Array(ordered.dropFirst(topCount)))
        }
    }
}
