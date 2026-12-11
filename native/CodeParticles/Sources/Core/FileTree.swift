import Foundation

public struct FileNode: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let name: String
    public let url: URL
    public let isDirectory: Bool
    public var children: [FileNode]?

    public init(name: String, url: URL, isDirectory: Bool, children: [FileNode]? = nil) {
        self.name = name
        self.url = url
        self.isDirectory = isDirectory
        self.children = children
    }
}

public enum FileTreeBuilder {
    private static let excludedNames: Set<String> = [
        ".code-particles", ".llm-wiki", ".obsidian", ".git", "node_modules", ".DS_Store",
    ]

    /// Recursive listing for the sidebar tree. Hidden app dirs excluded;
    /// directories sort before files, then alphabetically.
    public static func buildTree(at root: URL) -> [FileNode] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var nodes: [FileNode] = []
        for entry in entries where !excludedNames.contains(entry.lastPathComponent) {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                let children = buildTree(at: entry)
                nodes.append(FileNode(
                    name: entry.lastPathComponent,
                    url: entry,
                    isDirectory: true,
                    children: children.isEmpty ? nil : children
                ))
            } else {
                nodes.append(FileNode(name: entry.lastPathComponent, url: entry, isDirectory: false))
            }
        }
        return nodes.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    public static func symbolName(for node: FileNode) -> String {
        if node.isDirectory { return "folder" }
        switch node.url.pathExtension.lowercased() {
        case "md", "markdown", "txt": return "doc.text"
        case "png", "jpg", "jpeg", "gif", "svg", "webp", "heic": return "photo"
        case "pdf": return "doc.richtext"
        case "mp3", "wav": return "music.note"
        case "mp4", "mov": return "film"
        case "swift", "ts", "tsx", "js", "jsx", "rs", "py", "json", "yaml", "yml", "toml":
            return "chevron.left.forwardslash.chevron.right"
        default: return "doc"
        }
    }
}
