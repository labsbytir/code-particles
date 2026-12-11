import Foundation

/// Observable app state shared by the shell, welcome flow, and views.
@MainActor
final class AppState: ObservableObject {
    @Published var project: WikiProject?
    @Published var selectedView: AppView = .wiki
    @Published var selectedFilePath: String?

    /// Open the most recent project, if any (launch behavior parity with
    /// the Tauri build's last-project restore, minus its migrations).
    func restoreLastProject() {
        guard project == nil, let recent = ProjectStore.recents().first else { return }
        try? openProject(atPath: recent.path)
    }

    func openProject(atPath path: String) throws {
        let opened = try ProjectService.openProject(path: path)
        project = opened
        ProjectStore.addRecent(opened)
        if selectedFilePath == nil {
            selectedFilePath = URL(fileURLWithPath: path)
                .appendingPathComponent("wiki/index.md").path
        }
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
