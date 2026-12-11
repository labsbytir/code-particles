//! Discovery, install, and upgrade of the user's `opencode` CLI binary.
//!
//! The binary is the source of models/auth for the OpenCode chat view:
//! Code Particles never stores provider keys for this feature. Detection
//! scans PATH and the well-known install locations; installation runs the
//! official installer only from an explicit user action in the UI, with
//! output streamed back as `opencode://binary-output` events.

use std::path::{Path, PathBuf};
use std::time::Duration;

use serde::Serialize;
use tauri::{AppHandle, Emitter};
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::process::Command;
use tokio::sync::mpsc;

use crate::panic_guard::{run_guarded, run_guarded_async};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BinaryInfo {
    pub path: Option<String>,
    pub version: Option<String>,
    pub checked: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase", tag = "kind")]
pub enum InstallPlan {
    CurlScript { command: String },
    Manual { commands: Vec<String> },
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct BinaryOutput {
    line: String,
    stream: String,
}

fn binary_file_name() -> &'static str {
    if cfg!(windows) {
        "opencode.exe"
    } else {
        "opencode"
    }
}

/// Ordered candidate binary paths. A user override, when set, comes first.
pub fn candidate_paths(override_path: Option<&str>, home: &Path) -> Vec<PathBuf> {
    let name = binary_file_name();
    let mut paths = Vec::new();
    if let Some(custom) = override_path.map(str::trim).filter(|s| !s.is_empty()) {
        paths.push(PathBuf::from(custom));
    }
    paths.push(home.join(".opencode/bin").join(name));
    paths.push(PathBuf::from("/opt/homebrew/bin").join(name));
    paths.push(PathBuf::from("/usr/local/bin").join(name));
    paths.push(home.join(".bun/bin").join(name));
    paths.push(home.join(".local/bin").join(name));
    paths
}

pub fn install_plan() -> InstallPlan {
    if cfg!(windows) {
        InstallPlan::Manual {
            commands: vec![
                "npm install -g @opencode/cli".to_string(),
                "Download the standalone binary from https://opencode.ai/docs/ (Windows x64)".to_string(),
            ],
        }
    } else {
        InstallPlan::CurlScript {
            command: "curl -fsSL https://opencode.ai/v2/install | bash".to_string(),
        }
    }
}

/// Extract the first `x.y.z`-shaped token from `--version` output.
pub fn parse_version_output(stdout: &str) -> Option<String> {
    for token in stdout.split_whitespace() {
        let t = token.trim_matches(|c: char| !c.is_ascii_digit() && c != '.');
        let digits: Vec<&str> = t.split('.').collect();
        if digits.len() >= 2 && digits.iter().all(|p| !p.is_empty() && p.chars().all(|c| c.is_ascii_digit())) {
            return Some(t.to_string());
        }
    }
    None
}

fn home_dir() -> Option<PathBuf> {
    std::env::var_os("HOME")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .map(PathBuf::from)
}

async fn probe_version(binary: &Path) -> Option<String> {
    let output = tokio::time::timeout(Duration::from_secs(5), async {
        Command::new(binary).arg("--version").output().await
    })
    .await
    .ok()?
    .ok()?;
    if !output.status.success() {
        return None;
    }
    parse_version_output(&String::from_utf8_lossy(&output.stdout))
}

#[tauri::command]
pub async fn opencode_detect_binary(override_path: Option<String>) -> Result<BinaryInfo, String> {
    run_guarded_async("opencode_detect_binary", async move {
        let home = home_dir().unwrap_or_else(|| PathBuf::from(""));
        let candidates = candidate_paths(override_path.as_deref(), &home);
        let checked: Vec<String> = candidates.iter().map(|p| p.display().to_string()).collect();

        // PATH first (unless the user pinned an override).
        if override_path.as_deref().map(str::trim).filter(|s| !s.is_empty()).is_none() {
            if let Ok(found) = which::which("opencode") {
                let version = probe_version(&found).await;
                return Ok(BinaryInfo {
                    path: Some(found.display().to_string()),
                    version,
                    checked,
                });
            }
        }

        for candidate in &candidates {
            if candidate.is_file() {
                let version = probe_version(candidate).await;
                return Ok(BinaryInfo {
                    path: Some(candidate.display().to_string()),
                    version,
                    checked,
                });
            }
        }

        Ok(BinaryInfo {
            path: None,
            version: None,
            checked,
        })
    })
    .await
}

#[tauri::command]
pub fn opencode_install_plan() -> Result<InstallPlan, String> {
    run_guarded("opencode_install_plan", || Ok(install_plan()))
}

async fn run_streaming(app: AppHandle, mut command: Command) -> Result<(), String> {
    command.stdout(std::process::Stdio::piped()).stderr(std::process::Stdio::piped());
    let mut child = command
        .spawn()
        .map_err(|e| format!("Failed to start process: {e}"))?;
    let (tx, mut rx) = mpsc::channel::<(String, String)>(64);
    let mut pumps = Vec::new();
    if let Some(stdout) = child.stdout.take() {
        let tx2 = tx.clone();
        pumps.push(tokio::spawn(async move {
            for line in BufReader::new(stdout).lines().await.map_while(Result::ok) {
                let _ = tx2.send((line, "stdout".to_string())).await;
            }
        }));
    }
    if let Some(stderr) = child.stderr.take() {
        let tx2 = tx.clone();
        pumps.push(tokio::spawn(async move {
            for line in BufReader::new(stderr).lines().await.map_while(Result::ok) {
                let _ = tx2.send((line, "stderr".to_string())).await;
            }
        }));
    }
    drop(tx);
    let mut tail: Vec<String> = Vec::new();
    while let Some((line, stream)) = rx.recv().await {
        tail.push(line.clone());
        if tail.len() > 20 {
            tail.remove(0);
        }
        let _ = app.emit(
            "opencode://binary-output",
            BinaryOutput { line, stream },
        );
    }
    for pump in pumps {
        let _ = pump.await;
    }
    let status = child
        .wait()
        .await
        .map_err(|e| format!("Failed to wait for process: {e}"))?;
    if status.success() {
        Ok(())
    } else {
        Err(format!(
            "Process exited with {status}. Last output:\n{}",
            tail.join("\n")
        ))
    }
}

#[tauri::command]
pub async fn opencode_install_binary(app: AppHandle) -> Result<(), String> {
    run_guarded_async("opencode_install_binary", async move {
        match install_plan() {
            InstallPlan::CurlScript { command } => {
                let mut cmd = Command::new("/bin/bash");
                cmd.arg("-c").arg(&command);
                run_streaming(app, cmd).await
            }
            InstallPlan::Manual { commands } => Err(format!(
                "Automatic install is not available on this platform. Run one of:\n{}",
                commands.join("\n")
            )),
        }
    })
    .await
}

#[tauri::command]
pub async fn opencode_upgrade_binary(app: AppHandle, binary: String) -> Result<(), String> {
    run_guarded_async("opencode_upgrade_binary", async move {
        let mut cmd = Command::new(&binary);
        cmd.arg("upgrade");
        run_streaming(app, cmd).await
    })
    .await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn candidate_paths_put_override_first() {
        let home = Path::new("/home/tester");
        let paths = candidate_paths(Some("/custom/opencode"), home);
        assert_eq!(paths[0], PathBuf::from("/custom/opencode"));
        assert_eq!(paths.len(), 6);
    }

    #[test]
    fn candidate_paths_without_override_start_with_opencode_dir() {
        let home = Path::new("/home/tester");
        let paths = candidate_paths(None, home);
        assert_eq!(paths[0], home.join(".opencode/bin").join(binary_file_name()));
        assert!(paths.contains(&PathBuf::from("/opt/homebrew/bin").join(binary_file_name())));
        assert!(paths.contains(&home.join(".local/bin").join(binary_file_name())));
    }

    #[test]
    fn candidate_paths_skip_blank_override() {
        let home = Path::new("/home/tester");
        let paths = candidate_paths(Some("  "), home);
        assert_eq!(paths.len(), 5);
    }

    #[test]
    fn parse_version_extracts_semver_token() {
        assert_eq!(parse_version_output("1.17.18\n").as_deref(), Some("1.17.18"));
        assert_eq!(parse_version_output("opencode v2.0.1 (abc)").as_deref(), Some("2.0.1"));
        assert_eq!(parse_version_output("no version here"), None);
    }

    #[test]
    fn install_plan_matches_platform() {
        match install_plan() {
            #[cfg(windows)]
            InstallPlan::Manual { commands } => assert!(!commands.is_empty()),
            #[cfg(not(windows))]
            InstallPlan::CurlScript { command } => {
                assert!(command.contains("opencode.ai"), "official installer URL: {command}");
            }
        }
    }
}
