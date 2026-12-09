import AcuPointKit
import SwiftUI

/// Chooses what to practise: the exam-style mix, one topic, or answering on the 3D body.
struct QuizHomeView: View {
    @Bindable var atlas: HumanAtlasSession
    @Binding var path: [LearningHomeView.Route]
    @State private var scope = PointQuizLibrary.Scope.all
    @State private var count = 20
    @State private var weakOnly = false

    private var quiz: PointQuizLibrary { atlas.quiz }
    private var isFree: Bool { atlas.pointAccess != nil }
    private var availableTopics: [QuizTopic] { QuizTopic.allCases }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summary
                aiContentNotice
                settings
                Button { start(title: "国試形式ミックス", topics: availableTopics) } label: {
                    Label("国試形式ミックスを始める", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .disabled(quiz.isGenerating || targetCount == 0)
                Text("分野別").font(.headline)
                VStack(spacing: 0) {
                    ForEach(availableTopics, id: \.self) { topic in
                        Button { start(title: topic.title, topics: [topic]) } label: { topicRow(topic) }
                            .buttonStyle(.plain)
                            .disabled(quiz.isGenerating || targetCount == 0)
                        Divider()
                    }
                    NavigationLink(value: LearningHomeView.Route.quiz3D) {
                        row(title: "3Dで答える", detail: "筋と血管が見える人体で「？」の経穴を選ぶ", tally: quiz.tallies[PointQuizLibrary.model3DKey])
                    }
                    .buttonStyle(.plain)
                }
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
                if let error = quiz.error { Text(error).font(.caption).foregroundStyle(.orange) }
            }
            .padding(16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .overlay { if quiz.isGenerating { ProgressView().controlSize(.large).tint(Theme.accent) } }
        .navigationTitle("国試クイズ")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var targetCount: Int { quiz.targetCount(scope: scope, weakOnly: weakOnly, access: atlas.pointAccess) }

    private var aiContentNotice: some View {
        Text("問題・解説にはAIを用いて生成・編集した教材が含まれます。主にローカルAI Gemma 4 26Bを使用し、Perplexityは参考情報として一部で利用しました。")
            .font(.caption).foregroundStyle(Theme.secondaryText)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
    }

    private var summary: some View {
        let answered = quiz.tallies.values.reduce(0) { $0 + $1.answered }, correct = quiz.tallies.values.reduce(0) { $0 + $1.correct }
        return HStack(spacing: 12) {
            stat(answered == 0 ? "—" : "\(correct * 100 / answered)%", "正答率")
            stat("\(answered)", "解いた問題")
            stat("\(quiz.weakCodes.count)", "苦手な経穴")
        }
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(Theme.accent)
            Text(title).font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isFree {
                Picker("範囲", selection: $scope) { ForEach(PointQuizLibrary.Scope.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            } else {
                Text("無料版は前腕21点から出題します。").font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            Picker("問題数", selection: $count) { ForEach([10, 20, 50], id: \.self) { Text("\($0)問").tag($0) } }.pickerStyle(.segmented)
            Toggle("苦手な経穴だけ（\(quiz.weakCodes.count)穴）", isOn: $weakOnly).tint(Theme.accent).disabled(quiz.weakCodes.isEmpty)
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    private func topicRow(_ topic: QuizTopic) -> some View {
        row(title: topic.title, detail: topic.detail, tally: quiz.tallies[topic.rawValue])
    }

    private func row(title: String, detail: String, tally: QuizProgressStore.TopicTally?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 4)
            if let tally, tally.answered > 0 {
                Text("\(tally.correct * 100 / tally.answered)%").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .padding(14)
        .contentShape(Rectangle())
    }

    private func start(title: String, topics: [QuizTopic]) {
        Task {
            await quiz.start(title: title, topics: topics, scope: isFree ? .all : scope, count: count, weakOnly: weakOnly, access: atlas.pointAccess)
            if quiz.run?.current != nil { path.append(.quizRun) }
        }
    }
}

/// One question at a time. The explanation shows where the point is and what lies under it, whichever topic asked.
struct QuizRunView: View {
    @Bindable var atlas: HumanAtlasSession
    let onShow: (StandardAcupointCatalogFile.Point) -> Void
    @Environment(\.dismiss) private var dismiss

    private var quiz: PointQuizLibrary { atlas.quiz }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let run = quiz.run {
                    if let question = run.current { questionView(question, run: run) } else { resultView(run) }
                }
            }
            .padding(16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle(quiz.run?.title ?? "クイズ")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func questionView(_ question: QuizQuestion, run: PointQuizLibrary.Run) -> some View {
        ProgressView(value: Double(run.index), total: Double(max(1, run.questions.count))).tint(Theme.accent)
        HStack {
            Text("問題 \(run.index + 1) / \(run.questions.count)").font(.caption.monospacedDigit())
            Spacer()
            Text(question.topic.title).font(.caption)
        }.foregroundStyle(Theme.secondaryText)
        Text("AI生成・編集を含む学習用コンテンツです。回答と解説は参考文献と照らしてご利用ください。")
            .font(.caption2).foregroundStyle(Theme.secondaryText)
        Text(emphasized(question)).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 8) {
            ForEach(Array(question.choices.enumerated()), id: \.offset) { index, choice in
                Button { quiz.answer(index) } label: { choiceLabel(index: index, text: choice, question: question, pick: run.pick) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibility(index: index, text: choice, question: question, pick: run.pick))
            }
        }
        if let pick = run.pick {
            explanation(question, isRight: pick == question.answerIndex)
            Button { quiz.next() } label: {
                Text(run.index + 1 < run.questions.count ? "次の問題" : "結果を見る").font(.headline).frame(maxWidth: .infinity, minHeight: 46)
            }.buttonStyle(.borderedProminent)
        }
    }

    private func emphasized(_ question: QuizQuestion) -> AttributedString {
        var text = QuizStemStyle.attributed(question.stem, pointNames: quiz.points.map(\.name))
        if question.asksForWrongOne, let range = text.range(of: "誤っている") {
            text[range].underlineStyle = .single
            text[range].foregroundColor = .red
            text[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }

    private func accessibility(index: Int, text: String, question: QuizQuestion, pick: Int?) -> String {
        guard pick != nil else { return "\(index + 1)番 \(text)" }
        return "\(index + 1)番 \(text)\(index == question.answerIndex ? "、正解" : index == pick ? "、選んだ答え、不正解" : "")"
    }

    private func choiceLabel(index: Int, text: String, question: QuizQuestion, pick: Int?) -> some View {
        let isAnswer = pick != nil && index == question.answerIndex
        let isWrongPick = pick == index && index != question.answerIndex
        let tint: Color = isAnswer ? .green : isWrongPick ? .red : Theme.accent
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(index + 1).").font(.body.monospacedDigit()).foregroundStyle(tint)
            Text(text).font(.body).foregroundStyle(.primary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if isAnswer { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            if isWrongPick { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(isAnswer || isWrongPick ? tint : .clear, lineWidth: 2))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    private func explanation(_ question: QuizQuestion, isRight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(isRight ? "正解" : "不正解", systemImage: isRight ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.headline).foregroundStyle(isRight ? .green : .red)
            if !isRight { Text("正解は \(question.answerIndex + 1). \(question.answer)").font(.subheadline.weight(.semibold)) }
            if let code = question.focusCode, let point = quiz.catalogPoints[code] {
                Divider()
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(point.displayName).font(.title3.weight(.bold)).foregroundStyle(AtlasPalette.meridian(point.meridianID))
                    Text([point.reading, point.code].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Text(point.meridianDisplayName).font(.caption.weight(.semibold)).foregroundStyle(AtlasPalette.meridian(point.meridianID))
                fact("部位", point.locationDescription)
                fact("取り方", point.locatingDescription)
                let roles = SpecialPointTable.roles(of: code)
                if !roles.isEmpty { fact("要穴", roles.map(roleText(point: point)).joined(separator: "、")) }
                if let anatomy = quiz.points.first(where: { $0.code == code })?.anatomy {
                    ForEach(QuizAnatomyKind.allCases, id: \.self) { kind in
                        if let terms = anatomy[kind], !terms.isEmpty { fact(kind.title, terms.joined(separator: "、")) }
                    }
                }
                Button { onShow(point) } label: {
                    Label("3Dで位置を見る", systemImage: "cube.transparent").frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(.bordered)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private func roleText(point: StandardAcupointCatalogFile.Point) -> (SpecialPointTable.Entry) -> String {
        { entry in
            if let element = SpecialPointTable.element(role: entry.role, meridianID: point.meridianID) { return "\(entry.role)（\(element)）" }
            return entry.role == "八会穴" || entry.role == "四総穴" || entry.role == "八脈交会穴" ? "\(entry.role)（\(entry.owner)）" : entry.role
        }
    }

    @ViewBuilder
    private func fact(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText).frame(width: 44, alignment: .leading)
                Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func resultView(_ run: PointQuizLibrary.Run) -> some View {
        VStack(spacing: 6) {
            Text("\(run.correct) / \(run.answered)問 正解").font(.title.weight(.bold)).foregroundStyle(Theme.accent)
            Text(run.answered == 0 ? "" : "正答率 \(run.correct * 100 / run.answered)%").font(.subheadline).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity).padding(20)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        if !run.missed.isEmpty {
            Text("間違えた問題").font(.headline)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(run.missed) { question in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(question.stem).font(.subheadline)
                        Text("正解: \(question.answer)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    .padding(12)
                    Divider()
                }
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            Button { quiz.retryMissed() } label: {
                Text("\(run.missed.count)問をもう一度").frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.borderedProminent)
        }
        Button { quiz.endRun(); dismiss() } label: { Text("終わる").frame(maxWidth: .infinity, minHeight: 44) }
            .buttonStyle(.bordered)
    }
}

/// The range for answering on the body. The range is what keeps the first load short.
struct Quiz3DRegionView: View {
    @Bindable var atlas: HumanAtlasSession
    let onPlans: () -> Void
    let onOpen: (@escaping (HumanAtlasSession) -> Void) -> Void

    var body: some View {
        List {
            Section {
                Picker("左右", selection: $atlas.learningSide) {
                    Text("右").tag("right"); Text("左").tag("left")
                }.pickerStyle(.segmented)
            } footer: {
                Text("「？」の経穴の名前を4択で答えます。")
            }
            ForEach(LearningRegion.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(LearningRegion.all.filter { $0.group == group }) { region in
                        let allowed = atlas.canOpen(region)
                        Button {
                            guard allowed else { onPlans(); return }
                            onOpen { model in
                                model.focus(learningRegion: region, side: model.learningSide)
                                model.startChoiceRecall(title: region.title)
                            }
                        } label: {
                            HStack {
                                Text(region.title).foregroundStyle(allowed ? Color.primary : Theme.secondaryText)
                                Spacer()
                                if !allowed { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Theme.secondaryText) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("3Dで答える")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 要穴マップの入口。種類を選ぶと、その要穴だけが全身に点灯する。
struct SpecialMapPickerView: View {
    @Bindable var atlas: HumanAtlasSession
    let onOpen: (@escaping (HumanAtlasSession) -> Void) -> Void

    var body: some View {
        List {
            Section {
                Picker("左右", selection: $atlas.learningSide) {
                    Text("右").tag("right"); Text("左").tag("left")
                }.pickerStyle(.segmented)
            } footer: {
                Text("選んだ種類の要穴を全身に表示します。")
            }
            Section {
                ForEach(SpecialPointGroup.all) { group in
                    Button { onOpen { $0.openSpecialMap(group) } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(group.title).foregroundStyle(.primary)
                                Text(group.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Text("\(group.codes.count)穴").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            } footer: {
                if let tally = atlas.quiz.tallies[PointQuizLibrary.specialMapKey], tally.answered > 0 {
                    Text("これまでの正答率 \(tally.correct * 100 / tally.answered)%（\(tally.answered)問）")
                }
            }
        }
        .navigationTitle("要穴マップ")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 物差しトレーニング（基準線 → 骨度法 → 物差しに置く）と取穴位置 4択クイズ（基準 → 何寸か）の入口。
struct CunCoursePickerView: View {
    @Bindable var atlas: HumanAtlasSession
    var mode: CunMode = .ruler
    let onPlans: () -> Void
    let onOpen: (@escaping (HumanAtlasSession) -> Void) -> Void

    var body: some View {
        List {
            Section {
                Picker("左右", selection: $atlas.learningSide) {
                    Text("右").tag("right"); Text("左").tag("left")
                }.pickerStyle(.segmented)
            } footer: {
                Text(mode == .ruler
                     ? "基準線、骨度法の順に答え、最後に物差しの上に経穴を置きます。間違えた経穴は、少しあとにもう一度出ます。"
                     : "基準と、基準から何寸かを4択で答えます。間違えた経穴は、少しあとにもう一度出ます。")
            }
            Section {
                ForEach(CunCourse.all) { course in
                    let allowed = atlas.canOpen(course)
                    Button {
                        guard allowed else { onPlans(); return }
                        onOpen { $0.startCunTraining(course, side: $0.learningSide, mode: mode) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(course.title).foregroundStyle(allowed ? Color.primary : Theme.secondaryText)
                                Text(course.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            if allowed {
                                Text("\(atlas.cunCount(course))穴").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                            } else {
                                Image(systemName: "lock.fill").font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                }
            } footer: {
                if let tally = atlas.quiz.tallies[mode == .ruler ? PointQuizLibrary.cunTrainingKey : PointQuizLibrary.cunChoiceKey], tally.answered > 0 {
                    Text("正解率 \(tally.correct * 100 / tally.answered)%（\(tally.answered)穴）")
                }
            }
        }
        .navigationTitle(mode == .ruler ? "物差しトレーニング" : "取穴位置 4択クイズ")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 筋の地図の入口。筋を1つ光らせ、そこから経穴を答える。
struct AnatomyCoursePickerView: View {
    @Bindable var atlas: HumanAtlasSession
    let onOpen: (@escaping (HumanAtlasSession) -> Void) -> Void

    var body: some View {
        List {
            Section {
                Picker("左右", selection: $atlas.learningSide) {
                    Text("右").tag("right"); Text("左").tag("left")
                }.pickerStyle(.segmented)
            } footer: {
                Text("光る筋の名前と、関わる経穴を答えます。")
            }
            Section {
                ForEach(AnatomyCourse.all.filter { atlas.anatomyDrillCount($0) > 0 }) { course in
                    Button { onOpen { $0.startAnatomyMap(course, side: $0.learningSide) } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(course.title).foregroundStyle(.primary)
                                Text(course.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Text("\(atlas.anatomyDrillCount(course))題").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            } footer: {
                if let tally = atlas.quiz.tallies[PointQuizLibrary.anatomyMapKey], tally.answered > 0 {
                    Text("正解率 \(tally.correct * 100 / tally.answered)%（\(tally.answered)問）")
                }
            }
        }
        .navigationTitle("筋の地図")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 重なりスルーの入口。1つの経穴に重なる組織を、種類ごとに答えて体の上に重ねていく。
struct LayerCoursePickerView: View {
    @Bindable var atlas: HumanAtlasSession
    let onOpen: (@escaping (HumanAtlasSession) -> Void) -> Void

    var body: some View {
        List {
            Section {
                Picker("左右", selection: $atlas.learningSide) {
                    Text("右").tag("right"); Text("左").tag("left")
                }.pickerStyle(.segmented)
            } footer: {
                Text("答えるたびに、経穴に重なる組織が現れます。深さや刺入は扱いません。")
            }
            Section {
                ForEach(LayerCourse.all) { course in
                    Button { onOpen { $0.startLayerRun(course, side: $0.learningSide) } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(course.title).foregroundStyle(.primary)
                                Text(course.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Text("\(atlas.layerPointCount(course))穴").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .disabled(atlas.layerPointCount(course) == 0)
                }
            } footer: {
                if let tally = atlas.quiz.tallies[PointQuizLibrary.layerMapKey], tally.answered > 0 {
                    Text("正解率 \(tally.correct * 100 / tally.answered)%（\(tally.answered)穴）")
                } else {
                    Text("上肢と下肢に対応しています。")
                }
            }
        }
        .navigationTitle("重なりスルー")
        .navigationBarTitleDisplayMode(.inline)
    }
}
