import SwiftUI

/// Settings categories mirroring the Tauri build's settings sidebar.
/// Panes implemented in V1: Interface (theme) and OpenCode (binary path
/// persistence). The rest are honest placeholders until their phases.
enum SettingsCategory: String, CaseIterable, Identifiable {
    case general
    case llm
    case embedding
    case multimodal
    case webSearch
    case network
    case sourceWatch
    case scheduledImport
    case mineru
    case apiServer
    case opencode
    case output
    case interface
    case maintenance
    case changelog
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .llm: return "LLM Models"
        case .embedding: return "Embeddings"
        case .multimodal: return "Image Captioning"
        case .webSearch: return "External Information Sources"
        case .network: return "Network"
        case .sourceWatch: return "Source Watch"
        case .scheduledImport: return "Scheduled Import"
        case .mineru: return "MinerU PDF"
        case .apiServer: return "API + MCP"
        case .opencode: return "OpenCode"
        case .output: return "Output"
        case .interface: return "Interface"
        case .maintenance: return "Maintenance"
        case .changelog: return "Changelog"
        case .about: return "About"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .llm: return "cpu"
        case .embedding: return "number"
        case .multimodal: return "photo"
        case .webSearch: return "globe"
        case .network: return "network"
        case .sourceWatch: return "folder.badge.gearshape"
        case .scheduledImport: return "clock"
        case .mineru: return "doc.richtext"
        case .apiServer: return "server.rack"
        case .opencode: return "terminal"
        case .output: return "character.bubble"
        case .interface: return "paintbrush"
        case .maintenance: return "wrench.and.screwdriver"
        case .changelog: return "clock.arrow.circlepath"
        case .about: return "info.circle"
        }
    }
}

struct SettingsView: View {
    @State private var category: SettingsCategory = .interface

    var body: some View {
        NavigationSplitView {
            List(SettingsCategory.allCases, selection: $category) { item in
                Label(item.title, systemImage: item.symbolName)
                    .tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private var detail: some View {
        switch category {
        case .interface:
            InterfaceSettingsPane()
        case .opencode:
            OpencodeSettingsPane()
        default:
            PlaceholderSettingsPane(category: category)
        }
    }
}

private struct InterfaceSettingsPane: View {
    @AppStorage("themeMode") private var themeModeRaw: String = ThemeMode.system.rawValue

    private var themeMode: Binding<ThemeMode> {
        Binding(
            get: { ThemeMode(rawValue: themeModeRaw) ?? .system },
            set: { themeModeRaw = $0.rawValue }
        )
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: themeMode) {
                    Text("System").tag(ThemeMode.system)
                    Text("Light").tag(ThemeMode.light)
                    Text("Dark").tag(ThemeMode.dark)
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle("Interface")
    }
}

private struct OpencodeSettingsPane: View {
    @AppStorage("opencodeBinaryPath") private var binaryPath: String = ""

    var body: some View {
        Form {
            Section("OpenCode CLI") {
                TextField("Binary path (empty = auto-detect)", text: $binaryPath)
                    .font(.monoFont(size: 13))
                Text("Leave empty to auto-detect (PATH and standard install locations). The OpenCode chat view (phase V6) scans, installs if missing, and lists models from this binary.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle("OpenCode")
    }
}

private struct PlaceholderSettingsPane: View {
    let category: SettingsCategory

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: category.symbolName)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text(category.title)
                .font(.appFont(size: 17, weight: .semibold))
            Text("Available in a later native phase.")
                .font(.appFont(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(category.title)
    }
}
