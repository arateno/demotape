using UnityEngine;
using TMPro;
using System.Collections.Generic;
using System.Linq;
using System;

/// <summary>
/// ニコニコ動画風のコメントストリーム（下から上へ）
/// TSXコードのアルゴリズムを採用: prepare + animate パターン
/// </summary>
public class CommentStreamManager : MonoBehaviour
{
    [Header("Data Source")]
    [Tooltip("コメントデータソース")]
    public CommentLoader commentLoader;

    [Header("Layout Settings")]
    [Tooltip("列数（横幅を等分する）")]
    public int columnCount = 10;

    [Tooltip("アニメーション期間（秒）")]
    public float streamDuration = 5f;

    [Tooltip("コメント間の隙間（ピクセル）")]
    public float gapSize = 12f;

    [Tooltip("列幅 ÷ この値 = フォントサイズ")]
    public float fontSizeDivisor = 1.5f;

    [Header("Visual Settings")]
    [Tooltip("MPLUS1-Medium SDF")]
    public TMP_FontAsset commentFont;

    [Tooltip("テキスト色")]
    public Color textColor = Color.white;

    [Tooltip("縁取りの太さ（0.0〜1.0）")]
    public float outlineWidth = 0.3f;

    [Tooltip("文字間隔（負の値で詰める、正の値で広げる）")]
    public float characterSpacing = -5f;

    [Tooltip("行間隔（負の値で詰める、正の値で広げる）")]
    public float lineSpacing = -50f;

    [Header("Vertical Text Settings")]
    [Tooltip("90度右回転させる文字（縦書き用）例: ー〜<>")]
    public string rotateCharacters = "ー−‐〜＜＞（）";

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = false;

    // プライベートフィールド
    private float columnWidth;          // 列幅（自動計算）
    private float fontSize;             // フォントサイズ（自動計算）
    private List<ReadyComment> readyComments = new List<ReadyComment>();
    private HashSet<string> processedCommentIds = new HashSet<string>();
    private Dictionary<string, GameObject> activeTextObjects = new Dictionary<string, GameObject>();

    void Start()
    {
        // 列設定の初期化
        CalculateColumnSettings();

        // 参照チェック
        ValidateReferences();
    }

    void Update()
    {
        if (commentLoader == null || commentLoader.LoadedComments == null)
        {
            return;
        }

        // 1. 新しくHITしたコメントをチェック＆Prepare
        CheckAndPrepareNewComments();

        // 2. アニメーション更新
        UpdateAnimation();

        // 3. 終了したコメントのクリーンアップ
        CleanupFinishedComments();
    }

    /// <summary>
    /// 列幅とフォントサイズの計算
    /// </summary>
    private void CalculateColumnSettings()
    {
        float screenWidth = Screen.width;
        columnWidth = screenWidth / columnCount;

        // フォントサイズ = 列幅 ÷ fontSizeDivisor
        fontSize = columnWidth / fontSizeDivisor;

        if (showDebugLog)
        {
            Debug.Log($"<color=cyan>CommentStream: 列幅={columnWidth:F1}px, フォントサイズ={fontSize:F1}</color>");
        }
    }

    /// <summary>
    /// 新しくHITしたコメントをチェック＆Prepare
    /// </summary>
    private void CheckAndPrepareNewComments()
    {
        if (commentLoader.LoadedComments == null) return;

        foreach (CommentData comment in commentLoader.LoadedComments)
        {
            // lastDisplayTimeが設定されていて、まだ処理していないコメント
            if (comment.lastDisplayTime.HasValue && !IsProcessed(comment))
            {
                PrepareAndAddComment(comment);
                MarkAsProcessed(comment);
            }
        }
    }

    /// <summary>
    /// コメントをPrepare（配置計算）してreadyCommentsに追加
    /// </summary>
    private void PrepareAndAddComment(CommentData commentData)
    {
        // 縦書き用に文字を置き換え
        string processedContent = ProcessVerticalText(commentData.comment);

        // ReadyCommentを作成
        ReadyComment ready = new ReadyComment
        {
            commentData = commentData,
            content = processedContent,
            fontSize = fontSize,
            textHeight = EstimateCommentHeight(processedContent, fontSize),
            layer = 0,  // 初期値（後で再帰的に決定）
            columnPosition = CalculateInitialColumnPosition(0),
            displayTime = (commentData.lastDisplayTime.Value - DateTime.MinValue).TotalMilliseconds
        };

        // 速度計算: (画面高さ + コメント高さ) / travelTime(ms)
        ready.speed = (Screen.height + ready.textHeight) / (streamDuration * 1000);

        // 時間順にソート済みのreadyCommentsに追加
        readyComments.Add(ready);
        readyComments = readyComments.OrderBy(c => c.displayTime).ToList();

        // 配置計算（TSXのlocateCommentパターン）
        int currentIndex = readyComments.IndexOf(ready);
        var coexistenceComments = GetCoexistenceComments(ready, readyComments, currentIndex);
        ready = LocateComment(ready, coexistenceComments, 0);

        // TextMeshProオブジェクトを生成
        CreateCommentObject(ready);

        if (showDebugLog)
        {
            Debug.Log($"<color=lime>コメント追加: \"{ready.content}\" layer={ready.layer} pos={ready.columnPosition:F1}</color>");
        }
    }

    /// <summary>
    /// 時間的に共存するコメントを抽出（TSXアルゴリズム）
    /// </summary>
    private List<ReadyComment> GetCoexistenceComments(
        ReadyComment current,
        List<ReadyComment> allComments,
        int currentIndex)
    {
        double curVideoPosition = current.displayTime;
        double travelTimeMs = streamDuration * 1000;

        return allComments
            .Where((c, i) =>
                curVideoPosition - travelTimeMs <= c.displayTime &&
                c.displayTime <= curVideoPosition &&
                i <= currentIndex)
            .OrderByDescending(c => c.columnPosition)
            .ToList();
    }

    /// <summary>
    /// 再帰的な列配置アルゴリズム（TSXのlocateCommentパターン）
    /// </summary>
    private ReadyComment LocateComment(
        ReadyComment element,
        List<ReadyComment> coexistenceComments,
        int curLayer)
    {
        // 現在の列に存在するコメントでフィルタ
        var sameLayerComments = coexistenceComments
            .Where(c => c.layer == curLayer)
            .ToList();

        foreach (var reference in sameLayerComments)
        {
            if (reference.commentData.commentId == element.commentData.commentId) continue;

            // columnPosition の範囲チェック
            if (reference.columnPosition - (reference.fontSize + gapSize) < element.columnPosition &&
                element.columnPosition <= reference.columnPosition)
            {
                if (WillCollide(element, reference, element.displayTime))
                {
                    // 衝突する → 列内で位置をずらせるかチェック
                    float availableSpace = reference.columnPosition - (reference.fontSize + gapSize);
                    if (element.fontSize + gapSize <= availableSpace)
                    {
                        // 列内で位置をずらす
                        element.columnPosition = reference.columnPosition - (gapSize + reference.fontSize);
                    }
                    else
                    {
                        // 列内に空きがない → 次の列へ
                        int nextLayer = curLayer + 1;

                        // 列数上限チェック
                        if (nextLayer >= columnCount)
                        {
                            // 全列が埋まっている場合は最右列に強制配置
                            if (showDebugLog)
                            {
                                Debug.LogWarning($"<color=orange>全列が埋まっています: \"{element.content}\" → 列0に強制配置</color>");
                            }
                            element.layer = 0;
                            element.columnPosition = CalculateInitialColumnPosition(0);
                            break;
                        }

                        element.layer = nextLayer;
                        element.columnPosition = CalculateInitialColumnPosition(nextLayer);

                        // 次の列で再帰的にチェック
                        element = LocateComment(element, coexistenceComments, nextLayer);
                        break;
                    }
                }
            }
        }

        return element;
    }

    /// <summary>
    /// 衝突判定（TSXアルゴリズム: 相対距離・相対速度）
    /// </summary>
    private bool WillCollide(ReadyComment adjusting, ReadyComment reference, double curVideoPosition)
    {
        // 現在のコメント開始時における相対距離（参考コメントの先頭からの距離）
        double timeDiff = curVideoPosition - reference.displayTime;
        double relativeDistanceAtStart = timeDiff * reference.speed - reference.textHeight;

        // 相対速度（差分）
        double relativeSpeed = reference.speed - adjusting.speed;

        // 残り時間（参考コメントが画面から消えるまでの時間）
        double remainingTime = (reference.displayTime + streamDuration * 1000) - curVideoPosition;

        // 衝突するまでの時間
        if (Math.Abs(relativeSpeed) < 0.001)
        {
            // 速度がほぼ同じ → 衝突する可能性高い
            return true;
        }

        double timeUntilCollision = Math.Abs(relativeDistanceAtStart) / Math.Abs(relativeSpeed);

        // 衝突判定条件（TSXコードから翻訳）
        if (relativeDistanceAtStart > 0 &&
            (relativeSpeed > 0 || remainingTime < timeUntilCollision))
        {
            // 追いつかない or 追いつく前に消える → 衝突しない
            return false;
        }

        return true; // 衝突する
    }

    /// <summary>
    /// 列の初期X位置を計算（各列の中心位置）
    /// </summary>
    private float CalculateInitialColumnPosition(int layer)
    {
        // 画面を列数で等分し、各列の中心位置を返す
        // layer=0が最右、layer=7が最左
        float screenWidth = Screen.width;
        return screenWidth - (layer + 0.5f) * columnWidth;
    }

    /// <summary>
    /// TextMeshProオブジェクトを生成
    /// </summary>
    private void CreateCommentObject(ReadyComment ready)
    {
        GameObject textObj = new GameObject($"StreamComment_{ready.commentData.commentId}");
        textObj.transform.SetParent(transform, false);

        // TextMeshProUGUIコンポーネント追加
        TextMeshProUGUI tmp = textObj.AddComponent<TextMeshProUGUI>();
        tmp.text = ready.content;
        tmp.font = commentFont;
        tmp.fontSize = ready.fontSize;
        tmp.color = textColor;
        tmp.fontStyle = FontStyles.Bold;
        tmp.alignment = TextAlignmentOptions.Center;

        // リッチテキストを有効にする（<rotate>タグを使用するため）
        tmp.richText = true;

        // 文字間隔を設定（負の値で詰める）
        tmp.characterSpacing = characterSpacing;

        // 行間隔を設定（負の値で詰める）
        tmp.lineSpacing = lineSpacing;

        // 縦書き設定
        tmp.isTextObjectScaleStatic = true;
        tmp.enableWordWrapping = false; // 改行を無効化

        // 縁取り設定（グレーの半透明）
        tmp.outlineWidth = outlineWidth; // Inspector設定可能
        tmp.outlineColor = new Color(0.3f, 0.3f, 0.3f, 0.5f); // グレー半透明

        // RectTransform設定
        RectTransform rectTransform = textObj.GetComponent<RectTransform>();
        rectTransform.anchorMin = new Vector2(0, 0);
        rectTransform.anchorMax = new Vector2(0, 0);
        rectTransform.pivot = new Vector2(0.5f, 0);

        // 初期位置: 画面下端（列のX位置）
        float xPos = ready.columnPosition;
        rectTransform.anchoredPosition = new Vector2(xPos, -ready.textHeight);
        rectTransform.sizeDelta = new Vector2(columnWidth, ready.textHeight);

        // 辞書に追加
        activeTextObjects[ready.commentData.commentId] = textObj;
    }

    /// <summary>
    /// アニメーション更新
    /// </summary>
    private void UpdateAnimation()
    {
        double nowMs = (DateTime.Now - DateTime.MinValue).TotalMilliseconds;
        double travelTimeMs = streamDuration * 1000;

        foreach (var ready in readyComments)
        {
            double relativeTime = nowMs - ready.displayTime;

            // 表示範囲内かチェック
            if (relativeTime < 0 || relativeTime > travelTimeMs)
            {
                // まだ開始していない or 既に終了
                continue;
            }

            // TextMeshProオブジェクトが存在するかチェック
            if (!activeTextObjects.TryGetValue(ready.commentData.commentId, out GameObject textObj))
            {
                continue;
            }

            // Y位置を更新
            RectTransform rectTransform = textObj.GetComponent<RectTransform>();
            float currentY = (float)(relativeTime * ready.speed - ready.textHeight);
            rectTransform.anchoredPosition = new Vector2(rectTransform.anchoredPosition.x, currentY);
        }
    }

    /// <summary>
    /// 終了したコメントのクリーンアップ
    /// </summary>
    private void CleanupFinishedComments()
    {
        double nowMs = (DateTime.Now - DateTime.MinValue).TotalMilliseconds;
        double travelTimeMs = streamDuration * 1000;

        // 終了したコメントを削除
        readyComments.RemoveAll(ready =>
        {
            double relativeTime = nowMs - ready.displayTime;
            if (relativeTime > travelTimeMs)
            {
                // TextMeshProオブジェクトを削除
                if (activeTextObjects.TryGetValue(ready.commentData.commentId, out GameObject textObj))
                {
                    Destroy(textObj);
                    activeTextObjects.Remove(ready.commentData.commentId);
                }

                if (showDebugLog)
                {
                    Debug.Log($"<color=gray>コメント終了: \"{ready.content}\"</color>");
                }

                return true; // 削除
            }
            return false; // 保持
        });

        // processedCommentIdsのクリーンアップ
        var activeIds = new HashSet<string>(readyComments.Select(r => r.commentData.commentId));
        processedCommentIds.IntersectWith(activeIds);
    }

    /// <summary>
    /// コメント高さの推定（TextMeshProのGetPreferredValues）
    /// </summary>
    private float EstimateCommentHeight(string text, float fontSize)
    {
        // 一時的なTextMeshProオブジェクトを生成して高さを測定
        GameObject tempObj = new GameObject("Temp");
        TextMeshProUGUI tempTMP = tempObj.AddComponent<TextMeshProUGUI>();
        tempTMP.text = text;
        tempTMP.font = commentFont;
        tempTMP.fontSize = fontSize;
        tempTMP.fontStyle = FontStyles.Bold;
        tempTMP.rectTransform.sizeDelta = new Vector2(columnWidth, 0);

        Vector2 preferredSize = tempTMP.GetPreferredValues(columnWidth, Mathf.Infinity);
        float height = preferredSize.y;

        Destroy(tempObj);

        return height;
    }

    /// <summary>
    /// 処理済みかチェック
    /// </summary>
    private bool IsProcessed(CommentData comment)
    {
        return processedCommentIds.Contains(comment.commentId);
    }

    /// <summary>
    /// 処理済みとしてマーク
    /// </summary>
    private void MarkAsProcessed(CommentData comment)
    {
        processedCommentIds.Add(comment.commentId);
    }

    /// <summary>
    /// 縦書き用に文字を回転（TextMeshProの<rotate>タグを使用）
    /// 各文字を改行で区切って縦に並べる
    /// </summary>
    private string ProcessVerticalText(string text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return text;
        }

        System.Text.StringBuilder result = new System.Text.StringBuilder();

        for (int i = 0; i < text.Length; i++)
        {
            char c = text[i];
            string charStr = c.ToString();

            // 回転対象文字かチェック
            if (!string.IsNullOrEmpty(rotateCharacters) && rotateCharacters.Contains(c))
            {
                // <rotate=90>文字</rotate>で囲む
                result.Append($"<rotate=90>{charStr}</rotate>");
            }
            else
            {
                result.Append(charStr);
            }

            // 最後の文字以外は改行を追加
            if (i < text.Length - 1)
            {
                result.Append('\n');
            }
        }

        return result.ToString();
    }

    /// <summary>
    /// 参照が正しく設定されているか確認
    /// </summary>
    private void ValidateReferences()
    {
        if (commentLoader == null)
        {
            Debug.LogError("CommentStreamManager: commentLoader が設定されていません");
        }

        if (commentFont == null)
        {
            Debug.LogError("CommentStreamManager: commentFont が設定されていません");
        }
    }
}

/// <summary>
/// 準備済みコメント（TSXのReadyCommentに相当）
/// </summary>
[Serializable]
public class ReadyComment
{
    public CommentData commentData;      // 元のコメントデータ
    public string content;               // コメント文字列
    public float fontSize;               // フォントサイズ
    public float textHeight;             // コメントの高さ（TSXのtextWidth相当）
    public int layer;                    // 列番号（0〜7）
    public float columnPosition;         // X位置（画面右端基準）
    public float speed;                  // 移動速度（ピクセル/ミリ秒）
    public double displayTime;           // 表示開始時刻（milliseconds）
}
