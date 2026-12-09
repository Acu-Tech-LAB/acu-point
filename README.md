# Acu-Point

鍼灸・あん摩マッサージ指圧を学ぶ人のための、iPhone・iPad 用の 3D 経穴学習アプリです。経穴の位置、周りの解剖、取り方を 3D の人体の上で学べます。

- SwiftUI + RealityKit、iOS / iPadOS 18 以降
- 経穴362コード（670点）、14経脈、骨度の物差しトレーニング、取穴位置4択、国試形式のクイズ
- 人体モデル：BodyParts3D 4.0（今後、Acu361 への移行を予定しています）

## ビルド

1. Xcode で `AcuPoints.xcodeproj` を開きます。
2. スキーム `AcuPoints` を選び、シミュレータで実行します。

アプリアイコンとロゴの画像は含まれていないので、アイコンは空になります。購入機能はローカルの StoreKit 設定（`AcuPointsLocal.storekit`）で試せます。

## テスト

```sh
swift test --package-path Packages/AcuPointKit
swift test --package-path Packages/AcuEchoKit
```

書籍の元データを使うテストは、このリポジトリではスキップされます。

## フォルダ

| フォルダ | 内容 |
|---|---|
| `App/` | アプリのコードとリソース |
| `Packages/AcuPointKit` | 経穴・学習記録・クイズのデータ層 |
| `Packages/AcuEchoKit` | 人体パックの読み込み、座標変換、断面 |
| `Content/AnatomyPacks/` | 部位別の人体パック（BodyParts3D 由来） |
| `Scripts/` | 人体パックや経穴位置を作るスクリプト |

## ライセンス

コードとデータは [CC BY-SA 4.0](LICENSE) です。BodyParts3D の人体パック（CC BY 4.0）と JICio/tcm-3d の経穴データ（MIT）は、それぞれ元のライセンスのままです。詳しくは [NOTICE.md](NOTICE.md) を見てください。

このアプリは学習を支援するためのものです。診断・治療・施術の判断には使わないでください。
