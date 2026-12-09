import SwiftUI

/// Required attribution for the anatomy assets included in this app.
struct AnatomyLicenseDisclosure: View {
    var includeJIC: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("人体モデル・経穴の位置・経絡線：Acu361 v1.0.1（CC BY-SA 4.0）")
            Text("Zhang Y, Reese TG, He Y, Zhu M. Acu361: Precise, Expert-Consensus Locations of the 361 WHO Standard Acupoints. Version 1.0.1, 2026. doi:10.5281/zenodo.24448101. Human Motion & Molecular Health Lab, Department of Statistics, Purdue University.")
            Link("Acu361 ソースリポジトリ（v1.0.1）", destination: URL(string: "https://github.com/Elwyn921/Acu361/tree/v1.0.1")!)
            Text("Acu361 の人体は Z-Anatomy をもとにしています。")
            Text("Z-Anatomy - The libre 3D atlas of anatomy - CC-BY-SA 4.0")
            Link("Z-Anatomy", destination: URL(string: "https://github.com/Z-Anatomy/Models-of-human-anatomy")!)
            Text("BodyParts3D - The Database Center for Life Science - CC-BY-SA 2.1 Japan")
            Link("BodyParts3D", destination: URL(string: "https://dbarchive.biosciencedbc.jp/en/bodyparts3d/download.html")!)
            Text("脳神経：Cranial Nerves and Foramina - by University of Dundee, CAHID - CC-BY 4.0")
            Link("CC BY-SA 4.0 利用条件", destination: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/deed.ja")!)
            Text("変更：座標軸の入れ替え、7部位への分割、構造の分類、日本語名と色の追加を行いました。男性外性器とそこへ向かう血管・神経は除き、その部分の皮膚は切り取って滑らかな面で塞いでいます。ほかの形は変えていません。腎臓・内耳・肺葉・脳は、利用条件が合わないか確認できないため除いています。日本語名の多くはAIによる訳で、未確認です。Acu361・Z-Anatomy・BodyParts3D の作者による本アプリの推奨・承認を意味しません。")
            Text("変更した人体データと本アプリのソースコードは、CC BY-SA 4.0 で公開しています。")
            Link("Acu-Point ソースコード", destination: URL(string: "https://github.com/Acu-Tech-LAB/acu-point")!)

            if includeJIC {
                Divider()
                Text("経穴の一覧と点順：JICio/tcm-3d、© JIC contributors、commit e8b9ad1c17e67a25e94406100e3fb5c296c24f7a。上流NOTICEではアプリコードと独自の経穴座標をMITとしています。MITは人体メッシュ、外部標準、第三者資料には適用されません。3D上の経穴の位置は JIC の座標ではなく Acu361 のものを表示しています。")
                Link("JICio/tcm-3d ソースリポジトリ", destination: URL(string: "https://github.com/JICio/tcm-3d/tree/e8b9ad1c17e67a25e94406100e3fb5c296c24f7a")!)
                Link("JIC NOTICE（データ別ライセンス）", destination: URL(string: "https://github.com/JICio/tcm-3d/blob/e8b9ad1c17e67a25e94406100e3fb5c296c24f7a/NOTICE")!)
                Text("問題・解説を含む教材にはAIを用いて生成・編集した内容が含まれます。主にローカル実行のGemma 4 26Bを使用し、Perplexityは参考情報として一部で利用しました。アプリの実行時に外部AIサービスへ接続しません。")
                Link("Gemma 利用条件", destination: URL(string: "https://ai.google.dev/gemma/terms")!)
                Text("教科書本文は直接転載せず、参考文献を表示しています。")
                Text("教材は学習用で、医学的な校閲・監修を受けたものではありません。出典表示は第三者素材の利用許諾を意味しません。")
                Text("経穴名・読み・経脈名・位置説明・取穴説明のCSVは株式会社Acu-Tech LABが独自に制作し、同社が権利を保有しています。これはJICのMIT許諾対象とは別の自社データです。")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineSpacing(3)
        .textSelection(.enabled)
    }
}
