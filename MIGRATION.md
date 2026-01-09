# PLATEAU AR with Cesium for Unity - 実装ガイド

---

## 🎯 プロジェクト概要

ARCore Geospatial API と Cesium for Unity を使用して、PLATEAU 3D都市モデルを現実世界にAR表示するアプリを開発する。

### アーキテクチャ決定

**✅ 採用構成: Cesium最小構成（PLATEAU SDK-AR-Extensions不使用）**

理由:
- シンプル（パッケージ最小限）
- 仕組みが理解しやすい
- 自由度が高い
- メンテナンスが楽

**位置合わせロジック:**
```
ARCore Geospatial API（GPS位置取得）
  ↓
CesiumGeoreference に直接設定
  ↓
自動的にPLATEAU 3Dモデルが現実世界に配置される
```

**⚠️ 将来的な変更の可能性:**
- ジオイド高補正が必要になったら PLATEAU SDK-AR-Extensions を検討
- 複雑なUI/デバッグ機能が必要になったら追加パッケージ導入

---

## 📋 前提条件

- **macOS**: Monterey 12.0以降（iOS開発に必要）
- **Xcode**: 14.0以降
- **iOS実機**: iPhone 12以降（ARCore Geospatial対応）
- **Google Cloud Platform アカウント**: ARCore API キー取得用
- **Cesium Ion アカウント**: 3D Tilesストリーミング用（無料プラン可）

---

## 🚀 セットアップ手順

### Phase 1: Unity エディターのインストール

#### ステップ1: Unity Hub インストール

1. **Unity Hub ダウンロード**
   ```
   https://unity.com/download
   ```

2. **Unity Hub インストール**
   - ダウンロードした `.dmg` ファイルを開く
   - Unity Hub.app を Applications フォルダにドラッグ

#### ステップ2: Unity 2022.3.62f3 インストール

1. **Unity Hub を起動**

2. **左メニュー "Installs" をクリック**

3. **"Install Editor" ボタンをクリック**

4. **"Archive" タブを選択**

5. **Unity 2022.3.62f3 を検索してダウンロード**
   - または直接ダウンロード: https://unity.com/releases/editor/archive

6. **モジュール選択**
   - ✅ **iOS Build Support** （必須）
   - ✅ **Android Build Support** （オプション）
   - ✅ **Mac Build Support (IL2CPP)** （推奨）
   - ✅ **Visual Studio Code** または **Visual Studio for Mac**

7. **インストール実行**（約10-20GB、時間がかかります）

---

### Phase 2: 新規プロジェクト作成

#### ステップ1: プロジェクト作成

1. **Unity Hub > Projects > New project**

2. **テンプレート選択**
   - **3D (URP)** を選択
   - Universal Render Pipeline を使用（Cesium推奨）

3. **プロジェクト設定**
   - Project name: `demotape` （任意）
   - Location: `/Users/<username>/xenostring/demotape`

4. **Create project**

#### ステップ2: Unity プロジェクト初期設定

1. **Build Settings 変更**
   ```
   File > Build Settings
   Platform: iOS を選択
   Switch Platform をクリック
   ```

2. **Player Settings 設定**
   ```
   Edit > Project Settings > Player > iOS

   Company Name: 任意
   Product Name: DEMOTAPE

   ▼ Other Settings:
   - Bundle Identifier: com.<yourname>.demotape
   - Minimum iOS Version: 14.0
   - Target SDK: Device SDK
   - Camera Usage Description: "AR機能を使用します"
   - Location Usage Description: "位置情報をARに使用します"
   - Architecture: ARM64

   ▼ Graphics:
   - Color Space: Linear
   ```

3. **カメラ設定（重要）**
   ```
   Main Camera を選択

   Inspector > Camera:
   - Near clipping plane: 1
   - Far clipping plane: 100000（Cesium 3D Tilesの切り取り防止）
   ```

---

### Phase 3: 最小iOSビルドテスト

#### ステップ1: 初回ビルド

1. **File > Build Settings**

2. **"Build" をクリック**

3. **保存先: `Builds/iOS`**

4. **Replace を選択**（2回目以降）

#### ステップ2: Xcodeで実機デプロイ

1. **Xcodeで `Builds/iOS/Unity-iPhone.xcodeproj` を開く**

2. **Signing & Capabilities を設定**
   - "Automatically manage signing" を有効化
   - Team を選択

3. **デバイスをUSB接続**

4. **Cmd+R で実行**

5. **iPhone側で開発者を信頼**
   - 設定 > 一般 > VPN とデバイス管理 > 開発者を信頼

#### ステップ3: 動作確認

- Unity空（スカイボックス）が表示されればOK ✅

---

### Phase 4: ARパッケージインストール

#### 重要：インストール順序

**必ず以下の順序でインストール:**

```
1. XR Plugin Management (4.5.0)
2. AR Foundation (5.2.0)
3. ARCore XR Plugin (5.2.0)
4. ARKit XR Plugin (5.2.0)
5. ARCore Extensions (Git URL - latest)
6. Cesium for Unity (Scoped Registry - v1.21.0)
```

#### ステップ1: Package Manager から基本パッケージをインストール

1. **Package Manager を開く**
   ```
   Window > Package Manager
   ```

2. **左上のドロップダウンで "Unity Registry" を選択**

3. **以下のパッケージを順番にインストール**

   **a. XR Plugin Management (4.5.0)**
   ```
   検索: "XR Plugin Management"
   バージョン: 4.5.0
   Install をクリック
   ```

   **b. AR Foundation (5.2.0)**
   ```
   検索: "AR Foundation"
   バージョン: 5.2.0
   Install をクリック
   ```

   **c. ARCore XR Plugin (5.2.0)**
   ```
   検索: "ARCore XR Plugin"
   バージョン: 5.2.0
   Install をクリック
   ```

   **d. ARKit XR Plugin (5.2.0)**
   ```
   検索: "ARKit XR Plugin"
   バージョン: 5.2.0
   Install をクリック
   ```

#### ステップ2: XR Plug-in Management 設定

1. **Project Settings を開く**
   ```
   Edit > Project Settings > XR Plug-in Management
   ```

2. **iOS タブを選択**

3. **以下を有効化**
   - ✅ **ARKit**
   - ✅ **ARCore Extensions** （後でインストール後に有効化）

---

### Phase 5: ARCore Extensions インストール（Git）

#### ステップ1: Git URL でインストール

1. **Package Manager を開く**
   ```
   Window > Package Manager
   ```

2. **左上の "+" ボタンをクリック**

3. **"Add package from git URL..." を選択**

4. **以下のURLを入力**
   ```
   https://github.com/google-ar/arcore-unity-extensions.git
   ```

5. **Add をクリック**

6. **インストール完了を待つ（数分）**

#### ステップ2: XR Plug-in Management で有効化

1. **Edit > Project Settings > XR Plug-in Management > iOS**

2. **✅ ARCore Extensions** をチェック

---

### Phase 6: Cesium for Unity インストール

#### ステップ1: Scoped Registry 追加

1. **Project Settings を開く**
   ```
   Edit > Project Settings > Package Manager
   ```

2. **Scoped Registries セクションで "+" をクリック**

3. **以下を入力**
   ```
   Name: Cesium
   URL: https://unity.pkg.cesium.com
   Scope(s): com.cesium.unity
   ```

4. **Save をクリック**

5. **Unity を再起動**（推奨）

#### ステップ2: Package Manager からインストール

1. **Package Manager を開く**
   ```
   Window > Package Manager
   ```

2. **左上のドロップダウンで "My Registries" を選択**

3. **"Cesium for Unity" を検索**

4. **バージョン 1.21.0 を選択**

5. **Install をクリック**

6. **依存パッケージが自動インストールされる**
   - com.unity.mathematics
   - com.unity.shadergraph (URP)
   - com.unity.inputsystem

#### ステップ3: Cesium Ion に接続

1. **Cesiumウィンドウを開く**
   ```
   Window > Cesium > Cesium
   ```

2. **"Connect to Cesium ion" ボタンをクリック**

3. **ブラウザが開く**
   - Cesium Ion アカウントを作成: https://cesium.com/ion/signup
   - 無料プラン（Community）でOK

4. **"Authorize" でアクセスを承認**

5. **Unity に戻り、"Create a new token" をクリック**

6. **接続完了** ✅

---

### Phase 7: Google Cloud Platform 設定

#### ステップ1: Google Cloud プロジェクト作成

1. **Google Cloud Console にアクセス**
   ```
   https://console.cloud.google.com/
   ```

2. **新しいプロジェクトを作成**
   - プロジェクト名: `demotape-ar` （任意）

#### ステップ2: ARCore API を有効化

1. **APIs & Services > Library**

2. **検索: "ARCore API"**

3. **"Enable" をクリック**

#### ステップ3: API キーを作成

1. **APIs & Services > Credentials**

2. **"Create Credentials" > "API Key"**

3. **キーをコピー**（後で使用）

#### ステップ4: iOS API キーの制限設定（重要）

1. **作成したAPI Keyをクリック**

2. **"Application restrictions"**
   - "iOS apps" を選択

3. **"Add an item"**
   - Bundle ID: `com.<yourname>.demotape` を入力

4. **"API restrictions"**
   - "Restrict key" を選択
   - "ARCore API" にチェック

5. **Save**

#### ステップ5: Unity に API Key を設定

1. **Unity Editor で Assets フォルダを右クリック**

2. **Create > XR > ARCore Extensions Config**

3. **Inspector で設定**
   ```
   - iOS Support Enabled: ✅
   - iOS API Key: [コピーしたAPIキーを貼り付け]
   - Geospatial: Enabled
   ```

4. **Edit > Project Settings > XR Plug-in Management > ARCore Extensions**

5. **"ARCore Extensions Config" に作成したConfigを設定**

---

### Phase 8: PLATEAUデータの準備

#### オプションA: G空間情報センターからダウンロード

1. **G空間情報センターにアクセス**
   ```
   https://www.geospatial.jp/ckan/dataset/plateau
   ```

2. **対象都市のPLATEAUデータを検索**

3. **CityGML形式をダウンロード**

#### オプションB: PLATEAU VIEW からダウンロード

1. **PLATEAU VIEW にアクセス**
   ```
   https://plateauview.mlit.go.jp/
   ```

2. **対象エリアを選択**

3. **3D Tiles形式でダウンロード**（もし利用可能なら）

#### ステップ2: CityGML を 3D Tiles に変換

**必要なツール: PLATEAU-GIS-Converter**

1. **GitHubからダウンロード**
   ```
   https://github.com/Project-PLATEAU/PLATEAU-GIS-Converter
   ```

2. **変換実行**
   ```bash
   plateau-gis-converter convert \
     --input ./citygml/downloaded_data.gml \
     --output ./3dtiles/ \
     --format 3dtiles
   ```

#### ステップ3: Cesium Ion にアップロード

1. **Cesium Ion にログイン**
   ```
   https://cesium.com/ion/
   ```

2. **"Add Data" をクリック**

3. **変換後の 3D Tiles フォルダを ZIP 圧縮**

4. **ZIPファイルをドラッグ&ドロップでアップロード**

5. **アップロード完了を待つ（数分～数十分）**

6. **Asset ID をコピー**（例：123456）

---

### Phase 9: ARシーン作成

#### ステップ1: 新規シーンを作成

1. **File > New Scene**

2. **Save As: `Assets/Scenes/ARScene.unity`**

#### ステップ2: AR Session Origin を追加

1. **Hierarchy で右クリック**

2. **XR > AR Session**

3. **XR > AR Session Origin**

4. **AR Session Origin の子オブジェクト "AR Camera" を確認**

5. **Main Camera を削除**（AR Camera と競合するため）

#### ステップ3: CesiumGeoreference を追加

1. **Cesiumウィンドウを開く**
   ```
   Window > Cesium > Cesium
   ```

2. **"Add Cesium Georeference to Scene" をクリック**

3. **Hierarchy に "CesiumGeoreference" が追加される**

#### ステップ4: Cesium3DTileset を追加

1. **Hierarchy で CesiumGeoreference を右クリック**

2. **Cesium > Cesium 3D Tileset**

3. **Inspector で設定**
   ```
   - Tileset Source: From Cesium Ion
   - Cesium Ion Asset ID: [先ほどコピーしたAsset ID]
   - Cesium Ion Access Token: [自動設定済み]
   ```

#### ステップ5: 初期位置を設定

1. **CesiumGeoreference を選択**

2. **Inspector で対象エリアの座標を設定**
   ```
   例：東京駅周辺
   - Latitude: 35.681236
   - Longitude: 139.767125
   - Height: 0
   ```

---

### Phase 10: 位置合わせスクリプト実装

#### ステップ1: SimpleCesiumAR.cs を作成

1. **Assets/Scripts フォルダを作成**

2. **右クリック > Create > C# Script**

3. **名前: `SimpleCesiumAR`**

4. **以下のコードを記述**

```csharp
using UnityEngine;
using Google.XR.ARCoreExtensions;
using CesiumForUnity;

public class SimpleCesiumAR : MonoBehaviour
{
    [Header("AR Components")]
    public AREarthManager earthManager;

    [Header("Cesium Components")]
    public CesiumGeoreference cesiumGeoreference;

    [Header("Settings")]
    [Tooltip("最小精度（メートル）。この値以下で位置合わせを開始")]
    public float minAccuracy = 10f;

    [Header("Debug")]
    public bool showDebugLog = true;

    private bool isAligned = false;

    void Update()
    {
        // ARCore Geospatial APIの状態確認
        if (earthManager.EarthState != EarthState.Enabled)
        {
            if (showDebugLog)
            {
                Debug.LogWarning($"Earth State: {earthManager.EarthState}");
            }
            return;
        }

        // 現在の位置情報を取得
        GeospatialPose pose = earthManager.CameraGeospatialPose;

        // 精度チェック
        if (pose.GeospatialAccuracy > minAccuracy)
        {
            if (showDebugLog)
            {
                Debug.Log($"Waiting for better accuracy: {pose.GeospatialAccuracy:F2}m");
            }
            return;
        }

        // Cesiumに位置を設定
        cesiumGeoreference.latitude = pose.Latitude;
        cesiumGeoreference.longitude = pose.Longitude;
        cesiumGeoreference.height = pose.Altitude;

        if (!isAligned)
        {
            isAligned = true;
            Debug.Log($"<color=green>✅ AR位置合わせ完了!</color>");
            Debug.Log($"位置: ({pose.Latitude:F6}, {pose.Longitude:F6}, {pose.Altitude:F2}m)");
            Debug.Log($"精度: {pose.GeospatialAccuracy:F2}m");
        }
    }
}
```

#### ステップ2: スクリプトをアタッチ

1. **Hierarchy で AR Session Origin を選択**

2. **Inspector で "Add Component"**

3. **"SimpleCesiumAR" を検索して追加**

4. **参照を設定**
   - **Earth Manager**: Hierarchy > AR Session から AREarthManager コンポーネントをドラッグ
   - **Cesium Georeference**: Hierarchy > CesiumGeoreference をドラッグ

---

### Phase 11: AREarthManager の追加

#### ステップ1: AR Session に AREarthManager を追加

1. **Hierarchy で AR Session を選択**

2. **Inspector で "Add Component"**

3. **"AREarthManager" を検索して追加**

---

### Phase 12: ビルド設定の調整

#### ステップ1: Player Settings 追加設定

1. **Edit > Project Settings > Player > iOS**

2. **Other Settings を確認**
   ```
   - Target minimum iOS Version: 14.0
   - Architecture: ARM64
   - Camera Usage Description: "AR機能を使用します"
   - Location Usage Description: "位置情報をARに使用します"
   - Location When In Use Usage Description: "位置情報をARに使用します"
   ```

#### ステップ2: XR Plug-in Management の最終確認

1. **Edit > Project Settings > XR Plug-in Management**

2. **iOS タブ**
   - ✅ ARKit
   - ✅ ARCore Extensions

3. **ARCore Extensions 設定**
   - "iOS Support Enabled" が ✅
   - "Geospatial" が "Enabled"

---

### Phase 13: ビルドと実機テスト

#### ステップ1: Unity からビルド

1. **File > Build Settings**

2. **Scenes In Build に ARScene が追加されているか確認**
   - なければ "Add Open Scenes" をクリック

3. **"Build" をクリック**

4. **保存先: `Builds/iOS`**

5. **"Replace" を選択**

#### ステップ2: Xcode で実機デプロイ

1. **Xcodeで `Builds/iOS/Unity-iPhone.xcodeproj` を開く**

2. **Signing & Capabilities を確認**

3. **デバイスをUSB接続**

4. **Cmd+R で実行**

#### ステップ3: 屋外でテスト

**⚠️ 重要: ARCore Geospatial API は屋外でのみ動作**

1. **屋外に移動**（建物の外、空が見える場所）

2. **アプリを起動**

3. **デバイスをゆっくり動かす**（Visual Positioning Service の初期化）

4. **数秒～数十秒待つ**

5. **Console ログを確認**
   ```
   Waiting for better accuracy: 25.00m
   Waiting for better accuracy: 15.00m
   Waiting for better accuracy: 8.50m
   ✅ AR位置合わせ完了!
   位置: (35.681236, 139.767125, 15.20m)
   精度: 5.30m
   ```

6. **PLATEAU 3Dモデルが現実世界に重なって表示される** ✅

---

## 🔧 トラブルシューティング

### エラー1: "Earth State: EarthTrackingState.ErrorInternal"

**原因:** ARCore API キーが設定されていない、または無効

**解決策:**
1. Google Cloud Console で ARCore API が有効化されているか確認
2. API Key の制限設定を確認（Bundle IDが正しいか）
3. Unity の ARCore Extensions Config に API Key が設定されているか確認

---

### エラー2: "Waiting for better accuracy" が永遠に続く

**原因:**
- 屋内でテストしている
- 空が見えない場所
- GPS信号が弱い

**解決策:**
1. 屋外の開けた場所に移動
2. 空が見える場所でテスト
3. デバイスをゆっくり動かしてVPSを初期化

---

### エラー3: 3D Tilesが表示されない

**原因:**
- Cesium Ion Asset ID が間違っている
- カメラの Far Clipping Plane が小さすぎる
- 初期位置が遠すぎる

**解決策:**
1. Cesium Ion で Asset ID を確認
2. AR Camera の Far Clipping Plane を 100000 に設定
3. CesiumGeoreference の初期位置を対象エリアに設定

---

### エラー4: "Unexpected duplicate tasks" (Xcode)

**原因:** Xcode の DerivedData キャッシュが壊れている

**解決策:**
```bash
# ターミナルで実行
rm -rf ~/Library/Developer/Xcode/DerivedData/Unity-iPhone-*

# Unity から完全再ビルド
File > Build Settings > Build > Replace
```

---

### エラー5: Unity 2022.3 の Build and Run が不安定

**原因:** Unity 2022.3 と Xcode の統合問題（既知のバグ）

**解決策:**
- **Build and Run は使わない**
- **Build のみ実行** → Xcodeで Cmd+R

---

## 📊 パッケージ依存関係

### 最終的な manifest.json

```json
{
  "dependencies": {
    "com.cesium.unity": "1.21.0",
    "com.google.ar.core.arfoundation.extensions": "https://github.com/google-ar/arcore-unity-extensions.git",
    "com.unity.inputsystem": "1.14.0",
    "com.unity.mathematics": "1.2.0",
    "com.unity.render-pipelines.universal": "14.0.12",
    "com.unity.shadergraph": "14.0.12",
    "com.unity.xr.arcore": "5.2.0",
    "com.unity.xr.arfoundation": "5.2.0",
    "com.unity.xr.arkit": "5.2.0",
    "com.unity.xr.management": "4.5.0"
  },
  "scopedRegistries": [
    {
      "name": "Cesium",
      "url": "https://unity.pkg.cesium.com",
      "scopes": [
        "com.cesium.unity"
      ]
    }
  ]
}
```

---

## 🎯 現在の進捗状況

### ✅ 完了済み
- [x] Unity 2022.3.62f3 インストール
- [x] 新規プロジェクト作成（URP）
- [x] Build Settings で iOS に変更
- [x] Player Settings 基本設定
- [x] 最小構成で iOS ビルド
- [x] Xcode で実機デプロイ
- [x] 実機動作確認（Unity空表示）

### 🔄 次のタスク
- [ ] XR Management インストール
- [ ] AR Foundation インストール
- [ ] ARCore/ARKit XR Plugin インストール
- [ ] ARCore Extensions インストール
- [ ] Cesium for Unity インストール
- [ ] Cesium Ion アカウント作成・接続
- [ ] Google Cloud API Key 取得・設定
- [ ] PLATEAUデータ取得・Cesium Ion アップロード
- [ ] ARシーン作成（CesiumGeoreference + AR Session）
- [ ] SimpleCesiumAR スクリプト実装
- [ ] AR実機テスト（屋外）

---

## 📝 重要な設計決定

### Cesium最小構成を選んだ理由

**採用構成:**
```
ARCore Extensions + Cesium for Unity のみ
```

**不採用:**
```
PLATEAU SDK + PLATEAU SDK-Toolkits + PLATEAU SDK-AR-Extensions
```

**理由:**
1. **シンプル**: 依存パッケージが最小限
2. **理解しやすい**: 位置合わせロジックがたった数行
3. **自由度**: 完全にカスタマイズ可能
4. **メンテナンス**: パッケージが少ないほど保守が楽

**将来的な拡張:**
- ジオイド高補正が必要 → GsiGeoidHeightProvider 実装 or PLATEAU SDK-AR-Extensions 追加
- 複雑なUI → 独自実装 or AR-Extensions のサンプル参考

---

## 🔗 参考リンク

### Cesium
- [Cesium for Unity 公式サイト](https://cesium.com/platform/cesium-for-unity/)
- [Cesium for Unity GitHub](https://github.com/CesiumGS/cesium-unity)
- [Cesium for Unity ドキュメント](https://cesium.com/learn/unity/)
- [Cesium Ion](https://cesium.com/ion/)

### ARCore
- [ARCore Geospatial API](https://developers.google.com/ar/develop/geospatial)
- [ARCore Extensions for Unity](https://github.com/google-ar/arcore-unity-extensions)

### PLATEAU
- [PLATEAU 公式サイト](https://www.mlit.go.jp/plateau/)
- [PLATEAU オープンデータ](https://www.mlit.go.jp/plateau/open-data/)
- [G空間情報センター](https://www.geospatial.jp/ckan/dataset/plateau)
- [PLATEAU VIEW](https://plateauview.mlit.go.jp/)
- [PLATEAU-GIS-Converter](https://github.com/Project-PLATEAU/PLATEAU-GIS-Converter)

### Unity
- [Unity 2022 LTS ダウンロード](https://unity.com/releases/editor/archive)
- [AR Foundation ドキュメント](https://docs.unity3d.com/Packages/com.unity.xr.arfoundation@5.2/manual/index.html)

---

## 💡 座標系の理解

### 3つの座標系

1. **ARCore Geospatial API (WGS84測地座標系)**
   - 緯度（Latitude）: 度
   - 経度（Longitude）: 度
   - 高度（Altitude）: メートル（楕円体高）

2. **Cesium for Unity (WGS84 + ECEF)**
   - WGS84座標系をグローバル基準に使用
   - 内部的にECEF座標系（地球中心の3D座標）で計算
   - Unity空間に自動変換

3. **Unity AR空間 (ローカル座標系)**
   - メートル単位
   - 左手座標系
   - ARカメラが原点（デバイスの初期位置）

### 位置合わせの仕組み

```
ARCore Geospatial API
  ↓ GPS座標取得
(35.681236, 139.767125, 15.2m)
  ↓
CesiumGeoreference に設定
  ↓ Cesiumが自動変換
Unity空間の原点に配置
  ↓
AR Camera と PLATEAU 3Dモデルが同じ座標系に
  ↓
✅ 現実世界とモデルが一致
```

**重要:** `CesiumGeoreference` がすべての座標変換を自動的に処理してくれる。

---

## 🎓 学習メモ

### Unity 2022.3 と Unity 6 の違い

| 機能 | Unity 2022.3 LTS | Unity 6 |
|------|-----------------|---------|
| **Build and Run** | 不安定（Xcode統合問題） | 安定 |
| **PLATEAU SDK** | v4.1.0-beta 対応 ✅ | 未対応 |
| **Cesium for Unity** | v1.21.0 対応 ✅ | v1.21.0 対応 ✅ |
| **推奨ワークフロー** | Build のみ → Xcode Cmd+R | Build and Run OK |

**結論:** PLATEAU SDK v4.1.0-beta が Unity 2022.3 専用のため、Unity 2022.3 LTS を使用。

---

### Unity Remote 5 での高速テスト

**Unity Remote 5 = ビルド不要のリアルタイムテスト**

1. App Store で "Unity Remote 5" をダウンロード（無料）
2. Unity Editor > Edit > Project Settings > Editor
3. Device: "Any iOS Device"
4. デバイスをUSB接続
5. Unity Editor で Play ボタン
6. iPhone画面にリアルタイム表示

**制限:**
- パフォーマンスは正確でない
- ARCore Geospatial API は動作しない（GPS使用のため）
- 最終確認は必ず実機ビルドで行う

**用途:** UI調整、シーン確認など

---

### Cesium Ion の料金プラン（2026年1月時点）

| プラン | 月額 | ストレージ | 転送量 | 用途 |
|--------|------|-----------|--------|------|
| **Community** | $0 | 5 GB | 15 GB | 個人・プロトタイプ |
| **Commercial Individual** | $149 | 50 GB | 150 GB | 小規模商用 |
| **Commercial Team** | $524 | 50 GB | 150 GB | チーム開発 |
| **Premium Individual** | $499 | 250 GB | 500 GB | 中規模商用 |
| **Premium Team** | $874 | 250 GB | 500 GB | 大規模開発 |
| **Custom** | 要相談 | カスタム | カスタム | エンタープライズ |

**推奨:** まずは無料プランで開発 → 本番リリース時に Commercial に移行

---

## ✅ チェックリスト（最終確認用）

### Unity環境
- [ ] Unity 2022.3.62f3 インストール済み
- [ ] iOS Build Support インストール済み
- [ ] プロジェクトは URP テンプレート
- [ ] Build Settings が iOS に切り替え済み

### パッケージ
- [ ] XR Management 4.5.0
- [ ] AR Foundation 5.2.0
- [ ] ARCore XR Plugin 5.2.0
- [ ] ARKit XR Plugin 5.2.0
- [ ] ARCore Extensions (Git)
- [ ] Cesium for Unity 1.21.0

### 設定
- [ ] Player Settings で Bundle ID 設定
- [ ] Camera/Location Usage Description 設定
- [ ] AR Camera の Far Clipping Plane = 100000
- [ ] XR Plug-in Management で ARKit 有効化
- [ ] XR Plug-in Management で ARCore Extensions 有効化
- [ ] ARCore Extensions Config で iOS Support 有効化
- [ ] ARCore Extensions Config で Geospatial 有効化

### Google Cloud
- [ ] Google Cloud プロジェクト作成
- [ ] ARCore API 有効化
- [ ] API Key 作成
- [ ] API Key に iOS Bundle ID 制限設定
- [ ] Unity に API Key 設定

### Cesium
- [ ] Cesium Ion アカウント作成
- [ ] Unity で Cesium Ion 接続
- [ ] PLATEAUデータダウンロード
- [ ] 3D Tiles 変換（必要なら）
- [ ] Cesium Ion にアップロード
- [ ] Asset ID 取得

### シーン
- [ ] AR Session 追加
- [ ] AR Session Origin 追加
- [ ] AREarthManager 追加（AR Session に）
- [ ] CesiumGeoreference 追加
- [ ] Cesium3DTileset 追加（CesiumGeoreference の子）
- [ ] SimpleCesiumAR スクリプト作成・アタッチ
- [ ] 参照設定（EarthManager, CesiumGeoreference）

### ビルド
- [ ] Xcode Signing 設定
- [ ] デバイスで開発者を信頼
- [ ] 屋外でテスト

---

## 🚀 次のアクション

**現在地: Phase 4 の手前**

**次にやること:**
1. Unity Editor を開く
2. Window > Package Manager
3. XR Plugin Management (4.5.0) をインストール

**その後の流れ:**
```
XR Management インストール
  ↓
AR Foundation インストール
  ↓
ARCore/ARKit Plugins インストール
  ↓
ARCore Extensions インストール
  ↓
Cesium for Unity インストール
  ↓
（以下、Phase 7～13）
```

準備はいいですか？ 🎯
