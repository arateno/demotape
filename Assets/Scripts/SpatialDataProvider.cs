using UnityEngine;
using Google.XR.ARCoreExtensions;
using UnityEngine.XR.ARFoundation;
using System.Collections.Generic;

/// <summary>
/// AR位置データと距離計測を管理
/// Manages AR geospatial data retrieval and distance measurements
/// </summary>
public class SpatialDataProvider : MonoBehaviour
{
    [Header("AR Components")]
    [Tooltip("ARCore Geospatial API manager")]
    public AREarthManager earthManager;

    [Tooltip("AR surface detection manager")]
    public ARRaycastManager raycastManager;

    [Header("Measurement Settings")]
    [Tooltip("Raycast の最大距離（メートル）")]
    public float maxRayDistance = 1000f;

    [Tooltip("最小精度（メートル）。この値以下で位置合わせを開始")]
    public float minAccuracy = 10f;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    // Current spatial data
    private SpatialInfo currentSpatialInfo;
    private bool isAligned = false;

    // Cached references
    private Camera mainCamera;

    // Cached list for AR raycasts to avoid allocations
    private List<ARRaycastHit> cachedHits = new List<ARRaycastHit>();

    // Public property for accessing current data
    public SpatialInfo CurrentSpatialInfo => currentSpatialInfo;
    public bool IsAligned => isAligned;

    void Start()
    {
        mainCamera = Camera.main;
        if (mainCamera == null)
        {
            Debug.LogError("SpatialDataProvider: Main camera not found");
        }

        // Initialize with unavailable state
        currentSpatialInfo = SpatialInfo.CreateUnavailable(EarthState.ErrorInternal);

        // Warn if optional components are missing
        if (raycastManager == null)
        {
            Debug.LogWarning("SpatialDataProvider: ARRaycastManager not found. H距離 will be unavailable.");
        }
    }

    void Update()
    {
        UpdateSpatialInfo();
    }

    /// <summary>
    /// Updates all spatial information (called every frame)
    /// </summary>
    private void UpdateSpatialInfo()
    {
        // Validate AR components
        if (earthManager == null)
        {
            if (showDebugLog)
            {
                Debug.LogWarning("SpatialDataProvider: EarthManager is null");
            }
            currentSpatialInfo = SpatialInfo.CreateUnavailable(EarthState.ErrorInternal);
            return;
        }

        // Get Earth state
        EarthState earthState;
        try
        {
            earthState = earthManager.EarthState;
        }
        catch (System.Exception e)
        {
            if (showDebugLog)
            {
                Debug.LogWarning($"SpatialDataProvider: Error getting EarthState: {e.Message}");
            }
            currentSpatialInfo = SpatialInfo.CreateUnavailable(EarthState.ErrorInternal);
            return;
        }

        // Check if Geospatial API is enabled
        if (earthState != EarthState.Enabled)
        {
            if (showDebugLog)
            {
                Debug.LogWarning($"SpatialDataProvider: Earth State: {earthState}");
            }
            currentSpatialInfo = SpatialInfo.CreateUnavailable(earthState);
            return;
        }

        // Get geospatial pose
        GeospatialPose pose = earthManager.CameraGeospatialPose;

        // Check accuracy threshold
        bool meetsAccuracyThreshold = pose.HorizontalAccuracy <= minAccuracy;

        if (!meetsAccuracyThreshold)
        {
            if (showDebugLog && Time.frameCount % 60 == 0) // Log every 60 frames
            {
                Debug.Log($"SpatialDataProvider: Waiting for better accuracy: {pose.HorizontalAccuracy:F2}m");
            }
        }
        else if (!isAligned)
        {
            // First time alignment achieved
            isAligned = true;
            Debug.Log($"<color=green>✅ AR位置合わせ完了!</color>");
            Debug.Log($"位置: ({pose.Latitude:F6}, {pose.Longitude:F6}, {pose.Altitude:F2}m)");
            Debug.Log($"精度: {pose.HorizontalAccuracy:F2}m");
        }

        // Calculate all measurements
        float softwareDistance = MeasureSoftwareDistance();
        float hardwareDistance = MeasureHardwareDistance();
        float groundHeight = MeasureGroundHeight();

        // Extract orientation data
        float heading = pose.EunRotation.eulerAngles.y;
        float pitch = GetCameraPitch();

        // Build accuracy info
        var accuracyInfo = new SpatialInfo.AccuracyInfo(
            (float)pose.HorizontalAccuracy,
            (float)pose.VerticalAccuracy,
            (float)pose.OrientationYawAccuracy
        );

        // Create spatial info struct
        currentSpatialInfo = new SpatialInfo(
            pose.Latitude,
            pose.Longitude,
            pose.Altitude,
            heading,
            pitch,
            accuracyInfo,
            hardwareDistance,
            softwareDistance,
            groundHeight,
            isAligned && meetsAccuracyThreshold,
            earthState
        );
    }

    /// <summary>
    /// S距離: Physics.Raycast で3Dモデルまでの距離を計測
    /// Measures distance to virtual 3D models using Physics raycast
    /// </summary>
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

        return -1f;
    }

    /// <summary>
    /// H距離: ARRaycast で実世界の表面までの距離を計測
    /// Measures distance to real-world surfaces using AR raycast
    /// </summary>
    private float MeasureHardwareDistance()
    {
        if (raycastManager == null || mainCamera == null)
        {
            return -1f;
        }

        Vector2 screenCenter = new Vector2(Screen.width / 2f, Screen.height / 2f);
        cachedHits.Clear(); // Reuse list to avoid allocations

        if (raycastManager.Raycast(screenCenter, cachedHits, UnityEngine.XR.ARSubsystems.TrackableType.All))
        {
            ARRaycastHit hit = cachedHits[0];
            float distance = Vector3.Distance(mainCamera.transform.position, hit.pose.position);

            if (showDebugLog && Time.frameCount % 60 == 0)
            {
                Debug.Log($"SpatialDataProvider: AR Raycast hit at distance: {distance:F2}m, Type: {hit.hitType}");
            }

            return distance;
        }

        return -1f;
    }

    /// <summary>
    /// 地面からの高度: 下向きRaycastで地面までの距離を計測
    /// Measures height above ground using downward raycast
    /// </summary>
    private float MeasureGroundHeight()
    {
        if (mainCamera == null)
        {
            return -1f;
        }

        Ray ray = new Ray(mainCamera.transform.position, Vector3.down);
        RaycastHit hit;

        if (Physics.Raycast(ray, out hit, maxRayDistance))
        {
            return hit.distance;
        }

        return -1f;
    }

    /// <summary>
    /// Gets camera pitch angle (仰角)
    /// </summary>
    private float GetCameraPitch()
    {
        if (mainCamera == null)
        {
            return 0f;
        }

        float pitch = mainCamera.transform.eulerAngles.x;

        // Convert 0-360 to -180~180
        if (pitch > 180f)
        {
            pitch -= 360f;
        }

        return pitch;
    }
}
