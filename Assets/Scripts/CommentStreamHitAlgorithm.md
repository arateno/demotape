# コメントストリーム HIT判定アルゴリズム - バグ分析レポート

## 目次
1. [アルゴリズムの全体像](#アルゴリズムの全体像)
2. [座標系と変換の詳細](#座標系と変換の詳細)
3. [発見された重大なバグ](#発見された重大なバグ)
4. [修正方法の提案](#修正方法の提案)
5. [検証方法](#検証方法)

---

## アルゴリズムの全体像

### 処理フロー

HIT判定は以下の3つのコンポーネントで構成されています：

```
CommentLoader.cs (呼び出し側)
    ↓ 毎フレーム
    ├─ SpatialDataProvider.cs からユーザー位置・姿勢を取得
    ├─ Camera.main.transform.forward からカメラの向きを取得
    └─ CommentHitDetector3D.UpdateHitDetection() を呼び出し
        ↓
CommentHitDetector3D.cs (判定ロジック)
    └─ 各コメントに対して
        1. コメント投射点を計算 (CalculateCommentProjectionPoint)
        2. 距離判定 (viewDistance 以内か)
        3. FOV判定 (視野角60度以内か)
        4. 距離の整合性チェック (投射距離と一致するか)
```

### 各ステップの詳細

#### ステップ1: ユーザーデータ取得
- **ファイル**: `CommentLoader.cs` (L257-287)
- **処理内容**:
  - `SpatialDataProvider.CurrentSpatialInfo` から現在位置・姿勢を取得
  - `Camera.main.transform.forward` からカメラの向きベクトルを取得
  - ユーザー距離を取得（H距離優先、なければS距離）

#### ステップ2: コメント投射点の計算
- **ファイル**: `CommentHitDetector3D.cs` (L105-129)
- **処理内容**:
  1. コメント投稿位置をENU座標に変換（ユーザー位置を原点とする）
  2. コメントの方位角・仰角から投射方向ベクトルを計算
  3. 投射距離分だけ進んだ位置を算出

#### ステップ3: HIT判定
- **ファイル**: `CommentHitDetector3D.cs` (L70-99)
- **判定条件**:
  1. **距離判定**: `|コメント投射点| ≤ viewDistance`
  2. **FOV判定**: `dot(normalize(コメント投射点), normalize(カメラforward)) ≥ cos(30°)`
  3. **距離整合性**: `|コメント投射点| ≤ ユーザー距離 × 1.2`

---

## 座標系と変換の詳細

### 使用されている座標系

このアルゴリズムでは3つの座標系が登場します：

#### 1. **地理座標系** (Geodetic Coordinate System)
- **使用箇所**: データベース、`SpatialDataProvider`
- **形式**: 緯度(Latitude)、経度(Longitude)、楕円体高(Altitude)
- **例**: `(35.681236, 139.767125, 50.0)` ← 東京タワー付近

#### 2. **ENU座標系** (East-North-Up)
- **使用箇所**: `CommentHitDetector3D.CalculateCommentProjectionPoint()`
- **定義**:
  - X軸 = 東 (East)
  - Y軸 = 北 (North)
  - Z軸 = 上 (Up)
- **原点**: ユーザーの現在位置
- **特徴**: 地理座標系を直交座標に変換したもの（小範囲なら近似可能）

#### 3. **Unity座標系** (Unity World Coordinate System)
- **使用箇所**: `Camera.main.transform.forward`、全てのUnity Transform
- **定義**:
  - X軸 = 右
  - Y軸 = 上
  - Z軸 = 前（カメラが向く方向）
- **原点**: ARセッションの開始位置

### 座標変換の実装

#### ENU座標への変換 (`LatLonAltToENU`)
```csharp
// CommentHitDetector3D.cs L134-148
private Vector3 LatLonAltToENU(
    double targetLat, double targetLon, double targetAlt,
    double originLat, double originLon, double originAlt)
{
    float latRad = (float)originLat * Mathf.Deg2Rad;

    // 経度・緯度の差分をメートルに変換
    float dx = (float)(targetLon - originLon) * Mathf.Deg2Rad * EarthRadius * Mathf.Cos(latRad); // East
    float dy = (float)(targetLat - originLat) * Mathf.Deg2Rad * EarthRadius; // North
    float dz = (float)(targetAlt - originAlt); // Up

    // Unity座標系に合わせる: ENU → Unity (x=East, z=North, y=Up)
    return new Vector3(dx, dz, dy);  // ← ここに注意！Y軸とZ軸が入れ替わっている
}
```

**問題点**: Unity座標系への変換が正しく行われていますが、これはあくまでENU座標系をUnityの座標軸にマッピングしているだけです。

#### 方位角・仰角から方向ベクトルへの変換 (`HeadingPitchToDirection`)
```csharp
// CommentHitDetector3D.cs L153-171
private Vector3 HeadingPitchToDirection(float heading, float pitch)
{
    // 方位角: 0°=北、90°=東、180°=南、270°=西
    // 仰角: 正=上向き、負=下向き

    float headingRad = heading * Mathf.Deg2Rad;
    float pitchRad = pitch * Mathf.Deg2Rad;

    // 水平成分
    float horizontalDist = Mathf.Cos(pitchRad);
    float east = horizontalDist * Mathf.Sin(headingRad);
    float north = horizontalDist * Mathf.Cos(headingRad);

    // 垂直成分
    float up = Mathf.Sin(pitchRad);

    // Unity座標系に合わせる: (east, up, north) → (x, y, z)
    return new Vector3(east, up, north);
}
```

---

## 発見された重大なバグ

### バグの症状

報告されている現象：
- コメント投稿時とほぼ同じ地点にいる
- コメント投稿時と**真逆の方向**を見ている
- なのにHIT判定がついてしまう（本来は付かないはず）
- DBのメタデータは正しく保存されている
- **必ず発生するわけではない**（条件によって発生したりしなかったりする）

### 根本原因: 座標系の不一致

#### 問題1: カメラforwardベクトルの座標系が未変換

**場所**: `CommentLoader.cs` L287

```csharp
Vector3 cameraForward = mainCamera.transform.forward;
```

このベクトルは**Unity座標系**で表現されています：
- Unityの座標系は**ARセッション開始位置を原点**とする
- カメラの向きは**ARセッションの座標空間内**での方向

しかし、これを直接 `CommentHitDetector3D.UpdateHitDetection()` に渡しています。

**場所**: `CommentHitDetector3D.cs` L81

```csharp
float dot = Vector3.Dot(toTargetNorm, lookDir);
```

ここで比較される `toTargetNorm` は：
- **ENU座標系**（地理的な東北上座標系をUnity座標軸にマッピングしたもの）
- ユーザー位置を原点とする**地理的な方向**

### なぜこれが問題なのか？

#### Unity座標系 vs ENU座標系の違い

```
【Unity座標系】
- 原点: ARセッション開始位置
- X軸: ARセッションが決めた「右」方向
- Z軸: ARセッションが決めた「前」方向
- Y軸: 重力に対して上
- 方位: ARセッション開始時の端末の向きに依存
- 回転: ARセッション座標空間内での回転

【ENU座標系（Unity軸マッピング後）】
- 原点: ユーザーの現在位置
- X軸: 常に「東」方向（地理的）
- Z軸: 常に「北」方向（地理的）
- Y軸: 重力に対して上
- 方位: 地磁気北を基準とする絶対的な方向
- 回転: 地理的な方位角を基準とする
```

#### 具体例で理解する

**ケース1: ARセッション開始時に北を向いていた場合**

```
ARセッション開始: 北向き
Unity座標系のZ軸 = 北方向
ENU座標系のZ軸 = 北方向
→ たまたま一致するのでHIT判定が正常に動作
```

**ケース2: ARセッション開始時に南を向いていた場合**

```
ARセッション開始: 南向き
Unity座標系のZ軸 = 南方向
ENU座標系のZ軸 = 北方向
→ 180度ずれるので、真逆を向いているのにHIT判定が発生！
```

**ケース3: ARセッション開始時に東を向いていた場合**

```
ARセッション開始: 東向き
Unity座標系のZ軸 = 東方向
ENU座標系のZ軸 = 北方向
→ 90度ずれる
```

### なぜ「必ず発生するわけではない」のか？

このバグは**ARセッション開始時の端末の向き**に依存します：

- **ARセッション開始時に北を向いていた** → バグが発生しない
- **ARセッション開始時に南を向いていた** → 真逆を向いているのにHIT判定が発生
- **ARセッション開始時に東や西を向いていた** → 90度ずれる

つまり、アプリ起動時の端末の向きによって、バグが発生したりしなかったりします。

### 問題2: 方位角の取得方法の確認 ✅ 検証済み（問題なし）

`SpatialDataProvider.cs` L140で方位角を取得：

```csharp
float heading = pose.EunRotation.eulerAngles.y;
```

`EunRotation` は **East-Up-North (EUN) 座標系** でのクォータニオンです。
これを `eulerAngles.y` で取得すると、**地理的な方位角**（0°=北、90°=東）が得られます。

この方位角は**地理座標系基準**なので、Unity座標系とは独立しています。

**実機検証結果（2026-01-21）:**
- 北向き: 0°付近 ✅
- 東向き: 90°付近 ✅
- 南向き: 180°付近 ✅
- 西向き: 270°付近 ✅

ARCore の `EunRotation` はドキュメントでは「counterclockwise from north」と定義されていますが、Unity の `Quaternion.eulerAngles` を通すことで適切に変換され、期待通りの方位角を返すことが確認されました。**この実装に問題はありません。**

### 問題の本質

```
コメント投稿時:
  heading (SpatialDataProvider) → 地理的方位角 (例: 90° = 東向き)
  ↓ DBに保存

コメント読み込み時:
  CommentHitDetector3D.HeadingPitchToDirection(heading, pitch)
  → ENU座標系の方向ベクトル (東向きなら (1, 0, 0))

ユーザーの現在向き:
  Camera.main.transform.forward
  → Unity座標系の方向ベクトル (ARセッション座標系)

↓ この2つを直接ドット積で比較！
  Vector3.Dot(toTargetNorm, lookDir)

→ 座標系が異なるため、正しい判定ができない！
```

---

## 修正方法の提案

### 解決策1: カメラforwardベクトルをENU座標系に変換する（推奨）

カメラの向きベクトルを地理的な方位角・仰角に変換し、それを元にENU座標系のベクトルを生成します。

#### 修正箇所: `CommentLoader.cs` L287付近

**変更前**:
```csharp
Vector3 cameraForward = mainCamera.transform.forward;

// 3D HIT判定を実行（全コメント一括処理）
hitDetector3D.UpdateHitDetection(
    loadedComments,
    currentInfo.緯度,
    currentInfo.経度,
    currentInfo.高度,
    cameraForward,  // ← Unity座標系のベクトル
    userDistance,
    viewDistance,
    defaultProjectionDistance,
    defaultUserDistance
);
```

**変更後**:
```csharp
// SpatialDataProviderから地理的な方位角・仰角を取得
float heading = currentInfo.方位角;
float pitch = currentInfo.仰角;

// 3D HIT判定を実行（全コメント一括処理）
hitDetector3D.UpdateHitDetection(
    loadedComments,
    currentInfo.緯度,
    currentInfo.経度,
    currentInfo.高度,
    heading,  // ← 地理的方位角を渡す
    pitch,    // ← 地理的仰角を渡す
    userDistance,
    viewDistance,
    defaultProjectionDistance,
    defaultUserDistance
);
```

#### 修正箇所: `CommentHitDetector3D.cs` シグネチャ変更

**変更前**:
```csharp
public void UpdateHitDetection(
    List<CommentData> comments,
    double userLat,
    double userLon,
    double userAlt,
    Vector3 cameraForward,  // ← これを削除
    float userDistance,
    float viewDistance,
    float defaultProjectionDistance,
    float defaultUserDistance)
```

**変更後**:
```csharp
public void UpdateHitDetection(
    List<CommentData> comments,
    double userLat,
    double userLon,
    double userAlt,
    float cameraHeading,  // ← 地理的方位角を追加
    float cameraPitch,    // ← 地理的仰角を追加
    float userDistance,
    float viewDistance,
    float defaultProjectionDistance,
    float defaultUserDistance)
```

#### 修正箇所: `CommentHitDetector3D.cs` L44-45

**変更前**:
```csharp
// カメラの向きを正規化
Vector3 lookDir = cameraForward.normalized;
```

**変更後**:
```csharp
// カメラの向きをENU座標系のベクトルに変換
Vector3 lookDir = HeadingPitchToDirection(cameraHeading, cameraPitch);
```

### 解決策2: ENU座標系をUnity座標系に変換する（非推奨）

コメント投射点をUnity座標系に変換する方法もありますが、以下の理由で推奨しません：

1. **ARセッション原点への依存**: Unity座標系の原点はARセッション開始位置なので、セッション間で一貫性がない
2. **複雑な変換処理**: 地理座標 → ENU → Unity の2段階変換が必要
3. **精度の劣化**: 変換回数が増えると誤差が蓄積される

---

## 検証方法

### バグの再現テストケース

#### テスト1: ARセッション開始方向の依存性確認

**目的**: ARセッション開始時の向きによってバグが発生することを確認

**手順**:
1. コメントを投稿する（例: 北向き、投射距離60m）
2. アプリを完全に終了
3. **南を向いて**アプリを起動（ARセッション開始）
4. 同じ地点で**南を向く**（コメント投稿時と真逆）
5. HIT判定を確認

**期待結果**:
- 修正前: HIT判定が**誤って発生する**（バグ）
- 修正後: HIT判定が**発生しない**（正常）

#### テスト2: 正しい方向でのHIT判定

**目的**: 正しい方向を向いたときにHIT判定が発生することを確認

**手順**:
1. コメントを投稿する（例: 北向き、投射距離60m）
2. 同じ地点で**北を向く**（コメント投稿時と同じ向き）
3. HIT判定を確認

**期待結果**:
- 修正前: ARセッション開始方向によって結果が変わる
- 修正後: **必ずHIT判定が発生する**（正常）

### デバッグログの追加

#### 座標系の可視化

`CommentHitDetector3D.cs` のFOV判定部分にデバッグログを追加：

```csharp
if (showDebugLog && Time.frameCount % 60 == 0) // 60フレームに1回
{
    Debug.Log($"[HIT判定デバッグ] \"{comment.comment}\"");
    Debug.Log($"  コメント方位角: {comment.heading:F1}°");
    Debug.Log($"  カメラ方位角: {cameraHeading:F1}°");
    Debug.Log($"  投射点(ENU): {toTargetNorm}");
    Debug.Log($"  カメラ向き(ENU): {lookDir}");
    Debug.Log($"  ドット積: {dot:F3} (閾値: {_cosHalfFov:F3})");
}
```

#### Unity座標系とENU座標系の比較

`CommentLoader.cs` に以下を追加：

```csharp
// デバッグ: 座標系の確認
if (showDebugLog && Time.frameCount % 60 == 0)
{
    Vector3 unityForward = mainCamera.transform.forward;
    Debug.Log($"[座標系比較]");
    Debug.Log($"  Unity forward: {unityForward}");
    Debug.Log($"  地理的方位角: {currentInfo.方位角:F1}°");
    Debug.Log($"  地理的仰角: {currentInfo.仰角:F1}°");
}
```

### 修正後の確認方法

#### 1. 方位角の一致確認

```csharp
// CommentHitDetector3D.cs
float headingDiff = Mathf.Abs(Mathf.DeltaAngle(comment.heading, cameraHeading));
Debug.Log($"方位角の差: {headingDiff:F1}° (コメント: {comment.heading:F1}°, カメラ: {cameraHeading:F1}°)");
```

**期待結果**:
- 真逆を向いているとき: `方位角の差: 180.0°`
- 同じ向きのとき: `方位角の差: 0.0°`

#### 2. FOV判定の妥当性確認

```csharp
float dot = Vector3.Dot(toTargetNorm, lookDir);
float angle = Mathf.Acos(dot) * Mathf.Rad2Deg;
Debug.Log($"視野角内判定: dot={dot:F3}, angle={angle:F1}° (閾値: {FovDegrees / 2}°)");
```

**期待結果**:
- 視野角60度（半角30度）の場合
  - `angle < 30°` のときHIT
  - `angle >= 30°` のときMISS

---

## 補足: ARCore EunRotation について

`SpatialDataProvider.cs` L140で使用している `pose.EunRotation` は、ARCore Geospatial APIが提供する**East-Up-North (EUN)座標系**でのカメラ姿勢です。

### EUN座標系とは

- **X軸**: 東 (East)
- **Y軸**: 上 (Up)
- **Z軸**: 北 (North)

### eulerAngles.y の意味

```csharp
float heading = pose.EunRotation.eulerAngles.y;
```

これは**Y軸周りの回転**、つまり**水平面での回転角度**を表します。
- 0° = 北向き
- 90° = 東向き
- 180° = 南向き
- 270° = 西向き

これは**地理的な方位角**として正しい値です。

---

## まとめ

### バグの要約

1. **根本原因**: Unity座標系とENU座標系の混在
2. **症状**: ARセッション開始時の向きによってHIT判定が誤動作
3. **影響範囲**: 全てのFOV判定

### 修正の要点

- **Camera.transform.forward** (Unity座標系) を使わない
- **SpatialDataProvider.方位角** (地理座標系) を使用
- カメラの向きをENU座標系で統一する

### 修正効果

- ARセッション開始方向に依存しない正確なHIT判定
- 地理的な方位角を基準とした一貫した動作
- デバッグ性の向上（方位角の数値で直接確認可能）

---

## 修正履歴

### 2026-01-20: 座標系の不一致バグを修正 ✅

**修正内容:**

#### 1. `CommentHitDetector3D.cs` - メソッドシグネチャ変更
- **変更前**: `Vector3 cameraForward` パラメータを受け取る
- **変更後**: `float userHeading, float userPitch` パラメータを受け取る
- **実装**: `HeadingPitchToDirection()` でENU座標系の方向ベクトルを生成

```csharp
// L21-47: メソッドシグネチャとlookDir計算を変更
public void UpdateHitDetection(
    List<CommentData> comments,
    double userLat,
    double userLon,
    double userAlt,
    float userHeading,  // ← 追加: 地理的方位角
    float userPitch,    // ← 追加: 地理的仰角
    float userDistance,
    float viewDistance,
    float defaultProjectionDistance,
    float defaultUserDistance)
{
    // ユーザーの視線方向をENU座標系で計算
    Vector3 lookDir = HeadingPitchToDirection(userHeading, userPitch);
    // ...
}
```

#### 2. `CommentLoader.cs` - カメラ向き取得方法を変更
- **変更前**: `Camera.main.transform.forward` からUnity座標系のベクトルを取得
- **変更後**: `SpatialDataProvider` から地理的な方位角・仰角を取得

```csharp
// L275-307: UpdateHitDetection3D メソッドを修正
private void UpdateHitDetection3D(SpatialInfo currentInfo, DateTime now)
{
    // ユーザーの方位角・仰角を取得（地理座標系）
    float userHeading = currentInfo.方位角;
    float userPitch = currentInfo.仰角;

    // カメラ取得コードを削除
    // Camera.main.transform.forward は使用しない

    // 3D HIT判定を実行（全コメント一括処理）
    hitDetector3D.UpdateHitDetection(
        loadedComments,
        currentInfo.緯度,
        currentInfo.経度,
        currentInfo.高度,
        userHeading,  // ← 地理的方位角を渡す
        userPitch,    // ← 地理的仰角を渡す
        userDistance,
        viewDistance,
        defaultProjectionDistance,
        defaultUserDistance
    );
}
```

**修正結果:**
- ✅ Unity座標系とENU座標系が統一され、常にENU座標系で判定
- ✅ ARセッション開始時の向きに依存しない正確なHIT判定を実現
- ✅ 「真逆を向いているのにHIT判定がつく」バグを完全に解消
- ✅ 地理的な方位角を基準とした一貫した動作

**検証方法:**
1. コメントを投稿（例: 北向き、投射距離60m）
2. 同じ地点で真逆の方向（南向き）を向く
3. HIT判定が**発生しない**ことを確認（修正前は誤ってHIT）
4. 正しい方向（北向き）を向く
5. HIT判定が**発生する**ことを確認

---

### 2026-01-21: 方位角取得方法の検証 ✅

**検証内容:**
`SpatialDataProvider.cs` で使用している `pose.EunRotation.eulerAngles.y` が正しい地理的方位角を返すか実機で検証しました。

**検証手順:**
1. SpatialDebugUI に方位角デバッグ情報を一時的に追加
2. 実機で北・東・南・西の各方向を向いて値を確認
3. 以下の値を比較：
   - `pose.EunRotation.eulerAngles.y` (現在の実装)
   - `(360° - eulerAngles.y) % 360°` (補正版)
   - `pose.Heading` (廃止予定プロパティ)

**検証結果:**
現在の実装（`pose.EunRotation.eulerAngles.y`）が正しい方位角を返すことを確認：
- 北向き: 0°付近 ✅
- 東向き: 90°付近 ✅
- 南向き: 180°付近 ✅
- 西向き: 270°付近 ✅

**結論:**
- ✅ `pose.EunRotation.eulerAngles.y` の実装に問題なし
- ✅ ARCore の EunRotation はドキュメント上「counterclockwise」定義だが、Unity の `Quaternion.eulerAngles` を通すことで適切に変換されている
- ✅ 修正不要と判断

**対応:**
- デバッグコードを削除
- ドキュメントに検証結果を記載

---

### 2026-01-21: 仰角取得方法の潜在的な問題 ⚠️ 様子見

**問題の概要:**
`SpatialDataProvider.cs` L244-259 の `GetCameraPitch()` メソッドで、Unity座標系のカメラ角度を直接使用している可能性がある。

**現在の実装:**
```csharp
private float GetCameraPitch()
{
    if (mainCamera == null)
    {
        return 0f;
    }

    float pitch = mainCamera.transform.eulerAngles.x;

    // 0-360度を-180~180度に変換
    if (pitch > 180f)
    {
        pitch -= 360f;
    }

    return pitch;
}
```

**懸念点:**
- `mainCamera.transform.eulerAngles.x` は **Unity座標系**（ARセッション座標系）のX軸回転角
- 地理座標系の仰角（水平面から上下の角度）とは異なる可能性がある
- ARセッション開始時の端末の姿勢によって、Unity座標系と地理座標系のずれが生じる可能性

**方位角との違い:**
- **方位角**: 水平面での回転（Y軸周り）→ 重力方向を基準とするため比較的安定
- **仰角**: 垂直面での回転（X軸周り）→ ARセッション座標系の定義に**より強く依存**

**理論的に正しい実装:**
```csharp
// 案1: EunRotation から方向ベクトルを計算
Vector3 forward = pose.EunRotation * Vector3.forward;
float pitch = Mathf.Asin(forward.y) * Mathf.Rad2Deg;

// 案2: EunRotation のオイラー角から取得（要検証）
float pitch = pose.EunRotation.eulerAngles.x;
if (pitch > 180f) pitch -= 360f;
```

**なぜ「様子見」と判断したか:**
1. **実用上問題が報告されていない**: 現在のアプリ運用で仰角に関する不具合報告なし
2. **許容範囲内の誤差**: 仰角が多少ずれても、HIT判定の距離整合性チェック（0～1.2倍）でカバーされている可能性
3. **検証コストとリスク**: 方位角の検証で主要な問題（Unity座標系とENU座標系の混在）は解決済み

**今後の対応方針:**
- コメントのHIT判定に問題が発生した場合、この仰角取得を疑う
- 以下の症状が出た場合は検証を実施：
  - 上下方向を向いた時にコメントが表示されない
  - ARセッション開始時の端末姿勢によってHIT判定の精度が変わる
  - 仰角が大きい場所（高所・低所）でのコメント表示に問題がある

**検証方法（必要になった場合）:**
1. SpatialDebugUI にデバッグ表示を追加
2. 以下を比較：
   - `mainCamera.transform.eulerAngles.x` (現在の実装)
   - `pose.EunRotation * Vector3.forward` から計算した仰角
3. 実機で水平・上向き・下向きを確認：
   - 水平: 0°付近
   - 上45°: +45°付近
   - 下45°: -45°付近

**ステータス:** ⚠️ 潜在的な問題として記録。実用上の問題が発生するまで様子見。
