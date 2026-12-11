import Foundation

/// A Code Particles wiki project on disk (same layout as the Tauri build).
public struct WikiProject: Codable, Equatable, Sendable, Hashable {
    public var name: String
    public var path: String
    /// Per-project LLM output language chosen at creation (persisted in
    /// the identity file; older projects without it decode as nil).
    public var outputLanguage: String?

    public init(name: String, path: String, outputLanguage: String? = nil) {
        self.name = name
        self.path = path
        self.outputLanguage = outputLanguage
    }

    public var url: URL { URL(fileURLWithPath: path) }
}

public enum ProjectError: Error, LocalizedError {
    case directoryExists(String)
    case invalidProject(String)
    case io(String)
    case permissionDenied(String)

    public var errorDescription: String? {
        switch self {
        case let .directoryExists(path): return "Directory already exists: '\(path)'"
        case let .invalidProject(message): return message
        case let .io(message): return message
        case let .permissionDenied(path): return "Permission denied: '\(path)' is outside the app container and access was not granted."
        }
    }
}

/// Port of the Rust create/validate/migrate behavior in
/// src-tauri/src/commands/project.rs, plus TS template application
/// (schema/purpose overwritten from the selected template, extra dirs).
public enum ProjectService {
    public static let dataDirName = ".code-particles"
    public static let legacyDataDirName = ".llm-wiki"
    public static let importedDirName = ".code-particles-imported"
    public static let legacyImportedDirName = ".llm-wiki-imported"

    public static func createProject(
        name: String,
        parentPath: String,
        templateID: String,
        outputLanguage: String = "English"
    ) throws -> WikiProject {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty, trimmedName != ".", trimmedName != "..",
              !trimmedName.contains("/"), !trimmedName.contains("\\")
        else {
            throw ProjectError.invalidProject("Invalid project name: '\(name)'")
        }
        let fm = FileManager.default
        let root = URL(fileURLWithPath: parentPath).appendingPathComponent(trimmedName)
        if fm.fileExists(atPath: root.path) {
            throw ProjectError.directoryExists(root.path)
        }
        guard let template = ProjectTemplates.template(id: templateID) else {
            throw ProjectError.invalidProject("Unknown template id: \"\(templateID)\"")
        }

        let dirs = [
            "raw/sources", "raw/assets",
            "wiki/entities", "wiki/concepts", "wiki/sources",
            "wiki/queries", "wiki/comparisons", "wiki/synthesis",
        ] + template.extraDirs
        for dir in dirs {
            do {
                try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
            } catch {
                throw ProjectError.io("Failed to create directory '\(dir)': \(error.localizedDescription)")
            }
        }

        let today = todayString()
        try write(root.appendingPathComponent("schema.md"), template.schema)
        try write(root.appendingPathComponent("purpose.md"), template.purpose)
        try write(root.appendingPathComponent("wiki/index.md"), indexContent)
        try write(
            root.appendingPathComponent("wiki/log.md"),
            "# Research Log\n\n## \(today)\n\n- Project created\n"
        )
        try write(root.appendingPathComponent("wiki/overview.md"), overviewContent)

        try fm.createDirectory(at: root.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try write(root.appendingPathComponent(".obsidian/app.json"), obsidianAppConfig)
        try write(root.appendingPathComponent(".obsidian/appearance.json"), obsidianAppearance)
        try write(root.appendingPathComponent(".obsidian/core-plugins.json"), obsidianCorePlugins)

        // Project identity (same shape the TS layer writes via ensureProjectId,
        // plus the creation-time output language for round-trip on open).
        let identityDir = root.appendingPathComponent(dataDirName)
        try fm.createDirectory(at: identityDir, withIntermediateDirectories: true)
        let identityObject: [String: Any] = [
            "id": UUID().uuidString.lowercased(),
            "createdAt": Int(Date().timeIntervalSince1970 * 1000),
            "outputLanguage": outputLanguage,
        ]
        let identityData = try JSONSerialization.data(withJSONObject: identityObject)
        let identity = String(decoding: identityData, as: UTF8.self)
        try write(identityDir.appendingPathComponent("project.json"), identity)

        return WikiProject(name: trimmedName, path: root.path, outputLanguage: outputLanguage)
    }

    public static func validateProject(atPath path: String) throws {
        let root = URL(fileURLWithPath: path)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir) else {
            throw ProjectError.invalidProject("Path does not exist: '\(path)'")
        }
        guard isDir.boolValue else {
            throw ProjectError.invalidProject("Path is not a directory: '\(path)'")
        }
        guard fm.fileExists(atPath: root.appendingPathComponent("schema.md").path) else {
            throw ProjectError.invalidProject("Not a valid wiki project (missing schema.md): '\(path)'")
        }
        guard fm.fileExists(atPath: root.appendingPathComponent("wiki").path, isDirectory: &isDir), isDir.boolValue else {
            throw ProjectError.invalidProject("Not a valid wiki project (missing wiki/ directory): '\(path)'")
        }
    }

    public static func openProject(path: String) throws -> WikiProject {
        try validateProject(atPath: path)
        try migrateLegacyDataDir(at: URL(fileURLWithPath: path))
        let name = URL(fileURLWithPath: path).lastPathComponent
        return WikiProject(name: name, path: path, outputLanguage: readOutputLanguage(atPath: path))
    }

    /// Output language persisted in the identity file at creation time.
    public static func readOutputLanguage(atPath path: String) -> String? {
        let identityURL = URL(fileURLWithPath: path)
            .appendingPathComponent(dataDirName)
            .appendingPathComponent("project.json")
        guard let data = try? Data(contentsOf: identityURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object["outputLanguage"] as? String
    }

    /// Rename legacy `.llm-wiki` dirs to `.code-particles` (ports the Rust
    /// migration): no-op per dir when the new dir exists; a failed rename
    /// throws rather than stranding data. Also patches the Obsidian ignore
    /// filter whenever the new data dir is present.
    public static func migrateLegacyDataDir(at root: URL) throws {
        try renameLegacyDir(in: root, legacy: legacyDataDirName, new: dataDirName)
        try renameLegacyDir(in: root, legacy: legacyImportedDirName, new: importedDirName)

        let newDir = root.appendingPathComponent(dataDirName)
        if FileManager.default.fileExists(atPath: newDir.path) {
            patchObsidianIgnoreFilter(at: root)
        }
    }

    private static func renameLegacyDir(in root: URL, legacy: String, new: String) throws {
        let fm = FileManager.default
        let newDir = root.appendingPathComponent(new)
        let legacyDir = root.appendingPathComponent(legacy)
        if fm.fileExists(atPath: newDir.path) { return }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: legacyDir.path, isDirectory: &isDir), isDir.boolValue else { return }
        do {
            try fm.moveItem(at: legacyDir, to: newDir)
        } catch {
            throw ProjectError.io(
                "Failed to rename legacy dir '\(legacyDir.path)' to '\(newDir.path)': \(error.localizedDescription). Close applications using this project folder (e.g. Obsidian), then reopen the project."
            )
        }
    }

    private static func patchObsidianIgnoreFilter(at root: URL) {
        let appJson = root.appendingPathComponent(".obsidian/app.json")
        guard let contents = try? String(contentsOf: appJson, encoding: .utf8),
              contents.contains(legacyDataDirName) else { return }
        try? contents
            .replacingOccurrences(of: legacyDataDirName, with: dataDirName)
            .write(to: appJson, atomically: true, encoding: .utf8)
    }

    public static func identityPath(forProjectAt path: String) -> String {
        URL(fileURLWithPath: path)
            .appendingPathComponent(dataDirName)
            .appendingPathComponent("project.json")
            .path
    }

    private static func write(_ url: URL, _ content: String) throws {
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw ProjectError.io("Failed to write '\(url.path)': \(error.localizedDescription)")
        }
    }

    private static func todayString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }

    private static let indexContent = """
    # Wiki Index

    ## Entities

    ## Concepts

    ## Sources

    ## Queries

    ## Comparisons

    ## Synthesis
    """

    private static let overviewContent = """
    ---
    type: overview
    title: Project Overview
    tags: []
    related: []
    ---

    # Overview

    <!-- Provide a high-level summary of what this wiki covers and its current state. Update regularly as understanding deepens. -->
    """

    private static let obsidianAppConfig = """
    {
      "attachmentFolderPath": "raw/assets",
      "userIgnoreFilters": [
        ".cache",
        ".code-particles",
        ".superpowers"
      ],
      "useMarkdownLinks": false,
      "newLinkFormat": "shortest",
      "showUnsupportedFiles": false
    }
    """

    private static let obsidianAppearance = """
    {
      "baseFontSize": 16,
      "theme": "obsidian"
    }
    """

    private static let obsidianCorePlugins = """
    {
      "file-explorer": true,
      "global-search": true,
      "graph": true,
      "backlink": true,
      "tag-pane": true,
      "page-preview": true,
      "outgoing-link": true,
      "starred": true
    }
    """
}

/// Security-scoped bookmarks for user-granted project folders. Under the
/// App Sandbox the app may only touch its container plus folders the user
/// picked in a panel; bookmarks persist that grant across launches.
public enum BookmarkStore {
    private static let key = "projectBookmarks"

    public static func saveBookmark(forPath path: String) {
        guard let data = try? URL(fileURLWithPath: path).bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        var map = (UserDefaults.standard.dictionary(forKey: key) as? [String: Data]) ?? [:]
        map[path] = data
        UserDefaults.standard.set(map, forKey: key)
    }

    /// True when a saved bookmark covers this path (exact or ancestor).
    public static func hasGrant(forPath path: String) -> Bool {
        guard let map = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] else { return false }
        return map.keys.contains { granted in
            path == granted || path.hasPrefix(granted.hasSuffix("/") ? granted : granted + "/")
        }
    }

    /// Start accessing every granted folder; returned URLs must be kept
    /// alive for the process lifetime (sandbox grants end when released).
    public static func startAllGrantedAccess() -> [URL] {
        guard let map = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] else { return [] }
        var accessed: [URL] = []
        for (_, data) in map {
            var stale = false
            guard let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), url.startAccessingSecurityScopedResource() else { continue }
            accessed.append(url)
        }
        return accessed
    }

    /// Resolve the bookmarked URL for a path, if one was granted.
    public static func resolvedURL(forPath path: String) -> URL? {
        guard let map = UserDefaults.standard.dictionary(forKey: key) as? [String: Data],
              let data = map[path]
        else { return nil }
        var stale = false
        return try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
    }
}

/// Recent-projects registry persisted in UserDefaults (native replacement
/// for the Tauri app-state `projectRegistry`/recents keys).
public enum ProjectStore {
    private static let recentsKey = "recentProjects"

    public static func recents() -> [WikiProject] {
        guard let data = UserDefaults.standard.data(forKey: recentsKey),
              let decoded = try? JSONDecoder().decode([WikiProject].self, from: data)
        else { return [] }
        return decoded
    }

    public static func addRecent(_ project: WikiProject) {
        var list = recents().filter { $0.path != project.path }
        list.insert(project, at: 0)
        list = Array(list.prefix(20))
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: recentsKey)
        }
    }

    public static func removeRecent(path: String) {
        let list = recents().filter { $0.path != path }
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: recentsKey)
        }
    }
}
