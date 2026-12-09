# Acu-Point

鍼灸・あん摩マッサージ指圧を学ぶ人のための、iPhone・iPad 用の 3D 経穴学習アプリです。経穴の位置、周りの解剖、取り方を 3D の人体の上で学べます。

- SwiftUI + RealityKit、iOS / iPadOS 18 以降
- 経穴362コード（670点）、14経脈、骨度の物差しトレーニング、取穴位置4択、国試形式のクイズ
- 人体モデルと経穴位置：[Acu361 v1.0.1](https://github.com/Elwyn921/Acu361)（Z-Anatomy・BodyParts3D がもと。腎臓・内耳・肺葉・脳と男性外性器は除外）

## ビルド

1. Xcode で `AcuPoints.xcodeproj` を開きます。
2. スキーム `AcuPoints` を選び、シミュレータで実行します。

アプリアイコンとロゴの画像は含まれていないので、アイコンは空になります。購入機能はローカルの StoreKit 設定（`AcuPointsLocal.storekit`）で試せます。

## テスト

```sh
swift test --package-path Packages/AcuPointKit
swift test --package-path Packages/AcuEchoKit
```

書籍の元データを使うテストは、このリポジトリではスキップされます。AcuEchoKit の CoreGeometryTests（2件）と UnifiedDatasetTests（3件）は、このリポジトリにないファイルを読むため失敗します。

## フォルダ

| フォルダ | 内容 |
|---|---|
| `App/` | アプリのコードとリソース |
| `Packages/AcuPointKit` | 経穴・学習記録・クイズのデータ層 |
| `Packages/AcuEchoKit` | 人体パックの読み込み、座標変換、断面 |
| `Content/AnatomyPacks/` | 部位別の人体パック（Acu361 由来） |
| `ContentSource/` | 構造の日本語名の辞書 |
| `Scripts/` | 人体パックや経穴位置を作るスクリプト（`build_acu361_packs.py`、`build_acu361_points.py`）。どちらも `ContentSource/Acu361` に Acu361 v1.0.1 の clone を置いて使います。`build_acu361_packs.py` は部位の範囲を以前の BodyParts3D パック（このリポジトリには含めていません）から引き継ぎます |

## ライセンス

コードとデータは [CC BY-SA 4.0](LICENSE) です。Acu361 から作った人体パックと経穴位置も CC BY-SA 4.0 です。ホームの人体図（BodyParts3D、CC BY 4.0）と JICio/tcm-3d の経穴一覧（MIT）は、それぞれ元のライセンスのままです。詳しくは [NOTICE.md](NOTICE.md) を見てください。

このアプリは学習を支援するためのものです。診断・治療・施術の判断には使わないでください。
