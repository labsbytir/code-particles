import AppKit
import Foundation

/// Observable app state shared by the shell, welcome flow, and views.
/// Sandbox access: project folders outside the container require an
/// explicit permission prompt (PermissionCenter) followed by a system
/// folder panel; grants persist as security-scoped bookmarks.
@MainActor
final class AppState: ObservableObject {
    @Published var project: WikiProject?
    @Published var selectedView: AppView = .wiki
    @Published var selectedFilePath: String?

    /// Currently held security-scoped grants (sandbox).
    private var accessedURLs: [URL] = []

    /// Open the most recent project that still exists (launch behavior
    /// parity with the Tauri build's last-project restore). Stale recents
    /// (deleted/moved folders) are pruned instead of blocking restore.
    /// Never prompts at launch — only explicit user opens prompt.
    func restoreLastProject() async {
        guard project == nil else { return }
        for recent in ProjectStore.recents() {
            do {
                try await openProject(atPath: recent.path, promptIfNeeded: false)
                return
            } catch {
                ProjectStore.removeRecent(path: recent.path)
            }
        }
    }

    func openProject(atPath path: String, promptIfNeeded: Bool = true) async throws {
        if promptIfNeeded {
            try await ensureFolderAccess(toPath: path, purpose: "Open this project")
        } else {
            refreshGrantedAccess()
        }
        let opened = try ProjectService.openProject(path: path)
        project = opened
        ProjectStore.addRecent(opened)
        selectedFilePath = URL(fileURLWithPath: path)
            .appendingPathComponent("wiki/index.md").path
        selectedView = .wiki
    }

    func createProject(name: String, parentPath: String, templateID: String, outputLanguage: String = "English") async throws {
        try await ensureFolderAccess(toPath: parentPath, purpose: "Create a project here")
        let created = try ProjectService.createProject(
            name: name,
            parentPath: parentPath,
            templateID: templateID,
            outputLanguage: outputLanguage
        )
        project = created
        ProjectStore.addRecent(created)
        selectedFilePath = created.url.appendingPathComponent("wiki/index.md").path
        selectedView = .wiki
    }

    /// Return to the welcome screen (switch-project affordance).
    func closeProject() {
        accessedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
        accessedURLs = []
        project = nil
        selectedFilePath = nil
    }

    // MARK: - Sandbox access

    private func refreshGrantedAccess() {
        accessedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
        accessedURLs = BookmarkStore.startAllGrantedAccess()
    }

    private func hasAccess(toPath path: String) -> Bool {
        // Under the sandbox NSHomeDirectory() is the container's Data dir.
        if PermissionCenter.isInside(path: path, containerRoot: NSHomeDirectory()) {
            return true
        }
        if BookmarkStore.hasGrant(forPath: path) { return true }
        return accessedURLs.contains { granted in
            let grantedPath = granted.path
            return path == grantedPath || path.hasPrefix(grantedPath.hasSuffix("/") ? grantedPath : grantedPath + "/")
        }
    }

    /// Prompt first (in-app permission sheet), then let the system panel
    /// mediate the actual grant. Denial throws `.permissionDenied`.
    private func ensureFolderAccess(toPath path: String, purpose: String) async throws {
        refreshGrantedAccess()
        if hasAccess(toPath: path) { return }

        let decision = await PermissionCenter.shared.prompt(AccessRequest(
            title: "Allow access outside the container?",
            message: "\(purpose) needs a folder outside the Code Particles sandbox container. You will be asked to choose that folder next; Code Particles can then read and write only inside it.",
            paths: [path],
            consentKey: "folder:" + path
        ))
        guard decision != .denied else {
            throw ProjectError.permissionDenied(path)
        }

        guard let picked = promptForFolder(containing: path) else {
            throw ProjectError.permissionDenied(path)
        }
        // The picked folder must be the requested path or an ancestor of it.
        let pickedPath = picked.path
        let acceptable = pickedPath == path
            || path.hasPrefix(pickedPath.hasSuffix("/") ? pickedPath : pickedPath + "/")
        guard acceptable else {
            throw ProjectError.permissionDenied(path)
        }
        if decision == .always {
            BookmarkStore.saveBookmark(forPath: pickedPath)
        }
        if picked.startAccessingSecurityScopedResource() {
            accessedURLs.append(picked)
        }
    }

    private func promptForFolder(containing path: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Allow access"
        // Start at the nearest existing ancestor of the requested path.
        var candidate = URL(fileURLWithPath: path)
        while !FileManager.default.fileExists(atPath: candidate.path),
              candidate.path != candidate.deletingLastPathComponent().path {
            candidate = candidate.deletingLastPathComponent()
        }
        panel.directoryURL = candidate
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}
