import SwiftUI

/// 48pt icon rail matching the Tauri build's `w-12` sidebar with 40pt
/// icon buttons. Bottom group (settings) is pinned to the end.
struct IconSidebar: View {
    @Binding var selectedView: AppView
    @ObservedObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    private var topViews: [AppView] {
        [.chat, .wiki, .sources, .search, .graph, .lint, .review, .opencode, .skills]
    }

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        VStack(spacing: 4) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .padding(.bottom, 6)
                .help("Code Particles")

            ForEach(topViews) { view in
                sidebarButton(view, palette: palette)
            }

            Spacer()

            Button {
                appState.closeProject()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 16))
                    .frame(width: 40, height: 40)
                    .foregroundStyle(palette.sidebarForeground.color.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(appState.project == nil)
            .help("Switch project")

            sidebarButton(.settings, palette: palette)
        }
        .frame(width: 48)
        .padding(.vertical, 8)
        .background(palette.sidebar.color)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(palette.sidebarBorder.color)
                .frame(width: 1)
        }
    }

    private func sidebarButton(_ view: AppView, palette: AppPalette) -> some View {
        let selected = selectedView == view
        return Button {
            selectedView = view
        } label: {
            Image(systemName: view.symbolName)
                .font(.system(size: 17))
                .frame(width: 40, height: 40)
                .foregroundStyle(selected ? palette.sidebarAccentForeground.color : palette.sidebarForeground.color.opacity(0.7))
                .background(selected ? palette.sidebarAccent.color : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(view.title)
    }
}
