import Foundation

/// One row of `anatomy-map.json`, built by `Scripts/build_anatomy_map.py`: a muscle or skin nerve, the points the
/// texts tie to it, and points that may stand as wrong answers. Unreviewed.
public struct AnatomyMapEntry: Decodable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Decodable, Sendable { case muscle, between, nerve }
    public let id: String
    public let kind: Kind
    public let title: String
    public let names: [String]
    public let group: String
    /// Structure ids by side, "right" and "left".
    public let structures: [String: [String]]
    public let answers: [String]
    public let wrong: [String]
}

public struct AnatomyMapFile: Decodable, Sendable {
    public let status: String
    public let entries: [AnatomyMapEntry]
}

public struct AnatomyCourse: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public static let all: [AnatomyCourse] = [
        .init(id: "upper", title: "上肢の筋", detail: "前腕の屈筋・伸筋、上腕、肩"),
        .init(id: "lower", title: "下肢の筋", detail: "大腿、下腿、足関節まわり"),
        .init(id: "trunk", title: "体幹・頭頸部の筋", detail: "背部、胸腹部、頸部"),
        .init(id: "nerve", title: "皮膚の神経", detail: "皮神経の分布領域にある経穴")
    ]
}

/// A muscle or nerve lit on the body, then the point it leads to. The answer comes from the table, never from the 3D.
public struct AnatomyDrill: Identifiable, Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case identify, point }
        public let kind: Kind
        public let stem: String
        public let choices: [String]
        public let answerIndex: Int
        public var answer: String { choices[answerIndex] }
    }
    public let entry: AnatomyMapEntry
    public let code: String
    public let steps: [Step]
    public var id: String { entry.id }
}

public enum AnatomyDrills {
    /// One drill per entry. An entry with a weak point comes first, and that point is the one asked.
    public static func drills(course: AnatomyCourse, entries: [AnatomyMapEntry], names: [String: String], count: Int,
                              weakCodes: Set<String> = [], using rng: inout some RandomNumberGenerator) -> [AnatomyDrill] {
        let inCourse = entries.filter { $0.group == course.id }.shuffled(using: &rng)
        let isWeak = { (entry: AnatomyMapEntry) in entry.answers.contains(where: weakCodes.contains) }
        let chosen = Array((inCourse.filter(isWeak) + inCourse.filter { !isWeak($0) }).prefix(count))
        let muscleTitles = inCourse.filter { $0.kind == .muscle }.map(\.title)
        return chosen.compactMap { entry in
            let weak = entry.answers.filter(weakCodes.contains)
            guard let code = (weak.isEmpty ? entry.answers : weak).randomElement(using: &rng), let name = names[code] else { return nil }
            var steps: [AnatomyDrill.Step] = []
            if entry.kind == .muscle, let step = step(.identify, "光っている筋はどれか。", answer: entry.title, wrong: muscleTitles.shuffled(using: &rng), using: &rng) {
                steps.append(step)
            }
            let stem: String
            switch entry.kind {
            case .muscle: stem = "\(entry.title)に関わる経穴はどれか。"
            case .between: stem = "\(entry.title)の間にある経穴はどれか。"
            case .nerve: stem = "\(entry.title)の分布領域にある経穴はどれか。"
            }
            let answerNames = Set(entry.answers.compactMap { names[$0] })
            let wrong = entry.wrong.compactMap { names[$0] }.filter { !answerNames.contains($0) }.shuffled(using: &rng)
            guard let point = step(.point, stem, answer: name, wrong: wrong, using: &rng) else { return nil }
            steps.append(point)
            return AnatomyDrill(entry: entry, code: code, steps: steps)
        }
    }

    private static func step(_ kind: AnatomyDrill.Step.Kind, _ stem: String, answer: String, wrong: [String],
                             using rng: inout some RandomNumberGenerator) -> AnatomyDrill.Step? {
        var unique: [String] = []
        for choice in wrong where choice != answer && !unique.contains(choice) { unique.append(choice) }
        guard unique.count >= 3 else { return nil }
        let choices = ([answer] + unique.prefix(3)).shuffled(using: &rng)
        return .init(kind: kind, stem: stem, choices: choices, answerIndex: choices.firstIndex(of: answer)!)
    }
}
