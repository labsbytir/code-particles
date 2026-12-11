import Foundation

/// Observable app state shared by the shell, welcome flow, and views.
@MainActor
final class AppState: ObservableObject {
    @Published var project: WikiProject?
    @Published var selectedView: AppView = .wiki
    @Published var selectedFilePath: String?

    /// Currently held security-scoped access for the open project (sandbox).
    private var accessedURL: URL?

    /// Open the most recent project that still exists (launch behavior
    /// parity with the Tauri build's last-project restore). Stale recents
    /// (deleted/moved folders) are pruned instead of blocking restore.
    func restoreLastProject() {
        guard project == nil else { return }
        for recent in ProjectStore.recents() {
            do {
                try openProject(atPath: recent.path)
                return
            } catch {
                ProjectStore.removeRecent(path: recent.path)
            }
        }
    }

    func openProject(atPath path: String) throws {
        // Establish sandbox access for bookmarked folders before any reads.
        if let accessedURL {
            accessedURL.stopAccessingSecurityScopedResource()
            self.accessedURL = nil
        }
        if let resolved = BookmarkStore.resolvedURL(forPath: path),
           resolved.startAccessingSecurityScopedResource() {
            accessedURL = resolved
        }
        let opened = try ProjectService.openProject(path: path)
        project = opened
        ProjectStore.addRecent(opened)
        selectedFilePath = URL(fileURLWithPath: path)
            .appendingPathComponent("wiki/index.md").path
        selectedView = .wiki
    }

    /// Return to the welcome screen (switch-project affordance).
    func closeProject() {
        accessedURL?.stopAccessingSecurityScopedResource()
        accessedURL = nil
        project = nil
        selectedFilePath = nil
    }

    func createProject(name: String, parentPath: String, templateID: String, outputLanguage: String = "English") throws {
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
}
