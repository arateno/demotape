# 📍 位置情報データフロー完全解説

このドキュメントは、demotapeアプリケーションにおける位置情報の取得、管理、変換、および統合について詳細に説明します。

---

## 目次

1. [データソースと取得方法](#1-データソースと取得方法)
2. [高度の種類と違い](#2-高度の種類と違い)
3. [データ管理の流れ](#3-データ管理の流れ)
4. [Cesium座標系との統合](#4-cesium座標系との統合)
5. [高度補正メカニズム](#5-高度補正メカニズム)
6. [コメント投稿時のデータフロー](#6-コメント投稿時のデータフロー)
7. [座標系の違い](#7-座標系の違い)
8. [同じもの・違うもの一覧表](#8-同じもの違うもの一覧表)
9. [重要なポイントまとめ](#9-重要なポイントまとめ)

---

## 1. データソースと取得方法

### 🛰️ Geospatial API（ARCore Extensions）

**取得場所**: `SpatialDataProvider.cs` 110行目

```csharp
GeospatialPose pose = earthManager.CameraGeospatialPose;
```

#### GeospatialPoseとは

- ARCore Geospatial APIが提供する**GPSより高精度な位置情報**
- GPS + VPS（Visual Positioning Service）の融合
- GoogleのStreet Viewデータを使って視覚的に位置を補正

#### 取得される生データ

| フィールド | 型 | 説明 |
|-----------|-----|------|
| `pose.Latitude` | double | 緯度 |
| `pose.Longitude` | double | 経度 |
| `pose.Altitude` | double | **楕円体高**（WGS84楕円体基準） |
| `pose.EunRotation.eulerAngles.y` | float | 方位角（真北基準0-360度） |
| `pose.HorizontalAccuracy` | double | 水平精度 |
| `pose.VerticalAccuracy` | double | 垂直精度 |
| `pose.OrientationYawAccuracy` | double | 方位精度 |

> **重要**: これは**GPS単体ではありません**。Geospatial APIが既に補正済みです！

---

## 2. 高度の種類と違い

### 🌍 A. 楕円体高（Ellipsoidal Height）

**定義**: WGS84楕円体（地球を回転楕円体でモデル化）からの高さ

**取得元**: `pose.Altitude`

**用途**: GPS衛星が直接計測する高度

**日本での特徴**: 海抜高度より**約40m高い**

**コード**:
```csharp
// SpatialInfo.cs 12行目
public double 高度 { get; }  // 楕円体高（メートル）
```

### 🏔️ B. ジオイド高（Geoid Height / MSL）

**定義**: 平均海面（Mean Sea Level）からの高度

**取得元**: Cesium World Terrainが提供

**用途**: 一般的な「標高」「海抜」

**日本での特徴**: 楕円体高より約40m低い

**変換式**:
```
ジオイド高 ≈ 楕円体高 - ジオイドアンジュレーション（約40m in 日本）
```

### 🏙️ C. Cesium Terrain高度

**定義**: Cesium World Terrainが持つ地形データの高度（MSL基準）

**取得方法**: `ARCesiumCoordinator.cs` 151-207行目

```csharp
CesiumSampleHeightResult result = await tileset.SampleHeightMostDetailed(position);
float terrainHeight = result.longitudeLatitudeHeightPositions[0].z;
```

**保存先**: `ARCesiumCoordinator.cachedTerrainHeight` (48行目)

**公開プロパティ**: `ARCesiumCoordinator.CesiumTerrainHeight` (52行目)

### 📏 D. 地上高（GPS高度 - Terrain高度）

**定義**: GPS高度とCesium Terrain高度の差分

**計算場所**: `ARCesiumCoordinator.cs` 55-71行目

```csharp
public float 地上高
{
    get
    {
        if (spatialDataProvider == null || cachedTerrainHeight < 0f)
        {
            return -1f;
        }
        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;
        return (float)info.高度 - cachedTerrainHeight;
    }
}
```

**計算式**:
```
地上高 = 楕円体高 - Cesium Terrain高度(MSL)
```

**問題**: 基準が異なるため、**初期状態では負の値になることが多い**

例：
- 楕円体高: 100m
- Terrain高度(MSL): 140m（同じ場所）
- 地上高 = 100 - 140 = **-40m**

### 🎯 E. 実測地上高（AR Raycastから計測）

**定義**: 端末から地面までの実測距離（H距離と仰角から計算）

**計算場所**: `SpatialDataProvider.cs` 262-287行目

```csharp
private float CalculateMeasuredGroundHeight(float pitch, float hardwareDistance)
{
    if (pitch >= 45f && hardwareDistance > 0f)
    {
        float angleRad = pitch * Mathf.Deg2Rad;
        float verticalDistance = hardwareDistance * Mathf.Sin(angleRad);
        return verticalDistance;
    }
    return -1f;
}
```

**計算式**:
```
実測地上高 = H距離 × sin(仰角)
```

**条件**: 端末が下向き45度以上 かつ H距離が有効

**保存先**: `SpatialInfo.実測地上高` (25行目)

---

## 3. データ管理の流れ

### 📊 フロー図

```
┌─────────────────────────┐
│  ARCore Geospatial API  │
│  (earthManager)         │
└────────────┬────────────┘
             │ GeospatialPose取得
             ↓
┌─────────────────────────┐
│  SpatialDataProvider    │
│  UpdateSpatialInfo()    │  ← 毎フレーム実行
└────────────┬────────────┘
             │
             ├→ 緯度・経度・楕円体高を取得
             ├→ 方位角・仰角を計算
             ├→ H距離・S距離・実測地上高を計測
             │
             ↓ SpatialInfo構造体を作成
┌─────────────────────────┐
│  currentSpatialInfo     │  ← 現在の空間情報を保持
│  (SpatialInfo構造体)    │
└────────────┬────────────┘
             │
             ├─→ DebugUI（表示）
             ├─→ CommentInputManager（投稿時にSnapshot作成）
             ├─→ CommentLoader（HIT判定）
             └─→ ARCesiumCoordinator（位置同期）
```

### 🔄 SpatialDataProvider.UpdateSpatialInfo()

**実行頻度**: 毎フレーム（Update()内、62-165行目）

**処理内容**:

1. **EarthManager検証** (72-80行目)
2. **EarthState取得** (83-96行目)
3. **Geospatial API有効チェック** (99-107行目)
4. **GeospatialPose取得** (110行目)
   ```csharp
   GeospatialPose pose = earthManager.CameraGeospatialPose;
   ```

5. **精度閾値チェック** (113-129行目)
   ```csharp
   bool meetsAccuracyThreshold = pose.HorizontalAccuracy <= minAccuracy;
   ```

6. **距離計測** (132-134行目)
   - `MeasureSoftwareDistance()`: Physics.Raycastで3Dモデルまで
   - `MeasureHardwareDistance()`: ARRaycastで実世界まで
   - `MeasureGroundHeight()`: 下向きRaycastで地面まで

7. **姿勢データ抽出** (137-138行目)
   ```csharp
   float heading = pose.EunRotation.eulerAngles.y;
   float pitch = GetCameraPitch();
   ```

8. **実測地上高計算** (141行目)
   ```csharp
   float measuredGroundHeight = CalculateMeasuredGroundHeight(pitch, hardwareDistance);
   ```

9. **SpatialInfo構造体作成** (151-164行目)
   ```csharp
   currentSpatialInfo = new SpatialInfo(
       pose.Latitude,      // 緯度
       pose.Longitude,     // 経度
       pose.Altitude,      // 楕円体高
       heading,            // 方位角
       pitch,              // 仰角
       accuracyInfo,       // 精度情報
       hardwareDistance,   // H距離
       softwareDistance,   // S距離
       groundHeight,       // 地面からの高度
       measuredGroundHeight, // 実測地上高
       isAligned && meetsAccuracyThreshold,
       earthState
   );
   ```

---

## 4. Cesium座標系との統合

### 🌐 ARCesiumCoordinator.SynchronizePosition()

**実行頻度**: 毎フレーム（Update()内、82-333行目）

**重要な制約**: **一度だけ実行**（243行目）

```csharp
if (!info.IsAligned || hasSetOrigin)
{
    return; // 既に原点設定済みなら何もしない
}
```

### 処理ステップ

#### ステップ1: 有効性チェック (254-262行目)

```csharp
if (info.緯度 == 0.0 && info.経度 == 0.0)
{
    return; // 無効な位置情報はスキップ
}
```

#### ステップ2: 高度計算 (267-288行目)

**パターンA**: 地面からの高度が有効な場合

```csharp
if (info.地面からの高度 >= 0)
{
    float terrainElevation = (float)info.高度 - info.地面からの高度;
    finalHeight = terrainElevation + fixedHeightOffset;
}
```

**計算式**:
```
地形標高 = 楕円体高 - 地面からの高度
最終高度 = 地形標高 + 固定高度オフセット(1.7m)
```

**パターンB**: 地面からの高度が無効な場合

```csharp
else
{
    finalHeight = info.高度; // 楕円体高をそのまま使用
}
```

#### ステップ3: 原点設定 (292行目)

```csharp
cesiumGeoreference.SetOriginLongitudeLatitudeHeight(info.経度, info.緯度, finalHeight);
```

**これが何をするか**:
- Unity空間の原点(0,0,0)が、地球上の指定緯度経度高度に対応
- Cesium 3Dモデルがこの原点を基準に配置される
- **以降、カメラが動いても原点は固定**（Treadmill効果回避）

#### ステップ4: 方位補正 (299-313行目)

**A. 現実の方位** (300行目)
```csharp
float trueHeading = info.方位角; // 真北基準（Geospatial APIから）
```

**B. Unity空間での見かけの方位** (304-307行目)
```csharp
Vector3 cameraForwardFlat = mainCamera.transform.forward;
cameraForwardFlat.y = 0; // 水平成分のみ
float virtualHeading = Quaternion.LookRotation(cameraForwardFlat, Vector3.up).eulerAngles.y;
```

**C. 補正角度の計算** (311行目)
```csharp
float headingCorrection = -(trueHeading - virtualHeading);
```

**D. Georeferenceの回転** (313行目)
```csharp
cesiumGeoreference.transform.rotation = Quaternion.Euler(0, headingCorrection, 0);
```

**これが何をするか**:
- Unity空間のZ軸（Forward）が現実の北と一致するように世界を回転
- Cesium 3Dモデル全体が回転し、ARカメラの向きと一致

---

## 5. 高度補正メカニズム

### 🔧 AdjustHeightWithMeasuredGroundHeight()

**呼び出し**: DebugInfoタップ時（または「ホ」ボタンタップ時）

**処理内容** (ARCesiumCoordinator.cs 363-413行目):

#### 1. 有効性チェック (366-391行目)

- 原点設定済み？
- Cesium Terrain高度取得済み？
- 実測地上高が有効？

#### 2. 新しい高度を計算 (394行目)

```csharp
double newHeight = cachedTerrainHeight + measuredGroundHeight;
```

**計算式**:
```
新高度 = Cesium Terrain高度(MSL) + 実測地上高
```

**例**:
```
Terrain高度 = 123.4m (MSL)
実測地上高 = 1.7m
新高度 = 125.1m
```

#### 3. 高度のみ更新 (400-404行目)

```csharp
cesiumGeoreference.SetOriginLongitudeLatitudeHeight(
    cesiumGeoreference.longitude,  // 経度は変更しない
    cesiumGeoreference.latitude,   // 緯度は変更しない
    newHeight                      // 高度だけ更新
);
```

**これが解決する問題**:
- 初回SetOriginでは楕円体高を使用 → 基準のズレで-40m程度のエラー
- 補正後はMSL基準のTerrain高度 + 実測地上高 → 正しい高度に

---

## 6. コメント投稿時のデータフロー

### 📝 CommentInputManager.CaptureSnapshot()

**実行タイミング**: InputFieldがタップされた時（75-86行目）

**処理内容**:

```csharp
SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

// 投射距離の決定（H距離優先、5m以下の場合）
float projectionDistance = -1f;
if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= 5f)
{
    projectionDistance = info.ハードウェア距離;
}
else if (info.ソフトウェア距離 >= 0)
{
    projectionDistance = info.ソフトウェア距離;
}

currentSnapshot = new CommentSnapshot(
    info.緯度,
    info.経度,
    info.高度,     // ← 楕円体高
    info.方位角,
    info.仰角,
    projectionDistance,
    info.IsAligned
);
```

### 💾 FirebaseManager.SaveCommentAsync()

**送信データ** (FirebaseManager.cs 78-91行目):

```csharp
Dictionary<string, object> data = new Dictionary<string, object>
{
    { "comment", commentData.comment },
    { "latitude", commentData.latitude },     // 緯度
    { "longitude", commentData.longitude },   // 経度
    { "altitude", commentData.altitude },     // 楕円体高
    { "heading", commentData.heading },       // 方位角
    { "pitch", commentData.pitch },           // 仰角
    { "projectionDistance", commentData.projectionDistance }, // 投射距離
    { "geohash", commentData.geohash },       // Geohash（検索用）
    { "timestamp", FieldValue.ServerTimestamp },
    { "userId", commentData.userId },
    { "commentId", commentData.commentId }
};
```

> **重要**: FirestoreにもGeospatial APIの**楕円体高**がそのまま保存されます

---

## 7. 座標系の違い

### 🌍 A. WGS84地理座標系（Geospatial API）

**座標系**: 緯度・経度・楕円体高

- 緯度: -90° 〜 +90°（赤道が0°）
- 経度: -180° 〜 +180°（グリニッジ子午線が0°）
- 楕円体高: WGS84楕円体からの高さ（メートル）

**方位**: EUN（East-Up-North）座標系

- X軸 = 東
- Y軸 = 上（天頂）
- Z軸 = 北

**回転**: Quaternion（`pose.EunRotation`）

- Y軸回転 = 方位角（0° = 北、90° = 東、180° = 南、270° = 西）

### 🎮 B. Unity座標系

**座標系**: 左手座標系

- X軸 = 右
- Y軸 = 上
- Z軸 = 前（Forward）

**原点**: ARカメラの初期位置（通常は(0,0,0)）

**回転**: Euler angles

- transform.eulerAngles.y = Y軸回転（方位）
- transform.eulerAngles.x = X軸回転（仰角/ピッチ）

**カメラの向き** (SpatialDataProvider.cs 241-256行目):

```csharp
float pitch = mainCamera.transform.eulerAngles.x;
// 0-360度を-180~180度に変換
if (pitch > 180f)
{
    pitch -= 360f;
}
```

### 🌐 C. Cesium座標系（ECEF → ENU）

**内部表現**: ECEF（Earth-Centered Earth-Fixed）

- 地球中心を原点とするXYZ直交座標

**Unity統合**: ENU（East-North-Up）

- CesiumGeoreferenceがECEF ⇔ Unity座標を変換
- `SetOriginLongitudeLatitudeHeight()`で原点を地球上の位置に設定

**座標変換行列** (ARCesiumCoordinator.cs 9-17行目):

```csharp
private static readonly Matrix4x4 _unityWorldToGLWorld = Matrix4x4.Scale(new Vector3(1, 1, -1));
private static readonly Quaternion _unityWorldToGLWorldRotation =
    Quaternion.LookRotation(
        _unityWorldToGLWorld.GetColumn(2),
        _unityWorldToGLWorld.GetColumn(1));
private static readonly Quaternion _glWorldToUnityWorldRotation =
    Quaternion.Inverse(_unityWorldToGLWorldRotation);
```

**変換理由**: UnityのZ軸とOpenGL/Cesiumのz軸が逆向き

---

## 8. 同じもの・違うもの一覧表

| 項目 | 取得元 | 保存場所 | 基準/座標系 | 備考 |
|------|--------|----------|-------------|------|
| **緯度** | GeospatialPose.Latitude | SpatialInfo.緯度 | WGS84 | Geospatial API補正済み |
| **経度** | GeospatialPose.Longitude | SpatialInfo.経度 | WGS84 | Geospatial API補正済み |
| **楕円体高** | GeospatialPose.Altitude | SpatialInfo.高度 | WGS84楕円体 | GPS系の高度 |
| **方位角** | pose.EunRotation.eulerAngles.y | SpatialInfo.方位角 | 真北基準 | 0°=北、90°=東 |
| **仰角** | mainCamera.transform.eulerAngles.x | SpatialInfo.仰角 | Unity座標 | -180°〜180° |
| **Terrain高度** | Cesium SampleHeightMostDetailed | ARCesiumCoordinator.cachedTerrainHeight | MSL（平均海面） | 一般的な標高 |
| **地上高** | **計算値** | ARCesiumCoordinator.地上高 | 差分 | 楕円体高 - Terrain高度 |
| **実測地上高** | **計算値** | SpatialInfo.実測地上高 | カメラから地面 | H距離×sin(仰角) |
| **SetOrigin高度** | **計算値** | cesiumGeoreference.height | 初回=楕円体高、補正後=MSL+実測 | 補正で変化 |

### 🔄 変換関係

```
楕円体高 ≈ MSL高度 + 40m (日本)

地上高 = 楕円体高 - Terrain高度(MSL)
      ≈ 楕円体高 - (楕円体高 - 40m)
      ≈ 40m

補正後の高度 = Terrain高度(MSL) + 実測地上高
             = MSL基準の正しい高度
```

---

## 9. 重要なポイントまとめ

### ✅ GPS単体ではない

- **Geospatial API = GPS + VPS**
- Street Viewデータで視覚的に補正済み
- 水平精度は10m以下まで向上

### ✅ 高度の基準が異なる

- **楕円体高**: GeospatialPoseから取得（GPS系）
- **MSL高度**: Cesium Terrainが持つ（一般的な標高）
- **差分**: 日本では約40m

### ✅ 初回SetOriginのズレ

- 楕円体高を使用 → 基準が違うため-40m程度のエラー
- 地上高が負の値になる原因

### ✅ 補正で解決

- Terrain高度(MSL) + 実測地上高 = 正しい高度
- 同じMSL基準なので整合性が取れる

### ✅ 原点は一度だけ設定

- `hasSetOrigin`フラグで制御
- 歩き回ってもGeoreferenceは固定（Treadmill効果回避）

### ✅ 方位の補正

- 真北とUnityのZ軸を一致させる
- Georeference全体を回転

### ✅ FirestoreにはGeospatial APIのデータをそのまま保存

- 緯度・経度・楕円体高・方位角・仰角
- 読み込み時も同じ基準で判定可能

---

## 関連ファイル

- `SpatialDataProvider.cs` - 位置情報の取得と管理
- `SpatialInfo.cs` - 空間情報データ構造
- `ARCesiumCoordinator.cs` - ARとCesiumの座標統合
- `CommentInputManager.cs` - コメント投稿時のスナップショット作成
- `CommentData.cs` - Firestore保存用データ構造
- `FirebaseManager.cs` - Firestoreとの通信

---

**最終更新**: 2026-01-17
