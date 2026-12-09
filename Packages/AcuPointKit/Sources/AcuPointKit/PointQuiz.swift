import Foundation

/// A point as the quiz sees it. Anatomy is the cleaned text of the catalog's unreviewed fields.
public struct QuizPoint: Equatable, Sendable {
    public let code: String
    public let name: String
    public let meridianID: String
    public let meridianName: String
    public let order: Int?
    public let region: String
    public let location: String
    public var anatomy: [QuizAnatomyKind: [String]]

    public init(code: String, name: String, meridianID: String, meridianName: String, order: Int?, region: String,
                location: String, anatomy: [QuizAnatomyKind: [String]] = [:]) {
        self.code = code; self.name = name; self.meridianID = meridianID
        // The catalog writes 督脉 and 督脈 both; they must not become two choices.
        self.meridianName = meridianName.replacingOccurrences(of: "脉", with: "脈")
        self.order = order; self.region = region; self.location = location; self.anatomy = anatomy
    }
}

public enum QuizAnatomyKind: String, CaseIterable, Codable, Sendable {
    case muscle, motorNerve, cutaneousNerve, vessel
    public var title: String {
        switch self {
        case .muscle: "筋・腱"
        case .motorNerve: "筋枝"
        case .cutaneousNerve: "皮枝"
        case .vessel: "血管"
        }
    }
}

/// The exam standard's headings for points: 部位と取り方, 解剖, 要穴, 取穴法 (骨度法), 所属経穴.
public enum QuizTopic: String, CaseIterable, Codable, Sendable {
    case location, anatomy, specialPoint, cun, meridian
    public var title: String {
        switch self {
        case .location: "部位から経穴"
        case .anatomy: "筋・神経・血管"
        case .specialPoint: "要穴"
        case .cun: "寸法・骨度"
        case .meridian: "所属経絡と順序"
        }
    }
    public var detail: String {
        switch self {
        case .location: "部位の記述から経穴を選ぶ"
        case .anatomy: "解剖から経穴を選ぶ・組合せの誤りを探す"
        case .specialPoint: "原穴・郄穴・絡穴・募穴・五兪穴など"
        case .cun: "基準からの寸法と骨度法"
        case .meridian: "どの経絡か、次の経穴はどれか"
        }
    }
}

public struct QuizQuestion: Identifiable, Equatable, Sendable {
    public let id: String
    public let topic: QuizTopic
    public let stem: String
    public let choices: [String]
    public let answerIndex: Int
    /// The point the explanation shows and the answer is recorded against. Nil for a 骨度 question.
    public let focusCode: String?
    public let asksForWrongOne: Bool
    /// Map quiz: the asked point carries a "？" on the body while it is unanswered.
    public var marksFocus = false
    /// Map quiz: points shown beside the focus once answered.
    public var comparedCodes: [String] = []
    public var answer: String { choices[answerIndex] }
}

/// Cleans the OCR-extracted anatomy fields. A term must have the right ending, and one that occurs only once
/// across the catalog is dropped, since a single reading is more often an OCR error than a real structure.
public enum QuizAnatomyText {
    private static let corrections: [(String, String)] = [
        ("侧", "側"), ("脲", "脈"), ("颜", "顔"), ("顏", "顔"), ("榜骨", "橈骨"), ("肼骨", "腓骨"), ("释", "経"), ("髓", "髄"),
        ("肋問", "肋間"), ("輕骨", "脛骨"), ("璧", "壁"), ("頭神経叢", "頸神経叢"), ("单径", "鼠径"), ("神经", "神経"), ("动脉", "動脈"),
        ("头", "頭"), ("颈", "頸"), ("带", "帯"), ("单", "単"),
        ("了キレス", "アキレス"), ("骨問", "骨間"), ("窝", "窩"), ("角径", "鼠径"), ("浅頭動脈", "浅側頭動脈")
    ]

    public static func terms(in text: String, kind: QuizAnatomyKind) -> [String] {
        var value = text
        for (wrong, right) in corrections { value = value.replacingOccurrences(of: wrong, with: right) }
        value = value.replacingOccurrences(of: "（", with: "(").replacingOccurrences(of: "）", with: ")")
        value = value.replacingOccurrences(of: #"[(\{][^)\}]*[)\}]?"#, with: "", options: .regularExpression)
        let parts = value.split(whereSeparator: { "，,、·・.。;；/".contains($0) })
        var found: [String] = []
        for part in parts {
            var term = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if term.hasSuffix("の枝") { term.removeLast(2) }
            guard term.count >= 2, hasEnding(term, kind: kind), !found.contains(term) else { continue }
            found.append(term)
        }
        return found
    }

    private static func hasEnding(_ term: String, kind: QuizAnatomyKind) -> Bool {
        switch kind {
        case .muscle: term.hasSuffix("筋") || term.hasSuffix("腱") || term.hasSuffix("腱膜")
        case .motorNerve, .cutaneousNerve: term.hasSuffix("神経")
        case .vessel: term.hasSuffix("動脈") || term.hasSuffix("静脈")
        }
    }

    /// Drops every term that appears on only one point within its kind.
    public static func keepingRepeatedTerms(_ points: [QuizPoint]) -> [QuizPoint] {
        var counts: [String: Int] = [:]
        for point in points {
            for (kind, terms) in point.anatomy { for term in terms { counts["\(kind.rawValue)|\(term)", default: 0] += 1 } }
        }
        return points.map { point in
            var copy = point
            for (kind, terms) in point.anatomy {
                copy.anatomy[kind] = terms.filter { (counts["\(kind.rawValue)|\($0)"] ?? 0) >= 2 }
            }
            return copy
        }
    }
}

/// 要穴 as commonly tabulated in Japanese 経絡経穴 teaching. Written by hand, unreviewed.
public enum SpecialPointTable {
    public struct Entry: Equatable, Sendable {
        public let code: String
        public let role: String
        public let owner: String
    }

    static let meridianNames: [(id: String, name: String, isYin: Bool)] = [
        ("LU", "手太陰肺経", true), ("LI", "手陽明大腸経", false), ("ST", "足陽明胃経", false), ("SP", "足太陰脾経", true),
        ("HT", "手少陰心経", true), ("SI", "手太陽小腸経", false), ("BL", "足太陽膀胱経", false), ("KI", "足少陰腎経", true),
        ("PC", "手厥陰心包経", true), ("TE", "手少陽三焦経", false), ("GB", "足少陽胆経", false), ("LR", "足厥陰肝経", true)
    ]

    private static func owner(_ id: String) -> String { meridianNames.first { $0.id == id }?.name ?? id }
    private static func byMeridian(_ role: String, _ codes: [String]) -> [Entry] {
        codes.map { Entry(code: $0, role: role, owner: owner(String($0.prefix { $0.isLetter }))) }
    }
    private static let shu: [String: [Int]] = [
        "LU": [11, 10, 9, 8, 5], "LI": [1, 2, 3, 5, 11], "ST": [45, 44, 43, 41, 36], "SP": [1, 2, 3, 5, 9],
        "HT": [9, 8, 7, 4, 3], "SI": [1, 2, 3, 5, 8], "BL": [67, 66, 65, 60, 40], "KI": [1, 2, 3, 7, 10],
        "PC": [9, 8, 7, 5, 3], "TE": [1, 2, 3, 6, 10], "GB": [44, 43, 41, 38, 34], "LR": [1, 2, 3, 4, 8]
    ]
    public static let fiveShuNames = ["井穴", "滎穴", "兪穴", "経穴", "合穴"]

    public static let entries: [Entry] = {
        var all: [Entry] = []
        all += byMeridian("原穴", ["LU9", "LI4", "ST42", "SP3", "HT7", "SI4", "BL64", "KI3", "PC7", "TE4", "GB40", "LR3"])
        all += byMeridian("絡穴", ["LU7", "LI6", "ST40", "SP4", "HT5", "SI7", "BL58", "KI4", "PC6", "TE5", "GB37", "LR5"])
        all += [Entry(code: "GV1", role: "絡穴", owner: "督脈"), Entry(code: "CV15", role: "絡穴", owner: "任脈"), Entry(code: "SP21", role: "絡穴", owner: "脾の大絡")]
        all += byMeridian("郄穴", ["LU6", "LI7", "ST34", "SP8", "HT6", "SI6", "BL63", "KI5", "PC4", "TE7", "GB36", "LR6"])
        all += [("BL59", "陽蹻脈"), ("KI8", "陰蹻脈"), ("GB35", "陽維脈"), ("KI9", "陰維脈")].map { Entry(code: $0.0, role: "郄穴", owner: $0.1) }
        all += [("LU1", "肺"), ("ST25", "大腸"), ("CV12", "胃"), ("LR13", "脾"), ("CV14", "心"), ("CV4", "小腸"),
                ("CV3", "膀胱"), ("GB25", "腎"), ("CV17", "心包"), ("CV5", "三焦"), ("GB24", "胆"), ("LR14", "肝")].map { Entry(code: $0.0, role: "募穴", owner: $0.1) }
        all += [("BL13", "肺"), ("BL14", "心包"), ("BL15", "心"), ("BL18", "肝"), ("BL19", "胆"), ("BL20", "脾"),
                ("BL21", "胃"), ("BL22", "三焦"), ("BL23", "腎"), ("BL25", "大腸"), ("BL27", "小腸"), ("BL28", "膀胱")].map { Entry(code: $0.0, role: "背部兪穴", owner: $0.1) }
        all += [("ST36", "胃"), ("ST37", "大腸"), ("ST39", "小腸"), ("BL40", "膀胱"), ("BL39", "三焦"), ("GB34", "胆")].map { Entry(code: $0.0, role: "下合穴", owner: $0.1) }
        all += [("LR13", "臓会"), ("CV12", "腑会"), ("CV17", "気会"), ("BL17", "血会"), ("GB34", "筋会"), ("LU9", "脈会"), ("BL11", "骨会"), ("GB39", "髄会")].map { Entry(code: $0.0, role: "八会穴", owner: $0.1) }
        all += [("LI4", "面口"), ("ST36", "肚腹"), ("BL40", "腰背"), ("LU7", "頭項")].map { Entry(code: $0.0, role: "四総穴", owner: $0.1) }
        all += [("PC6", "陰維脈"), ("SP4", "衝脈"), ("SI3", "督脈"), ("BL62", "陽蹻脈"), ("GB41", "帯脈"), ("TE5", "陽維脈"), ("LU7", "任脈"), ("KI6", "陰蹻脈")].map { Entry(code: $0.0, role: "八脈交会穴", owner: $0.1) }
        for (id, name, _) in meridianNames {
            for (index, number) in (shu[id] ?? []).enumerated() { all.append(Entry(code: "\(id)\(number)", role: fiveShuNames[index], owner: name)) }
        }
        return all
    }()

    /// 五行 of a 五兪穴: yin meridians run 木火土金水 from 井穴, yang meridians 金水木火土.
    public static func element(role: String, meridianID: String) -> String? {
        guard let index = fiveShuNames.firstIndex(of: role), let meridian = meridianNames.first(where: { $0.id == meridianID }) else { return nil }
        return (meridian.isYin ? ["木", "火", "土", "金", "水"] : ["金", "水", "木", "火", "土"])[index]
    }

    public static func roles(of code: String) -> [Entry] { entries.filter { $0.code == code } }
}

public enum PointQuizGenerator {
    /// Whole-body proportional spans (骨度法). Standard table values.
    static let boneSpans: [(from: String, to: String, cun: String)] = [
        ("前髪際", "後髪際", "12寸"), ("眉間", "前髪際", "3寸"), ("両額角髪際", "両額角髪際の間", "9寸"), ("両乳様突起", "両乳様突起の間", "9寸"),
        ("頸切痕", "胸骨体下端", "9寸"), ("胸骨体下端", "臍中央", "8寸"), ("臍中央", "恥骨結合上縁", "5寸"), ("両乳頭", "両乳頭の間", "8寸"),
        ("肩甲棘内端", "肩甲棘内端の間", "6寸"), ("腋窩横紋前端", "肘窩横紋", "9寸"), ("肘窩横紋", "手関節掌側横紋", "12寸"),
        ("恥骨結合上縁", "膝蓋骨底", "18寸"), ("脛骨内側顆下縁", "内果尖", "13寸"), ("殿溝", "膝窩横紋", "14寸"), ("膝窩横紋", "外果尖", "16寸"), ("外果尖", "足底", "3寸")
    ]
    private static let cunLadder = ["5分", "1寸", "1寸5分", "2寸", "2寸5分", "3寸", "4寸", "5寸", "6寸", "7寸", "8寸", "9寸", "12寸", "13寸", "14寸", "16寸", "18寸"]
    private static let measured = try! NSRegularExpression(pattern: "([^、。]{2,24}?)の(上方|下方|外方|内方)(\\d+寸(?:\\d分)?|\\d分)")

    /// Questions on `targets`; wrong choices may come from any of `universe`, so a small range still has four choices.
    /// Weak points come first; the rest are shuffled. A point shows up at most once per topic before any repeats.
    public static func questions(topics: [QuizTopic], targets: [QuizPoint], universe: [QuizPoint], count: Int,
                                 weakCodes: Set<String> = [], using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        var pools: [[QuizQuestion]] = topics.map { topic in
            ordered(candidates(topic: topic, targets: targets, universe: universe, using: &rng), weakCodes: weakCodes, using: &rng)
        }
        var result: [QuizQuestion] = [], seen = Set<String>()
        // Round-robin, so a mixed set keeps the proportion of topics until one runs out.
        while result.count < count, pools.contains(where: { !$0.isEmpty }) {
            for index in pools.indices where !pools[index].isEmpty && result.count < count {
                let question = pools[index].removeFirst()
                if seen.insert(question.stem).inserted { result.append(question) }
            }
        }
        return result.shuffled(using: &rng)
    }

    public static func availableCount(topic: QuizTopic, targets: [QuizPoint], universe: [QuizPoint]) -> Int {
        var rng = SystemRandomNumberGenerator()
        return Set(candidates(topic: topic, targets: targets, universe: universe, using: &rng).map(\.stem)).count
    }

    private static func ordered(_ questions: [QuizQuestion], weakCodes: Set<String>, using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        // One question per point first, weakest first; extra questions on the same point follow.
        var used = Set<String>(), first: [QuizQuestion] = [], rest: [QuizQuestion] = []
        for question in questions.shuffled(using: &rng) {
            if let code = question.focusCode, !used.insert(code).inserted { rest.append(question) } else { first.append(question) }
        }
        let weak = first.filter { $0.focusCode.map(weakCodes.contains) ?? false }
        let others = first.filter { !($0.focusCode.map(weakCodes.contains) ?? false) }
        return weak + others + rest
    }

    private static func candidates(topic: QuizTopic, targets: [QuizPoint], universe: [QuizPoint], using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        switch topic {
        case .location: locationQuestions(targets, universe, using: &rng)
        case .anatomy: anatomyQuestions(targets, universe, using: &rng)
        case .specialPoint: specialPointQuestions(targets, universe, using: &rng)
        case .cun: cunQuestions(targets, using: &rng)
        case .meridian: meridianQuestions(targets, universe, using: &rng)
        }
    }

    private static func make(_ topic: QuizTopic, id: String, stem: String, answer: String, wrong: [String], focus: String?,
                             asksForWrongOne: Bool = false, using rng: inout some RandomNumberGenerator) -> QuizQuestion? {
        var unique: [String] = []
        for choice in wrong where choice != answer && !unique.contains(choice) { unique.append(choice) }
        guard unique.count >= 3 else { return nil }
        let choices = ([answer] + unique.prefix(3)).shuffled(using: &rng)
        return QuizQuestion(id: id, topic: topic, stem: stem, choices: choices, answerIndex: choices.firstIndex(of: answer)!,
                            focusCode: focus, asksForWrongOne: asksForWrongOne)
    }

    /// Wrong answers from the same part of the body where possible, so the region alone does not give it away.
    private static func decoys(for point: QuizPoint, from universe: [QuizPoint], where allowed: (QuizPoint) -> Bool, using rng: inout some RandomNumberGenerator) -> [QuizPoint] {
        let usable = universe.filter { $0.code != point.code && $0.name != point.name && allowed($0) }
        let near = usable.filter { $0.region == point.region }.shuffled(using: &rng)
        let far = usable.filter { $0.region != point.region }.shuffled(using: &rng)
        return near + far
    }

    private static func locationQuestions(_ targets: [QuizPoint], _ universe: [QuizPoint], using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        targets.compactMap { point in
            guard !point.location.isEmpty, !point.location.contains(point.name) else { return nil }
            let wrong = decoys(for: point, from: universe, where: { $0.location != point.location }, using: &rng).map(\.name)
            return make(.location, id: "location|\(point.code)", stem: "次の部位にある経穴はどれか。\n\(point.location)", answer: point.name, wrong: wrong, focus: point.code, using: &rng)
        }
    }

    private static func anatomyQuestions(_ targets: [QuizPoint], _ universe: [QuizPoint], using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        var result: [QuizQuestion] = []
        func related(_ point: QuizPoint, _ term: String, _ kind: QuizAnatomyKind) -> Bool {
            (point.anatomy[kind] ?? []).contains { $0.contains(term) || term.contains($0) }
        }
        for point in targets {
            for (kind, terms) in point.anatomy {
                for term in terms {
                    let wrong = decoys(for: point, from: universe, where: { !($0.anatomy[kind] ?? []).isEmpty && !related($0, term, kind) }, using: &rng).map(\.name)
                    let stem: String
                    switch kind {
                    case .muscle: stem = "解剖で\(term)が関わる経穴はどれか。"
                    case .motorNerve: stem = "解剖の筋枝が\(term)である経穴はどれか。"
                    case .cutaneousNerve: stem = "\(term)の分布領域にある経穴はどれか。"
                    case .vessel: stem = "解剖で\(term)が関わる経穴はどれか。"
                    }
                    if let question = make(.anatomy, id: "anatomy|\(point.code)|\(kind.rawValue)|\(term)", stem: stem, answer: point.name, wrong: wrong, focus: point.code, using: &rng) {
                        result.append(question)
                    }
                }
                // The pair that does not belong: three true pairs from the same kind, one false.
                guard let wrongTerm = universe.flatMap({ $0.anatomy[kind] ?? [] }).shuffled(using: &rng).first(where: { !related(point, $0, kind) }) else { continue }
                let pairs = decoys(for: point, from: universe, where: { !($0.anatomy[kind] ?? []).isEmpty }, using: &rng)
                    .prefix(3).compactMap { other in (other.anatomy[kind]?.first).map { "\(other.name) ― \($0)" } }
                if pairs.count == 3, let question = make(.anatomy, id: "pair|\(point.code)|\(kind.rawValue)", stem: "経穴と\(kind.title)の組合せで誤っているのはどれか。",
                                                         answer: "\(point.name) ― \(wrongTerm)", wrong: pairs, focus: point.code, asksForWrongOne: true, using: &rng) {
                    result.append(question)
                }
            }
        }
        return result
    }

    private static func specialPointQuestions(_ targets: [QuizPoint], _ universe: [QuizPoint], using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        let byCode = Dictionary(universe.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        let targetCodes = Set(targets.map(\.code))
        var result: [QuizQuestion] = []
        for entry in SpecialPointTable.entries where targetCodes.contains(entry.code) {
            guard let point = byCode[entry.code] else { continue }
            let sameRole = SpecialPointTable.entries.filter { $0.role == entry.role }
            let holders = Set(sameRole.map(\.code))
            let isFiveShu = SpecialPointTable.fiveShuNames.contains(entry.role)
            // Stems name the owner. A 五兪穴 or 原穴 is asked against points of its own meridian.
            let stem: String
            var wrong: [String]
            switch entry.role {
            case "八会穴": stem = "八会穴の\(entry.owner)はどれか。"
            case "四総穴": stem = "四総穴で\(entry.owner)に対応するのはどれか。"
            case "八脈交会穴": stem = "\(entry.owner)の八脈交会穴はどれか。"
            case _ where isFiveShu: stem = "\(entry.owner)の五兪穴で\(entry.role == "経穴" ? "経穴（五行の\(SpecialPointTable.element(role: entry.role, meridianID: point.meridianID) ?? "")）" : entry.role)にあたるのはどれか。"
            default: stem = "\(entry.owner)の\(entry.role)はどれか。"
            }
            let ownMeridian = universe.filter { $0.meridianID == point.meridianID && $0.code != point.code && !holders.contains($0.code) }.shuffled(using: &rng).map(\.name)
            let otherHolders = sameRole.filter { $0.owner != entry.owner }.shuffled(using: &rng).compactMap { byCode[$0.code]?.name }
            wrong = ["原穴", "絡穴", "郄穴"].contains(entry.role) || isFiveShu ? ownMeridian + otherHolders : otherHolders + ownMeridian
            wrong.removeAll { $0 == point.name }
            if let question = make(.specialPoint, id: "role|\(entry.code)|\(entry.role)", stem: stem, answer: point.name, wrong: wrong, focus: point.code, using: &rng) {
                result.append(question)
            }
            // The exam's other shape: which of these locations is a 郄穴.
            if !point.location.isEmpty {
                let others = decoys(for: point, from: universe, where: { !holders.contains($0.code) && !$0.location.isEmpty && $0.location != point.location }, using: &rng).map(\.location)
                if let question = make(.specialPoint, id: "rolelocation|\(entry.code)|\(entry.role)", stem: isFiveShu ? "五兪穴の\(entry.role)の部位はどれか。" : "\(entry.role)の部位はどれか。", answer: point.location, wrong: others, focus: point.code, using: &rng) {
                    result.append(question)
                }
            }
        }
        // Which kind of 要穴 is this point.
        let kinds = ["原穴", "絡穴", "郄穴", "募穴", "背部兪穴", "下合穴"]
        for code in targetCodes {
            guard let point = byCode[code] else { continue }
            let own = SpecialPointTable.roles(of: code).map(\.role).filter(kinds.contains)
            guard let role = own.first else { continue }
            let wrong = kinds.filter { !own.contains($0) }.shuffled(using: &rng)
            if let question = make(.specialPoint, id: "rolekind|\(code)", stem: "\(point.name)はどの要穴にあたるか。", answer: role, wrong: wrong, focus: code, using: &rng) {
                result.append(question)
            }
        }
        return result
    }

    private static func cunQuestions(_ targets: [QuizPoint], using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        var result: [QuizQuestion] = []
        for point in targets {
            // The catalog writes some numbers in full width.
            let halfWidth = String(point.location.map { character -> Character in
                guard let digit = "０１２３４５６７８９".firstIndex(of: character) else { return character }
                return Character(String("０１２３４５６７８９".distance(from: "０１２３４５６７８９".startIndex, to: digit)))
            })
            let text = halfWidth as NSString
            for match in measured.matches(in: halfWidth, range: NSRange(location: 0, length: text.length)) {
                let landmark = text.substring(with: match.range(at: 1)), direction = text.substring(with: match.range(at: 2))
                let amount = text.substring(with: match.range(at: 3))
                guard !landmark.contains("線上"), let question = make(.cun, id: "cun|\(point.code)|\(landmark)", stem: "\(point.name)は\(landmark)の\(direction)何寸か。",
                                                                       answer: amount, wrong: nearbyCun(amount, using: &rng), focus: point.code, using: &rng) else { continue }
                result.append(question)
            }
        }
        for span in boneSpans {
            let wording = span.to.hasSuffix("の間") ? "\(span.to)は骨度法で何寸か。" : "\(span.from)から\(span.to)までは骨度法で何寸か。"
            if let question = make(.cun, id: "bone|\(span.from)|\(span.to)", stem: wording, answer: span.cun, wrong: nearbyCun(span.cun, using: &rng), focus: nil, using: &rng) {
                result.append(question)
            }
        }
        return result
    }

    private static func nearbyCun(_ answer: String, using rng: inout some RandomNumberGenerator) -> [String] {
        guard let index = cunLadder.firstIndex(of: answer) else { return Array(cunLadder.prefix(8)).shuffled(using: &rng) }
        return cunLadder.indices.filter { $0 != index }.sorted { abs($0 - index) < abs($1 - index) }.prefix(6).map { cunLadder[$0] }.shuffled(using: &rng)
    }

    private static func meridianQuestions(_ targets: [QuizPoint], _ universe: [QuizPoint], using rng: inout some RandomNumberGenerator) -> [QuizQuestion] {
        let names = Array(Set(universe.map(\.meridianName)))
        let byMeridian = Dictionary(grouping: universe.filter { $0.order != nil }, by: \.meridianID)
        var result: [QuizQuestion] = []
        for point in targets {
            let wrong = names.filter { $0 != point.meridianName }.shuffled(using: &rng)
            if let question = make(.meridian, id: "meridian|\(point.code)", stem: "\(point.name)が属する経絡はどれか。", answer: point.meridianName, wrong: wrong, focus: point.code, using: &rng) {
                result.append(question)
            }
            guard let order = point.order, let next = byMeridian[point.meridianID]?.first(where: { $0.order == order + 1 }) else { continue }
            let others = (byMeridian[point.meridianID] ?? []).filter { $0.code != next.code && $0.code != point.code }.shuffled(using: &rng).map(\.name)
            if let question = make(.meridian, id: "next|\(point.code)", stem: "\(point.meridianName)で\(point.name)の次の経穴はどれか。", answer: next.name, wrong: others, focus: next.code, using: &rng) {
                result.append(question)
            }
        }
        return result
    }
}

/// Quiz answers, kept apart from the self-rated study progress: here an answer is right or wrong.
public actor QuizProgressStore {
    public struct Record: Codable, Equatable, Sendable {
        public var correct = 0
        public var wrong = 0
        public var lastWasCorrect = false
    }
    public struct TopicTally: Codable, Equatable, Sendable {
        public var correct = 0
        public var answered = 0
    }
    private struct Archive: Codable {
        var schemaVersion = 1
        var points: [String: Record] = [:]
        var topics: [String: TopicTally] = [:]
    }
    private let fileURL: URL
    private var archive: Archive

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: fileURL))
        } else {
            archive = Archive()
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(archive).write(to: fileURL, options: .atomic)
        }
    }

    public func record(code: String?, topicKey: String, correct: Bool) throws {
        var updated = archive
        var tally = updated.topics[topicKey] ?? TopicTally()
        tally.answered += 1
        if correct { tally.correct += 1 }
        updated.topics[topicKey] = tally
        if let code {
            var record = updated.points[code] ?? Record()
            if correct { record.correct += 1 } else { record.wrong += 1 }
            record.lastWasCorrect = correct
            updated.points[code] = record
        }
        try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
        archive = updated
    }

    /// A point stays weak until its latest answer is right.
    public func weakCodes() -> Set<String> { Set(archive.points.filter { $0.value.wrong > 0 && !$0.value.lastWasCorrect }.keys) }
    public func topicTallies() -> [String: TopicTally] { archive.topics }
}
