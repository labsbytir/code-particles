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

    /// Depth cap mirroring the Rust backend's walk bound (fs.rs);
    /// symlinked directories are skipped so cycles cannot recurse.
    private static let maxDepth = 30

    /// Recursive listing for the sidebar tree. Hidden app dirs excluded;
    /// directories sort before files, then alphabetically.
    public static func buildTree(at root: URL) -> [FileNode] {
        buildTree(at: root, depth: 0)
    }

    private static func buildTree(at root: URL, depth: Int) -> [FileNode] {
        guard depth <= maxDepth else { return [] }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var nodes: [FileNode] = []
        for entry in entries where !excludedNames.contains(entry.lastPathComponent) {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isDir = values?.isDirectory ?? false
            let isSymlink = values?.isSymbolicLink ?? false
            // Skip every symlink: dir symlinks can cycle, and a symlinked
            // dir may also report as a plain file via resource values.
            if isSymlink { continue }
            if isDir {
                let children = buildTree(at: entry, depth: depth + 1)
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
