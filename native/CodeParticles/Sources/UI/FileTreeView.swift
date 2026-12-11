import SwiftUI

struct FileTreeView: View {
    let rootURL: URL
    @Binding var selectedPath: String?
    @Environment(\.colorScheme) private var colorScheme
    @State private var tree: [FileNode] = []
    @State private var expanded: Set<String> = []

    private var fileSelection: Binding<String?> {
        Binding(
            get: { selectedPath },
            set: { newValue in
                // Directory rows are tagged "dir:<path>" and are not files.
                if let newValue, !newValue.hasPrefix("dir:") {
                    selectedPath = newValue
                }
            }
        )
    }

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        List(selection: fileSelection) {
            OutlineGroup(tree, children: \.children) { node in
                HStack(spacing: 6) {
                    Image(systemName: FileTreeBuilder.symbolName(for: node))
                        .foregroundStyle(palette.mutedForeground.color)
                        .frame(width: 16)
                    Text(node.name)
                        .font(.appFont(size: 13))
                        .foregroundStyle(palette.foreground.color)
                        .lineLimit(1)
                }
                .tag(node.isDirectory ? "dir:\(node.id)" : node.id)
            }
        }
        .listStyle(.sidebar)
        .background(palette.background.color)
        .task(id: rootURL) {
            // Build off the main actor: large raw/ trees must not freeze UI.
            let root = rootURL
            tree = await Task.detached { FileTreeBuilder.buildTree(at: root) }.value
        }
    }
}
