# NOTICE

このリポジトリには、ライセンスの異なる素材が含まれます。

## Acu-Point のコードとデータ — CC BY-SA 4.0

特に記載のないもの（`App/`、`Packages/`、`Scripts/`、Xcode プロジェクト）は、Acu-Point の作者が [CC BY-SA 4.0](LICENSE) で公開します。

このライセンスに従えば、営利目的を含めて、複製・再配布・改変ができます。条件は次の2つです。

- 作者を表示し、ライセンスへのリンクを示し、変更した場合はその旨を示すこと。
- 改変したものも CC BY-SA 4.0 で公開すること。

App Store で配布しているアプリの利用規約（Apple の標準 EULA）は、このリポジトリのコードとデータに対する上の権利を制限しません。

## 第三者の素材

| 素材 | 場所 | ライセンス | 表示 |
|---|---|---|---|
| Acu361 v1.0.1 から作った人体パック | `Content/AnatomyPacks/` | CC BY-SA 4.0 | Zhang Y, Reese TG, He Y, Zhu M. Acu361: Precise, Expert-Consensus Locations of the 361 WHO Standard Acupoints. Version 1.0.1, 2026. doi:10.5281/zenodo.24448101。Acu361 の人体は Z-Anatomy（CC BY-SA 4.0）、さらに BodyParts3D（CC BY-SA 2.1 日本）がもとで、脳神経は University of Dundee, CAHID（CC BY 4.0）。変更内容と除いた構造は `Content/AnatomyPacks/THIRD_PARTY_NOTICES.md` |
| Acu361 v1.0.1 の経穴位置と経絡線 | `App/Resources/Acupoints/jicio-meridian-surface.json` | CC BY-SA 4.0 | 同上。座標系を変えただけで、位置は変えていません |
| 構造の日本語名 | `ContentSource/acu361-names-ja.json` | CC BY-SA 4.0 | BodyParts3D の日本語名と、AI による訳（未確認）を含みます |
| BodyParts3D 4.0 から作ったホームの人体図 | `App/Resources/BodyMap/` | CC BY 4.0 | BodyParts3D © ライフサイエンス統合データベースセンター licensed under CC表示 4.0 国際 |
| JICio/tcm-3d の経穴一覧 | `App/Resources/Acupoints/jicio-acupoints.json` など | MIT | `App/Resources/Acupoints/JIC-LICENSE.txt`、`JIC-NOTICE.txt` |

Z-Anatomy のうち、腎臓（CC BY-NC 4.0）、内耳（CC BY-NC-SA 4.0）、肺葉（出所未確認）、脳（ライセンス不明）のモデルは含めていません。男性外性器とそこへ向かう血管・神経も除き、その部分の皮膚は切り取って滑らかな面で塞いでいます。

## 含まれていないもの

次のものは、権利の都合でこのリポジトリに含めていません。

- アプリアイコンとロゴの画像（`App/Assets.xcassets` の画像ファイル）。ビルドはできますが、アイコンは表示されません。
- 教材の作成に参照した書籍の本文と、そこから取り出した元のデータ。
- `App/Resources/Acupoints/textbook-lessons.json` は、AI で作成・編集した関連解剖の項目だけを含みます。書籍の本文は含みません。

## 注意

これは学習を支援するためのソフトウェアです。診断・治療・施術の判断には使わないでください。経穴の位置は学習のための参考表示です。
