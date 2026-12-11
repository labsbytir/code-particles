//! Managed `opencode serve` child process: spawn, health, stop, log tail.
//!
//! One server per app run, on an ephemeral port with a random password in
//! the child env (`OPENCODE_SERVER_PASSWORD`). The listen URL is parsed
//! from the server's own log line; readiness is probed via
//! `GET /api/model?types=chat` (verified against the local binary — see
//! plans/opencode-spike-notes.md).

use std::collections::VecDeque;
use std::sync::Arc;
use std::time::Duration;

use base64::{engine::general_purpose::STANDARD, Engine as _};
use serde::Serialize;
use tauri::State;
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::process::Command;
use tokio::sync::Mutex;

use crate::panic_guard::run_guarded_async;

const LOG_TAIL_CAP: usize = 80;
const START_TIMEOUT: Duration = Duration::from_secs(30);

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ServerStatus {
    pub state: String,
    pub base_url: Option<String>,
    pub error: Option<String>,
    pub log_tail: Vec<String>,
}

#[derive(Default)]
struct ServerInner {
    child: Option<tokio::process::Child>,
    base_url: Option<String>,
    password: Option<String>,
    state: String,
    error: Option<String>,
    log_tail: VecDeque<String>,
    events_abort: Option<tokio::task::AbortHandle>,
}

#[derive(Default, Clone)]
pub struct OpencodeServerState {
    inner: Arc<Mutex<ServerInner>>,
}

impl OpencodeServerState {
    async fn snapshot(&self) -> ServerStatus {
        let inner = self.inner.lock().await;
        ServerStatus {
            state: if inner.state.is_empty() {
                "stopped".to_string()
            } else {
                inner.state.clone()
            },
            base_url: inner.base_url.clone(),
            error: inner.error.clone(),
            log_tail: inner.log_tail.iter().cloned().collect(),
        }
    }

    /// `(base_url, password)` when the server is ready.
    pub async fn connection(&self) -> Option<(String, String)> {
        let inner = self.inner.lock().await;
        if inner.state != "ready" {
            return None;
        }
        Some((inner.base_url.clone()?, inner.password.clone()?))
    }

    pub(crate) async fn push_log(&self, line: String) {
        let mut inner = self.inner.lock().await;
        inner.log_tail.push_back(line);
        while inner.log_tail.len() > LOG_TAIL_CAP {
            inner.log_tail.pop_front();
        }
    }

    async fn set_state(&self, state: &str, error: Option<String>) {
        let mut inner = self.inner.lock().await;
        inner.state = state.to_string();
        inner.error = error;
    }

    pub async fn set_events_abort(&self, abort: tokio::task::AbortHandle) {
        let mut inner = self.inner.lock().await;
        inner.events_abort = Some(abort);
    }

    async fn stop_locked(&self) {
        let mut inner = self.inner.lock().await;
        if let Some(abort) = inner.events_abort.take() {
            abort.abort();
        }
        if let Some(mut child) = inner.child.take() {
            let _ = child.kill().await;
        }
        inner.base_url = None;
        inner.password = None;
        inner.state = "stopped".to_string();
        inner.error = None;
    }
}

/// Extract the listen URL from a server log line, e.g.
/// `opencode server listening on http://127.0.0.1:4099`.
pub fn parse_listen_url(line: &str) -> Option<String> {
    let start = line.find("http://")?;
    let rest = &line[start..];
    let end = rest.find(|c: char| c.is_whitespace()).unwrap_or(rest.len());
    let url = rest[..end].trim_end_matches(['.', ',', ';']);
    if url.len() > "http://".len() {
        Some(url.to_string())
    } else {
        None
    }
}

pub fn basic_auth_header(password: &str) -> String {
    format!("Basic {}", STANDARD.encode(format!("opencode:{password}")))
}

#[tauri::command]
pub async fn opencode_server_status(
    state: State<'_, OpencodeServerState>,
) -> Result<ServerStatus, String> {
    run_guarded_async("opencode_server_status", async move {
        Ok(state.snapshot().await)
    })
    .await
}

#[tauri::command]
pub async fn opencode_server_stop(
    state: State<'_, OpencodeServerState>,
) -> Result<ServerStatus, String> {
    run_guarded_async("opencode_server_stop", async move {
        state.stop_locked().await;
        Ok(state.snapshot().await)
    })
    .await
}

#[tauri::command]
pub async fn opencode_server_start(
    state: State<'_, OpencodeServerState>,
    app: tauri::AppHandle,
    binary: String,
) -> Result<ServerStatus, String> {
    run_guarded_async("opencode_server_start", async move {
        start_server(&state, app, &binary).await?;
        Ok(state.snapshot().await)
    })
    .await
}

async fn start_server(
    state: &OpencodeServerState,
    app: tauri::AppHandle,
    binary: &str,
) -> Result<(), String> {
    {
        let inner = state.inner.lock().await;
        if inner.child.is_some() && (inner.state == "ready" || inner.state == "starting") {
            return Ok(());
        }
    }
    state.set_state("starting", None).await;

    let password = uuid::Uuid::new_v4().simple().to_string();
    let mut command = Command::new(binary);
    command
        .args(["serve", "--hostname", "127.0.0.1", "--port", "0"])
        .env("OPENCODE_SERVER_PASSWORD", &password)
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .kill_on_drop(true);
    let mut child = command
        .spawn()
        .map_err(|e| format!("Failed to start opencode server ({binary}): {e}"))?;

    // Drain both streams into one channel; the loop below records the log
    // tail and watches for the listen URL.
    let (tx, mut rx) = tokio::sync::mpsc::channel::<String>(128);
    let mut pumps = Vec::new();
    for pipe in [child.stdout.take(), child.stderr.take()] {
        let Some(pipe) = pipe else { continue };
        let tx2 = tx.clone();
        pumps.push(tokio::spawn(async move {
            for line in BufReader::new(pipe).lines().await.map_while(Result::ok) {
                let _ = tx2.send(line).await;
            }
        }));
    }
    drop(tx);

    {
        let mut inner = state.inner.lock().await;
        inner.child = Some(child);
        inner.password = Some(password.clone());
        inner.base_url = None;
    }

    let deadline = tokio::time::Instant::now() + START_TIMEOUT;
    let mut base_url: Option<String> = None;
    while base_url.is_none() {
        let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
        if remaining.is_zero() {
            break;
        }
        match tokio::time::timeout(remaining, rx.recv()).await {
            Ok(Some(line)) => {
                if base_url.is_none() {
                    base_url = parse_listen_url(&line);
                }
                state.push_log(line).await;
            }
            Ok(None) | Err(_) => break,
        }
    }
    // Leave the pumps running detached: they keep draining the child pipes
    // (a full pipe would block the server), and their sends fail harmlessly
    // once `rx` is dropped at the end of this function.
    drop(pumps);

    let Some(base_url) = base_url else {
        state.stop_locked().await;
        state
            .set_state(
                "error",
                Some("Server did not report a listen URL (see log tail).".to_string()),
            )
            .await;
        return Ok(());
    };
    {
        let mut inner = state.inner.lock().await;
        inner.base_url = Some(base_url.clone());
    }

    // Health probe: models endpoint answers 200 only when fully up.
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(5))
        .build()
        .map_err(|e| format!("Failed to build HTTP client: {e}"))?;
    let probe_url = format!("{base_url}/api/model?types=chat");
    let auth = basic_auth_header(&password);
    let mut ready = false;
    while tokio::time::Instant::now() < deadline {
        let resp = client
            .get(&probe_url)
            .header("Authorization", &auth)
            .send()
            .await;
        if let Ok(resp) = resp {
            if resp.status().is_success() {
                ready = true;
                break;
            }
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }

    if ready {
        state.set_state("ready", None).await;
        super::events::start_bridge(state, app).await;
    } else {
        state
            .set_state(
                "error",
                Some("Server started but did not become ready in time (see log tail).".to_string()),
            )
            .await;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_listen_url_extracts_url() {
        assert_eq!(
            parse_listen_url("opencode server listening on http://127.0.0.1:4099").as_deref(),
            Some("http://127.0.0.1:4099")
        );
        assert_eq!(parse_listen_url("Warning: something"), None);
        assert_eq!(parse_listen_url("http://"), None);
    }

    #[test]
    fn basic_auth_header_matches_opencode_scheme() {
        // base64("opencode:testpw") — verified live in the Task 0 spike (401 → 200).
        assert_eq!(basic_auth_header("testpw"), "Basic b3BlbmNvZGU6dGVzdHB3");
    }
}
