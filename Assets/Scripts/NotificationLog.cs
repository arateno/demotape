using UnityEngine;
using TMPro;
using System.Collections.Generic;
using System;

/// <summary>
/// 画面上に通知ログを表示（最大3件、時刻付き）
/// </summary>
public class NotificationLog : MonoBehaviour
{
    [Header("UI Components")]
    [Tooltip("ログ表示用のTextMeshProコンポーネント")]
    public TMP_Text logText;

    [Header("Settings")]
    [Tooltip("ログの自動消去時間（秒）。0以下で自動消去なし")]
    public float autoFadeTime = 10f;

    [Tooltip("ログの色")]
    public Color logColor = new Color(1f, 1f, 1f, 0.9f);

    [Header("Debug")]
    [Tooltip("デバッグログを出力")]
    public bool showDebugLog = false;

    // シングルトンインスタンス
    private static NotificationLog instance;
    public static NotificationLog Instance => instance;

    // ログエントリの構造
    private class LogEntry
    {
        public string timeString;
        public string message;
        public float createdTime;

        public LogEntry(string message)
        {
            this.message = message;
            this.timeString = DateTime.Now.ToString("HH:mm:ss");
            this.createdTime = Time.time;
        }

        public string GetFormattedText()
        {
            return $"[{timeString}] {message}";
        }
    }

    // ログキュー（最大3件）
    private Queue<LogEntry> logQueue = new Queue<LogEntry>();
    private const int MAX_LOG_COUNT = 3;

    void Awake()
    {
        // シングルトン設定
        if (instance == null)
        {
            instance = this;
        }
        else if (instance != this)
        {
            Debug.LogWarning("NotificationLog: 複数のインスタンスが存在します。このインスタンスを破棄します。");
            Destroy(gameObject);
            return;
        }
    }

    void Start()
    {
        // logTextが未設定の場合、自分自身から取得
        if (logText == null)
        {
            logText = GetComponent<TMP_Text>();
            if (logText == null)
            {
                Debug.LogError("NotificationLog: TMP_Textコンポーネントが見つかりません");
            }
        }

        // 初期化：テキストを空にする
        ClearAllLogs();

        if (showDebugLog)
        {
            Debug.Log("<color=cyan>NotificationLog: 初期化完了</color>");
        }
    }

    void Update()
    {
        // 自動消去が有効な場合
        if (autoFadeTime > 0)
        {
            CheckAndRemoveOldLogs();
        }
    }

    /// <summary>
    /// ログを追加（公開API）
    /// </summary>
    public static void AddLog(string message)
    {
        if (instance != null)
        {
            instance.AddLogInternal(message);
        }
    }

    /// <summary>
    /// ログを追加（内部処理）
    /// </summary>
    private void AddLogInternal(string message)
    {
        // 新しいログエントリを作成
        LogEntry newEntry = new LogEntry(message);
        logQueue.Enqueue(newEntry);

        if (showDebugLog)
        {
            Debug.Log($"<color=yellow>NotificationLog追加: {newEntry.GetFormattedText()}</color>");
        }

        // 最大件数を超えた場合、古いものを削除
        while (logQueue.Count > MAX_LOG_COUNT)
        {
            logQueue.Dequeue();
        }

        // UI更新
        UpdateDisplay();
    }

    /// <summary>
    /// 古いログをチェックして削除
    /// </summary>
    private void CheckAndRemoveOldLogs()
    {
        bool needsUpdate = false;

        // キューを配列に変換してチェック
        List<LogEntry> tempList = new List<LogEntry>(logQueue);
        logQueue.Clear();

        foreach (var entry in tempList)
        {
            // autoFadeTime秒以内のものだけ残す
            if (Time.time - entry.createdTime < autoFadeTime)
            {
                logQueue.Enqueue(entry);
            }
            else
            {
                needsUpdate = true;
            }
        }

        // 削除があった場合のみUI更新
        if (needsUpdate)
        {
            UpdateDisplay();
        }
    }

    /// <summary>
    /// UI表示を更新
    /// </summary>
    private void UpdateDisplay()
    {
        if (logText == null)
        {
            return;
        }

        // キューの内容を配列に変換（古い順のまま）
        LogEntry[] entries = logQueue.ToArray();

        // 改行で連結（最新が下）
        List<string> lines = new List<string>();
        foreach (var entry in entries)
        {
            lines.Add(entry.GetFormattedText());
        }

        // テキストを更新
        logText.text = string.Join("\n", lines);
        logText.color = logColor;
    }

    /// <summary>
    /// すべてのログをクリア
    /// </summary>
    public static void ClearAll()
    {
        if (instance != null)
        {
            instance.ClearAllLogs();
        }
    }

    /// <summary>
    /// すべてのログをクリア（内部処理）
    /// </summary>
    private void ClearAllLogs()
    {
        logQueue.Clear();
        UpdateDisplay();

        if (showDebugLog)
        {
            Debug.Log("<color=cyan>NotificationLog: すべてのログをクリアしました</color>");
        }
    }
}

