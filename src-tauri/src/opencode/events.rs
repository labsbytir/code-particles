//! SSE bridge: subscribe to the OpenCode server's `/api/event` stream and
//! re-emit each payload to the frontend as a Tauri event
//! (`opencode://event`, payload unchanged). One subscription per server
//! run; the frontend demultiplexes by `data.sessionID`.
//! Reconnects with backoff while the server stays `ready`.

use std::time::Duration;

use futures::StreamExt;
use tauri::{AppHandle, Emitter};

use super::server::{basic_auth_header, OpencodeServerState};

/// Split a buffered SSE chunk into complete `data:` payloads.
/// Returns (payloads, remainder) where remainder holds a partial line.
pub fn parse_sse_data_lines(buffer: &str) -> (Vec<String>, String) {
    let mut payloads = Vec::new();
    let mut rest = buffer;
    loop {
        let Some(nl) = rest.find('\n') else {
            break;
        };
        let (line, tail) = rest.split_at(nl);
        let line = line.trim_end_matches('\r');
        if let Some(data) = line.strip_prefix("data:") {
            let data = data.trim();
            if !data.is_empty() && data != "[DONE]" {
                payloads.push(data.to_string());
            }
        }
        rest = &tail[1..];
    }
    (payloads, rest.to_string())
}

pub async fn start_bridge(state: &OpencodeServerState, app: AppHandle) {
    let Some((base_url, password)) = state.connection().await else {
        return;
    };
    let bridge_state = state.clone();
    let handle = tokio::spawn(async move {
        run_bridge(bridge_state, app, base_url, password).await;
    });
    state.set_events_abort(handle.abort_handle()).await;
}

async fn run_bridge(
    state: OpencodeServerState,
    app: AppHandle,
    base_url: String,
    password: String,
) {
    let mut backoff = Duration::from_millis(500);
    loop {
        // Stop when the server is no longer the one we subscribed to.
        match state.connection().await {
            Some((current_base, _)) if current_base == base_url => {}
            _ => break,
        }
        match subscribe_once(&app, &base_url, &password).await {
            Ok(()) => backoff = Duration::from_millis(500),
            Err(e) => {
                state
                    .push_log(format!("[opencode-events] stream ended: {e}"))
                    .await;
            }
        }
        tokio::time::sleep(backoff).await;
        backoff = (backoff * 2).min(Duration::from_secs(8));
    }
}

async fn subscribe_once(
    app: &AppHandle,
    base_url: &str,
    password: &str,
) -> Result<(), String> {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(3600))
        .build()
        .map_err(|e| format!("client: {e}"))?;
    let mut resp = client
        .get(format!("{base_url}/api/event"))
        .header("Authorization", basic_auth_header(password))
        .send()
        .await
        .map_err(|e| format!("connect: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("HTTP {}", resp.status()));
    }
    let mut buffer = String::new();
    while let Some(chunk) = resp.next().await {
        let chunk = chunk.map_err(|e| format!("stream: {e}"))?;
        buffer.push_str(&String::from_utf8_lossy(&chunk));
        let (payloads, remainder) = parse_sse_data_lines(&buffer);
        buffer = remainder;
        for payload in payloads {
            let value: serde_json::Value = serde_json::from_str(&payload)
                .unwrap_or_else(|_| serde_json::json!({ "raw": payload }));
            let _ = app.emit("opencode://event", value);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_data_payloads_and_keeps_partial_tail() {
        let buffer = "event: message\ndata: {\"a\":1}\ndata: {\"b\":2}\ndata: {\"c\"";
        let (payloads, remainder) = parse_sse_data_lines(buffer);
        assert_eq!(payloads, vec!["{\"a\":1}".to_string(), "{\"b\":2}".to_string()]);
        assert_eq!(remainder, "data: {\"c\"");
    }

    #[test]
    fn skips_empty_and_done_payloads() {
        let (payloads, remainder) = parse_sse_data_lines("data:\ndata: [DONE]\ndata: {\"x\":1}\n");
        assert_eq!(payloads, vec!["{\"x\":1}".to_string()]);
        assert_eq!(remainder, "");
    }

    #[test]
    fn handles_crlf_line_endings() {
        let (payloads, _) = parse_sse_data_lines("data: {\"a\":1}\r\n");
        assert_eq!(payloads, vec!["{\"a\":1}".to_string()]);
    }
}
