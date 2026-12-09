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
| BodyParts3D 4.0 から作った人体パック | `Content/AnatomyPacks/`、`App/Resources/BodyMap/` | CC BY 4.0 | BodyParts3D © ライフサイエンス統合データベースセンター licensed under CC表示 4.0 国際。変更内容：座標・単位の変換、メッシュの簡略化・パック化、構造の分類、表示名と色の設定。詳細は `Content/AnatomyPacks/THIRD_PARTY_NOTICES.md` |
| JICio/tcm-3d の経穴データ | `App/Resources/Acupoints/jicio-*.json` | MIT | `App/Resources/Acupoints/JIC-LICENSE.txt`、`JIC-NOTICE.txt` |

BodyParts3D の素材は CC BY 4.0 のままで、CC BY-SA 4.0 に変えていません。

## 含まれていないもの

次のものは、権利の都合でこのリポジトリに含めていません。

- アプリアイコンとロゴの画像（`App/Assets.xcassets` の画像ファイル）。ビルドはできますが、アイコンは表示されません。
- 教材の作成に参照した書籍の本文と、そこから取り出した元のデータ。
- `App/Resources/Acupoints/textbook-lessons.json` は、AI で作成・編集した関連解剖の項目だけを含みます。書籍の本文は含みません。

## 注意

これは学習を支援するためのソフトウェアです。診断・治療・施術の判断には使わないでください。経穴の位置は学習のための参考表示です。
