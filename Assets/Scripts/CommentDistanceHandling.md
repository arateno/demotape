# コメント距離処理の徹底調査レポート

## 概要

このドキュメントは、コメント投稿から読み込み、HIT判定に至るまでの距離処理の流れを徹底的に調査し、発見された重大な問題を報告するものです。

---

## 目次

1. [距離処理の全体フロー](#距離処理の全体フロー)
2. [各段階での詳細分析](#各段階での詳細分析)
3. [発見された重大な問題](#発見された重大な問題)
4. [問題の影響範囲](#問題の影響範囲)
5. [修正提案](#修正提案)

---

## 距離処理の全体フロー

```
[投稿時]
SpatialDataProvider
  ├─ H距離計測 (ARRaycast)
  ├─ S距離計測 (Physics.Raycast)
  └─ SpatialInfo構造体に格納
        ↓
CommentInputManager.CaptureSnapshot()
  ├─ H距離 ≤ 4m → H距離を使用
  ├─ それ以外 → S距離を使用
  ├─ 60mキャップ適用: Mathf.Min(distance, 60f)
  └─ projectionDistance として保存
        ↓
CommentData
  └─ projectionDistance フィールドに保存
        ↓
Firestore に保存

[読み込み時]
Firestore から読み込み
  ↓
CommentLoader.UpdateHitDetection3D()
  ├─ ユーザーの現在距離を取得
  │   ├─ H距離 ≤ 4m → H距離を使用
  │   └─ それ以外 → S距離を使用
  │   (60mキャップなし)
  └─ CommentHitDetector3D に渡す
        ↓
CommentHitDetector3D.UpdateHitDetection()
  ├─ projectionDistance が -1 → 60m に置換
  ├─ userDistance が -1 → 60m に置換
  └─ 距離整合性チェック: targetDist ≤ userDistance * 1.2
```

---

## 各段階での詳細分析

### 1. コメント投稿時の距離処理

#### ファイル: `SpatialDataProvider.cs`

**H距離（ハードウェア距離）の取得**
- 場所: `SpatialDataProvider.cs:248-272`
- 方法: `ARRaycastManager.Raycast()` を使用
- 成功条件: AR表面が検出された場合
- 失敗時の戻り値: `-1f`

```csharp
// 行248-272
private float MeasureHardwareDistance()
{
    if (raycastManager == null || mainCamera == null)
    {
        return -1f;
    }

    Vector2 screenCenter = new Vector2(Screen.width / 2f, Screen.height / 2f);
    cachedHits.Clear();

    if (raycastManager.Raycast(screenCenter, cachedHits, UnityEngine.XR.ARSubsystems.TrackableType.AllTypes))
    {
        ARRaycastHit hit = cachedHits[0];
        float distance = Vector3.Distance(mainCamera.transform.position, hit.pose.position);
        return distance;
    }

    return -1f;  // ← 失敗時は-1
}
```

**S距離（ソフトウェア距離）の取得**
- 場所: `SpatialDataProvider.cs:227-243`
- 方法: `Physics.Raycast()` を使用
- 成功条件: 3Dモデルが検出された場合
- 失敗時の戻り値: `-1f`

```csharp
// 行227-243
private float MeasureSoftwareDistance()
{
    if (mainCamera == null)
    {
        return -1f;
    }

    Ray ray = new Ray(mainCamera.transform.position, mainCamera.transform.forward);
    RaycastHit hit;

    if (Physics.Raycast(ray, out hit, maxRayDistance))
    {
        return hit.distance;
    }

    return -1f;  // ← 失敗時は-1
}
```

#### ファイル: `CommentInputManager.cs`

**投射距離の決定ロジック**
- 場所: `CommentInputManager.cs:239-261`
- hardwareDistanceThreshold: `4m` (デフォルト値)

```csharp
// 行239-251
float projectionDistance = -1f;
float threshold = spatialDataProvider != null ? spatialDataProvider.hardwareDistanceThreshold : 4f;

if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= threshold)
{
    projectionDistance = Mathf.Min(info.ハードウェア距離, 60f);  // ← 60mキャップ
}
else if (info.ソフトウェア距離 >= 0)
{
    projectionDistance = Mathf.Min(info.ソフトウェア距離, 60f);  // ← 60mキャップ
}
// それ以外の場合、projectionDistanceは-1のまま
```

**重要な観察点:**
- H距離が4m以下の場合のみH距離を使用
- H距離が4mを超える、または取得失敗の場合はS距離を使用
- どちらも取得できない場合は `-1` が保存される
- 取得できた場合は60mキャップが適用される

---

### 2. コメント読み込み時の距離処理

#### ファイル: `CommentLoader.cs`

**ユーザーの現在距離の取得**
- 場所: `CommentLoader.cs:284-295`

```csharp
// 行284-295
float userDistance = -1f;
float threshold = spatialDataProvider != null ? spatialDataProvider.hardwareDistanceThreshold : 4f;

if (currentInfo.ハードウェア距離 >= 0 && currentInfo.ハードウェア距離 <= threshold)
{
    userDistance = currentInfo.ハードウェア距離;  // ← 60mキャップなし
}
else if (currentInfo.ソフトウェア距離 >= 0)
{
    userDistance = currentInfo.ソフトウェア距離;  // ← 60mキャップなし
}
// それ以外の場合、userDistanceは-1のまま
```

**重要な観察点:**
- 投稿時と同じ閾値（4m）を使用
- **60mキャップが適用されない**（投稿時との重大な差異）
- 距離が取得できない場合は `-1` のまま

**HIT判定器への引き渡し**
- 場所: `CommentLoader.cs:298-309`

```csharp
// 行298-309
hitDetector3D.UpdateHitDetection(
    loadedComments,
    currentInfo.緯度,
    currentInfo.経度,
    currentInfo.高度,
    userHeading,
    userPitch,
    userDistance,          // ← -1 の可能性あり
    viewDistance,          // ← 100m (デフォルト)
    defaultProjectionDistance,  // ← 60m (デフォルト)
    defaultUserDistance    // ← 60m (デフォルト)
);
```

---

### 3. HIT判定での距離の使用

#### ファイル: `CommentHitDetector3D.cs`

**デフォルト値の適用**
- 場所: `CommentHitDetector3D.cs:51-54`, `88-89`

```csharp
// 行51-54: コメントのprojectionDistanceが-1の場合
float effectiveProjectionDistance = comment.projectionDistance > 0f
    ? comment.projectionDistance
    : defaultProjectionDistance;  // ← 60m

// 行88-89: ユーザーのdistanceが-1の場合
float effectiveUserDistance = userDistance > 0f ? userDistance : defaultUserDistance;  // ← 60m
```

**距離整合性チェック**
- 場所: `CommentHitDetector3D.cs:86-95`

```csharp
// 行86-95
if (dot >= _cosHalfFov)
{
    // ユーザーの距離が無効な場合、デフォルト値を使用
    float effectiveUserDistance = userDistance > 0f ? userDistance : defaultUserDistance;

    float targetDist = toTarget.magnitude;
    // 許容範囲: 0～1.2倍（直近でも視界に入るため下限なし）
    bool distanceMatch = targetDist <= effectiveUserDistance * 1.2f;

    comment.isHit = distanceMatch;
}
```

**重要な観察点:**
- コメントのprojectionDistanceが `-1` → `60m` に置換
- ユーザーのdistanceが `-1` → `60m` に置換
- 距離整合性チェック: `targetDist ≤ effectiveUserDistance * 1.2`
- 上限は1.2倍、下限なし（0m～）

---

## 発見された重大な問題

### 問題1: 60mキャップの不整合

**問題の詳細:**

投稿時と読み込み時で60mキャップの適用が異なります。

- **投稿時**: `Mathf.Min(distance, 60f)` が適用される
  - 場所: `CommentInputManager.cs:246`, `250`
- **読み込み時**: キャップが適用されない
  - 場所: `CommentLoader.cs:290`, `294`

**具体的なシナリオ:**

```
ケース1: S距離が100mで投稿
----------------------------------------
投稿時:
  S距離 = 100m
  projectionDistance = Mathf.Min(100, 60) = 60m ← DBに保存

読み込み時:
  ユーザーが100m先を見ている
  userDistance = 100m (キャップなし)

  HIT判定:
    targetDist = 60m
    effectiveUserDistance = 100m
    distanceMatch = (60 <= 100 * 1.2) = (60 <= 120) = true ✓

結果: HITする（正しい）
```

```
ケース2: 50m先に投稿されたコメントを100m先から見る
--------------------------------------------------------
投稿時:
  S距離 = 50m
  projectionDistance = 50m

読み込み時:
  ユーザーが100m先を見ている
  userDistance = 100m

  HIT判定:
    targetDist = 50m
    effectiveUserDistance = 100m
    distanceMatch = (50 <= 100 * 1.2) = (50 <= 120) = true ✓

結果: HITする（誤検知の可能性）
```

**影響:**
- 投稿時の60mキャップにより、実際の距離情報が失われる
- ユーザーが100m先を見ていても、60mで保存されたコメントが1.2倍（72m）の範囲内と判定される
- 距離整合性チェックが実質的に機能しない可能性がある

---

### 問題2: デフォルト値による誤マッチング

**問題の詳細:**

両方の距離が `-1` の場合、デフォルト値 `60m` が使用され、必ずマッチしてしまいます。

**具体的なシナリオ:**

```
投稿時:
  H距離 = -1 (取得失敗)
  S距離 = -1 (取得失敗)
  projectionDistance = -1 ← DBに保存

読み込み時:
  H距離 = -1 (取得失敗)
  S距離 = -1 (取得失敗)
  userDistance = -1

  HIT判定:
    effectiveProjectionDistance = 60m (デフォルト)
    effectiveUserDistance = 60m (デフォルト)

    コメント投射点が視野内にあり、
    targetDist = 仮に40mとすると
    distanceMatch = (40 <= 60 * 1.2) = (40 <= 72) = true ✓

結果: 距離情報がないのにHITする（誤検知）
```

**場所:**
- `CommentLoader.cs:33-36` - デフォルト値の定義
- `CommentHitDetector3D.cs:52-54`, `88-89` - デフォルト値の適用

**影響:**
- 距離情報が全く取得できない環境でも、コメントがHITしてしまう
- ユーザーが実際に何m先を見ているか不明なのに、60mと仮定して判定される
- 信頼性の低い判定が行われる

---

### 問題3: 距離整合性チェックの上限値の妥当性

**問題の詳細:**

距離整合性チェックの許容範囲が `0～1.2倍` ですが、この1.2倍が妥当かどうか検証が必要です。

**場所:**
- `CommentHitDetector3D.cs:93`

```csharp
bool distanceMatch = targetDist <= effectiveUserDistance * 1.2f;
```

**考察:**

1. **1.2倍の根拠が不明**
   - なぜ1.2倍（20%の誤差許容）なのか、コード内に説明がない
   - 測定誤差を考慮した値と思われるが、実測データに基づいているか不明

2. **下限なしの妥当性**
   - 0m～の範囲を許容しているが、これは正しい
   - コメントがユーザーより手前にある場合も視界に入るため

3. **60mキャップとの相互作用**
   - 投稿時に60mで丸められた値に対して1.2倍するため、実質72mまで許容
   - 100m先の物体を60mで保存 → 72mまでHIT → 本来の100mには届かない

**影響:**
- 1.2倍の値が小さすぎると、正常なコメントがHITしない
- 1.2倍の値が大きすぎると、遠すぎるコメントがHITしてしまう
- 現状の値が最適かどうか不明

---

### 問題4: hardwareDistanceThreshold（4m）の妥当性

**問題の詳細:**

H距離とS距離の切り替え閾値が `4m` ですが、この値が投稿時と読み込み時で一貫して使われているか、また妥当な値かどうか要検証です。

**場所:**
- `SpatialDataProvider.cs:26` - デフォルト値定義
- `CommentInputManager.cs:242` - 投稿時の使用
- `CommentLoader.cs:286` - 読み込み時の使用

**観察点:**

1. **投稿時と読み込み時で同じ値を使用** ✓
   - 両方で `spatialDataProvider.hardwareDistanceThreshold` を参照
   - 一貫性は保たれている

2. **4mという値の妥当性**
   - H距離（ARRaycast）は近距離で精度が高い
   - S距離（Physics.Raycast）は遠距離で使える
   - 4mは妥当な切り替えポイントの可能性が高いが、実測データが必要

3. **H距離が4mを超える場合の挙動**
   ```
   例: H距離 = 5m、S距離 = 10m
   → H距離が閾値を超えるため、S距離（10m）を使用
   → 投稿時: Mathf.Min(10, 60) = 10m
   ```

**影響:**
- 4mという閾値自体は一貫しているため、問題は小さい
- ただし、4m～60mの範囲でH距離とS距離のどちらを使うべきかの検証が必要
- H距離が5mで取得できていても、閾値超過でS距離を使う設計は要検討

---

### 問題5: 投射距離が-1の場合の保存

**問題の詳細:**

距離が取得できない場合、`projectionDistance = -1` がFirestoreに保存されます。

**場所:**
- `CommentInputManager.cs:241` - 初期値として-1を設定
- `CommentInputManager.cs:244-251` - 条件を満たさない場合は-1のまま

```csharp
// 行239-251
float projectionDistance = -1f;
float threshold = spatialDataProvider != null ? spatialDataProvider.hardwareDistanceThreshold : 4f;

if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= threshold)
{
    projectionDistance = Mathf.Min(info.ハードウェア距離, 60f);
}
else if (info.ソフトウェア距離 >= 0)
{
    projectionDistance = Mathf.Min(info.ソフトウェア距離, 60f);
}
// ← ここでprojectionDistanceが-1のままの可能性

// 行254-260
currentSnapshot = new CommentSnapshot(
    info.緯度,
    info.経度,
    info.高度,
    info.方位角,
    info.仰角,
    projectionDistance  // ← -1がそのまま保存される
);
```

**問題のシナリオ:**

```
投稿時:
  室内、またはAR表面検出失敗
  H距離 = -1
  S距離 = -1 (3Dモデルもない)

  → projectionDistance = -1 でスナップショット作成
  → CommentData.projectionDistance = -1 でFirestoreに保存

読み込み時:
  HIT判定で defaultProjectionDistance (60m) に置換される
```

**影響:**
- 距離情報が全くない状態で投稿されたコメントが、60mと仮定されてしまう
- 実際は10m先に投稿されたのか、100m先に投稿されたのか区別できない
- デフォルト値依存により、誤検知のリスクが高まる

**改善案:**
- 距離が取得できない場合、投稿自体を拒否する
- または、明示的に「距離不明」フラグを立てる

---

### 問題6: viewDistance（100m）との関係

**問題の詳細:**

最大視認距離 `viewDistance = 100m` が設定されていますが、投稿時の60mキャップと矛盾しています。

**場所:**
- `CommentLoader.cs:40` - viewDistanceの定義
- `CommentHitDetector3D.cs:73-79` - 距離判定での使用

```csharp
// CommentLoader.cs:40
public float viewDistance = 100f;

// CommentHitDetector3D.cs:73-79
float distSq = toTarget.sqrMagnitude;
float viewDistanceSq = viewDistance * viewDistance;
if (distSq > viewDistanceSq)
{
    comment.isHit = false;
    continue;
}
```

**矛盾点:**

```
投稿時:
  100m先に投稿
  projectionDistance = Mathf.Min(100, 60) = 60m

読み込み時:
  ユーザーが100m先を見ている
  viewDistance = 100m なので、距離判定はパス

  しかし、コメントの投射距離は60mで保存されている
  targetDist ≈ 100m (実際の投射点)
  effectiveUserDistance = 100m
  distanceMatch = (100 <= 100 * 1.2) = true

  → HITする可能性がある
```

**問題:**
- 60mを超える距離で投稿されたコメントの情報が失われている
- viewDistanceを100mに設定しても、投稿時の60mキャップで制限されてしまう
- システムとして、60m～100mの範囲のコメントを適切に扱えない

**改善案:**
- 60mキャップを削除し、viewDistance（100m）まで保存する
- または、viewDistanceを60mに合わせる

---

## 問題の影響範囲

### ユーザー体験への影響

1. **誤検知（False Positive）**
   - 距離情報がないコメントが60mと仮定されてHITする
   - 遠すぎる/近すぎるコメントが表示されてしまう
   - ユーザーの意図しない位置でコメントが流れる

2. **見逃し（False Negative）**
   - 60mを超えて投稿されたコメントが、適切にHITしない可能性
   - 距離整合性チェックが厳しすぎる場合、正常なコメントが表示されない

3. **不整合な挙動**
   - 投稿時と読み込み時で距離の扱いが異なるため、予測不可能な挙動
   - 同じ場所から同じ方向を見ても、表示されるコメントが変わる可能性

### システムの信頼性への影響

1. **データの不完全性**
   - `-1` で保存された距離情報は、後から復元できない
   - 60mを超える距離情報が失われる

2. **デフォルト値への依存**
   - 実測データではなく、仮定値（60m）で判定が行われる
   - 環境によって挙動が大きく変わる

3. **保守性の低下**
   - 60mキャップと100m viewDistanceの矛盾
   - hardwareDistanceThreshold（4m）と他の閾値の関係が不明瞭

---

## 修正提案

### 提案1: 60mキャップの削除（推奨）

**目的:** 投稿時と読み込み時の距離処理を統一し、情報の損失を防ぐ

**変更内容:**

#### ファイル: `CommentInputManager.cs:246`, `250`

**変更前:**
```csharp
if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= threshold)
{
    projectionDistance = Mathf.Min(info.ハードウェア距離, 60f);
}
else if (info.ソフトウェア距離 >= 0)
{
    projectionDistance = Mathf.Min(info.ソフトウェア距離, 60f);
}
```

**変更後:**
```csharp
if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= threshold)
{
    projectionDistance = info.ハードウェア距離;
}
else if (info.ソフトウェア距離 >= 0)
{
    projectionDistance = info.ソフトウェア距離;
}
```

**メリット:**
- 距離情報が正確に保存される
- viewDistance（100m）と整合性が取れる
- データの再利用性が向上

**デメリット:**
- 既存のコメントとの互換性が失われる（60mでキャップされたデータが残る）
- 非常に遠い距離が保存される可能性（1000m等）

**対策:**
- Firestore保存時にバリデーションを追加（例: 0～100mの範囲チェック）
- viewDistanceを超える値は保存時に丸める

---

### 提案2: デフォルト値の使用を制限

**目的:** 距離情報がない場合に誤検知を防ぐ

**変更内容:**

#### ファイル: `CommentHitDetector3D.cs`

**変更前:**
```csharp
// 行51-54
float effectiveProjectionDistance = comment.projectionDistance > 0f
    ? comment.projectionDistance
    : defaultProjectionDistance;

// 行88-89
float effectiveUserDistance = userDistance > 0f ? userDistance : defaultUserDistance;
```

**変更後:**
```csharp
// コメントの距離が無効な場合はスキップ
if (comment.projectionDistance <= 0f)
{
    comment.isHit = false;
    continue;
}

float effectiveProjectionDistance = comment.projectionDistance;

// ユーザーの距離が無効な場合はスキップ
if (userDistance <= 0f)
{
    comment.isHit = false;
    continue;
}

float effectiveUserDistance = userDistance;
```

**メリット:**
- 距離情報がない場合、明示的にHITしないようにする
- デフォルト値による誤検知を防ぐ
- システムの挙動が明確になる

**デメリット:**
- 距離情報が取得できない環境では、コメントが全く表示されない
- ユーザー体験が悪化する可能性

**対策:**
- 投稿時に距離が取得できない場合、警告を表示し、投稿を拒否する
- または、「距離不明」フラグを立て、別の判定ロジックを用いる

---

### 提案3: 投稿時のバリデーション強化

**目的:** 不完全なデータの投稿を防ぐ

**変更内容:**

#### ファイル: `CommentInputManager.cs:133-141`

**変更前:**
```csharp
// スナップショットが無効な場合は処理をスキップ
if (!currentSnapshot.IsValid)
{
    Debug.LogWarning("CommentInputManager: スナップショットが無効です。位置情報が取得できていません。");
    ClearInput();
    return;
}
```

**変更後:**
```csharp
// スナップショットが無効な場合は処理をスキップ
if (!currentSnapshot.IsValid)
{
    Debug.LogWarning("CommentInputManager: スナップショットが無効です。位置情報が取得できていません。");
    ClearInput();
    return;
}

// 距離情報が取得できていない場合は警告
if (currentSnapshot.投射距離 <= 0f)
{
    Debug.LogError("CommentInputManager: 距離情報が取得できていません。投稿できません。");
    // ユーザーに通知（例: NotificationLog.AddLog）
    NotificationLog.AddLog("距離情報が取得できないため、投稿できません。");
    ClearInput();
    return;
}

// 距離が異常に大きい場合も警告
if (currentSnapshot.投射距離 > 100f)
{
    Debug.LogWarning($"CommentInputManager: 距離が大きすぎます（{currentSnapshot.投射距離:F1}m）。100mに制限します。");
    // スナップショットを作り直すか、CommentDataで丸める
}
```

**メリット:**
- 不完全なデータがDBに保存されない
- ユーザーに明確なフィードバックを提供
- データの品質が向上

**デメリット:**
- 投稿できないケースが増える
- ユーザー体験が悪化する可能性

**対策:**
- 距離取得のリトライ機能を追加
- S距離とH距離の取得条件を見直し、成功率を上げる

---

### 提案4: 距離整合性チェックの見直し

**目的:** 1.2倍という値が妥当かどうか検証し、必要に応じて調整

**変更内容:**

#### ファイル: `CommentHitDetector3D.cs:93`

**変更前:**
```csharp
bool distanceMatch = targetDist <= effectiveUserDistance * 1.2f;
```

**変更後（案1: 許容範囲を広げる）:**
```csharp
// 許容範囲: 0～1.5倍（測定誤差を考慮）
bool distanceMatch = targetDist <= effectiveUserDistance * 1.5f;
```

**変更後（案2: 上下限を設定）:**
```csharp
// 許容範囲: 0.5～1.5倍（遠すぎる/近すぎるを排除）
bool distanceMatch = (targetDist >= effectiveUserDistance * 0.5f) &&
                     (targetDist <= effectiveUserDistance * 1.5f);
```

**検証方法:**
- 実機テストでログを記録し、targetDistとeffectiveUserDistanceの分布を分析
- 誤検知/見逃しのケースを収集し、最適な係数を決定

**メリット:**
- 実測データに基づいた値に調整できる
- 誤検知と見逃しのバランスを最適化

**デメリット:**
- 実測データの収集に時間がかかる
- 環境（屋内/屋外）によって最適値が異なる可能性

---

### 提案5: viewDistanceと60mキャップの統一

**目的:** システム全体で一貫した距離制限を設ける

**変更内容:**

#### オプション1: 60mに統一

- `CommentLoader.cs:40` の `viewDistance` を `60f` に変更
- 投稿時の60mキャップは維持
- システム全体で60mを最大距離とする

**メリット:**
- 実装が簡単
- 投稿時と読み込み時で一貫性がある

**デメリット:**
- 60mより遠いコメントが表示されない
- viewDistanceの意味がなくなる

#### オプション2: 100mに統一（推奨）

- 投稿時の60mキャップを削除（提案1と併用）
- `viewDistance = 100m` を維持
- システム全体で100mを最大距離とする

**メリット:**
- より広い範囲でコメントを表示できる
- viewDistanceが意味を持つ

**デメリット:**
- 既存のコメントとの互換性問題
- Firebaseクエリの範囲も調整が必要

---

### 提案6: 距離取得の成功率向上

**目的:** `-1` になるケースを減らし、デフォルト値依存を回避

**変更内容:**

#### ファイル: `SpatialDataProvider.cs`

- H距離とS距離の測定条件を見直す
- maxRayDistance（1000m）が適切か検証
- Raycastの頻度を上げる（複数フレームでリトライ）
- 成功率をログに記録し、改善効果を測定

**例: リトライ機能の追加**
```csharp
private float MeasureHardwareDistanceWithRetry(int maxRetries = 3)
{
    for (int i = 0; i < maxRetries; i++)
    {
        float distance = MeasureHardwareDistance();
        if (distance > 0f)
        {
            return distance;
        }
    }
    return -1f;
}
```

**メリット:**
- 距離取得の成功率が上がる
- `-1` の発生頻度が減る
- デフォルト値に依存しないシステムに近づく

**デメリット:**
- リトライによるパフォーマンス低下の可能性
- それでも失敗するケースは残る

---

## まとめ

### 発見された問題の優先度

| 優先度 | 問題 | 影響 | 修正難易度 |
|--------|------|------|-----------|
| 🔴 高 | 問題1: 60mキャップの不整合 | 距離情報の損失、誤検知 | 低 |
| 🔴 高 | 問題2: デフォルト値による誤マッチング | 信頼性の低下、誤検知 | 中 |
| 🟡 中 | 問題5: 投射距離が-1の場合の保存 | データの不完全性 | 低 |
| 🟡 中 | 問題6: viewDistanceとの矛盾 | システム設計の不整合 | 低 |
| 🟢 低 | 問題3: 1.2倍の妥当性 | 最適化の余地 | 高 |
| 🟢 低 | 問題4: hardwareDistanceThreshold | 検証が必要 | 高 |

### 推奨修正アクション

**フェーズ1: 緊急対応（即座に実施）**
1. 提案1: 60mキャップの削除
2. 提案5: viewDistanceと統一（100mに統一）
3. 提案3: 投稿時のバリデーション強化

**フェーズ2: 改善対応（実測データ収集後）**
1. 提案2: デフォルト値の使用を制限
2. 提案4: 距離整合性チェックの見直し（実測データに基づく）
3. 提案6: 距離取得の成功率向上

**フェーズ3: 最適化対応（長期）**
1. 問題4: hardwareDistanceThresholdの検証と調整
2. 環境別（屋内/屋外）の最適化

---

## 参考: 距離処理の推奨フロー（修正後）

```
[投稿時]
SpatialDataProvider
  ├─ H距離計測 (ARRaycast)
  ├─ S距離計測 (Physics.Raycast)
  └─ SpatialInfo構造体に格納
        ↓
CommentInputManager.CaptureSnapshot()
  ├─ H距離 ≤ 4m → H距離を使用
  ├─ それ以外 → S距離を使用
  ├─ 距離が-1 → エラー、投稿拒否 ← NEW
  ├─ 距離が100mを超える → 100mに丸める ← NEW
  └─ projectionDistance として保存（キャップなし） ← CHANGED
        ↓
CommentData
  └─ projectionDistance フィールドに保存
        ↓
Firestore に保存

[読み込み時]
Firestore から読み込み
  ↓
CommentLoader.UpdateHitDetection3D()
  ├─ ユーザーの現在距離を取得
  │   ├─ H距離 ≤ 4m → H距離を使用
  │   └─ それ以外 → S距離を使用
  └─ CommentHitDetector3D に渡す
        ↓
CommentHitDetector3D.UpdateHitDetection()
  ├─ projectionDistance が -1 → スキップ ← CHANGED
  ├─ userDistance が -1 → スキップ ← CHANGED
  └─ 距離整合性チェック: targetDist ≤ userDistance * 1.2（要調整）
```

---

## ドキュメント作成日時

- 作成日: 2026-01-21
- 対象コミット: c116ee8
- 調査対象ファイル:
  - `/Users/xeramiya/xenostring/demotape/Assets/Scripts/CommentInputManager.cs`
  - `/Users/xeramiya/xenostring/demotape/Assets/Scripts/CommentLoader.cs`
  - `/Users/xeramiya/xenostring/demotape/Assets/Scripts/CommentHitDetector3D.cs`
  - `/Users/xeramiya/xenostring/demotape/Assets/Scripts/SpatialDataProvider.cs`
  - `/Users/xeramiya/xenostring/demotape/Assets/Scripts/CommentData.cs`
  - `/Users/xeramiya/xenostring/demotape/Assets/Scripts/CommentSnapshot.cs`
  - `/Users/xeramiya/xenostring/demotape/Assets/Scripts/SpatialInfo.cs`
