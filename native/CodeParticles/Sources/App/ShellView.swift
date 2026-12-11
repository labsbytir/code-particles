import SwiftUI

/// Three-column shell mirroring the Tauri layout: icon rail, optional
/// project file-tree column (hidden for standalone views), content.
struct ShellView: View {
    @State private var selectedView: AppView = .wiki
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        HStack(spacing: 0) {
            IconSidebar(selectedView: $selectedView)

            if !selectedView.isStandalone {
                fileTreeColumn(palette: palette)
                Rectangle()
                    .fill(palette.border.color)
                    .frame(width: 1)
            }

            content(palette: palette)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.background.color)
    }

    private func fileTreeColumn(palette: AppPalette) -> some View {
        // Real file tree lands in Task 5; keep the column present so the
        // layout proportions match the Tauri build from day one.
        ZStack {
            palette.background.color
            Text("Files")
                .font(.appFont(size: 12))
                .foregroundStyle(palette.mutedForeground.color)
        }
        .frame(width: 260)
    }

    @ViewBuilder
    private func content(palette: AppPalette) -> some View {
        switch selectedView {
        case .wiki:
            Text("Wiki")
                .font(.appFont(size: 18, weight: .semibold))
                .foregroundStyle(palette.foreground.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.background.color)
        default:
            PlaceholderView(view: selectedView)
        }
    }
}
