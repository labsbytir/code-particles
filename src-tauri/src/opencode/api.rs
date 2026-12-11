//! HTTP proxy to the managed OpenCode server (V2 API).
//!
//! Contracts verified live in the Task 0 spike (plans/opencode-spike-notes.md):
//! envelopes are `{"data": ...}`, model switch is
//! `{"model": {"id", "providerID", "variant"?}}` with `variant` omitted
//! (never null) for the default, and prompt sending uses the
//! `{"prompt": {"text"}}` wrapper on this binary — with a flat-body
//! fallback for builds that follow the published OpenAPI shape.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tauri::State;

use crate::opencode::server::{basic_auth_header, OpencodeServerState};
use crate::panic_guard::run_guarded_async;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelVariant {
    pub id: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelInfo {
    pub id: String,
    pub provider_id: String,
    pub name: String,
    #[serde(default)]
    pub variants: Vec<ModelVariant>,
    #[serde(default)]
    pub capabilities: Option<Value>,
    #[serde(default)]
    pub cost: Option<Value>,
    #[serde(default)]
    pub limit: Option<Value>,
    #[serde(default = "default_true")]
    pub enabled: bool,
    #[serde(default)]
    pub status: String,
}

fn default_true() -> bool {
    true
}

/// A model the picker may offer: enabled in the user's OpenCode config.
pub fn is_selectable_model(model: &ModelInfo) -> bool {
    model.enabled
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderInfo {
    pub id: String,
    #[serde(default)]
    pub name: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentInfo {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub description: Option<String>,
    #[serde(default)]
    pub hidden: Option<bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct ModelRef {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<String>,
    #[serde(rename = "providerID")]
    pub provider_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub variant: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionInfo {
    pub id: String,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<ModelRef>,
    #[serde(default)]
    pub time: Option<Value>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MessageInfo {
    pub id: String,
    #[serde(rename = "type", default)]
    pub msg_type: String,
    #[serde(default)]
    pub role: Option<String>,
    #[serde(default)]
    pub text: Option<String>,
    /// User-message parts (when present).
    #[serde(default)]
    pub parts: Vec<Value>,
    /// Assistant-message content parts (when present).
    #[serde(default)]
    pub content: Vec<Value>,
    #[serde(default)]
    pub agent: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<ModelRef>,
    #[serde(default)]
    pub finish: Option<String>,
    #[serde(default)]
    pub error: Option<Value>,
    #[serde(default)]
    pub time: Option<Value>,
}

/// Percent-encode a query value (unreserved chars pass through).
pub fn encode_query_value(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for b in value.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char)
            }
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

/// `location[directory]=<encoded>` deepObject query fragment.
pub fn location_query(directory: &str) -> String {
    format!("location[directory]={}", encode_query_value(directory))
}

async fn client_and_base(
    state: &OpencodeServerState,
) -> Result<(reqwest::Client, String, String), String> {
    let (base_url, password) = state
        .connection()
        .await
        .ok_or_else(|| "OpenCode server is not running".to_string())?;
    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(30))
        .build()
        .map_err(|e| format!("Failed to build HTTP client: {e}"))?;
    Ok((client, base_url, password))
}

/// Raw request returning (status, body). Errors only for transport issues.
async fn request_raw(
    state: &OpencodeServerState,
    method: reqwest::Method,
    path: &str,
    body: Option<Value>,
) -> Result<(u16, String), String> {
    let (client, base_url, password) = client_and_base(state).await?;
    let mut req = client
        .request(method, format!("{base_url}{path}"))
        .header("Authorization", basic_auth_header(&password));
    if let Some(body) = body {
        req = req.json(&body);
    }
    let resp = req
        .send()
        .await
        .map_err(|e| format!("OpenCode request failed: {e}"))?;
    let status = resp.status().as_u16();
    let text = resp.text().await.unwrap_or_default();
    Ok((status, text))
}

fn unwrap_data(text: &str) -> Result<Value, String> {
    let parsed: Value = serde_json::from_str(text)
        .map_err(|e| format!("Invalid server response ({e}): {}", excerpt(text)))?;
    Ok(match parsed.get("data") {
        Some(data) => data.clone(),
        None => parsed,
    })
}

fn excerpt(text: &str) -> String {
    text.chars().take(300).collect()
}

async fn request_data(
    state: &OpencodeServerState,
    method: reqwest::Method,
    path: &str,
    body: Option<Value>,
) -> Result<Value, String> {
    let (status, text) = request_raw(state, method, path, body).await?;
    if !(200..300).contains(&status) {
        return Err(format!("OpenCode API {status}: {}", excerpt(&text)));
    }
    unwrap_data(&text)
}

fn decode<T: for<'de> Deserialize<'de>>(value: Value) -> Result<T, String> {
    serde_json::from_value(value).map_err(|e| format!("Unexpected server shape: {e}"))
}

#[tauri::command]
pub async fn opencode_list_models(
    state: State<'_, OpencodeServerState>,
    directory: String,
) -> Result<Vec<ModelInfo>, String> {
    run_guarded_async("opencode_list_models", async move {
        let path = format!("/api/model?types=chat&{}", location_query(&directory));
        let data = request_data(&state, reqwest::Method::GET, &path, None).await?;
        let models: Vec<ModelInfo> = decode(data)?;
        Ok(models.into_iter().filter(is_selectable_model).collect())
    })
    .await
}

#[tauri::command]
pub async fn opencode_list_providers(
    state: State<'_, OpencodeServerState>,
) -> Result<Vec<ProviderInfo>, String> {
    run_guarded_async("opencode_list_providers", async move {
        let data = request_data(&state, reqwest::Method::GET, "/api/provider", None).await?;
        Ok(decode(data).unwrap_or_default())
    })
    .await
}

#[tauri::command]
pub async fn opencode_list_agents(
    state: State<'_, OpencodeServerState>,
) -> Result<Vec<AgentInfo>, String> {
    run_guarded_async("opencode_list_agents", async move {
        let data = request_data(&state, reqwest::Method::GET, "/api/agent", None).await?;
        Ok(decode(data).unwrap_or_default())
    })
    .await
}

#[tauri::command]
pub async fn opencode_list_sessions(
    state: State<'_, OpencodeServerState>,
    directory: String,
) -> Result<Vec<SessionInfo>, String> {
    run_guarded_async("opencode_list_sessions", async move {
        let path = format!("/api/session?directory={}", encode_query_value(&directory));
        let data = request_data(&state, reqwest::Method::GET, &path, None).await?;
        Ok(decode(data).unwrap_or_default())
    })
    .await
}

#[tauri::command]
pub async fn opencode_create_session(
    state: State<'_, OpencodeServerState>,
    directory: String,
    title: Option<String>,
    agent_id: Option<String>,
    model: Option<ModelRef>,
) -> Result<SessionInfo, String> {
    run_guarded_async("opencode_create_session", async move {
        let mut body = json!({ "location": { "directory": directory } });
        if let Some(title) = title.filter(|t| !t.trim().is_empty()) {
            body["title"] = json!(title);
        }
        if let Some(agent) = agent_id.filter(|a| !a.trim().is_empty()) {
            body["agent"] = json!(agent);
        }
        if let Some(model) = model {
            body["model"] = serde_json::to_value(model)
                .map_err(|e| format!("Invalid model ref: {e}"))?;
        }
        let data = request_data(&state, reqwest::Method::POST, "/api/session", Some(body)).await?;
        decode(data)
    })
    .await
}

#[tauri::command]
pub async fn opencode_send_prompt(
    state: State<'_, OpencodeServerState>,
    session_id: String,
    text: String,
) -> Result<Value, String> {
    run_guarded_async("opencode_send_prompt", async move {
        let path = format!("/api/session/{}/prompt", encode_query_value(&session_id));
        // This binary family wants {"prompt": {"text"}}; the published
        // OpenAPI shape is flat {"text"}. Try the wrapper, fall back flat.
        let (status, body_text) = request_raw(
            &state,
            reqwest::Method::POST,
            &path,
            Some(json!({ "prompt": { "text": text } })),
        )
        .await?;
        if (200..300).contains(&status) {
            return unwrap_data(&body_text);
        }
        if status == 400 {
            let (status2, body2) = request_raw(
                &state,
                reqwest::Method::POST,
                &path,
                Some(json!({ "text": text })),
            )
            .await?;
            if (200..300).contains(&status2) {
                return unwrap_data(&body2);
            }
            return Err(format!(
                "OpenCode API {status2}: {}",
                excerpt(&body2)
            ));
        }
        Err(format!("OpenCode API {status}: {}", excerpt(&body_text)))
    })
    .await
}

#[tauri::command]
pub async fn opencode_switch_model(
    state: State<'_, OpencodeServerState>,
    session_id: String,
    model: ModelRef,
) -> Result<Value, String> {
    run_guarded_async("opencode_switch_model", async move {
        let path = format!("/api/session/{}/model", encode_query_value(&session_id));
        let body = json!({ "model": serde_json::to_value(model).map_err(|e| format!("Invalid model ref: {e}"))? });
        // 204 No Content on success is expected; treat empty body as {}.
        let (status, text) = request_raw(&state, reqwest::Method::POST, &path, Some(body)).await?;
        if !(200..300).contains(&status) {
            return Err(format!("OpenCode API {status}: {}", excerpt(&text)));
        }
        if text.trim().is_empty() {
            Ok(json!({}))
        } else {
            unwrap_data(&text)
        }
    })
    .await
}

#[tauri::command]
pub async fn opencode_interrupt(
    state: State<'_, OpencodeServerState>,
    session_id: String,
) -> Result<Value, String> {
    run_guarded_async("opencode_interrupt", async move {
        let path = format!("/api/session/{}/interrupt", encode_query_value(&session_id));
        let (status, text) = request_raw(
            &state,
            reqwest::Method::POST,
            &path,
            Some(json!({})),
        )
        .await?;
        if !(200..300).contains(&status) {
            return Err(format!("OpenCode API {status}: {}", excerpt(&text)));
        }
        if text.trim().is_empty() {
            Ok(json!({}))
        } else {
            unwrap_data(&text)
        }
    })
    .await
}

#[tauri::command]
pub async fn opencode_list_messages(
    state: State<'_, OpencodeServerState>,
    session_id: String,
) -> Result<Vec<MessageInfo>, String> {
    run_guarded_async("opencode_list_messages", async move {
        let path = format!("/api/session/{}/message", encode_query_value(&session_id));
        let data = request_data(&state, reqwest::Method::GET, &path, None).await?;
        Ok(decode(data).unwrap_or_default())
    })
    .await
}

#[tauri::command]
pub async fn opencode_reply_permission(
    state: State<'_, OpencodeServerState>,
    session_id: String,
    request_id: String,
    reply: String,
) -> Result<Value, String> {
    run_guarded_async("opencode_reply_permission", async move {
        let path = format!(
            "/api/session/{}/permission/{}/reply",
            encode_query_value(&session_id),
            encode_query_value(&request_id)
        );
        request_data(
            &state,
            reqwest::Method::POST,
            &path,
            Some(json!({ "reply": reply })),
        )
        .await
    })
    .await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn location_query_encodes_value_keeps_brackets() {
        assert_eq!(
            location_query("/Users/me/my wiki"),
            "location[directory]=%2FUsers%2Fme%2Fmy%20wiki"
        );
    }

    #[test]
    fn selectable_requires_enabled() {
        let base = ModelInfo {
            id: "m".into(),
            provider_id: "p".into(),
            name: "M".into(),
            variants: vec![],
            capabilities: None,
            cost: None,
            limit: None,
            enabled: true,
            status: "beta".into(),
        };
        assert!(is_selectable_model(&base));
        let mut disabled = base.clone();
        disabled.enabled = false;
        assert!(!is_selectable_model(&disabled));
    }

    #[test]
    fn model_ref_omits_null_variant_and_uses_provider_id_key() {
        let model = ModelRef {
            id: Some("m1".into()),
            provider_id: "anthropic".into(),
            variant: None,
        };
        let value = serde_json::to_value(&model).unwrap();
        assert_eq!(value["providerID"], "anthropic");
        assert_eq!(value["id"], "m1");
        assert!(value.get("variant").is_none(), "variant must be omitted, not null: {value}");

        let with_variant = ModelRef {
            variant: Some("high".into()),
            ..model
        };
        let value = serde_json::to_value(&with_variant).unwrap();
        assert_eq!(value["variant"], "high");
    }
}
