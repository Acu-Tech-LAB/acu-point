import Foundation

/// One kind of 要穴, shown together on the body.
public struct SpecialPointGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let roles: [String]
    public let codes: Set<String>

    init(id: String, title: String, detail: String, roles: [String]? = nil) {
        self.id = id; self.title = title; self.detail = detail
        let roles = roles ?? [title]
        self.roles = roles
        codes = Set(SpecialPointTable.entries.filter { roles.contains($0.role) }.map(\.code))
    }

    public var entries: [SpecialPointTable.Entry] { SpecialPointTable.entries.filter { roles.contains($0.role) } }

    /// The 背部兪穴 are only visible from behind.
    public var viewsFromBack: Bool { id == "backShu" }

    public static let all: [SpecialPointGroup] = [
        .init(id: "source", title: "原穴", detail: "十二経の手足、関節の周り"),
        .init(id: "connecting", title: "絡穴", detail: "十二経と督脈・任脈・脾の大絡"),
        .init(id: "cleft", title: "郄穴", detail: "十二経と陰陽の維脈・蹻脈"),
        .init(id: "fiveShu", title: "五兪穴", detail: "指先から肘・膝へ、井滎兪経合の順", roles: SpecialPointTable.fiveShuNames),
        .init(id: "alarm", title: "募穴", detail: "胸腹部、臓腑ごとに1穴"),
        .init(id: "backShu", title: "背部兪穴", detail: "背部、臓腑ごとに1穴"),
        .init(id: "lowerSea", title: "下合穴", detail: "膝の周囲、六腑"),
        .init(id: "eight", title: "八会穴", detail: "臓・腑・気・血・筋・脈・骨・髄"),
        .init(id: "fourCommand", title: "四総穴", detail: "面口・肚腹・腰背・頭項"),
        .init(id: "eightVessel", title: "八脈交会穴", detail: "奇経八脈に通じる8穴")
    ]

    /// The name on the body. A meridian's own point needs no owner (its color says it), nor does 肺兪 need 肺.
    public func label(code: String, name: String) -> String {
        guard let entry = entries.first(where: { $0.code == code }) else { return name }
        if SpecialPointTable.fiveShuNames.contains(entry.role) { return "\(name) \(entry.role.prefix(1))" }
        return entry.owner.hasSuffix("経") || name.hasPrefix(entry.owner) ? name : "\(name) \(entry.owner)"
    }
}

/// Reads where a point sits from its location text. "Same height" and "farther" in a question come from here, not
/// from the 3D positions: those are unreviewed, and two points sharing a text reference are level by definition.
public enum PointLandmark {
    private static let spine = try! NSRegularExpression(pattern: "第(\\d+)(頸椎|胸椎|腰椎)棘突起(?:下縁|下方|下)")
    private static let sacral = try! NSRegularExpression(pattern: "第(\\d)後仙骨孔")
    private static let rib = try! NSRegularExpression(pattern: "第(\\d+)肋間")
    private static let navel = try! NSRegularExpression(pattern: "臍中央の(上方|下方)(\\d+寸(?:\\d分)?|\\d分)")
    private static let navelLevel = try! NSRegularExpression(pattern: "臍中央(?:の外方|と同じ高さ)")
    private static let limb = try! NSRegularExpression(pattern: "(手関節掌側横紋|手関節背側横紋|外果尖|内果尖)の(上方|下方)(\\d+寸(?:\\d分)?|\\d分)")

    private static func groups(_ regex: NSRegularExpression, _ text: String) -> [String]? {
        let whole = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: whole) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    /// Points with the same key are level, on the same landmark. Nil when the text gives no such landmark.
    /// A rib space slopes, so one on the axillary line is not counted level with one on the chest.
    public static func level(in location: String) -> String? {
        if let g = groups(spine, location) { return "spine|\(g[1])|\(g[0])" }
        if let g = groups(sacral, location) { return "sacral|\(g[0])" }
        if let g = groups(rib, location) { return location.contains("腋窩線") ? nil : "rib|\(g[0])" }
        if let g = groups(navel, location) { return "navel|\(g[0])|\(tenths(g[1]))" }
        if groups(navelLevel, location) != nil { return "navel|0" }
        if let g = groups(limb, location) { return "limb|\(g[0])|\(g[1])|\(tenths(g[2]))" }
        return nil
    }

    /// The landmark a level is measured on: the spine, the navel, one crease.
    public static func family(of level: String) -> String {
        level.split(separator: "|").prefix(level.hasPrefix("limb") ? 3 : 1).joined(separator: "|")
    }

    /// A limb point's distance from its crease or malleolus, in tenths of a cun.
    public static func distance(in location: String) -> (reference: String, direction: String, tenths: Int)? {
        groups(limb, location).map { ($0[0], $0[1], tenths($0[2])) }
    }

    static func tenths(_ text: String) -> Int {
        var value = 0, number = 0
        for character in text {
            if let digit = character.wholeNumberValue { number = number * 10 + digit }
            else if character == "寸" { value += number * 10; number = 0 }
            else if character == "分" { value += number; number = 0 }
        }
        return value
    }
}

public enum SpecialPointMapQuiz {
    /// Questions on one group. `positions` (code → the side on screen, mm) picks the wrong answers on the body:
    /// the nearest other points of the group, so position decides it. It never decides what is correct.
    public static func questions(group: SpecialPointGroup, points: [QuizPoint], positions: [String: SIMD3<Double>], count: Int,
                                 weakCodes: Set<String> = [], using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        let byCode = Dictionary(points.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        var all: [QuizQuestion] = []
        for entry in group.entries {
            guard let point = byCode[entry.code], positions[entry.code] != nil else { continue }
            let others = group.entries.filter { $0.code != entry.code }.compactMap { byCode[$0.code] }
            all += [onBody(entry, point, group, others, positions, using: &rng),
                    fromLocation(point, group, others, using: &rng),
                    sameLevel(entry, point, points, using: &rng),
                    farthest(point, others, points, using: &rng)].compactMap { $0 }
        }
        // One question per point first, weak points before the rest, as in the exam-style quiz.
        var used = Set<String>(), first: [QuizQuestion] = [], rest: [QuizQuestion] = []
        for question in all.shuffled(using: &rng) {
            if let code = question.focusCode, !used.insert(code).inserted { rest.append(question) } else { first.append(question) }
        }
        let isWeak = { (question: QuizQuestion) in question.focusCode.map(weakCodes.contains) ?? false }
        let ordered = first.filter(isWeak) + first.filter { !isWeak($0) } + rest
        return Array(ordered.prefix(count)).shuffled(using: &rng)
    }

    private static func make(id: String, stem: String, answer: String, wrong: [String], focus: String,
                             marksFocus: Bool = false, compared: [String] = [], using rng: inout some RandomNumberGenerator) -> QuizQuestion? {
        var unique: [String] = []
        for choice in wrong where choice != answer && !unique.contains(choice) { unique.append(choice) }
        guard unique.count >= 3 else { return nil }
        let choices = ([answer] + unique.prefix(3)).shuffled(using: &rng)
        return QuizQuestion(id: id, topic: .specialPoint, stem: stem, choices: choices, answerIndex: choices.firstIndex(of: answer)!,
                            focusCode: focus, asksForWrongOne: false, marksFocus: marksFocus, comparedCodes: compared)
    }

    /// "八会穴の腑会" or "足少陰腎経の経穴（金）": what the exam calls the point without naming it.
    static func phrase(_ entry: SpecialPointTable.Entry, meridianID: String) -> String {
        switch entry.role {
        case "八会穴", "四総穴": return "\(entry.role)の\(entry.owner)"
        case _ where entry.owner.hasSuffix("大絡"): return entry.owner
        default:
            let element = SpecialPointTable.element(role: entry.role, meridianID: meridianID).map { "（\($0)）" } ?? ""
            return "\(entry.owner)の\(entry.role)\(element)"
        }
    }

    /// The asked point carries a "？" on the body.
    private static func onBody(_ entry: SpecialPointTable.Entry, _ point: QuizPoint, _ group: SpecialPointGroup, _ others: [QuizPoint],
                               _ positions: [String: SIMD3<Double>], using rng: inout some RandomNumberGenerator) -> QuizQuestion? {
        if group.id == "fiveShu" {
            let title = { (role: String) in "\(role)（\(SpecialPointTable.element(role: role, meridianID: point.meridianID) ?? "")）" }
            return make(id: "map-body|\(entry.code)", stem: "「？」は\(entry.owner)の五兪穴のどれか。", answer: title(entry.role),
                        wrong: SpecialPointTable.fiveShuNames.filter { $0 != entry.role }.shuffled(using: &rng).map(title),
                        focus: entry.code, marksFocus: true, using: &rng)
        }
        guard let own = positions[entry.code] else { return nil }
        func distance(_ other: QuizPoint) -> Double {
            guard let position = positions[other.code] else { return .infinity }
            let delta = position - own
            return (delta * delta).sum()
        }
        let nearest = others.sorted { distance($0) < distance($1) }.map(\.name)
        return make(id: "map-body|\(entry.code)", stem: "「？」の\(group.title)はどれか。", answer: point.name, wrong: nearest,
                    focus: entry.code, marksFocus: true, using: &rng)
    }

    private static func fromLocation(_ point: QuizPoint, _ group: SpecialPointGroup, _ others: [QuizPoint],
                                     using rng: inout some RandomNumberGenerator) -> QuizQuestion? {
        guard !point.location.isEmpty, !point.location.contains(point.name) else { return nil }
        let shuffled = others.shuffled(using: &rng)
        let wrong = shuffled.filter { $0.region == point.region } + shuffled.filter { $0.region != point.region }
        return make(id: "map-location|\(point.code)", stem: "\(group.title)のうち、次の部位にあるのはどれか。\n\(point.location)",
                    answer: point.name, wrong: wrong.filter { $0.location != point.location }.map(\.name), focus: point.code, using: &rng)
    }

    private static func sameLevel(_ entry: SpecialPointTable.Entry, _ point: QuizPoint, _ points: [QuizPoint],
                                  using rng: inout some RandomNumberGenerator) -> QuizQuestion? {
        guard let level = PointLandmark.level(in: point.location) else { return nil }
        let leveled = points.filter { $0.code != point.code }.compactMap { other in PointLandmark.level(in: other.location).map { (other, $0) } }
        guard let answer = leveled.filter({ $0.1 == level && $0.0.name != point.name }).map(\.0).randomElement(using: &rng) else { return nil }
        let peers = Set(leveled.filter { $0.1 == level }.map(\.0.name))
        // Wrong answers keep to the same landmark. Across landmarks the text cannot rule a point out:
        // 内関 and 外関 are level though one is measured from the palmar crease and the other from the dorsal.
        let family = PointLandmark.family(of: level)
        let wrong = leveled.filter { !peers.contains($0.0.name) && PointLandmark.family(of: $0.1) == family && $0.0.name != point.name }.map(\.0.name).shuffled(using: &rng)
        return make(id: "map-level|\(entry.code)|\(entry.role)", stem: "\(phrase(entry, meridianID: point.meridianID))と同じ高さにある経穴はどれか。",
                    answer: answer.name, wrong: wrong, focus: point.code, compared: [answer.code], using: &rng)
    }

    private static func farthest(_ point: QuizPoint, _ others: [QuizPoint], _ points: [QuizPoint],
                                 using rng: inout some RandomNumberGenerator) -> QuizQuestion? {
        guard let own = PointLandmark.distance(in: point.location) else { return nil }
        let groupCodes = Set(others.map(\.code))
        let pool = points.filter { $0.code != point.code }.compactMap { other -> (QuizPoint, Int)? in
            guard let d = PointLandmark.distance(in: other.location), d.reference == own.reference, d.direction == own.direction else { return nil }
            return (other, d.tenths)
        }.shuffled(using: &rng)
        // Others of the same group come first as wrong answers.
        func wrong(_ rows: [(QuizPoint, Int)]) -> [QuizPoint] {
            rows.filter { groupCodes.contains($0.0.code) }.map(\.0) + rows.filter { !groupCodes.contains($0.0.code) }.map(\.0)
        }
        let nearer = wrong(pool.filter { $0.1 < own.tenths }), farther = wrong(pool.filter { $0.1 > own.tenths })
        let isFar = nearer.count >= 3
        let rows = isFar ? nearer : farther
        guard rows.count >= 3 else { return nil }
        let chosen = Array(rows.prefix(3))
        return make(id: "map-far|\(point.code)", stem: "次のうち、\(own.reference)から最も\(isFar ? "遠い" : "近い")経穴はどれか。",
                    answer: point.name, wrong: chosen.map(\.name), focus: point.code, compared: chosen.map(\.code), using: &rng)
    }
}
