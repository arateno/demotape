using UnityEngine;
using CesiumForUnity;

/// <summary>
/// ARとCesium間の位置同期を管理
/// Coordinates position synchronization between AR and Cesium
/// </summary>
public class ARCesiumCoordinator : MonoBehaviour
{
    [Header("Components")]
    [Tooltip("Cesium georeference component")]
    public CesiumGeoreference cesiumGeoreference;

    [Tooltip("Spatial data provider")]
    public SpatialDataProvider spatialDataProvider;

    [Header("Settings")]
    [Tooltip("位置同期を有効化")]
    public bool enablePositionSync = true;

    [Header("Debug")]
    [Tooltip("同期ログを表示")]
    public bool showSyncLog = false;

    private bool hasLoggedFirstSync = false;

    void Update()
    {
        if (enablePositionSync)
        {
            SynchronizePosition();
        }
    }

    /// <summary>
    /// Synchronizes Cesium georeference with AR geospatial pose
    /// </summary>
    private void SynchronizePosition()
    {
        if (cesiumGeoreference == null)
        {
            Debug.LogError("ARCesiumCoordinator: CesiumGeoreference is null");
            return;
        }

        if (spatialDataProvider == null)
        {
            Debug.LogError("ARCesiumCoordinator: SpatialDataProvider is null");
            return;
        }

        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

        // Only sync when aligned and accuracy is acceptable
        if (!info.IsAligned)
        {
            return;
        }

        // Update Cesium georeference
        cesiumGeoreference.latitude = info.緯度;
        cesiumGeoreference.longitude = info.経度;
        cesiumGeoreference.height = info.高度;

        // Log first successful sync
        if (!hasLoggedFirstSync && showSyncLog)
        {
            hasLoggedFirstSync = true;
            Debug.Log($"<color=cyan>ARCesiumCoordinator: First position sync complete</color>");
            Debug.Log($"Cesium Position: ({info.緯度:F6}, {info.経度:F6}, {info.高度:F2}m)");
        }
    }

    /// <summary>
    /// Manually trigger position sync (for external use)
    /// </summary>
    public void ForceSync()
    {
        SynchronizePosition();
    }

    /// <summary>
    /// Gets current synchronization status
    /// </summary>
    public bool IsSynced()
    {
        if (spatialDataProvider == null)
        {
            return false;
        }

        return spatialDataProvider.IsAligned;
    }
}
