import Foundation
import Observation

struct AcupointResearchDataset: Decodable, Sendable {
    struct OpenAbstract: Decodable, Sendable {
        let doi: String
        let title: String?
        let year: String?
        let journal: String?
        let abstract: String
        let abstractJapanese: String?
        let license: String?
        let licenseStatement: String?
        let licenseURL: String?
        let attribution: String?
        let sourcePath: String?
        let translationNote: String?
    }

    struct EvidenceCandidate: Decodable, Sendable, Identifiable {
        let id: String
        let pointCode: String?
        let rawPointCode: String?
        let doi: String?
        let year: String?
        let title: String?
        let journal: String?
        let studyType: String?
        let summary: String?
        let appraisal: String?
        let tags: [String]?
        let pointContext: String?
        let triageLabel: String?
        let qualityFlags: [String]?
        let reviewStatus: String?
        let sourceFile: String?
        let sourceRow: Int?
        let sourceArticlePaths: [String]?
        let sourceArticlePathMatchStatus: String?
    }

    struct CoUseCandidate: Decodable, Sendable, Identifiable {
        let id: String
        let pointCode: String?
        let coPointCode: String?
        let rawCoPointCode: String?
        let coPointName: String?
        let doi: String?
        let year: String?
        let title: String?
        let journal: String?
        let studyType: String?
        let patternCodes: String?
        let patternSize: String?
        let contexts: String?
        let relationshipType: String?
        let reviewStatus: String?
        let sourceFile: String?
        let sourceRow: Int?
        let sourceArticlePaths: [String]?
        let sourceArticlePathMatchStatus: String?
    }

    let schemaVersion: Int
    let datasetId: String?
    let generatedAtUTC: String?
    let scope: Scope?
    let evidenceCandidates: [EvidenceCandidate]
    let coUseCandidates: [CoUseCandidate]
    let openAbstracts: [OpenAbstract]?

    struct Scope: Decodable, Sendable {
        let pointCodes: [String]?
        let evidenceFiles: Int?
        let notice: String?
    }

    static func load() -> Self? {
        guard let url = Bundle.main.url(forResource: "acupoint-research-candidates-v1", withExtension: "json", subdirectory: "Resources/Research")
                ?? Bundle.main.url(forResource: "acupoint-research-candidates-v1", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

@MainActor @Observable
final class AcupointResearchLibrary {
    struct Paper: Identifiable {
        let id: String
        let doi: String?
        let year: String?
        let title: String
        let journal: String?
        let tags: [String]
        let abstract: String?
        let abstractJapanese: String?
        let license: String?
        let licenseStatement: String?
        let licenseURL: String?
        let attribution: String?
    }

    struct CoUseGroup: Identifiable {
        let id: String
        let code: String
        let name: String?
        let items: [AcupointResearchDataset.CoUseCandidate]
        let patterns: [String]
        var paperCount: Int { items.count }
        var paperTitles: [String] { items.compactMap(\.title) }
    }

    private(set) var dataset: AcupointResearchDataset?
    private(set) var loadFailed = false

    func load() {
        guard dataset == nil, !loadFailed else { return }
        dataset = AcupointResearchDataset.load()
        loadFailed = dataset == nil
    }

    func evidence(for code: String) -> [AcupointResearchDataset.EvidenceCandidate] {
        dataset?.evidenceCandidates.filter { $0.pointCode == code } ?? []
    }

    func coUse(for code: String) -> [AcupointResearchDataset.CoUseCandidate] {
        dataset?.coUseCandidates.filter { $0.pointCode == code } ?? []
    }

    func papers(for code: String) -> [Paper] {
        guard let dataset else { return [] }
        let candidates = dataset.evidenceCandidates.filter { $0.pointCode == code }
        let abstracts = Dictionary((dataset.openAbstracts ?? []).map { (Self.paperKey(doi: $0.doi, title: $0.title, year: $0.year), $0) },
                                   uniquingKeysWith: { first, _ in first })
        var grouped: [String: [AcupointResearchDataset.EvidenceCandidate]] = [:]
        for candidate in candidates {
            let key = Self.paperKey(doi: candidate.doi, title: candidate.title, year: candidate.year)
            grouped[key, default: []].append(candidate)
        }
        return grouped.map { key, rows in
            let row = rows[0]
            let abstract = abstracts[key]
            let tags = Array(Set(rows.flatMap { $0.tags ?? [] })).sorted()
            return Paper(id: key,
                         doi: Self.normalizedDOI(row.doi) ?? abstract?.doi,
                         year: row.year,
                         title: row.title ?? abstract?.title ?? "題名未収録",
                         journal: row.journal,
                         tags: tags,
                         abstract: abstract?.abstract,
                         abstractJapanese: abstract?.abstractJapanese,
                         license: abstract?.license,
                         licenseStatement: abstract?.licenseStatement,
                         licenseURL: abstract?.licenseURL,
                         attribution: abstract?.attribution)
        }
        .sorted {
            let leftHasAbstract = $0.abstract != nil
            let rightHasAbstract = $1.abstract != nil
            if leftHasAbstract != rightHasAbstract { return leftHasAbstract }
            return ($0.year ?? "0000") > ($1.year ?? "0000")
        }
    }

    func coUseGroups(for code: String) -> [CoUseGroup] {
        let candidates = coUse(for: code)
        let byCode = Dictionary(grouping: candidates) { item in
            (item.coPointCode ?? item.rawCoPointCode ?? "不明").uppercased()
        }
        return byCode.map { code, rows in
            var unique: [String: AcupointResearchDataset.CoUseCandidate] = [:]
            for row in rows {
                let key = Self.paperKey(doi: row.doi, title: row.title, year: row.year)
                if unique[key] == nil { unique[key] = row }
            }
            let values = unique.values.sorted { ($0.year ?? "0000") > ($1.year ?? "0000") }
            let patterns = Array(Set(rows.compactMap(\.patternCodes).filter { !$0.isEmpty })).sorted()
            return CoUseGroup(id: code, code: code, name: rows.first?.coPointName, items: values, patterns: patterns)
        }
        .sorted { $0.paperCount == $1.paperCount ? $0.code < $1.code : $0.paperCount > $1.paperCount }
    }

    static func paperKey(doi: String?, title: String?, year: String?) -> String {
        if let doi = normalizedDOI(doi) { return "doi:\(doi)" }
        let normalizedTitle = (title ?? "untitled").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "title:\(normalizedTitle)|\(year ?? "")"
    }

    private static func normalizedDOI(_ input: String?) -> String? {
        guard let input, let range = input.range(of: #"10\.\d{4,9}/[^\s<>\]\[(),;]+"#, options: .regularExpression) else { return nil }
        return String(input[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".:;,")).lowercased()
    }

    static func japaneseTag(_ tag: String) -> String? {
        let key = tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return japaneseTags[key]
    }

    private static let japaneseTags: [String: String] = {
        let pairs: [(String, String)] = [
            ("Acupuncture", "鍼治療"), ("Traditional Chinese Medicine", "中医学"), ("TCM", "中医学"),
            ("Moxibustion", "灸治療"), ("Heat-sensitive moxibustion", "熱敏灸"),
            ("Randomized controlled trial", "ランダム化比較試験"), ("Randomized Controlled Trial", "ランダム化比較試験"),
            ("Clinical trial", "臨床試験"), ("Clinical Trial Protocol", "臨床試験プロトコル"),
            ("Clinical trial protocol", "臨床試験プロトコル"), ("Protocol", "研究プロトコル"),
            ("Asthma", "喘息"), ("Chronic asthma", "慢性喘息"), ("Asthma Management", "喘息管理"),
            ("Respiratory Disease", "呼吸器疾患"), ("Respiratory diseases", "呼吸器疾患"),
            ("Respiratory disease", "呼吸器疾患"), ("Respiratory System", "呼吸器系"),
            ("COPD", "慢性閉塞性肺疾患（COPD）"), ("Allergic Rhinitis", "アレルギー性鼻炎"),
            ("Pulmonary fibrosis", "肺線維症"), ("Lung cancer", "肺がん"), ("Pneumonia", "肺炎"),
            ("Lung Function", "肺機能"), ("Pulmonary function", "肺機能"), ("Pulmonary Function", "肺機能"),
            ("Lung injury", "肺傷害"), ("Lung-injury", "肺傷害"), ("Lung tissue", "肺組織"),
            ("Lung infection", "肺感染症"), ("Inflammation", "炎症"), ("Lung inflammation", "肺の炎症"),
            ("Oxidative stress", "酸化ストレス"), ("Metabolism", "代謝"), ("Lipid metabolism", "脂質代謝"),
            ("Proteomics", "プロテオーム解析"), ("Transcriptomics", "トランスクリプトーム解析"),
            ("Metabolomics", "メタボローム解析"), ("Gene expression", "遺伝子発現"),
            ("Cytokines", "サイトカイン"), ("IFN-γ", "インターフェロンγ（IFN-γ）"),
            ("TGF-β1", "トランスフォーミング増殖因子β1（TGF-β1）"),
            ("HO-1", "ヘムオキシゲナーゼ1（HO-1）"), ("Acupoint Application", "経穴貼付療法"),
            ("Acupoint application", "経穴貼付療法"), ("Acupoint Combination", "経穴の組み合わせ"),
            ("Acupoint selection", "経穴選択"), ("Acupoint Selection", "経穴選択"),
            ("Acupoint specificity", "経穴特異性"), ("Acupoint Specificity", "経穴特異性"),
            ("Acupuncture points", "経穴"), ("Acupuncture Research", "鍼灸研究"),
            ("Complementary Medicine", "補完医療"), ("Complementary medicine", "補完医療"),
            ("Chinese Herbal Medicine", "中薬"), ("Chinese herbal medicine", "中薬"),
            ("Comparative effectiveness", "比較有効性"), ("Clinical efficacy", "臨床的有効性"),
            ("Clinical trial analysis", "臨床試験の分析"), ("Evidence-based medicine", "根拠に基づく医療"),
            ("Data mining", "データマイニング"), ("Data Mining", "データマイニング"),
            ("Association rule mining", "アソシエーション分析"), ("Association Rule Mining", "アソシエーション分析"),
            ("Network analysis", "ネットワーク分析"), ("Network Analysis", "ネットワーク分析"),
            ("Hierarchical clustering", "階層的クラスタリング"), ("K-means clustering", "k-meansクラスタリング"),
            ("Meta-analysis", "メタ解析"), ("Systematic review", "システマティックレビュー"),
            ("Systematic Review", "システマティックレビュー"), ("Pilot study", "パイロット研究"),
            ("Case report", "症例報告"), ("Case series", "症例集積研究"),
            ("Experimental study", "実験研究"), ("Animal model", "動物モデル"), ("Rat model", "ラットモデル"),
            ("Mouse model", "マウスモデル"), ("Rats", "ラット"), ("Rabbit", "ウサギ"), ("Dog", "イヌ"),
            ("Non-specific effects", "非特異的作用"), ("Homeostasis", "恒常性"),
            ("Chronic Disease", "慢性疾患"), ("Acute Exacerbation", "急性増悪"),
            ("Acupuncture-related therapy", "鍼治療関連療法"), ("Acupuncture-related", "鍼治療関連"),
            ("Acupuncture efficacy", "鍼治療の有効性"), ("Sham acupuncture", "偽鍼"),
            ("Sham Acupuncture", "偽鍼"), ("Manual acupuncture", "手技鍼"),
            ("Electroacupuncture", "電気鍼"), ("Electro-acupuncture", "電気鍼"),
            ("Laser acupuncture", "レーザー鍼"),
            ("Transcutaneous electrical acupoint stimulation", "経皮的経穴電気刺激（TEAS）"),
            ("TEAS", "経皮的経穴電気刺激（TEAS）"), ("Pain management", "疼痛管理"),
            ("Pain Management", "疼痛管理"), ("Pain-management", "疼痛管理"), ("Analgesia", "鎮痛"),
            ("Neuroprotection", "神経保護"), ("Neuroinflammation", "神経炎症"),
            ("Neuroimaging", "神経画像"), ("Neuroplasticity", "神経可塑性"),
            ("Neurophysiology", "神経生理学"), ("Neuroscience", "神経科学"),
            ("Stroke", "脳卒中"), ("Ischemic stroke", "虚血性脳卒中"), ("Stroke recovery", "脳卒中後の回復"),
            ("Rehabilitation", "リハビリテーション"), ("Cognitive function", "認知機能"),
            ("Cognitive Function", "認知機能"), ("Cognitive impairment", "認知機能障害"),
            ("Vascular dementia", "血管性認知症"), ("Depression", "うつ病"), ("Insomnia", "不眠症"),
            ("Knee Osteoarthritis", "変形性膝関節症"), ("Knee osteoarthritis", "変形性膝関節症"),
            ("Hypertension", "高血圧"), ("Obesity", "肥満"), ("Diabetes", "糖尿病"),
            ("Chronic pain", "慢性疼痛"), ("Neuropathic pain", "神経障害性疼痛"),
            ("Postoperative pain", "術後疼痛"), ("Postoperative recovery", "術後回復"),
            ("Quality of life", "生活の質（QOL）"), ("Sleep quality", "睡眠の質"),
            ("Sleep Disorders", "睡眠障害"), ("Women's health", "女性の健康"), ("Women's Health", "女性の健康"),
            ("Cancer-related fatigue", "がん関連疲労"), ("COVID-19", "新型コロナウイルス感染症（COVID-19）"),
            ("Asthma Management", "喘息管理"), ("Fluticasone/salmeterol", "フルチカゾン／サルメテロール"),
            ("Back-shu points", "背部兪穴"), ("Acupoint selection", "経穴選択"),
            ("Acupoint Combination", "経穴の組み合わせ"), ("Superior-inferior association", "上下の配穴関係"),
            ("Distal-proximal association", "遠近の配穴関係"), ("Anterior-posterior association", "前後の配穴関係"),
            ("BL13", "BL13（肺兪）"), ("BL12", "BL12（風門）"), ("GV14", "GV14（大椎）"),
            ("ST36", "ST36（足三里）"), ("PC6", "PC6（内関）"), ("LI4", "LI4（合谷）"),
            ("SP6", "SP6（三陰交）"), ("GV20", "GV20（百会）"), ("LR3", "LR3（太衝）"),
            ("CV12", "CV12（中脘）"), ("HT7", "HT7（神門）"), ("LI11", "LI11（曲池）"),
            ("SP10", "SP10（血海）"), ("BL23", "BL23（腎兪）"), ("Zusanli", "足三里"),
            ("Neiguan", "内関"), ("Sanyinjiao", "三陰交"), ("Rat model", "ラットモデル"),
            ("Chronic asthma", "慢性喘息"), ("Respiratory health", "呼吸器の健康"),
            ("Acupuncture protocols", "鍼治療プロトコル"), ("Study protocol", "研究プロトコル"),
            ("Study Protocol", "研究プロトコル"), ("Multi-center study", "多施設研究"),
            ("Healthcare standardization", "医療の標準化"), ("Guideline development", "診療ガイドラインの策定"),
            ("Clinical Practice Guideline", "診療ガイドライン"), ("Respiratory diseases", "呼吸器疾患"),
            ("Bleomycin A5", "ブレオマイシンA5"), ("Anti-fibrotic", "抗線維化"),
            ("Prevention", "予防"), ("Acute Exacerbation", "急性増悪"), ("Pneumonia", "肺炎"),
            ("Staphylococcus aureus", "黄色ブドウ球菌"), ("Survival rate", "生存率"),
            ("Cytokines", "サイトカイン"), ("Ischemia/reperfusion", "虚血／再灌流"),
            ("Lower extremity surgery", "下肢手術"), ("Elderly patients", "高齢患者"),
            ("Spinal fracture", "脊椎骨折"), ("Lung cancer", "肺がん"), ("Acute pain", "急性疼痛"),
            ("Gastrointestinal motility", "消化管運動"), ("Sleep disorders", "睡眠障害"),
            ("Nausea", "悪心"), ("Constipation", "便秘"), ("Tinnitus", "耳鳴り"),
            ("Epilepsy", "てんかん"), ("Bell's palsy", "ベル麻痺"), ("Parkinson's disease", "パーキンソン病"),
            ("Alzheimer's disease", "アルツハイマー病"), ("Osteoporosis", "骨粗鬆症"),
            ("Gastrointestinal disorders", "消化器疾患"), ("Acupoint Combination", "経穴の組み合わせ"),
            ("Acupoint Application", "経穴貼付療法"), ("Inflammatory pain", "炎症性疼痛"),
            ("Acupoint specificity", "経穴特異性"), ("Acupuncture points", "経穴"),
            ("Symptom management", "症状管理"), ("Neurorehabilitation", "神経リハビリテーション"),
            ("Mechanism study", "作用機序研究"), ("Mechanistic study", "作用機序研究"),
            ("Allergic asthma", "アレルギー性喘息"), ("Airway hyperresponsiveness", "気道過敏性"),
            ("Antipyretic effect", "解熱作用"), ("CD11b+", "CD11b陽性"),
            ("Dendritic cells", "樹状細胞"), ("Feed efficiency", "飼料効率"),
            ("Fever management", "発熱管理"), ("ILC2", "2型自然リンパ球（ILC2）"),
            ("Immune modulation", "免疫調節"), ("Livestock productivity", "家畜の生産性"),
            ("Growth hormone", "成長ホルモン"), ("Growth performance", "成長成績"),
            ("Th2 cells", "Th2細胞"),
            ("Malondialdehyde", "マロンジアルデヒド"), ("Neuroendocrine regulation", "神経内分泌調節"),
            ("One-lung ventilation", "片肺換気"), ("Symptom relief", "症状緩和"),
            ("Superoxide dismutase", "スーパーオキシドジスムターゼ"),
            ("Thoracoscopic surgery", "胸腔鏡手術"), ("Veterinary acupuncture", "獣医鍼灸"),
            ("Rats", "ラット"), ("Mouse", "マウス"), ("Rat", "ラット")
        ]
        return Dictionary(pairs.map { ($0.0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current), $0.1) },
                          uniquingKeysWith: { first, _ in first })
    }()
}
