import SwiftUI

/// Required attribution for the anatomy assets included in this app.
struct AnatomyLicenseDisclosure: View {
    var includeJIC: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("BodyParts3D 4.0 © ライフサイエンス統合データベースセンター licensed under CC表示 4.0 国際。")
            Link("BodyParts3D公式利用許諾", destination: URL(string: "https://dbarchive.biosciencedbc.jp/jp/bodyparts3d/lic.html")!)
            Link("CC BY 4.0利用条件", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            Text("変更：座標系と単位の変換、メッシュの簡略化・パック化、構造の分類、表示名と色の設定を行っています。BodyParts3DおよびDBCLSによる本アプリの推奨・承認を意味しません。")

            if includeJIC {
                Divider()
                Text("経穴・経絡の座標と点順：JICio/tcm-3d、© JIC contributors、commit e8b9ad1c17e67a25e94406100e3fb5c296c24f7a。上流NOTICEではアプリコードと独自の経穴座標をMITとしています。MITは人体メッシュ、外部標準、第三者資料には適用されません。座標は未監修の教材用値です。")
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
