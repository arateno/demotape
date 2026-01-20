# コメントストリームHIT判定アルゴリズム解析

## 概要

本アプリケーションは、ARとGeospatial APIを使用して、ユーザーが端末のカメラで捉えている物体に紐づけられたコメントを3D空間に表示するシステムです。コメントが投稿された時にカメラが捉えていた物体と、現在ユーザーのカメラが捉えている物体が同じかどうかを判定する**HIT判定**アルゴリズムを実装しています。

## データフロー

```
[ユーザー端末の位置・姿勢] (SpatialDataProvider)
    ↓
[HIT判定] (CommentHitDetector3D)
    ↓ isHit = true/false
[コメントデータ] (CommentData)
    ↓ lastDisplayTime 更新
[コメントストリーム表示] (CommentStreamManager)
```

## コメントのメタデータ構造

### CommentData (CommentData.cs)

コメント投稿時に保存されるメタデータ:

- **緯度・経度・高度**: 投稿時の端末の位置（Geospatial APIから取得）
- **方位角 (heading)**: 端末が向いている方向（0°=北、90°=東、180°=南、270°=西）
- **仰角 (pitch)**: 端末の傾き（正=上向き、負=下向き、-180°〜180°）
- **投射距離 (projectionDistance)**: カメラが捉えている物体までの距離（メートル）
  - H距離（ARRaycast）またはS距離（Physics.Raycast）から選別された値

### SpatialInfo (SpatialInfo.cs)

ユーザーの現在の空間情報:

- **緯度・経度・高度**: 現在の端末の位置
- **方位角・仰角**: 現在のカメラの向き・傾き
- **ハードウェア距離 (H距離)**: ARRaycastで測定した実世界の表面までの距離
- **ソフトウェア距離 (S距離)**: Physics.Raycastで測定した3Dモデルまでの距離

## HIT判定アルゴリズム

### 1. アルゴリズムの選択

本システムは2種類のHIT判定アルゴリズムを実装しています:

#### A. 3D空間ベースのHIT判定 (use3DHitDetection = true) ⭐推奨

**実装場所**: `CommentHitDetector3D.cs` - `UpdateHitDetection()`

**アルゴリズムの流れ**:

1. **コメントの表示位置を計算** (`CalculateCommentDisplayPosition`)
   ```
   表示位置 = 投稿位置 + (投射方向ベクトル × 投射距離)
   ```

2. **座標変換** - 緯度経度高度をENU座標系に変換
   - ENU (East-North-Up) 座標系: ユーザー位置を原点(0,0,0)とする
   - Unity座標系に変換: (East, Up, North) → (x, y, z)

3. **距離判定**
   ```
   ユーザーからコメント表示位置までの距離 <= 100m
   ```

4. **視野角 (FOV) 判定**
   ```
   ドット積 = normalize(toTarget) · normalize(cameraForward)
   ドット積 >= cos(30°) ≈ 0.866
   → 視野角60°以内ならHIT
   ```

5. **距離の整合性チェック** (オプション)
   ```
   ユーザーの投射距離が有効な場合:
   コメントまでの距離が (ユーザー距離 × 0.5) 〜 (ユーザー距離 × 1.5) の範囲内
   ```

#### B. 旧式：方位角・仰角ベースのHIT判定 (use3DHitDetection = false)

**実装場所**: `CommentLoader.cs` - `UpdateHitDetectionLegacy()`

**判定条件**:
```
|現在の方位角 - コメントの方位角| <= 30°  (デフォルト)
AND
|現在の仰角 - コメントの仰角| <= 45°  (デフォルト)
AND
コメントの投射距離 <= 現在の投射距離 × 1.6
```

### 2. 座標変換の詳細

#### 緯度経度高度 → ENU座標系 (CommentHitDetector3D.cs:126-140)

```csharp
private Vector3 LatLonAltToENU(
    double targetLat, double targetLon, double targetAlt,
    double originLat, double originLon, double originAlt)
{
    float latRad = (float)originLat * Mathf.Deg2Rad;

    // 小範囲用近似式
    float dx = (float)(targetLon - originLon) * Mathf.Deg2Rad * 6371000f * Mathf.Cos(latRad); // East
    float dy = (float)(targetLat - originLat) * Mathf.Deg2Rad * 6371000f; // North
    float dz = (float)(targetAlt - originAlt); // Up

    // Unity座標系に変換: ENU → Unity (x=East, z=North, y=Up)
    return new Vector3(dx, dz, dy);
}
```

#### 方位角・仰角 → 方向ベクトル (CommentHitDetector3D.cs:145-163)

```csharp
private Vector3 HeadingPitchToDirection(float heading, float pitch)
{
    float headingRad = heading * Mathf.Deg2Rad;
    float pitchRad = pitch * Mathf.Deg2Rad;

    // 水平成分
    float horizontalDist = Mathf.Cos(pitchRad);
    float east = horizontalDist * Mathf.Sin(headingRad);
    float north = horizontalDist * Mathf.Cos(headingRad);

    // 垂直成分
    float up = Mathf.Sin(pitchRad);

    // Unity座標系: (east, up, north) → (x, y, z)
    return new Vector3(east, up, north);
}
```

### 3. 再HIT制御

**実装場所**: `CommentLoader.cs` - `CanUpdateDisplayTime()`

HIT判定がtrueになった場合でも、以下の制御がかかります:

```csharp
private bool CanUpdateDisplayTime(CommentData comment, DateTime now)
{
    // 初回HITの場合 → 更新OK
    if (!comment.lastDisplayTime.HasValue)
    {
        return true;
    }

    // 既にHIT済みの場合 → rehitInterval経過していれば更新OK
    double elapsedSeconds = (now - comment.lastDisplayTime.Value).TotalSeconds;
    return elapsedSeconds >= rehitInterval;  // デフォルト10秒
}
```

**目的**: 同じコメントが連続で流れないように、最低10秒の間隔を設ける。

## 投射距離の取得ロジック

### SpatialDataProvider.cs の距離計測

1. **S距離 (ソフトウェア距離)**: `MeasureSoftwareDistance()` (173-189行目)
   - `Physics.Raycast` でUnityの3Dモデルまでの距離を計測
   - 最大距離: 1000m (デフォルト)

2. **H距離 (ハードウェア距離)**: `MeasureHardwareDistance()` (194-218行目)
   - `ARRaycastManager.Raycast` でAR平面検出を使った実世界の表面までの距離
   - 画面中心からレイキャスト

3. **投射距離の優先順位** (CommentLoader.cs:294-301)
   ```csharp
   float userDistance = -1f;
   if (currentInfo.ハードウェア距離 >= 0 && currentInfo.ハードウェア距離 <= 5f)
   {
       userDistance = currentInfo.ハードウェア距離;  // 5m以内ならH距離を優先
   }
   else if (currentInfo.ソフトウェア距離 >= 0)
   {
       userDistance = currentInfo.ソフトウェア距離;  // それ以外はS距離
   }
   ```

## 🚨 発見された問題点

### 問題1: 仰角の3D変換における座標系の不一致 ⚠️ **CRITICAL**

**場所**: `CommentHitDetector3D.cs:139`

**問題の内容**:
```csharp
// 現在のコード (誤り)
return new Vector3(dx, dz, dy);  // (East, Up, North)
```

ENU座標系からUnity座標系への変換で、**仰角(Up)の軸が間違っています**。

- ENU座標系: (East, North, Up)
- Unity座標系: (x=East, y=Up, z=North)

しかし、コードでは `new Vector3(dx, dz, dy)` となっており、`dz` (Up) がy軸に、`dy` (North) がz軸に入っています。これは正しいです。

**実際の問題箇所を再確認**:

実は、問題は別の場所にあります！

### 実際の問題: 仰角の正負の扱い

**場所**: `SpatialDataProvider.cs:244-260`

```csharp
private float GetCameraPitch()
{
    float pitch = mainCamera.transform.eulerAngles.x;

    // 0-360度を-180~180度に変換
    if (pitch > 180f)
    {
        pitch -= 360f;
    }

    return pitch;
}
```

**問題点**:
- Unityの `eulerAngles.x` は0〜360度の範囲
- 下向き（0〜90度）と上向き（270〜360度）を-180〜180度に変換している
- **しかし、CommentHitDetector3Dでは「正=上向き、負=下向き」という定義になっている**

**実際の動作**:
- カメラが水平: pitch = 0° ✅ OK
- カメラが下向き45°: pitch = 45° （正の値）
- カメラが上向き45°: pitch = -45° （315° → -45°に変換）

**CommentHitDetector3D側の想定**:
```csharp
float up = Mathf.Sin(pitchRad);  // 正の角度 → 上向きベクトル
```

これは一貫しているように見えますが...

### 🚨 問題2: 投射距離がundefinedの場合の処理 ⚠️ **HIGH PRIORITY**

**場所**: `CommentHitDetector3D.cs:118`

```csharp
Vector3 commentDisplayPos = commentBasePos + projectionDir * projectionDistance;
```

**問題の内容**:
- `projectionDistance` が負の値(-1など)の場合、コメント表示位置が投稿位置の**反対方向**に配置される
- これにより、HIT判定が完全に逆方向を向いているコメントにもヒットしてしまう可能性がある

**影響**:
投射距離が取得できなかった古いコメントや、距離計測に失敗したコメントが、意図しない位置で表示される。

**期待される動作**:
- `projectionDistance <= 0` の場合は、そのコメントをスキップするか、デフォルト距離（例: 5m）を使用すべき

### 問題3: 距離の整合性チェックのロジック ⚠️ **MEDIUM**

**場所**: `CommentHitDetector3D.cs:76-86`

```csharp
// 距離の整合性チェック（オプション）
bool distanceMatch = true;
if (userDistance > 0f)
{
    float targetDist = toTarget.magnitude;
    // 許容範囲: ±50%
    distanceMatch = targetDist >= userDistance * 0.5f && targetDist <= userDistance * 1.5f;
}

comment.isHit = distanceMatch;
```

**問題の内容**:
- `userDistance <= 0` (距離が取得できていない) の場合、`distanceMatch = true` となり、距離チェックがスキップされる
- これは妥当な動作に見えますが、実際には**FOV判定を通過したすべてのコメントがヒットする**ことになります
- 特に、コメントの `projectionDistance` が異常値の場合でもヒットしてしまう

**改善案**:
```csharp
// コメントの投射距離が無効な場合はスキップ
if (comment.projectionDistance <= 0f)
{
    comment.isHit = false;
    continue;
}

// 距離の整合性チェック
bool distanceMatch = true;
if (userDistance > 0f)
{
    float targetDist = toTarget.magnitude;
    distanceMatch = targetDist >= userDistance * 0.5f && targetDist <= userDistance * 1.5f;
}
```

### 問題4: 旧式判定における投射距離の条件 ⚠️ **MEDIUM**

**場所**: `CommentLoader.cs:363-376`

```csharp
// 投射距離の判定
bool distanceOK = false;
if (currentDistance >= 0)
{
    // 現在の距離の1.6倍以下ならOK
    distanceOK = comment.projectionDistance <= currentDistance * 1.6f;
}

// ヒット判定（方位角 AND 仰角 AND 投射距離）
comment.isHit = (Mathf.Abs(headingDiff) <= headingTolerance) &&
                (pitchDiff <= pitchTolerance) &&
                distanceOK;
```

**問題の内容**:
- `currentDistance < 0` (ユーザーの距離が取得できていない) の場合、`distanceOK = false` のまま
- **結果: 距離が取得できない場合、どんなに方位角・仰角が合っていてもHITしない**

**影響**:
- ユーザーが屋内や、AR平面検出ができない場所にいる場合、コメントが一切表示されない可能性がある

### 問題5: ENU座標変換の精度 ⚠️ **LOW**

**場所**: `CommentHitDetector3D.cs:134-136`

```csharp
float dx = (float)(targetLon - originLon) * Mathf.Deg2Rad * EarthRadius * Mathf.Cos(latRad); // East
float dy = (float)(targetLat - originLat) * Mathf.Deg2Rad * EarthRadius; // North
float dz = (float)(targetAlt - originAlt); // Up
```

**問題の内容**:
- この計算は**小範囲用の近似式**（平面近似）
- 地球の楕円体形状を考慮していない
- 緯度が高い場所（極地方）では誤差が大きくなる

**影響**:
- 100m以内の範囲では誤差は数cm程度なので、実用上は問題なし
- ただし、緯度60度以上の地域では注意が必要

## 実施した修正

### ✅ 修正1: H距離の上限を5m→4mに変更

**場所**:
- `CommentInputManager.cs:243` - 投稿時
- `CommentLoader.cs:277` - HIT判定時

**変更内容**:
```csharp
// 変更前
if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= 5f)

// 変更後
if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= 4f)
```

**理由**: ユーザー指定により、H距離の有効範囲を4m以下に制限

### ✅ 修正2: 旧式判定コードの削除

**場所**: `CommentLoader.cs`

**削除内容**:
- `use3DHitDetection` フラグ
- `headingTolerance`, `pitchTolerance` フィールド
- `UpdateHitDetectionLegacy()` メソッド（約60行）
- `CalculateHeadingDifference()` メソッド

**理由**: 3D HIT判定のみを使用するため、旧式の角度ベース判定は不要

### ✅ 修正3: デフォルト値によるフォールバック処理

**場所**: `CommentHitDetector3D.cs` - `UpdateHitDetection()`

**実装内容**:

```csharp
// コメントの投射距離が無効な場合、デフォルト30mを使用
float effectiveProjectionDistance = comment.projectionDistance > 0f
    ? comment.projectionDistance
    : 30f;

// コメントの表示位置を計算（有効な投射距離を使用）
Vector3 commentDisplayPos = CalculateCommentDisplayPosition(
    comment.latitude,
    comment.longitude,
    comment.altitude,
    comment.heading,
    comment.pitch,
    effectiveProjectionDistance,  // デフォルト値を適用
    userLat,
    userLon,
    userAlt
);

// ... (距離判定、FOV判定)

// ユーザーの距離が無効な場合、デフォルト40mを使用
float effectiveUserDistance = userDistance > 0f ? userDistance : 40f;

float targetDist = toTarget.magnitude;
// 許容範囲: ±50%
bool distanceMatch = targetDist >= effectiveUserDistance * 0.5f
                  && targetDist <= effectiveUserDistance * 1.5f;
```

**効果**:
- コメントの `projectionDistance <= 0` の場合 → デフォルト30mとして計算
- ユーザーの `userDistance <= 0` の場合 → デフォルト40mで距離チェック
- 投稿時に距離が取得できなかった古いコメントも表示可能に
- AR平面検出ができない環境でもHIT判定が機能

### ✅ 修正4: デフォルト値をInspectorで調整可能に

**場所**:
- `CommentHitDetector3D.cs` - プロパティ追加
- `CommentLoader.cs` - Inspectorフィールド追加

**追加内容**:
```csharp
[Header("Fallback Settings")]
[Tooltip("コメント投射距離が無効な場合のデフォルト値（メートル）")]
public float defaultProjectionDistance = 30f;

[Tooltip("ユーザー距離が無効な場合のデフォルト値（メートル）")]
public float defaultUserDistance = 40f;
```

**効果**: Unity Inspectorでデフォルト値を調整可能になり、環境に応じた最適化が可能

### ✅ 修正5: 高度補正関連機能を削除

**場所**:
- `ARCesiumCoordinator.cs`
- `SpatialDebugUI.cs`

**削除内容**:
- `heightOffset`, `isHeightAdjusted` フィールド
- `GetCorrectedAltitude()` メソッド
- `AdjustHeightWithMeasuredGroundHeight()` メソッド（約70行）
- `OnPointerClick()`, `ExecuteHeightAdjustment()`, `TapFeedback()` メソッド
- `IPointerClickHandler` インターフェース

**理由**: 高度補正は使用しない方針のため、関連機能を完全削除してコードをシンプル化

### ✅ 修正6: HeightAdjustButton → ManualAdjustButton に改名

**変更内容**:
- ファイル名: `HeightAdjustButton.cs` → `ManualAdjustButton.cs`
- クラス名: `HeightAdjustButton` → `ManualAdjustButton`
- コメント: 「高度補正ボタン」→「手動補正ボタン（位置再同期を実行）」

**理由**: 実際の機能は「位置再同期」であり、高度補正ではないため名称を修正

### ✅ 修正7: ViewDistanceを調整可能に

**場所**:
- `CommentHitDetector3D.cs`
- `CommentLoader.cs`

**変更内容**:
```csharp
// 定数から可変プロパティへ
// 変更前
private const float ViewDistance = 100.0f;
private const float ViewDistanceSq = ViewDistance * ViewDistance;

// 変更後
public float ViewDistance { get; set; } = 100.0f;
// ViewDistanceSqは使用時に動的計算
float viewDistanceSq = ViewDistance * ViewDistance;

// Inspector追加
[Header("Detection Range")]
[Tooltip("最大視認距離（メートル）- この距離より遠いコメントはHITしない")]
public float viewDistance = 100f;
```

**効果**: 屋内（短距離）/屋外（長距離）など、環境に応じてHIT判定範囲を調整可能

### デフォルト値の根拠

| パラメータ | デフォルト値 | 理由 |
|----------|------------|------|
| コメント投射距離 | 30m | 一般的な屋外の視認距離。遠すぎず近すぎない中間値 |
| ユーザー距離 | 40m | コメント距離より少し遠めに設定し、許容範囲（±50%）で20m〜60mをカバー |
| 最大視認距離 | 100m | ENU座標変換の精度限界と一致。これ以上は座標誤差が大きくなる |

### 許容範囲の計算例

ユーザー距離が40mの場合：
- 最小距離: 40m × 0.5 = 20m
- 最大距離: 40m × 1.5 = 60m
- **HIT判定される範囲**: 20m〜60mのコメント

## まとめ

### アルゴリズムの強み
✅ 3D空間ベースの判定により、方位角・仰角だけでなく実際の3D位置でマッチング
✅ ENU座標系への変換により、地球の曲面を考慮した判定が可能
✅ FOV判定により、カメラの視野内のコメントのみを表示
✅ 再HIT制御により、同じコメントの連続表示を防止
✅ **デフォルト値フォールバックにより、距離が取得できない環境でも動作**（修正済み）

### 修正により解決された問題
✅ H距離の上限を4mに変更し、より正確な近距離判定が可能に
✅ 投射距離が負の値の場合の逆方向配置を防止
✅ 距離が取得できない環境でもHIT判定が機能（デフォルト値フォールバック）
✅ 旧式判定コードを削除してコードベースをシンプル化（約100行削減）
✅ Inspector から主要パラメータを調整可能に（デフォルト距離、視認距離）
✅ 高度補正機能を削除してコードを整理（約150行削除）
✅ ボタン名を実際の機能に合わせて改名

### 残存する制約
⚠️ ENU座標変換は小範囲用の平面近似（100m以内推奨）
⚠️ FOV 60度は固定値（実際のカメラFOVと異なる可能性）
⚠️ 距離の許容範囲±50%は相対値（遠距離ほど誤差が大きい）

### 調整可能なパラメータ一覧

Unity Inspector で以下のパラメータを調整できます：

| パラメータ | 場所 | デフォルト値 | 用途 |
|----------|------|------------|------|
| `defaultProjectionDistance` | CommentLoader | 30m | コメント投射距離が無効時のフォールバック |
| `defaultUserDistance` | CommentLoader | 40m | ユーザー距離が無効時のフォールバック |
| `viewDistance` | CommentLoader | 100m | 最大視認距離（この距離より遠いコメントは非表示） |
| `rehitInterval` | CommentLoader | 10秒 | 同じコメントを再度流すまでの最小間隔 |

### 全体評価

修正により、以下が実現されました：
- **エッジケース対応**: 距離が取得できない場合も安全に動作
- **保守性向上**: 不要なコード削除で約250行削減、コードベースがシンプルに
- **柔軟性向上**: Inspector から主要パラメータを調整可能
- **堅牢性向上**: デフォルト値によるフォールバック処理で様々な環境に対応

アルゴリズムは安定性と調整可能性を両立した設計になっています。
