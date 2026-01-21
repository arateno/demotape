using UnityEngine;
using UnityEngine.XR.ARFoundation;
using UnityEngine.XR.ARSubsystems;

/// <summary>
/// ARSessionの状態を監視し、スリープからの復帰などを検知する
/// </summary>
public class ARSessionStateMonitor : MonoBehaviour
{
    [Header("References")]
    [Tooltip("ARSession component")]
    public ARSession arSession;

    [Tooltip("ARCesiumCoordinator component")]
    public ARCesiumCoordinator arCesiumCoordinator;

    [Header("Settings")]
    [Tooltip("スリープ復帰時に自動再同期するか")]
    public bool autoResyncOnResume = true;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    private ARSessionState previousState;
    private bool wasApplicationPaused = false;
    private bool isManualResyncInProgress = false;

    void Start()
    {
        // ARSessionを自動検索
        if (arSession == null)
        {
            arSession = FindFirstObjectByType<ARSession>();
            if (arSession == null)
            {
                Debug.LogError("ARSessionStateMonitor: ARSession not found");
            }
        }

        // ARCesiumCoordinatorを自動検索
        if (arCesiumCoordinator == null)
        {
            arCesiumCoordinator = FindFirstObjectByType<ARCesiumCoordinator>();
            if (arCesiumCoordinator == null)
            {
                Debug.LogError("ARSessionStateMonitor: ARCesiumCoordinator not found");
            }
        }

        // 初期状態を取得
        previousState = ARSession.state;
        if (showDebugLog)
        {
            Debug.Log($"<color=cyan>ARSessionStateMonitor: 初期状態 = {previousState}</color>");
        }
    }

    void Update()
    {
        MonitorSessionState();
    }

    /// <summary>
    /// ARSessionの状態を監視
    /// </summary>
    private void MonitorSessionState()
    {
        ARSessionState currentState = ARSession.state;

        // 状態が変化した場合
        if (currentState != previousState)
        {
            if (showDebugLog)
            {
                Debug.Log($"<color=yellow>ARSession状態変化: {previousState} → {currentState}</color>");
            }

            // SessionInitializing → SessionTracking への遷移を検知
            // これはアプリ起動時とスリープ復帰時の両方で発生する
            if (previousState == ARSessionState.SessionInitializing &&
                currentState == ARSessionState.SessionTracking)
            {
                OnSessionResumed();
            }

            // Ready → SessionTracking への遷移も検知（別のパターン）
            else if (previousState == ARSessionState.Ready &&
                     currentState == ARSessionState.SessionTracking)
            {
                OnSessionResumed();
            }

            previousState = currentState;
        }
    }

    /// <summary>
    /// アプリケーションの一時停止/復帰を検知
    /// </summary>
    void OnApplicationPause(bool pauseStatus)
    {
        if (showDebugLog)
        {
            Debug.Log($"<color=yellow>OnApplicationPause: {pauseStatus}</color>");
        }

        if (pauseStatus)
        {
            // アプリが一時停止された（スリープ、ホームボタンなど）
            wasApplicationPaused = true;
            if (showDebugLog)
            {
                Debug.Log("<color=orange>アプリが一時停止されました</color>");
            }
        }
        else
        {
            // アプリが復帰した
            if (wasApplicationPaused)
            {
                if (showDebugLog)
                {
                    Debug.Log("<color=green>アプリが復帰しました</color>");
                }

                // 少し待ってから再同期（ARSessionの完全な復帰を待つ）
                Invoke(nameof(OnApplicationResumed), 0.5f);
            }
        }
    }

    /// <summary>
    /// アプリケーション復帰時の処理
    /// </summary>
    private void OnApplicationResumed()
    {
        wasApplicationPaused = false;

        if (autoResyncOnResume && arCesiumCoordinator != null)
        {
            Debug.Log("<color=magenta>★ アプリ復帰検知: 位置再同期を実行します</color>");

            // 通知ログ：スリープ復帰
            NotificationLog.AddLog("スリープ復帰 (再同期開始)");

            arCesiumCoordinator.RequestResync();
        }
    }

    /// <summary>
    /// ARSessionが再開された時の処理
    /// </summary>
    private void OnSessionResumed()
    {
        if (showDebugLog)
        {
            Debug.Log("<color=cyan>ARSession再開を検知</color>");
        }

        // 手動リセット後のSessionTracking復帰の場合（補正ボタン）
        if (isManualResyncInProgress)
        {
            Debug.Log("<color=green>手動リセット後のARSession再開 - Geospatial APIの位置確立を待機中...</color>");
            isManualResyncInProgress = false;
            // SpatialDataProviderが精度確立を検知して自動的にCesium同期を行う
        }
        // スリープ復帰によるSessionTracking復帰の場合
        else if (wasApplicationPaused && autoResyncOnResume && arCesiumCoordinator != null)
        {
            Debug.Log("<color=magenta>★ ARSession再開検知: 位置再同期を実行します</color>");
            arCesiumCoordinator.RequestResync();
        }
    }

    /// <summary>
    /// 手動で再同期を要求（補正ボタン用）
    /// ARSessionをリセットしてGeospatial APIサーバーに再問い合わせを行う
    /// </summary>
    public void RequestManualResync()
    {
        if (arSession == null)
        {
            Debug.LogError("ARSessionStateMonitor: ARSession が設定されていません");
            return;
        }

        if (arCesiumCoordinator == null)
        {
            Debug.LogWarning("ARSessionStateMonitor: ARCesiumCoordinator が設定されていません");
            return;
        }

        Debug.Log("<color=magenta>★ 手動再同期を実行します（ARSession Reset → Geospatial API再問い合わせ）</color>");

        // 通知ログ：手動補正ボタン押下
        NotificationLog.AddLog("手動補正ボタン押下");

        // 通知ログ：再同期開始（Geospatial API再問い合わせ開始）
        NotificationLog.AddLog("再同期開始 (Geospatial API)");

        // Cesium側のフラグをリセット
        arCesiumCoordinator.ResetSyncFlags();

        // ARSessionをリセット（Geospatial APIがサーバーに再問い合わせを行う）
        isManualResyncInProgress = true;
        arSession.Reset();

        Debug.Log("<color=yellow>ARSession.Reset() 実行完了 - Geospatial APIが再初期化されます</color>");
    }
}
