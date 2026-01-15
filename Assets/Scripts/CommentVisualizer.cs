using UnityEngine;
using TMPro;
using System.Collections.Generic;
using CesiumForUnity;
using Unity.Mathematics;

/// <summary>
/// コメントをAR空間に視覚化する
/// </summary>
public class CommentVisualizer : MonoBehaviour
{
    [Header("Components")]
    [Tooltip("Cesium Georeference")]
    public CesiumGeoreference cesiumGeoreference;

    [Tooltip("Comment Loader")]
    public CommentLoader commentLoader;

    [Tooltip("Spatial Data Provider（現在位置取得用）")]
    public SpatialDataProvider spatialDataProvider;

    [Tooltip("カメラ（ビルボード用）")]
    public Camera mainCamera;

    [Header("Prefabs")]
    [Tooltip("矢印のプレハブ（なければ自動生成）")]
    public GameObject arrowPrefab;

    [Header("Visual Settings")]
    [Tooltip("矢印用マテリアル（推奨：Inspectorで設定）")]
    public Material arrowMaterial;

    [Tooltip("矢印の太さ（直径）")]
    public float arrowThickness = 0.05f;

    [Tooltip("矢印の色（マテリアル未設定時のみ使用）")]
    public Color arrowColor = Color.yellow;

    [Tooltip("矢印の最小長さ（投射距離が短い場合）")]
    public float minArrowLength = 0.5f;

    [Tooltip("矢印先端の円錐の長さ（矢印の長さに対する比率）")]
    public float arrowHeadRatio = 0.2f;

    [Tooltip("テキストのフォント")]
    public TMP_FontAsset textFont;

    [Tooltip("テキストのサイズ")]
    public float textSize = 4f;

    [Tooltip("テキストの色")]
    public Color textColor = Color.white;

    [Tooltip("テキストの背景色")]
    public Color textBackgroundColor = new Color(0, 0, 0, 0.7f);

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    // 生成したコメントオブジェクトのリスト
    private List<GameObject> commentObjects = new List<GameObject>();

    // 前回読み込んだコメント数（無限ループ防止）
    private int lastCommentCount = -1;

    void Start()
    {
        if (mainCamera == null)
        {
            mainCamera = Camera.main;
        }
    }

    void Update()
    {
        // CommentLoaderから最新のコメントを取得して視覚化
        if (commentLoader != null)
        {
            UpdateVisualization();
        }

        // ビルボード更新（テキストを常にカメラの方向に向ける）
        UpdateBillboards();
    }

    /// <summary>
    /// コメントの視覚化を更新
    /// </summary>
    private void UpdateVisualization()
    {
        List<CommentData> comments = commentLoader.LoadedComments;

        // 前回と同じコメント数なら何もしない（無限ループ防止）
        if (comments.Count == lastCommentCount)
        {
            return;
        }

        // コメント数が変わっていたら再生成
        Debug.Log($"<color=red>!!! コメント数変化検知: {lastCommentCount}件 → {comments.Count}件 - 再生成します</color>");

        lastCommentCount = comments.Count;

        ClearVisualization();
        CreateVisualization(comments);
    }

    /// <summary>
    /// コメントの視覚化を作成
    /// </summary>
    private void CreateVisualization(List<CommentData> comments)
    {
        if (spatialDataProvider == null)
        {
            Debug.LogWarning("CommentVisualizer: SpatialDataProvider が設定されていません");
            return;
        }

        // 現在位置を取得
        SpatialInfo currentInfo = spatialDataProvider.CurrentSpatialInfo;

        // 位置情報が無効な場合はスキップ
        if (currentInfo.緯度 == 0.0 && currentInfo.経度 == 0.0)
        {
            if (showDebugLog)
            {
                Debug.LogWarning("CommentVisualizer: 現在位置が取得できていません");
            }
            return;
        }

        if (showDebugLog)
        {
            Debug.Log($"<color=cyan>=== コメント視覚化開始: {comments.Count}件 ===</color>");
            Debug.Log($"<color=magenta>【表示時の現在位置（基準点）】</color>");
            Debug.Log($"  緯度: {currentInfo.緯度:F8}");
            Debug.Log($"  経度: {currentInfo.経度:F8}");
            Debug.Log($"  高度: {currentInfo.高度:F2}m");

            if (cesiumGeoreference != null)
            {
                Debug.Log($"<color=magenta>【Cesium Georeference原点】</color>");
                Debug.Log($"  緯度: {cesiumGeoreference.latitude:F8}");
                Debug.Log($"  経度: {cesiumGeoreference.longitude:F8}");
                Debug.Log($"  高度: {cesiumGeoreference.height:F2}m");
            }
        }

        int index = 0;
        foreach (CommentData comment in comments)
        {
            if (showDebugLog)
            {
                Debug.Log($"<color=yellow>--- [表示時] コメント[{index}] ---</color>");
                Debug.Log($"  内容: \"{comment.comment}\"");
                Debug.Log($"<color=yellow>【DBから読み込んだ座標】</color>");
                Debug.Log($"  緯度: {comment.latitude:F8}");
                Debug.Log($"  経度: {comment.longitude:F8}");
                Debug.Log($"  高度: {comment.altitude:F2}m");
                Debug.Log($"  方位角: {comment.heading:F2}°");
                Debug.Log($"  仰角: {comment.pitch:F2}°");
                Debug.Log($"  投射距離: {comment.projectionDistance:F2}m");
            }

            GameObject commentObj = CreateCommentObject(comment, currentInfo);
            if (commentObj != null)
            {
                commentObjects.Add(commentObj);
            }

            index++;
        }

        if (showDebugLog)
        {
            Debug.Log($"<color=cyan>コメント視覚化完了: {commentObjects.Count}件のオブジェクト生成</color>");
        }
    }

    /// <summary>
    /// 単一のコメントオブジェクトを作成
    /// </summary>
    private GameObject CreateCommentObject(CommentData comment, SpatialInfo currentInfo)
    {
        // 親オブジェクト作成
        GameObject commentObj = new GameObject($"Comment: {comment.comment}");
        commentObj.transform.parent = transform;

        // コメントの緯度経度高度をUnity座標に変換
        Vector3 arrowBasePosition;

        // 現在位置からの相対位置を計算
        Vector3 relativePosition = CalculateRelativePosition(
            currentInfo.緯度, currentInfo.経度, currentInfo.高度,
            comment.latitude, comment.longitude, comment.altitude
        );

        // 【テスト】2つの方法を比較
        if (cesiumGeoreference != null)
        {
            try
            {
                // 方法1: Cesium API使用
                Unity.Mathematics.double3 llh = new Unity.Mathematics.double3(
                    comment.longitude,
                    comment.latitude,
                    comment.altitude
                );
                Unity.Mathematics.double3 ecefPosition = CesiumWgs84Ellipsoid.LongitudeLatitudeHeightToEarthCenteredEarthFixed(llh);
                Unity.Mathematics.double3 unityPosition = cesiumGeoreference.TransformEarthCenteredEarthFixedPositionToUnity(ecefPosition);

                Vector3 cesiumMethod = new Vector3(
                    (float)unityPosition.x,
                    (float)unityPosition.y,
                    (float)unityPosition.z
                );

                if (showDebugLog)
                {
                    Debug.Log($"<color=orange>【座標変換比較】</color>");
                    Debug.Log($"  Cesium API方式: {cesiumMethod}");
                    Debug.Log($"  相対位置方式: {relativePosition}");
                    Debug.Log($"  カメラ位置: {mainCamera?.transform.position ?? Vector3.zero}");
                    Debug.Log($"  相対位置+カメラ: {(mainCamera?.transform.position ?? Vector3.zero) + relativePosition}");
                    Debug.Log($"  差分: {Vector3.Distance(cesiumMethod, (mainCamera?.transform.position ?? Vector3.zero) + relativePosition):F2}m");
                }

                // とりあえず相対位置方式を使用
                arrowBasePosition = (mainCamera != null)
                    ? mainCamera.transform.position + relativePosition
                    : relativePosition;
            }
            catch (System.Exception e)
            {
                Debug.LogError($"Cesium API変換エラー: {e.Message}");
                arrowBasePosition = (mainCamera != null)
                    ? mainCamera.transform.position + relativePosition
                    : relativePosition;
            }
        }
        else
        {
            // Cesium Georeferenceがない場合
            arrowBasePosition = (mainCamera != null)
                ? mainCamera.transform.position + relativePosition
                : relativePosition;
        }

        commentObj.transform.position = arrowBasePosition;

        if (showDebugLog)
        {
            Debug.Log($"<color=lime>【座標変換の詳細】</color>");
            Debug.Log($"  緯度経度高度: ({comment.latitude:F8}, {comment.longitude:F8}, {comment.altitude:F2}m)");
            Debug.Log($"  Unity座標: {arrowBasePosition}");
            Debug.Log($"  カメラ位置: {mainCamera?.transform.position ?? Vector3.zero}");
            Debug.Log($"  カメラからの距離: {Vector3.Distance(arrowBasePosition, mainCamera?.transform.position ?? Vector3.zero):F2}m");
        }

        // 方位角・仰角から方向ベクトルを計算
        Vector3 direction = HeadingPitchToDirection(comment.heading, comment.pitch);

        // 矢印の長さを決定（最小長さを保証）
        float arrowLength = Mathf.Max(comment.projectionDistance, minArrowLength);

        // デバッグログ
        if (showDebugLog)
        {
            Debug.Log($"矢印作成: 投射距離={comment.projectionDistance:F2}m, 矢印長さ={arrowLength:F2}m, 方位角={comment.heading:F1}°, 仰角={comment.pitch:F1}°");
            Debug.Log($"  根本位置: {arrowBasePosition}");
            Debug.Log($"  方向: {direction}");
        }

        // 矢印を作成
        GameObject arrow = CreateArrow(commentObj.transform, direction, arrowLength);

        // テキストを作成（矢印の根本の真上0.2mに配置）
        // commentObjの位置がarrowBasePosition（矢印の根本）なので、localPositionで上方向に配置
        GameObject textObj = CreateText(commentObj.transform, comment.comment, Vector3.up * 0.2f);

        if (showDebugLog)
        {
            Debug.Log($"<color=magenta>=== コメントオブジェクト作成完了 ===</color>");
            Debug.Log($"  コメント: \"{comment.comment}\"");
            Debug.Log($"  矢印根本: {arrowBasePosition}");
            Debug.Log($"  テキスト位置: {textObj.transform.position}");
        }

        return commentObj;
    }

    /// <summary>
    /// 2地点間の相対位置を計算（現在位置基準）
    /// </summary>
    private Vector3 CalculateRelativePosition(
        double currentLat, double currentLon, double currentAlt,
        double targetLat, double targetLon, double targetAlt)
    {
        // 緯度経度の差をメートルに変換
        // 簡易計算: 1度の緯度 ≈ 111,000m, 1度の経度 ≈ 111,000m * cos(緯度)
        const double metersPerDegreeLat = 111000.0;
        double metersPerDegreeLon = 111000.0 * System.Math.Cos(currentLat * System.Math.PI / 180.0);

        // 相対距離を計算（メートル）
        double deltaX = (targetLon - currentLon) * metersPerDegreeLon; // 東西方向
        double deltaZ = (targetLat - currentLat) * metersPerDegreeLat; // 南北方向
        double deltaY = targetAlt - currentAlt; // 上下方向

        // Unity座標系に変換（X=東, Y=上, Z=北）
        return new Vector3((float)deltaX, (float)deltaY, (float)deltaZ);
    }

    /// <summary>
    /// 方位角と仰角から方向ベクトルを計算
    /// </summary>
    private Vector3 HeadingPitchToDirection(float heading, float pitch)
    {
        // 方位角（heading）: 0度=北、90度=東、180度=南、270度=西
        // 仰角（pitch）: -90度=真上、0度=水平、90度=真下

        // Unityの座標系：X=東、Y=上、Z=北
        float headingRad = heading * Mathf.Deg2Rad;
        float pitchRad = pitch * Mathf.Deg2Rad;

        // 方向ベクトルを計算
        // X成分（東西）: Cos(pitch) * Sin(heading)
        float x = Mathf.Cos(pitchRad) * Mathf.Sin(headingRad);

        // Y成分（上下）: -Sin(pitch) - 仰角が正（下向き）でY負、仰角が負（上向き）でY正
        float y = -Mathf.Sin(pitchRad);

        // Z成分（南北）: Cos(pitch) * Cos(heading)
        float z = Mathf.Cos(pitchRad) * Mathf.Cos(headingRad);

        if (showDebugLog)
        {
            Debug.Log($"方向ベクトル計算: heading={heading:F1}°, pitch={pitch:F1}° → ({x:F2}, {y:F2}, {z:F2})");
        }

        return new Vector3(x, y, z);
    }

    /// <summary>
    /// 矢印を作成（Cylinder + Cone）
    /// </summary>
    private GameObject CreateArrow(Transform parent, Vector3 direction, float length)
    {
        GameObject arrowRoot;

        if (arrowPrefab != null)
        {
            arrowRoot = Instantiate(arrowPrefab, parent);
        }
        else
        {
            // 親オブジェクトを作成
            arrowRoot = new GameObject("Arrow");
            arrowRoot.transform.parent = parent;
            arrowRoot.transform.localPosition = Vector3.zero;

            // 矢印の長さを計算（軸部分と先端部分）
            float headLength = length * arrowHeadRatio; // 先端の長さ
            float shaftLength = length - headLength;    // 軸の長さ

            // === 軸部分（Cylinder）を作成 ===
            GameObject shaft = GameObject.CreatePrimitive(PrimitiveType.Cylinder);
            shaft.name = "Shaft";
            shaft.transform.parent = arrowRoot.transform;

            // Colliderを削除
            Collider shaftCollider = shaft.GetComponent<Collider>();
            if (shaftCollider != null)
            {
                Destroy(shaftCollider);
            }

            // 軸のサイズ設定
            shaft.transform.localScale = new Vector3(
                arrowThickness,
                shaftLength / 2f,
                arrowThickness
            );

            // 軸の位置（Y軸上向き、根本から伸びる）
            shaft.transform.localPosition = new Vector3(0, shaftLength / 2f, 0);

            // === 先端部分（Cone）を作成 ===
            GameObject head = GameObject.CreatePrimitive(PrimitiveType.Sphere); // Coneの代わりにSphereを使用（Coneは存在しない可能性）
            head.name = "Head";
            head.transform.parent = arrowRoot.transform;

            // Colliderを削除
            Collider headCollider = head.GetComponent<Collider>();
            if (headCollider != null)
            {
                Destroy(headCollider);
            }

            // 先端のサイズ設定（円錐風に縦長に）
            head.transform.localScale = new Vector3(
                arrowThickness * 2f,    // X: 軸より太く
                headLength,              // Y: 先端の長さ
                arrowThickness * 2f     // Z: 軸より太く
            );

            // 先端の位置（軸の先端）
            head.transform.localPosition = new Vector3(0, shaftLength + headLength / 2f, 0);

            // マテリアル設定（軸と先端両方）
            SetMaterial(shaft);
            SetMaterial(head);
        }

        // 矢印全体を方向に向ける
        if (direction != Vector3.zero)
        {
            Quaternion rotation = Quaternion.FromToRotation(Vector3.up, direction);
            arrowRoot.transform.localRotation = rotation;
        }

        // 矢印全体を根本から伸びるように配置
        arrowRoot.transform.localPosition = Vector3.zero;

        return arrowRoot;
    }

    /// <summary>
    /// GameObjectにマテリアルを設定
    /// </summary>
    private void SetMaterial(GameObject obj)
    {
        Renderer renderer = obj.GetComponent<Renderer>();
        if (renderer != null)
        {
            if (arrowMaterial != null)
            {
                renderer.material = arrowMaterial;
            }
            else
            {
                renderer.material = CreateUnlitMaterial(arrowColor);
            }
        }
    }

    /// <summary>
    /// Unlitマテリアルを作成（共通処理）
    /// </summary>
    private Material CreateUnlitMaterial(Color color)
    {
        // モバイル用シェーダーを優先的に試す
        Shader shader = Shader.Find("Mobile/Unlit (Supports Lightmap)");
        if (shader == null)
        {
            shader = Shader.Find("Universal Render Pipeline/Unlit");
        }
        if (shader == null)
        {
            shader = Shader.Find("Unlit/Color");
        }
        if (shader == null)
        {
            shader = Shader.Find("Unlit/Texture");
        }
        if (shader == null)
        {
            // すべて失敗した場合、デフォルトのStandardシェーダーを使う
            shader = Shader.Find("Standard");
        }
        if (shader == null)
        {
            // 最終フォールバック: ビルトインのDiffuseシェーダー
            shader = Shader.Find("Diffuse");
        }

        // それでもnullなら、新しいマテリアルをデフォルトコンストラクタで作成
        Material mat;
        if (shader != null)
        {
            mat = new Material(shader);
        }
        else
        {
            Debug.LogError("CommentVisualizer: シェーダーが見つかりません！デフォルトマテリアルを使用します");
            mat = new Material(Shader.Find("Standard") ?? Shader.Find("Diffuse"));
            if (mat.shader == null)
            {
                // 本当に最悪の場合、白いマテリアルになる
                mat = new Material(Shader.Find("Hidden/InternalErrorShader"));
            }
        }

        // 色を設定（複数の方法を試す）
        mat.color = color;
        if (mat.HasProperty("_Color"))
        {
            mat.SetColor("_Color", color);
        }
        if (mat.HasProperty("_BaseColor"))
        {
            mat.SetColor("_BaseColor", color);
        }

        return mat;
    }


    /// <summary>
    /// テキストを作成（ビルボード）
    /// </summary>
    /// <param name="parent">親Transform</param>
    /// <param name="text">表示するテキスト</param>
    /// <param name="localPosition">親からの相対位置（ローカル座標）</param>
    private GameObject CreateText(Transform parent, string text, Vector3 localPosition)
    {
        GameObject textObj = new GameObject("Text");
        textObj.transform.parent = parent;
        textObj.transform.localPosition = localPosition;  // ローカル座標で設定

        // TextMeshProを追加
        TextMeshPro textMesh = textObj.AddComponent<TextMeshPro>();
        textMesh.text = text;
        textMesh.fontSize = textSize;
        textMesh.color = textColor;
        textMesh.alignment = TextAlignmentOptions.Center;
        textMesh.verticalAlignment = VerticalAlignmentOptions.Middle;

        // フォントを設定
        if (textFont != null)
        {
            textMesh.font = textFont;
        }
        else
        {
            // フォントが未設定の場合はデフォルトフォントを試す
            textMesh.font = Resources.Load<TMP_FontAsset>("Fonts & Materials/LiberationSans SDF");
            if (textMesh.font == null)
            {
                Debug.LogWarning("CommentVisualizer: フォントが設定されていません。Inspectorで設定してください。");
            }
        }

        // アウトラインを追加（読みやすくする）
        textMesh.outlineWidth = 0.2f;
        textMesh.outlineColor = textBackgroundColor;

        // RectTransformのサイズを調整
        RectTransform rectTransform = textObj.GetComponent<RectTransform>();
        rectTransform.sizeDelta = new Vector2(5f, 1f);

        // テキストを有効化
        textMesh.enabled = true;
        textMesh.ForceMeshUpdate(); // 強制的にメッシュを更新

        if (showDebugLog)
        {
            Debug.Log($"<color=cyan>=== テキスト作成詳細 ===</color>");
            Debug.Log($"  テキスト: \"{text}\"");
            Debug.Log($"  フォント: {textMesh.font?.name ?? "NULL"}");
            Debug.Log($"  フォントサイズ: {textMesh.fontSize}");
            Debug.Log($"  色: {textMesh.color}");
            Debug.Log($"  ローカル位置: {localPosition}");
            Debug.Log($"  ワールド位置: {textObj.transform.position}");
            Debug.Log($"  Enabled: {textMesh.enabled}");
            Debug.Log($"  RectTransform サイズ: {rectTransform.sizeDelta}");

            // レンダラー情報も確認
            Renderer textRenderer = textObj.GetComponent<Renderer>();
            if (textRenderer != null)
            {
                Debug.Log($"  Renderer.enabled: {textRenderer.enabled}");
                Debug.Log($"  Material: {textRenderer.material?.name ?? "NULL"}");
            }
        }

        return textObj;
    }

    /// <summary>
    /// ビルボード更新（テキストを常にカメラの方向に向ける）
    /// </summary>
    private void UpdateBillboards()
    {
        if (mainCamera == null)
        {
            return;
        }

        foreach (GameObject commentObj in commentObjects)
        {
            if (commentObj == null)
            {
                continue;
            }

            // テキストオブジェクトを探す
            Transform textTransform = commentObj.transform.Find("Text");
            if (textTransform != null)
            {
                // カメラの方向を向ける
                textTransform.rotation = Quaternion.LookRotation(textTransform.position - mainCamera.transform.position);
            }
        }
    }

    /// <summary>
    /// 視覚化をクリア
    /// </summary>
    private void ClearVisualization()
    {
        Debug.Log($"<color=orange>視覚化クリア: {commentObjects.Count}個のオブジェクトを削除</color>");

        foreach (GameObject obj in commentObjects)
        {
            if (obj != null)
            {
                Destroy(obj);
            }
        }

        commentObjects.Clear();
    }

    void OnDestroy()
    {
        ClearVisualization();
    }
}
