use std::fs;
use std::path::Path;

use chrono::Local;
use tauri::AppHandle;
use tauri_plugin_opener::OpenerExt;

use crate::panic_guard::run_guarded;
use crate::types::wiki::WikiProject;

#[tauri::command]
pub fn create_project(name: String, path: String) -> Result<WikiProject, String> {
    run_guarded("create_project", || create_project_impl(name, path))
}

fn create_project_impl(name: String, path: String) -> Result<WikiProject, String> {
    let root = Path::new(&path).join(&name);

    if root.exists() {
        return Err(format!("Directory already exists: '{}'", root.display()));
    }

    // Create all required subdirectories
    let dirs = [
        "raw/sources",
        "raw/assets",
        "wiki/entities",
        "wiki/concepts",
        "wiki/sources",
        "wiki/queries",
        "wiki/comparisons",
        "wiki/synthesis",
    ];
    for dir in &dirs {
        fs::create_dir_all(root.join(dir))
            .map_err(|e| format!("Failed to create directory '{}': {}", dir, e))?;
    }

    let today = Local::now().format("%Y-%m-%d").to_string();

    // schema.md
    let schema_content = format!(
        r#"# Wiki Schema

## Page Types

| Type | Directory | Purpose |
|------|-----------|---------|
| entity | wiki/entities/ | Named things (models, companies, people, datasets) |
| concept | wiki/concepts/ | Ideas, techniques, phenomena |
| source | wiki/sources/ | Papers, articles, talks, blog posts |
| query | wiki/queries/ | Open questions under investigation |
| comparison | wiki/comparisons/ | Side-by-side analysis of related entities |
| synthesis | wiki/synthesis/ | Cross-cutting summaries and conclusions |

## Naming Conventions

- Files: `kebab-case.md`
- Entities: match official name where possible (e.g., `gpt-4.md`, `openai.md`)
- Concepts: descriptive noun phrases (e.g., `chain-of-thought.md`)
- Sources: `author-year-slug.md` (e.g., `wei-2022-chain-of-thought.md`)
- Queries: question as slug (e.g., `does-scale-improve-reasoning.md`)

## Frontmatter

All pages must include YAML frontmatter:

```yaml
---
type: entity | concept | source | query | comparison | synthesis | overview
title: Human-readable title
tags: []
related: []
created: YYYY-MM-DD
updated: YYYY-MM-DD
---
```

Source pages also include:
```yaml
authors: []
year: YYYY
url: ""
venue: ""
```

## Index Format

`wiki/index.md` lists all pages grouped by type. Each entry:
```
- [[page-slug]] — one-line description
```

## Log Format

`wiki/log.md` records research activity in reverse chronological order:
```
## YYYY-MM-DD

- Action taken / finding noted
```

## Cross-referencing Rules

- Use `[[page-slug]]` syntax to link between wiki pages
- Every entity and concept should appear in `wiki/index.md`
- Queries link to the sources and concepts they draw on
- Synthesis pages cite all contributing sources via `related:`

## Contradiction Handling

When sources contradict each other:
1. Note the contradiction in the relevant concept or entity page
2. Create or update a query page to track the open question
3. Link both sources from the query page
4. Resolve in a synthesis page once sufficient evidence exists
"#
    );
    write_file_inner(root.join("schema.md"), &schema_content)?;

    // purpose.md
    let purpose_content = r#"# Project Purpose

## Goal

<!-- What are you trying to understand or build? -->

## Key Questions

<!-- List the primary questions driving this research -->

1.
2.
3.

## Scope

<!-- What is in scope? What is explicitly out of scope? -->

**In scope:**
-

**Out of scope:**
-

## Thesis

<!-- Your current working hypothesis or conclusion (update as research progresses) -->

> TBD
"#;
    write_file_inner(root.join("purpose.md"), purpose_content)?;

    // wiki/index.md
    let index_content = r#"# Wiki Index

## Entities

## Concepts

## Sources

## Queries

## Comparisons

## Synthesis
"#;
    write_file_inner(root.join("wiki/index.md"), index_content)?;

    // wiki/log.md
    let log_content = format!(
        r#"# Research Log

## {today}

- Project created
"#
    );
    write_file_inner(root.join("wiki/log.md"), &log_content)?;

    // wiki/overview.md
    let overview_content = r#"---
type: overview
title: Project Overview
tags: []
related: []
---

# Overview

<!-- Provide a high-level summary of what this wiki covers and its current state. Update regularly as understanding deepens. -->
"#;
    write_file_inner(root.join("wiki/overview.md"), overview_content)?;

    // .obsidian config for Obsidian compatibility
    fs::create_dir_all(root.join(".obsidian"))
        .map_err(|e| format!("Failed to create .obsidian: {}", e))?;

    // Obsidian app config: set attachment folder, exclude hidden dirs
    let obsidian_app_config = r#"{
  "attachmentFolderPath": "raw/assets",
  "userIgnoreFilters": [
    ".cache",
    ".code-particles",
    ".superpowers"
  ],
  "useMarkdownLinks": false,
  "newLinkFormat": "shortest",
  "showUnsupportedFiles": false
}"#;
    write_file_inner(root.join(".obsidian/app.json"), obsidian_app_config)?;

    // Obsidian appearance: dark mode
    let obsidian_appearance = r#"{
  "baseFontSize": 16,
  "theme": "obsidian"
}"#;
    write_file_inner(root.join(".obsidian/appearance.json"), obsidian_appearance)?;

    // Enable graph view and backlinks core plugins
    let obsidian_core_plugins = r#"{
  "file-explorer": true,
  "global-search": true,
  "graph": true,
  "backlink": true,
  "tag-pane": true,
  "page-preview": true,
  "outgoing-link": true,
  "starred": true
}"#;
    write_file_inner(
        root.join(".obsidian/core-plugins.json"),
        obsidian_core_plugins,
    )?;

    Ok(WikiProject {
        name,
        // Forward slashes for cross-platform consistency in the TS layer.
        path: root.to_string_lossy().replace('\\', "/"),
    })
}

#[tauri::command]
pub fn open_project(path: String) -> Result<WikiProject, String> {
    run_guarded("open_project", || {
        let root = Path::new(&path);

        validate_wiki_project_root(root)?;

        // Derive project name from the directory name
        let name = root
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("Unknown")
            .to_string();

        Ok(WikiProject {
            name,
            // Forward slashes for cross-platform consistency in the TS layer.
            path: path.replace('\\', "/"),
        })
    })
}

#[tauri::command]
pub fn open_project_folder(app: AppHandle, path: String) -> Result<(), String> {
    run_guarded("open_project_folder", || {
        let root = Path::new(&path);
        validate_wiki_project_root(root)?;

        let canonical = root
            .canonicalize()
            .map_err(|e| format!("Failed to resolve project path '{}': {}", path, e))?;
        let canonical = canonical.to_string_lossy().to_string();

        match app.opener().open_path(canonical.clone(), None::<&str>) {
            Ok(()) => Ok(()),
            Err(open_err) => app
                .opener()
                .reveal_item_in_dir(canonical)
                .map_err(|reveal_err| {
                    format!(
                        "Failed to open project folder: {}; reveal fallback also failed: {}",
                        open_err, reveal_err
                    )
                }),
        }
    })
}

#[tauri::command]
pub fn open_path_in_project(
    app: AppHandle,
    project_path: String,
    target_path: String,
) -> Result<(), String> {
    run_guarded("open_path_in_project", || {
        let root = Path::new(&project_path);
        validate_wiki_project_root(root)?;

        let root_canonical = root
            .canonicalize()
            .map_err(|e| format!("Failed to resolve project path '{}': {}", project_path, e))?;
        let target = Path::new(&target_path);
        let target = if target.is_absolute() {
            target.to_path_buf()
        } else {
            root_canonical.join(target)
        };
        let target_canonical = target.canonicalize().map_err(|e| {
            format!(
                "Failed to resolve target path '{}': {}",
                target.display(),
                e
            )
        })?;

        if !target_canonical.starts_with(&root_canonical) {
            return Err(format!(
                "Refusing to open a path outside the project: '{}'",
                target_canonical.display()
            ));
        }

        let target = target_canonical.to_string_lossy().to_string();
        match app.opener().open_path(target.clone(), None::<&str>) {
            Ok(()) => Ok(()),
            Err(open_err) => app
                .opener()
                .reveal_item_in_dir(target)
                .map_err(|reveal_err| {
                    format!(
                        "Failed to open project path: {}; reveal fallback also failed: {}",
                        open_err, reveal_err
                    )
                }),
        }
    })
}

/// Rename legacy `.llm-wiki/` data dirs (pre-Code Particles) to
/// `.code-particles/` so chats, settings, and the project UUID survive
/// the rename. No-op per dir when the new dir exists or no legacy dir is
/// present. A failed rename is an error: silently leaving data behind
/// would strand it where no reader looks anymore. Also patches the
/// Obsidian ignore filter whenever the new data dir is present (covers
/// projects where both dirs exist).
fn migrate_data_dir(root: &Path) -> Result<(), String> {
    rename_legacy_dir(root, ".llm-wiki", ".code-particles")?;
    rename_legacy_dir(root, ".llm-wiki-imported", ".code-particles-imported")?;

    let new_dir = root.join(".code-particles");
    if new_dir.exists() {
        let app_json = root.join(".obsidian").join("app.json");
        if let Ok(contents) = fs::read_to_string(&app_json) {
            if contents.contains(".llm-wiki") {
                let _ = fs::write(&app_json, contents.replace(".llm-wiki", ".code-particles"));
            }
        }
    }
    Ok(())
}

fn rename_legacy_dir(root: &Path, legacy: &str, new: &str) -> Result<(), String> {
    let new_dir = root.join(new);
    let legacy_dir = root.join(legacy);
    if new_dir.exists() || !legacy_dir.is_dir() {
        return Ok(());
    }
    fs::rename(&legacy_dir, &new_dir).map_err(|e| {
        format!(
            "Failed to rename legacy dir '{}' to '{}': {}. Close applications using this project folder (e.g. Obsidian), then reopen the project.",
            legacy_dir.display(),
            new_dir.display(),
            e
        )
    })
}

fn validate_wiki_project_root(root: &Path) -> Result<(), String> {
    if !root.exists() {
        return Err(format!("Path does not exist: '{}'", root.display()));
    }
    if !root.is_dir() {
        return Err(format!("Path is not a directory: '{}'", root.display()));
    }

    if !root.join("schema.md").exists() {
        return Err(format!(
            "Not a valid wiki project (missing schema.md): '{}'",
            root.display()
        ));
    }
    if !root.join("wiki").is_dir() {
        return Err(format!(
            "Not a valid wiki project (missing wiki/ directory): '{}'",
            root.display()
        ));
    }

    migrate_data_dir(root)?;

    Ok(())
}

fn write_file_inner(path: std::path::PathBuf, contents: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| {
            format!(
                "Failed to create parent dirs for '{}': {}",
                path.display(),
                e
            )
        })?;
    }
    fs::write(&path, contents)
        .map_err(|e| format!("Failed to write file '{}': {}", path.display(), e))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn fresh_root(tag: &str) -> PathBuf {
        let root = std::env::temp_dir()
            .join(format!("codeparticles-migrate-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).expect("create temp root");
        root
    }

    fn cleanup(root: &Path) {
        let _ = fs::remove_dir_all(root);
    }

    #[test]
    fn migrate_renames_legacy_dir_and_patches_obsidian_filter() {
        let root = fresh_root("rename");
        fs::create_dir_all(root.join(".llm-wiki")).expect("legacy dir");
        fs::write(root.join(".llm-wiki/project.json"), "{}").expect("legacy identity");
        fs::create_dir_all(root.join(".llm-wiki-imported")).expect("legacy imported dir");
        fs::create_dir_all(root.join(".obsidian")).expect("obsidian dir");
        fs::write(
            root.join(".obsidian/app.json"),
            r#"{"userIgnoreFilters":[".llm-wiki"]}"#,
        )
        .expect("obsidian config");

        migrate_data_dir(&root).expect("migration succeeds");

        assert!(root.join(".code-particles/project.json").exists());
        assert!(!root.join(".llm-wiki").exists());
        assert!(root.join(".code-particles-imported").is_dir());
        assert!(!root.join(".llm-wiki-imported").exists());
        let app_json = fs::read_to_string(root.join(".obsidian/app.json")).expect("read config");
        assert!(app_json.contains(".code-particles"), "filter patched: {app_json}");
        assert!(!app_json.contains(".llm-wiki"), "no legacy filter left: {app_json}");
        cleanup(&root);
    }

    #[test]
    fn migrate_is_noop_when_new_dir_exists() {
        let root = fresh_root("both");
        fs::create_dir_all(root.join(".code-particles")).expect("new dir");
        fs::write(root.join(".code-particles/marker.txt"), "new").expect("new marker");
        fs::create_dir_all(root.join(".llm-wiki")).expect("legacy dir");
        fs::write(root.join(".llm-wiki/marker.txt"), "legacy").expect("legacy marker");
        fs::create_dir_all(root.join(".obsidian")).expect("obsidian dir");
        fs::write(
            root.join(".obsidian/app.json"),
            r#"{"userIgnoreFilters":[".llm-wiki"]}"#,
        )
        .expect("obsidian config");

        migrate_data_dir(&root).expect("migration succeeds");

        assert_eq!(
            fs::read_to_string(root.join(".code-particles/marker.txt")).expect("read new"),
            "new"
        );
        assert!(root.join(".llm-wiki/marker.txt").exists());
        let app_json = fs::read_to_string(root.join(".obsidian/app.json")).expect("read config");
        assert!(app_json.contains(".code-particles"), "filter patched even when both dirs exist: {app_json}");
        cleanup(&root);
    }

    #[test]
    fn migrate_is_noop_without_legacy_dir() {
        let root = fresh_root("none");

        migrate_data_dir(&root).expect("migration succeeds");

        assert!(!root.join(".code-particles").exists());
        cleanup(&root);
    }

    #[cfg(unix)]
    #[test]
    fn migrate_errors_when_rename_fails() {
        use std::os::unix::fs::PermissionsExt;

        let root = fresh_root("renamefail");
        fs::create_dir_all(root.join(".llm-wiki")).expect("legacy dir");
        fs::set_permissions(&root, fs::Permissions::from_mode(0o555)).expect("make root read-only");

        let result = migrate_data_dir(&root);

        fs::set_permissions(&root, fs::Permissions::from_mode(0o755)).expect("restore perms");
        assert!(result.is_err(), "rename failure must surface, got {result:?}");
        assert!(root.join(".llm-wiki").is_dir());
        cleanup(&root);
    }
}
