import SwiftUI

/// Top-level views, mirroring `WikiState["activeView"]` in the Tauri build.
public enum AppView: String, CaseIterable, Identifiable {
    case chat
    case wiki
    case sources
    case search
    case graph
    case lint
    case review
    case opencode
    case skills
    case settings

    public var id: String { rawValue }

    /// Standalone views hide the project file tree and right panel,
    /// matching `isStandaloneView` in research-panel-nav.ts.
    public var isStandalone: Bool {
        switch self {
        case .chat, .opencode, .skills, .settings:
            return true
        case .wiki, .sources, .search, .graph, .lint, .review:
            return false
        }
    }

    public var symbolName: String {
        switch self {
        case .chat: return "message"
        case .wiki: return "doc.text"
        case .sources: return "folder"
        case .search: return "magnifyingglass"
        case .graph: return "network"
        case .lint: return "checklist"
        case .review: return "list.clipboard"
        case .opencode: return "cpu"
        case .skills: return "sparkles"
        case .settings: return "gearshape"
        }
    }

    public var title: String {
        switch self {
        case .chat: return "Chat"
        case .wiki: return "Wiki"
        case .sources: return "Sources"
        case .search: return "Search"
        case .graph: return "Graph"
        case .lint: return "Lint"
        case .review: return "Review"
        case .opencode: return "OpenCode"
        case .skills: return "Skills"
        case .settings: return "Settings"
        }
    }
}
