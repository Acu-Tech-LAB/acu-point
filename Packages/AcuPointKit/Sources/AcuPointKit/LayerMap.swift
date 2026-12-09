import Foundation

/// One point of `layer-map.json`, built by `Scripts/build_anatomy_map.py`: what the texts list at it, by kind.
/// Unreviewed. The order of kinds is by tissue, not by depth: this app teaches no depth.
public struct LayerMapPoint: Decodable, Equatable, Sendable {
    public enum Kind: String, Decodable, Sendable {
        case skinNerve, muscle, vessel, motorNerve
        public var title: String {
            switch self {
            case .skinNerve: "皮膚の神経"
            case .muscle: "筋"
            case .vessel: "血管"
            case .motorNerve: "筋を支配する神経"
            }
        }
    }
    public struct Term: Decodable, Equatable, Sendable {
        public let term: String
        public let structures: [String: [String]]
    }
    public struct Layer: Decodable, Equatable, Sendable {
        public let kind: Kind
        public let terms: [Term]
        public let wrong: [String]
    }
    public let code: String
    public let group: String
    public let layers: [Layer]
}

public struct LayerMapFile: Decodable, Sendable {
    public let status: String
    public let points: [LayerMapPoint]
}

public struct LayerCourse: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    /// The trunk is left out: its nerves and vessels are mostly not in the model, and only two points qualify.
    public static let all: [LayerCourse] = [
        .init(id: "upper", title: "上肢", detail: "前腕・手・上腕の経穴"),
        .init(id: "lower", title: "下肢", detail: "下腿・足・大腿の経穴")
    ]
}

/// A point worked through by kind of tissue. Each answer lights that tissue, so the overlap builds on the body.
public struct LayerDrill: Identifiable, Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public let layer: LayerMapPoint.Layer
        public let stem: String
        public let choices: [String]
        public let answerIndex: Int
        public var answer: String { choices[answerIndex] }
    }
    public let code: String
    public let name: String
    public let steps: [Step]
    public var id: String { code }
}

public enum LayerDrills {
    public static func drills(course: LayerCourse, points: [LayerMapPoint], names: [String: String], count: Int,
                              weakCodes: Set<String> = [], using rng: inout some RandomNumberGenerator) -> [LayerDrill] {
        let inCourse = points.filter { $0.group == course.id }.shuffled(using: &rng)
        let ordered = inCourse.filter { weakCodes.contains($0.code) } + inCourse.filter { !weakCodes.contains($0.code) }
        return ordered.prefix(count).compactMap { point in
            guard let name = names[point.code] else { return nil }
            let steps = point.layers.compactMap { step($0, name: name, using: &rng) }
            return steps.isEmpty ? nil : LayerDrill(code: point.code, name: name, steps: steps)
        }
    }

    private static func step(_ layer: LayerMapPoint.Layer, name: String, using rng: inout some RandomNumberGenerator) -> LayerDrill.Step? {
        guard let answer = layer.terms.map(\.term).randomElement(using: &rng), layer.wrong.count >= 3 else { return nil }
        let stem: String
        switch layer.kind {
        case .skinNerve: stem = "\(name)の皮膚に分布する神経はどれか。"
        case .muscle: stem = "\(name)に重なる筋はどれか。"
        case .vessel: stem = "\(name)の近くを通る血管はどれか。"
        case .motorNerve: stem = "\(name)の筋を支配する神経はどれか。"
        }
        let choices = ([answer] + layer.wrong.shuffled(using: &rng).prefix(3)).shuffled(using: &rng)
        return .init(layer: layer, stem: stem, choices: choices, answerIndex: choices.firstIndex(of: answer)!)
    }
}
