using UnityEngine;
using TMPro;
using System.Collections.Generic;

/// <summary>
/// コメントリストの表示管理
/// </summary>
public class CommentListUI : MonoBehaviour
{
    [Header("UI Components")]
    [Tooltip("コメントリストを表示するテキストコンポーネント")]
    public TMP_Text commentListText;

    [Header("Data Source")]
    [Tooltip("コメントローダー")]
    public CommentLoader commentLoader;

    [Header("Display Settings")]
    [Tooltip("表示する最大コメント数")]
    public int maxDisplayComments = 10;

    [Tooltip("文字背景を有効にする")]
    public bool enableTextBackground = true;

    [Tooltip("背景色（半透明推奨）")]
    public Color backgroundColor = new Color(0, 0, 0, 0.7f);

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = false;

    // 前回表示したコメント数
    private int lastCommentCount = -1;

    void Update()
    {
        UpdateDisplay();
    }

    /// <summary>
    /// コメントリストの表示を更新
    /// </summary>
    private void UpdateDisplay()
    {
        if (commentListText == null)
        {
            return;
        }

        if (commentLoader == null)
        {
            commentListText.text = ApplyTextBackground("CommentLoader が見つかりません");
            return;
        }

        List<CommentData> comments = commentLoader.LoadedComments;

        // ヒット状態は毎フレーム変わる可能性があるので、常に更新
        // （コメント数だけでなくヒット状態も変化するため）

        // フォーマットして表示
        string formattedText = FormatCommentList(comments);

        // 文字背景を適用
        if (enableTextBackground)
        {
            formattedText = ApplyTextBackground(formattedText);
        }

        commentListText.text = formattedText;
    }

    /// <summary>
    /// コメントリストをフォーマット
    /// </summary>
    private string FormatCommentList(List<CommentData> comments)
    {
        if (comments == null || comments.Count == 0)
        {
            return "周囲にコメントはありません";
        }

        // コメントをソート: HIT済み（isHit==true）が上、その中では最終表示時刻が新しい順
        List<CommentData> sortedComments = new List<CommentData>(comments);
        sortedComments.Sort((a, b) =>
        {
            // まずHIT状態で比較（HIT済みが上）
            if (a.isHit != b.isHit)
            {
                return b.isHit.CompareTo(a.isHit); // true > false
            }

            // 両方HITまたは両方非HITの場合、最終表示時刻で比較（新しい方が上）
            if (a.lastDisplayTime.HasValue && b.lastDisplayTime.HasValue)
            {
                return b.lastDisplayTime.Value.CompareTo(a.lastDisplayTime.Value); // 新しい方が上
            }
            else if (a.lastDisplayTime.HasValue)
            {
                return -1; // aの方が上
            }
            else if (b.lastDisplayTime.HasValue)
            {
                return 1; // bの方が上
            }

            // どちらも時刻がない場合は順序維持
            return 0;
        });

        // 表示するコメント数を制限
        int displayCount = Mathf.Min(sortedComments.Count, maxDisplayComments);

        // ヘッダー
        string result = $"=== 周囲のコメント ({sortedComments.Count}件) ===\n\n";

        // 各コメントを表示
        for (int i = 0; i < displayCount; i++)
        {
            CommentData comment = sortedComments[i];

            // HIT表示
            string hitLabel = comment.isHit ? "HIT " : "    ";

            // 最終表示時刻（HH:MM:ss.ss形式）
            string timeLabel = "         ";
            if (comment.lastDisplayTime.HasValue)
            {
                System.DateTime time = comment.lastDisplayTime.Value;
                timeLabel = time.ToString("HH:mm:ss.ff");
            }

            // 1行にまとめる
            result += $"{hitLabel} {timeLabel} {comment.comment}\n";
        }

        // 残りのコメント数を表示
        if (sortedComments.Count > maxDisplayComments)
        {
            result += $"\n...他 {sortedComments.Count - maxDisplayComments}件";
        }

        return result;
    }

    /// <summary>
    /// テキストに文字背景を適用（TextMeshProのmarkタグを使用）
    /// </summary>
    private string ApplyTextBackground(string text)
    {
        // 背景色を16進数に変換
        string hexColor = ColorUtility.ToHtmlStringRGBA(backgroundColor);

        // 全テキストをmarkタグで囲む
        return $"<mark=#{hexColor}>{text}</mark>";
    }
}
