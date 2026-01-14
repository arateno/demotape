using UnityEngine;
using UnityEngine.EventSystems;
using TMPro;

/// <summary>
/// CommentInput のデバッグ用スクリプト
/// </summary>
public class CommentInputDebugger : MonoBehaviour, IPointerDownHandler
{
    public TMP_InputField inputField;

    void Start()
    {
        Debug.Log("=== CommentInput Debug Info ===");

        // EventSystem の確認
        EventSystem eventSystem = EventSystem.current;
        if (eventSystem == null)
        {
            Debug.LogError("EventSystem が見つかりません！Hierarchy > UI > Event System を追加してください");
        }
        else
        {
            Debug.Log($"EventSystem: OK ({eventSystem.name})");
        }

        // InputField の確認
        if (inputField == null)
        {
            Debug.LogError("InputField が設定されていません！");
        }
        else
        {
            Debug.Log($"InputField: {inputField.name}");
            Debug.Log($"  - Interactable: {inputField.interactable}");
            Debug.Log($"  - ReadOnly: {inputField.readOnly}");
            Debug.Log($"  - RaycastTarget: {inputField.GetComponent<UnityEngine.UI.Image>()?.raycastTarget}");
        }

        // Canvas の確認
        Canvas canvas = GetComponentInParent<Canvas>();
        if (canvas != null)
        {
            Debug.Log($"Canvas: {canvas.name}");
            Debug.Log($"  - Render Mode: {canvas.renderMode}");

            var raycaster = canvas.GetComponent<UnityEngine.UI.GraphicRaycaster>();
            if (raycaster == null)
            {
                Debug.LogWarning("Canvas に GraphicRaycaster がありません！");
            }
            else
            {
                Debug.Log($"  - GraphicRaycaster: OK");
            }
        }
    }

    public void OnPointerDown(PointerEventData eventData)
    {
        Debug.Log("<color=yellow>InputField がタップされました！</color>");

        if (inputField != null)
        {
            inputField.ActivateInputField();
        }
    }
}
