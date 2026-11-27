# Unity 版からの移行メモ

Unity 版の最終コミットは `6c18e9a`（master）です。ソースはそのコミットから参照できます。

```bash
git show 6c18e9a:Assets/Scripts/ARCesiumCoordinator.cs
```

## 1. なぜ Unity をやめたか

| 観点 | Unity 版 | ネイティブ版 |
|---|---|---|
| ランタイム | Unity + URP + Cesium Native + Firebase C++ SDK + ARCore Extensions | ARKit + RealityKit + ARCore iOS SDK 1.57 + Firebase iOS SDK 12 + CoreML |
| 深度用 3D モデル | Cesium ion 経由の PLATEAU 3D Tiles（Cesium ion の規約でロゴ表示が必須） | ARCore **Streetscape Geometry**（ARCore が位置合わせを維持し続ける）と単眼深度推定（CoreML） |
| 位置合わせ | 起動直後に 1 回だけ合わせて固定する | ARCore が VPS で常に補正する。アプリ側で固定する処理はない |
| エージェントでの開発 | シーンが YAML で、バッチビルドにはライセンスが必要 | テキストの Swift と XcodeGen。`xcodebuild` と `swift test` で CLI から完結する |

## 2. Unity 版で見つかった不具合（コード読解によるもの）

行番号は `6c18e9a` 時点のものです。

### 落ちる・重い

1. **終わったコメントを毎フレーム作り直していた**（`CommentStreamManager.cs:114` と `:405`）
   - 表示が終わると `processedCommentIds` から ID を消していました。一方 `lastDisplayTime` は残るので、次のフレームで再び「未処理」と判定されます。
   - その結果、計測用と表示用の TextMeshPro オブジェクトが毎フレーム生成・破棄されていました。対象は、一度表示されてから再ヒットしていない**すべてのコメント**です。
   - 実行時間が延びるほど負荷と GC が増えます。
2. **Cesium タイルセットが 2 つあり、キャッシュはそれぞれ 512 MB**（`SampleScene.unity`）
   - どちらも `createPhysicsMeshes: 1` で、全タイルの MeshCollider をメインスレッドで生成していました。
   - 片方は `ionAssetID: 0`（無効）で、読み込みエラーを出し続けていました。
   - iOS のメモリ上限（jetsam）で強制終了される最有力候補です。
3. **地形の高さを 2 秒ごとに `SampleHeightMostDetailed` していた**（`ARCesiumCoordinator.cs:90`）
   - `worldTerrainTileset` が未設定なので、最初に見つかった子タイルセット（上記の無効なもの、または PLATEAU）に問い合わせていました。
   - タイムアウトしても元のタスクは走り続けます。
4. **ログと UI 文字列を毎フレーム生成していた**
   - `showDebugLog` が既定で true になっているコンポーネントが多くありました。
   - `SpatialDataProvider.cs:110` は EarthState が無効な間、毎フレーム警告を出していました。
   - `CommentListUI.cs:61` と `SpatialDebugUI.cs:84` は、毎フレーム文字列を組み立てて TMP メッシュを作り直していました。
5. **未使用だが危険なコンポーネントが残っていた**
   - `CesiumDistanceCuller.cs:79` は 0.5 秒ごとに `maximumScreenSpaceError` を設定していました。このセッターはタイルセット全体を作り直します（`RecreateTileset()`）。
   - `CesiumTransparencyController.cs:76` は `renderer.materials` でタイルごとにマテリアルを複製し、破棄していませんでした（リーク）。
6. **AR のカメラ設定が重い**
   - HDR、シャドウ、MSAA が有効でした。
   - far clip が 20000 m でした。

### 機能の不具合

7. **「ホ」（手動補正）ボタンが動いていなかった**
   - `ManualAdjustButton.cs:134` は `ARSessionStateMonitor` を呼びますが、このコンポーネントは**シーンに配置されていませんでした**。
   - そのため、スリープ復帰時の再同期も一度も実行されていません。
8. **3D モデルのドリフト**
   - `ARCesiumCoordinator.cs:242` で `hasSetOrigin` を立てた後は、一切更新していませんでした。
   - 位置合わせの条件は水平精度 ≤ 10 m だけで、**方位精度を見ていません**（`SpatialDataProvider.cs:126`）。
   - 最初の一回で数度ずれていると、50 m 先では数 m ずれます。そこに VIO の累積誤差が加わります。
9. **EarthTrackingState を確認していなかった**
   - EarthState が Enabled でもトラッキングが外れていると、`CameraGeospatialPose` は無効値になります。その値をそのまま使っていました。
10. **仰角の符号が混在していた**
    - 投稿時の `pitch` は Unity の `eulerAngles.x` で、正が下向きです（`SpatialDataProvider.cs:305`）。
    - HIT 判定は正を上向きとして計算していました（`CommentHitDetector3D.cs:172`）。
    - 例：足元を指したコメントが空中に投射されます。同じ地点同士なら打ち消し合って当たるので、気付きにくい不具合です。
11. **Geohash 検索が中心セル 1 つだけだった**
    - `FirebaseManager.cs:136` で中心セルしか検索せず、`Geohash.GetNeighbors` は空実装でした（`Geohash.cs:112`）。
    - セルの境界付近では隣のセルのコメントが取れません。
    - `GetTotalCommentsCountAsync`（`FirebaseManager.cs:293`）はコレクション全件をダウンロードする実装でした（未使用）。
12. **投射距離を 60 m で切り捨てていた**
    - `CommentInputManager.cs:246` と `:250` で 60 m 上限にしていましたが、視認距離は 100 m でした。この食い違いは `CommentDistanceHandling.md` でも指摘されています。
13. **再ヒットのログが常に 0 秒**（`CommentLoader.cs:327`）
    - 時刻を更新してから経過時間を計算していたためです（軽微）。

## 3. ネイティブ版での対応

| # | 対応 |
|---|---|
| 1 | `StreamLayoutEngine` は同じキーを二度配置しない（回帰テストあり）。表示は Core Animation に任せ、Swift の毎フレーム処理はない |
| 2, 3, 5, 6 | Cesium と Unity を使わない。RealityKit の重い描画オプションはすべて切っている |
| 4 | デバッグ表示は `PerformancePolicy` の間隔（既定 0.25 s）で更新する。ログは `os.Logger` の debug レベル |
| 7 | `ARSessionController.relocalize()`（`.resetTracking`）。scenePhase で一時停止・再開する |
| 8 | Streetscape Geometry は ARCore の追跡座標系にあり、VPS の補正に追従する。測位状態は `LocalizationGate`（水平 10/20 m・方位 15/25° のヒステリシス）で判定する |
| 9 | `earth.trackingState == .tracking` のときだけ pose を使う |
| 10 | 新しい `elevation` フィールド（正 = 上）を使う。旧データは `elevation = -pitch` に変換する。`pitch` も旧互換で書き込み続ける |
| 11 | `Geohash.queryBounds`（中心＋8 近傍）に対してスナップショットリスナーを張る。範囲が変わったときだけ張り直す |
| 12 | 上限は 150 m に統一し（`CommentSchema.maxProjectionDistance`）、HIT の視認距離は 120 m |

## 4. Firestore データ互換性

- 旧ドキュメント（schemaVersion なし）はそのまま読めます（`CommentSchema.decode`）。
- 新しいドキュメントには `elevation`、`depthSource`、`schemaVersion: 2` が増えます。旧フィールドも書き込むので、旧形式の読み手でも読めます。
- `firebase/firestore.rules` には型・範囲の検証と、匿名認証の必須化が入っています。
  - デプロイすると Unity 版クライアント（未認証で書き込む）は投稿できなくなります。
  - デプロイする前に、Firebase Auth で Anonymous プロバイダを有効にしてください。

## 5. リポジトリに残っていた鍵

Unity 版では次の鍵がコミットされていました。

- ARCore API キー：`ProjectSettings/ARCoreExtensionsProjectSettings.json`
- Firebase iOS 設定：`Assets/StreamingAssets/google-services-desktop.json`
- Cesium ion トークン：`Assets/CesiumSettings/Resources/CesiumIonServers/ion.cesium.com.asset`

ネイティブ版では鍵を git の管理外に置きます（`ios/Config/Secrets.xcconfig`、`GoogleService-Info.plist`）。`scripts/import_legacy_keys.sh` は、旧コミットから ARCore と Firebase の値を取り出してローカルにこれらのファイルを作ります。

その上で、次の対応を推奨します。

- **Cesium ion トークンを revoke する**。もう使いません。
- **ARCore キーに iOS バンドル ID の制限を付ける**。Google Cloud Console で `net.uebit.arateno.demotape` に限定します。
