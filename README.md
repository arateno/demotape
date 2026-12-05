# DEMOTAPE

> Please excuse the crudity of this model, I didn't have time to build it to scale or to paint it.

街なかで「見ている方向・距離」にコメントを置き、近くにいる別の人が同じ場所を見たときに、そのコメントをニコニコ風の縦書きで流す iOS AR アプリです。

- **位置**: ARCore Geospatial API（VPS）で求めます。
- **深度**:
  - LiDAR
  - ARKit レイキャスト
  - ARCore Streetscape Geometry
  - 単眼深度推定（Depth Anything V2 / CoreML）

  これらをロバストに融合して使います。
- **保存**: Firebase Firestore に、Geohash の近傍クエリとリアルタイムリスナーで保存・取得します。

> 2026-11 に Unity 版からネイティブ Swift 版へ移行しました。
> 移行の理由と、Unity 版で見つかった不具合の一覧は [docs/MIGRATION_FROM_UNITY.md](docs/MIGRATION_FROM_UNITY.md) にあります。
> 設計の詳細（モジュール間の API 契約）は [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) にあります。

## 必要なもの

- macOS と Xcode 26 以降（UI に Liquid Glass を使うため。古い Xcode でもビルドはできますが、その場合は Material 表示になります）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）
- Geospatial 対応の iPhone（iOS 16 以降）。LiDAR はあれば使い、なくても動きます。
- ARCore API キー（Google Cloud で「ARCore API」を有効化したもの）
- Firebase プロジェクト `uebit-arateno` の iOS アプリ設定（`GoogleService-Info.plist`）

## セットアップ

```bash
./scripts/bootstrap.sh
```

`bootstrap.sh` は次のことを行います。

1. 鍵ファイルを用意します（`scripts/import_legacy_keys.sh`）。
   - `ios/Config/Secrets.xcconfig` と `ios/Demotape/GoogleService-Info.plist` がなければ、Unity 版のコミットに含まれていた値から作ります。
   - どちらも git の管理外です。本物の plist を Firebase コンソールから取得して置き換えるのが推奨です。
2. 単眼深度モデル `DepthAnythingV2SmallF16.mlpackage`（Apple 公式の CoreML 変換、Apache-2.0、約 50 MB）を取得します（`scripts/fetch_depth_model.sh`）。
   - モデルがなくてもアプリはビルド・起動できます。その場合、単眼深度だけが無効になります。
3. `xcodegen generate` で `ios/Demotape.xcodeproj` を生成します。

続けて Xcode でプロジェクトを開きます。

```bash
open ios/Demotape.xcodeproj
```

Signing & Capabilities で Team を選び、実機で実行してください。

- Team は `ios/Config/Secrets.xcconfig` の `DEVELOPMENT_TEAM` に書いておくこともできます。
- シミュレーターでは動きません。ARKit と VPS が必要なので、屋外の VPS 対応エリアで試してください。
- モデルのダウンロードを省くときは `SKIP_MODEL=1 ./scripts/bootstrap.sh` を使います。
- ファイルやモデルを追加したときは、`cd ios && xcodegen generate` でプロジェクトを再生成してください。

### CLI ビルド

```bash
xcodebuild -project ios/Demotape.xcodeproj -scheme Demotape \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

### コアロジックのテスト（Linux でも動きます）

```bash
swift test --package-path ios/Packages/DemotapeCore
```

```bash
python3 -m pytest -q tools/reference
```

`tools/reference` は Swift のアルゴリズムを 1 対 1 で写した Python の参照実装です。

### Firestore ルール

```bash
cd firebase
```

```bash
firebase deploy --only firestore:rules
```

デプロイする前に、Firebase Auth の Anonymous プロバイダを有効にしてください。

## 使い方

1. 屋外で建物や看板にカメラを向けます。測位が完了すると入力欄が有効になります。
2. 置きたい場所を画面中央に捉えて、入力欄をタップします。このときの位置・向き・距離が記録されます。
3. コメントを入力して送信します。
4. 近くの人が同じ地点を見ると、コメントが右の列から縦書きで流れます。

画面のボタン：

| ボタン | 動作 |
|---|---|
| **デ** | デバッグ表示を「非表示 → 情報＋コメント一覧 → 深度の可視化」の順に切り替えます |
| **ホ** | 再ローカライズします。AR トラッキングをリセットし、VPS で測位し直します |

デバッグ表示中は、読み込んだコメントの位置（HIT 判定が見ている投影点）が画面上に点で表示されます。オレンジ＝HIT 中、白＝画面内で見えている、灰色の輪＝手前の物体に隠れている、という色分けで、ラベルは「先頭 8 文字＋距離」です。画面の外にあるコメントは左右の端に件数（◀ 3 / 2 ▶）で出ます。

ガラス越しのときは、LiDAR や ARKit の平面レイキャストがガラス面までの距離を返してしまいます。特徴点・Streetscape・画像深度がそれより十分遠い場合はガラスと判定し、画像（単眼深度）ベースの距離に切り替えます。判定結果はデバッグ表示の「ガラス検知」の行で確認できます。

## ディレクトリ

```
ios/project.yml                 XcodeGen 定義
ios/Demotape/                   アプリ本体（ARKit / ARCore / RealityKit / CoreML / Firebase / SwiftUI）
ios/Packages/DemotapeCore/      純 Swift のコアロジックとテスト
                                  測地計算、Geohash、HIT 判定、深度融合、スケール合わせ、ストリームのレイアウト
tools/reference/                Python の参照実装とテスト
tools/lint/                     Swift の構文チェック（tree-sitter）
firebase/                       Firestore のルールとインデックス
scripts/                        bootstrap、モデル取得、鍵の取り込み
.github/workflows/ci.yml        CI
                                  Linux: swift test と参照テスト
                                  macOS: xcodebuild
```

## ライセンス表記

- ARCore を使っています。アプリ内の「i」から、Google のデータ利用に関する開示ページにアクセスできます。
- Depth Anything V2 Small（CoreML 版、Apple 変換）は Apache-2.0 です。
- M PLUS 1 フォントは SIL Open Font License です。
