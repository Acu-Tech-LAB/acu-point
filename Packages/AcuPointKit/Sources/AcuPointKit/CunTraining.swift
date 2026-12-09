import Foundation

/// A proportional scale laid on the body. Ticks are read from the points that the location text measures from
/// the same landmark, so what is correct is always the text; the 3D line only shows it.
public struct CunRuler: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// What the text measures from: "手関節掌側横紋", or "後正中線".
    public let reference: String
    public let direction: String
    /// Points asked on this scale, in the catalog's codes.
    public let codes: [String]
    /// The point at 0, when the zero has one.
    public let zeroCode: String?
    /// The far end, for a span in the 骨度 table.
    public let endTitle: String?
    public let endCode: String?
    public let totalTenths: Int?
    /// How far the scale is drawn when it has no span: on the head the skin curves away from a straight line.
    public let reachTenths: Int?

    init(_ id: String, _ title: String, _ reference: String, _ direction: String, _ codes: [String], zero: String? = nil,
         end: String? = nil, endCode: String? = nil, total: Int? = nil, reach: Int? = nil) {
        self.id = id; self.title = title; self.reference = reference; self.direction = direction; self.codes = codes
        zeroCode = zero; endTitle = end; self.endCode = endCode; totalTenths = total; reachTenths = reach
    }

    /// The far end of the drawn scale, in tenths.
    public func topTenths(asked: [Int]) -> Int { totalTenths ?? reachTenths ?? max((asked.max() ?? 0) + 30, 60) }

    /// Tenths of a cun for a code asked on this scale, from its location text.
    public func tenths(in location: String) -> Int? {
        CunText.measure(in: location, reference: reference, direction: direction)
    }

    /// The anchors the line is fitted through, with their distance from zero.
    public func samples(locationOf: (String) -> String) -> [(code: String, tenths: Int)] {
        var result = codes.compactMap { code in tenths(in: locationOf(code)).map { (code: code, tenths: $0) } }
        if let zeroCode { result.append((zeroCode, 0)) }
        if let endCode, let totalTenths { result.append((endCode, totalTenths)) }
        return result
    }
}

/// One range of the body, with the scales in it. The range is what keeps the load short.
public struct CunCourse: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let regionID: String
    /// Starting points a learner could confuse with this course's, for the first step.
    public let landmarks: [String]
    public let rulers: [CunRuler]

    init(id: String, title: String, detail: String, regionID: String, landmarks: [String], rulers: [CunRuler]) {
        self.id = id; self.title = title; self.detail = detail; self.regionID = regionID; self.landmarks = landmarks; self.rulers = rulers
    }

    public var codes: Set<String> { Set(rulers.flatMap(\.codes)) }

    private static let arm = ["手関節掌側横紋", "手関節背側横紋", "肘窩横紋", "肘頭", "腋窩横紋前端"]
    private static let leg = ["犢鼻", "外果尖", "内果尖", "膝窩横紋", "膝蓋骨底", "崑崙", "気衝"]
    private static let trunk = ["臍中央", "胸骨体下端", "恥骨結合上縁", "頸切痕"]
    private static let head = ["前髪際", "後髪際", "眉間", "外後頭隆起"]

    public static let all: [CunCourse] = [
        .init(id: "forearm", title: "前腕", detail: "前面・後面の7本の物差し", regionID: "wrist_elbow", landmarks: arm, rulers: [
            .init("pc", "前腕前面（心包経）", "手関節掌側横紋", "上方", ["PC6", "PC5", "PC4"], zero: "PC7", end: "肘窩横紋", total: 120),
            .init("lu", "前腕橈側（肺経）", "手関節掌側横紋", "上方", ["LU8", "LU7", "LU6"], zero: "LU9", end: "肘窩横紋", total: 120),
            .init("ht", "前腕尺側（心経）", "手関節掌側横紋", "上方", ["HT6", "HT5", "HT4"], zero: "HT7", end: "肘窩横紋", endCode: "HT3", total: 120),
            .init("te", "前腕後面（三焦経）", "手関節背側横紋", "上方", ["TE5", "TE6", "TE8"], zero: "TE4"),
            .init("li", "前腕後外側（大腸経）", "手関節背側横紋", "上方", ["LI6", "LI7"], zero: "LI5"),
            .init("liElbow", "前腕上部（大腸経）", "肘窩横紋", "下方", ["LI10", "LI9", "LI8"], zero: "LI11"),
            .init("si", "前腕後内側（小腸経）", "手関節背側横紋", "上方", ["SI6", "SI7"], zero: "SI5")
        ]),
        .init(id: "upperArm", title: "上腕", detail: "上腕の前面と後面", regionID: "elbow_shoulder", landmarks: arm, rulers: [
            .init("luArm", "上腕前外側（肺経）", "腋窩横紋前端", "下方", ["LU3", "LU4"], end: "肘窩横紋", endCode: "LU5", total: 90),
            .init("pcArm", "上腕前面（心包経）", "腋窩横紋前端", "下方", ["PC2"], end: "肘窩横紋", endCode: "PC3", total: 90),
            .init("teArm", "上腕後面（三焦経）", "肘頭", "上方", ["TE10", "TE11", "TE12"])
        ]),
        .init(id: "lowerLeg", title: "下腿", detail: "前面・外側・内側・後面", regionID: "ankle_knee", landmarks: leg, rulers: [
            .init("st", "下腿前面（胃経）", "犢鼻", "下方", ["ST36", "ST37", "ST38", "ST39"], zero: "ST35", end: "外果尖の高さ", total: 160),
            .init("gb", "下腿外側（胆経）", "外果尖", "上方", ["GB39", "GB38", "GB37", "GB36"]),
            .init("sp", "下腿内側（脾経）", "内果尖", "上方", ["SP6", "SP7"]),
            .init("lr", "下腿前内側（肝経）", "内果尖", "上方", ["LR5", "LR6"]),
            .init("ki", "下腿後内側（腎経）", "内果尖", "上方", ["KI7", "KI9"]),
            .init("bl", "下腿後外側（膀胱経）", "崑崙", "上方", ["BL59", "BL58"], zero: "BL60"),
            .init("blCalf", "下腿後面（膀胱経）", "膝窩横紋", "下方", ["BL55", "BL56"], zero: "BL40")
        ]),
        .init(id: "thigh", title: "大腿", detail: "大腿の前面と内側", regionID: "knee_hip", landmarks: leg, rulers: [
            .init("stThigh", "大腿前面（胃経）", "膝蓋骨底", "上方", ["ST34", "ST33", "ST32"]),
            .init("lrThigh", "大腿内側（肝経）", "気衝", "下方", ["LR11", "LR10"])
        ]),
        .init(id: "head", title: "頭部", detail: "頭の正中線", regionID: "head_neck", landmarks: head, rulers: [
            .init("gvHead", "頭頂（督脈）", "前髪際", "後方", ["GV24", "GV23", "GV22", "GV21", "GV20"], reach: 60)
        ]),
        .init(id: "chest", title: "胸部", detail: "肋間で高さ、正中から幅", regionID: "chest", landmarks: trunk, rulers: [
            chestLevel("3", ["KI24", "ST16", "SP19"], zero: "CV18"),
            chestLevel("4", ["KI23", "PC1", "SP18"], zero: "CV17"), chestLevel("5", ["KI22", "ST18", "SP17"])
        ]),
        .init(id: "abdomen", title: "腹部", detail: "任脈・腎経・胃経の上下と横の幅", regionID: "abdomen", landmarks: trunk, rulers: [
            .init("cvUp", "上腹部（任脈）", "臍中央", "上方", ["CV9", "CV10", "CV11", "CV12", "CV13", "CV14"], zero: "CV8", end: "胸骨体下端", total: 80),
            .init("cvDown", "下腹部（任脈）", "臍中央", "下方", ["CV7", "CV6", "CV5", "CV4", "CV3"], zero: "CV8", end: "恥骨結合上縁", endCode: "CV2", total: 50),
            .init("kiUp", "上腹部（腎経）", "臍中央", "上方", ["KI17", "KI18", "KI19", "KI20", "KI21"], zero: "KI16"),
            .init("kiDown", "下腹部（腎経）", "臍中央", "下方", ["KI15", "KI14", "KI13", "KI12", "KI11"], zero: "KI16"),
            .init("stUp", "上腹部（胃経）", "臍中央", "上方", ["ST24", "ST23", "ST22", "ST21", "ST20", "ST19"], zero: "ST25"),
            .init("stDown", "下腹部（胃経）", "臍中央", "下方", ["ST26", "ST27", "ST28", "ST29"], zero: "ST25"),
            .init("navelWidth", "腹部の幅", "臍中央", "外方", ["KI16", "ST25", "SP15"], zero: "CV8")
        ]),
        .init(id: "upperBack", title: "上背部", detail: "上の胸椎の棘突起で高さ、後正中線から幅", regionID: "shoulder", landmarks: [], rulers: [
            backLevel("T1", ["BL11"], zero: "GV13"), backLevel("T2", ["BL12", "BL41"]), backLevel("T3", ["BL13"], zero: "GV12")
        ]),
        .init(id: "back", title: "背部", detail: "棘突起で高さ、後正中線から幅", regionID: "upper_back", landmarks: [], rulers: [
            backLevel("T3b", ["BL42"], zero: "GV12"), backLevel("T4", ["BL14", "BL43"]),
            backLevel("T5", ["BL15", "BL44"], zero: "GV11"), backLevel("T6", ["BL16", "BL45"], zero: "GV10"),
            backLevel("T7", ["BL17", "BL46"], zero: "GV9"), backLevel("T9", ["BL18", "BL47"], zero: "GV8"),
            backLevel("T10", ["BL19", "BL48"], zero: "GV7"), backLevel("T11", ["BL20", "BL49"], zero: "GV6"),
            backLevel("T12", ["BL21", "BL50"])
        ]),
        .init(id: "lowBack", title: "腰仙部", detail: "腰椎の棘突起と後仙骨孔で高さ、正中から幅", regionID: "low_back", landmarks: [], rulers: [
            backLevel("L1", ["BL22", "BL51"], zero: "GV5"), backLevel("L2", ["BL23", "BL52"], zero: "GV4"),
            backLevel("L4", ["BL25"], zero: "GV3"),
            .init("sacrumS4", "正中仙骨稜からの幅", "正中仙骨稜", "外方", ["BL30", "BL54"])
        ])
    ]

    // Left out where the model's points disagree with the text, so the scale would teach the model's error:
    // 膀胱経 on the head, the 2nd intercostal space, and the 2nd sacral foramen.
    private static func chestLevel(_ id: String, _ codes: [String], zero: String? = nil) -> CunRuler {
        // The title must not name the intercostal space: the first step asks for it.
        // Past 7寸 the scale would run round the side of the chest.
        .init("chest\(id)", "前正中線からの幅", "前正中線", "外方", codes, zero: zero, reach: 70)
    }

    private static func backLevel(_ id: String, _ codes: [String], zero: String? = nil) -> CunRuler {
        // The title must not name the vertebra: the first step asks for it.
        .init("back\(id)", "後正中線からの幅", "後正中線", "外方", codes, zero: zero)
    }
}

public enum CunText {
    private static let statement = try! NSRegularExpression(pattern: "([^、。]{2,24}?)の(上方|下方|外方|後方|前方)(\\d+寸(?:\\d分)?|\\d分)")
    private static let spinous = try! NSRegularExpression(pattern: "第\\d+(?:(?:頸椎|胸椎|腰椎)棘突起|後仙骨孔|肋間)")

    public static func measure(in location: String, reference: String, direction: String) -> Int? {
        let whole = NSRange(location.startIndex..., in: location)
        for match in statement.matches(in: location, range: whole) {
            guard let words = Range(match.range(at: 1), in: location), let way = Range(match.range(at: 2), in: location),
                  let amount = Range(match.range(at: 3), in: location) else { continue }
            if location[words].hasSuffix(reference), location[way] == direction { return PointLandmark.tenths(String(location[amount])) }
        }
        return nil
    }

    /// What sets a trunk point's height: a spinous process, a posterior sacral foramen or an intercostal space.
    public static func spinousProcess(in location: String) -> String? {
        let whole = NSRange(location.startIndex..., in: location)
        return spinous.firstMatch(in: location, range: whole).flatMap { Range($0.range, in: location) }.map { String(location[$0]) }
    }

    public static func format(tenths: Int) -> String {
        let cun = tenths / 10, bu = tenths % 10
        if cun == 0 { return "\(bu)分" }
        return bu == 0 ? "\(cun)寸" : "\(cun)寸\(bu)分"
    }
}

/// How a point is worked through.
public enum CunMode: String, Sendable, Hashable {
    /// 物差しトレーニング: 基準線 → 骨度法 → put the point on the scale. The distance is never shown as a choice,
    /// so placing it is recalled, not read off an earlier answer.
    case ruler
    /// 取穴位置 4択クイズ: 基準 → which way and how many cun, both as four choices.
    case choice
}

/// A point worked through as it is located: the landmark, then the span and placing it (ruler), or the distance (choice).
public struct CunDrill: Identifiable, Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case landmark, span, distance, place }
        public let kind: Kind
        public let stem: String
        public let choices: [String]
        public let answerIndex: Int
        /// Unused since the place is put on the scale rather than picked; kept so the step stays one type.
        public let candidateTenths: [Int]
        /// Why the answer is right, shown once the step is answered. It says nothing a later step asks.
        public var explanation: String = ""
        /// Empty for the place step, which has no choices.
        public var answer: String { choices.indices.contains(answerIndex) ? choices[answerIndex] : "" }
    }
    public let code: String
    public let name: String
    public let rulerID: String
    public let tenths: Int
    public let steps: [Step]
    public var id: String { code }

    /// The same point asked again later in a run, with the choices in a new order so the answer is not
    /// remembered by its place.
    public func reshuffled(using rng: inout some RandomNumberGenerator) -> CunDrill {
        let shuffled = steps.map { step -> Step in
            guard step.kind != .place else { return step }
            let choices = step.choices.shuffled(using: &rng)
            var copy = Step(kind: step.kind, stem: step.stem, choices: choices, answerIndex: choices.firstIndex(of: step.answer)!, candidateTenths: [])
            copy.explanation = step.explanation
            return copy
        }
        return CunDrill(code: code, name: name, rulerID: rulerID, tenths: tenths, steps: shuffled)
    }
}

public enum CunTraining {
    private static let ladder = [5, 10, 15, 20, 25, 30, 35, 40, 50, 55, 60, 70, 80, 90]
    private static let spans = [50, 80, 90, 120, 130, 140, 160, 180]

    /// Scales this course can draw: every asked point has a stated distance. Weak points come first.
    public static func drills(course: CunCourse, points: [QuizPoint], count: Int, access: Set<String>? = nil,
                              weakCodes: Set<String> = [], mode: CunMode = .ruler,
                              using rng: inout some RandomNumberGenerator) -> [CunDrill] {
        let byCode = Dictionary(points.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        var pairs: [(ruler: CunRuler, point: QuizPoint, tenths: Int)] = []
        for ruler in course.rulers {
            for code in ruler.codes {
                guard let point = byCode[code], access?.contains(code) ?? true, let tenths = ruler.tenths(in: point.location) else { continue }
                pairs.append((ruler, point, tenths))
            }
        }
        pairs.shuffle(using: &rng)
        pairs = pairs.filter { weakCodes.contains($0.point.code) } + pairs.filter { !weakCodes.contains($0.point.code) }
        // Points on one scale stay together, so a run moves through the body instead of jumping around it.
        let chosen = Array(pairs.prefix(count))
        var order: [String] = []
        for pair in chosen where !order.contains(pair.ruler.id) { order.append(pair.ruler.id) }
        // What a scale measures from and how long it is are asked once; the next point on it starts at the distance.
        var askedSpans = Set<String>(), askedLandmarks = Set<String>()
        var result: [CunDrill] = []
        for id in order {
            for pair in chosen where pair.ruler.id == id {
                let asksSpan = mode == .ruler && pair.ruler.totalTenths != nil && askedSpans.insert(pair.ruler.id).inserted
                let asksLandmark = askedLandmarks.insert(pair.ruler.id).inserted
                result.append(drill(pair.ruler, pair.point, pair.tenths, asksLandmark: asksLandmark, asksSpan: asksSpan,
                                    mode: mode, course: course, points: points, using: &rng))
            }
        }
        return result
    }

    private static func step(_ kind: CunDrill.Step.Kind, _ stem: String, answer: String, wrong: [String], explanation: String,
                             using rng: inout some RandomNumberGenerator) -> CunDrill.Step {
        var unique: [String] = []
        for choice in wrong where choice != answer && !unique.contains(choice) { unique.append(choice) }
        let choices = ([answer] + unique.prefix(3)).shuffled(using: &rng)
        var result = CunDrill.Step(kind: kind, stem: stem, choices: choices, answerIndex: choices.firstIndex(of: answer)!, candidateTenths: [])
        result.explanation = explanation
        return result
    }

    static func drill(_ ruler: CunRuler, _ point: QuizPoint, _ tenths: Int, asksLandmark: Bool = true, asksSpan: Bool,
                      mode: CunMode = .ruler, course: CunCourse,
                      points: [QuizPoint], using rng: inout some RandomNumberGenerator) -> CunDrill {
        var steps: [CunDrill.Step] = []
        if let level = CunText.spinousProcess(in: point.location) {
            // A point's own height is asked every time, even on a scale already met: each level is its own landmark.
            let family = level.drop { $0 == "第" || $0.isNumber }
            let others = points.compactMap { CunText.spinousProcess(in: $0.location) }.filter { $0 != level && $0.hasSuffix(family) }
            let near = Array(Set(others)).sorted { nearness($0, to: level) < nearness($1, to: level) }
            steps.append(step(.landmark, "\(point.name)の高さの基準はどれか。", answer: level, wrong: Array(near.prefix(6)).shuffled(using: &rng),
                              explanation: "\(point.name)は\(level)と同じ高さ。", using: &rng))
        } else if asksLandmark {
            // Only landmarks of the same part of the body: a wrist crease must not stand against a malleolus.
            let pool = course.landmarks.filter { $0 != ruler.reference }
            steps.append(step(.landmark, "\(point.name)の部位文で、測り始める基準はどれか。", answer: ruler.reference, wrong: pool.shuffled(using: &rng),
                              explanation: "\(ruler.title)は\(ruler.reference)から測る。", using: &rng))
        }
        if asksSpan, let total = ruler.totalTenths, let end = ruler.endTitle {
            steps.append(step(.span, "\(ruler.reference)から\(end)までは何寸か。", answer: CunText.format(tenths: total),
                              wrong: spans.filter { $0 != total }.sorted { abs($0 - total) < abs($1 - total) }.map(CunText.format(tenths:)),
                              explanation: "骨度法：\(ruler.reference)〜\(end)は\(CunText.format(tenths: total))。この長さを等分して寸を取る。", using: &rng))
        }
        guard mode == .ruler else {
            let amount = { (value: Int) in "\(ruler.direction)\(CunText.format(tenths: value))" }
            steps.append(step(.distance, "\(point.name)は\(ruler.reference)のどの方向に何寸か。", answer: amount(tenths),
                              wrong: ladder.filter { $0 != tenths }.sorted { abs($0 - tenths) < abs($1 - tenths) }.map(amount),
                              explanation: point.location, using: &rng))
            return CunDrill(code: point.code, name: point.name, rulerID: ruler.id, tenths: tenths, steps: steps)
        }
        // Put on the scale, not picked: the learner divides the span by eye, and the miss is shown in 分.
        steps.append(.init(kind: .place, stem: "\(point.name)を物差しの上に置く。", choices: [], answerIndex: 0, candidateTenths: []))
        return CunDrill(code: point.code, name: point.name, rulerID: ruler.id, tenths: tenths, steps: steps)
    }

    /// A placement within 5分 counts as right: the scale is drawn in 5分 steps, so that is one notch either way.
    public static let placeTolerance = 5

    public static func isPlacedRight(_ placed: Int, drill: CunDrill) -> Bool { abs(placed - drill.tenths) <= placeTolerance }

    /// "2分 基準寄り" / "1寸 遠い側": how far and which way a placement missed, from the scale's zero.
    public static func miss(_ placed: Int, drill: CunDrill) -> String? {
        let error = placed - drill.tenths
        guard error != 0 else { return nil }
        return "\(CunText.format(tenths: abs(error)))\(error < 0 ? "基準寄り" : "基準から遠い側")"
    }

    private static func nearness(_ text: String, to other: String) -> Int {
        func rank(_ value: String) -> Int {
            let number = Int(value.drop { !$0.isNumber }.prefix { $0.isNumber }) ?? 0
            if value.contains("肋間") { return number }
            if value.contains("後仙骨孔") { return 24 + number }
            return value.contains("頸椎") ? number : value.contains("胸椎") ? 7 + number : 19 + number
        }
        return abs(rank(text) - rank(other))
    }
}

/// A straight line through a scale's anchors: position by distance from zero.
public struct CunLine: Equatable, Sendable {
    public let origin: SIMD3<Double>
    public let perCun: SIMD3<Double>

    public init?(samples: [(tenths: Int, position: SIMD3<Double>)]) {
        guard Set(samples.map(\.tenths)).count >= 2 else { return nil }
        let cun = samples.map { Double($0.tenths) / 10 }
        let meanCun = cun.reduce(0, +) / Double(cun.count)
        let meanPosition = samples.map(\.position).reduce(SIMD3<Double>.zero, +) / Double(samples.count)
        var above = SIMD3<Double>.zero, below = 0.0
        for (value, sample) in zip(cun, samples) {
            above += (sample.position - meanPosition) * (value - meanCun)
            below += (value - meanCun) * (value - meanCun)
        }
        perCun = above / below
        origin = meanPosition - perCun * meanCun
    }

    public func position(tenths: Int) -> SIMD3<Double> { origin + perCun * (Double(tenths) / 10) }
}
