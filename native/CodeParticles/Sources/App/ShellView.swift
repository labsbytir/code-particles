import SwiftUI

/// Three-column shell mirroring the Tauri layout: icon rail, optional
/// project file-tree column (hidden for standalone views), content.
struct ShellView: View {
    @StateObject private var appState = AppState()
    @ObservedObject private var permissionCenter = PermissionCenter.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        GeometryReader { proxy in
        HStack(spacing: 0) {
            IconSidebar(selectedView: $appState.selectedView, appState: appState)

            if !appState.selectedView.isStandalone, let project = appState.project, proxy.size.width >= 1000 {
                FileTreeView(rootURL: project.url, selectedPath: $appState.selectedFilePath)
                    .frame(width: 260)
                Rectangle()
                    .fill(palette.border.color)
                    .frame(width: 1)
            }

            content(palette: palette)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        }
        .background(palette.background.color)
        .onAppear { Task { await appState.restoreLastProject() } }
        .sheet(isPresented: Binding(
            get: { permissionCenter.pending != nil },
            set: { if !$0 { permissionCenter.denyPending() } }
        )) {
            if let request = permissionCenter.pending {
                PermissionPromptView(request: request) { decision in
                    permissionCenter.respond(decision)
                }
            }
        }
    }

    @ViewBuilder
    private func content(palette: AppPalette) -> some View {
        switch appState.selectedView {
        case .wiki:
            if let project = appState.project {
                let filePath = appState.selectedFilePath
                    ?? project.url.appendingPathComponent("wiki/index.md").path
                MarkdownPreview(fileURL: URL(fileURLWithPath: filePath))
            } else {
                WelcomeView(appState: appState)
            }
        case .settings:
            SettingsView()
        case .opencode:
            OpenCodeView(projectPath: appState.project?.path)
        default:
            PlaceholderView(view: appState.selectedView)
        }
    }
}
