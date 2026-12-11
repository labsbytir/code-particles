import SwiftUI

/// Native OpenCode chat: sessions list + streaming chat window with
/// model / reasoning / agent pickers, parallel session tabs, and inline
/// permission approvals. Server lifecycle lives in OpenCodeStore.
struct OpenCodeView: View {
    let projectPath: String?
    @StateObject private var store = OpenCodeStore()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        HStack(spacing: 0) {
            SessionListColumn(store: store, palette: palette)
            Rectangle().fill(palette.border.color).frame(width: 1)
            VStack(spacing: 0) {
                if store.isReady {
                    if let error = store.globalError {
                        banner(text: error, palette: palette, isError: false)
                    }
                    TabsStrip(store: store, palette: palette)
                    if let activeId = store.activeSessionId {
                        if let sessionError = store.errorBySession[activeId] {
                            banner(text: sessionError, palette: palette, isError: true)
                        }
                        MessageList(store: store, sessionId: activeId, palette: palette)
                        Composer(store: store, palette: palette)
                    } else {
                        Text("Start a new chat to begin")
                            .font(.appFont(size: 14))
                            .foregroundStyle(palette.mutedForeground.color)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Composer(store: store, palette: palette)
                    }
                } else {
                    SetupCard(store: store, palette: palette)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.background.color)
        .task(id: projectPath) {
            if let projectPath {
                await store.start(projectPath: projectPath)
            }
        }
    }

    private func banner(text: String, palette: AppPalette, isError: Bool) -> some View {
        Text(text)
            .font(.appFont(size: 12.5))
            .foregroundStyle(isError ? palette.destructive.color : palette.mutedForeground.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background((isError ? palette.destructive.color : palette.muted.color).opacity(isError ? 0.12 : 0.5))
    }
}

// MARK: - Setup card (binary missing / server not ready)

private struct SetupCard: View {
    @ObservedObject var store: OpenCodeStore
    let palette: AppPalette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch store.phase {
                case .binaryMissing:
                    Text("OpenCode CLI not found")
                        .font(.appFont(size: 18, weight: .semibold))
                    Text("Code Particles uses the OpenCode CLI installed on this device as its model source. Install it to continue.")
                        .font(.appFont(size: 13.5))
                        .foregroundStyle(palette.mutedForeground.color)
                    if let located = store.binary?.locatedPaths, !located.isEmpty {
                        Text("Found on this Mac (grant access to use)")
                            .font(.appFont(size: 12, weight: .medium))
                            .foregroundStyle(palette.mutedForeground.color)
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(located, id: \.self) { path in
                                Text(path).font(.monoFont(size: 11))
                                    .foregroundStyle(palette.foreground.color)
                                    .lineLimit(1)
                            }
                        }
                    }
                    if let checked = store.binary?.checked, !checked.isEmpty {
                        Text("Checked locations")
                            .font(.appFont(size: 12, weight: .medium))
                            .foregroundStyle(palette.mutedForeground.color)
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(checked, id: \.self) { path in
                                Text(path).font(.monoFont(size: 11))
                                    .foregroundStyle(palette.mutedForeground.color)
                                    .lineLimit(1)
                            }
                        }
                    }
                    switch OpenCodeBinary.installPlan() {
                    case let .curlScript(command):
                        Text(command)
                            .font(.monoFont(size: 12))
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.muted.color)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Button("Install OpenCode") { Task { await store.installBinary() } }
                    case let .manual(commands):
                        Text("Or install manually")
                            .font(.appFont(size: 12, weight: .medium))
                            .foregroundStyle(palette.mutedForeground.color)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(commands, id: \.self) { command in
                                Text(command).font(.monoFont(size: 12))
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.muted.color)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    Button {
                        grantAccess()
                    } label: {
                        Label("Grant access to OpenCode folders…", systemImage: "folder.badge.gearshape")
                    }
                    Text("Code Particles runs in the macOS sandbox container. Grant access to the folders holding your opencode binary and configuration (for example /opt/homebrew/bin and ~/.config/opencode) so it can find and run OpenCode without touching anything else on your Mac.")
                        .font(.appFont(size: 12))
                        .foregroundStyle(palette.mutedForeground.color)
                case .installing:
                    ProgressView("Installing OpenCode…")
                case .scanning:
                    ProgressView("Looking for the OpenCode CLI…")
                case .attaching:
                    ProgressView("Connecting to OpenCode…")
                case .spawning:
                    ProgressView("Starting OpenCode server…")
                case let .error(message):
                    Text("Server failed to start")
                        .font(.appFont(size: 18, weight: .semibold))
                    Text(message)
                        .font(.appFont(size: 13))
                        .foregroundStyle(palette.destructive.color)
                    if let binary = store.binary {
                        Text("Detected: \(binary.version ?? "?") at \(binary.path ?? "?")")
                            .font(.monoFont(size: 12))
                            .foregroundStyle(palette.mutedForeground.color)
                    }
                    HStack(spacing: 10) {
                        Button("Retry") { Task { await store.prepare() } }
                        Button("Upgrade OpenCode") { Task { await store.upgradeBinary() } }
                        Button("Grant access…") { grantAccess() }
                    }
                case .idle, .ready, .lockedSharedServer:
                    ProgressView("Connecting to OpenCode…")
                }
                if store.phase == .installing || !(store.binaryLog.isEmpty) {
                    logBlock(title: "Installer output", lines: store.binaryLog)
                }
                if case .error = store.phase, !store.serverLog.isEmpty {
                    logBlock(title: "Server log", lines: store.serverLog)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func grantAccess() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "Grant access"
        panel.message = "Choose the folders containing your opencode binary and configuration. Code Particles keeps access only to folders you grant here."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls
        Task { await store.grantAccess(urls: urls) }
    }

    private func logBlock(title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.appFont(size: 12, weight: .medium))
                .foregroundStyle(palette.mutedForeground.color)
            Text(lines.suffix(30).joined(separator: "\n"))
                .font(.monoFont(size: 11))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(palette.muted.color)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

// MARK: - Session list

private struct SessionListColumn: View {
    @ObservedObject var store: OpenCodeStore
    let palette: AppPalette
    @State private var query: String = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("OpenCode")
                    .font(.appFont(size: 14, weight: .semibold))
                Spacer()
                Button {
                    Task { await store.createSession() }
                } label: {
                    Label("New chat", systemImage: "plus")
                }
                .disabled(!store.isReady)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            TextField("Search", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    let filtered = store.sessions.filter {
                        query.isEmpty || ($0.title ?? "").localizedCaseInsensitiveContains(query)
                    }
                    if filtered.isEmpty {
                        Text("No sessions yet")
                            .font(.appFont(size: 12.5))
                            .foregroundStyle(palette.mutedForeground.color)
                            .padding(12)
                    }
                    ForEach(filtered, id: \.id) { session in
                        Button {
                            Task { await store.openSession(session.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    if store.streamingBySession[session.id] == true {
                                        ProgressView().controlSize(.small)
                                    }
                                    if store.pendingPermissions.contains(where: { $0.sessionID == session.id }) {
                                        Circle().fill(Color.orange).frame(width: 7, height: 7)
                                    }
                                    Text(session.title ?? session.id)
                                        .font(.appFont(size: 13, weight: store.activeSessionId == session.id ? .semibold : .regular))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                Text(modelName(for: session.model))
                                    .font(.monoFont(size: 11))
                                    .foregroundStyle(palette.mutedForeground.color)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(store.activeSessionId == session.id ? palette.accent.color : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .frame(width: 240)
        .background(palette.sidebar.color)
    }

    private func modelName(for ref: OCModelRef?) -> String {
        guard let ref, let id = ref.id else { return ref?.providerID ?? "" }
        let name = store.models.first { $0.providerID == ref.providerID && $0.id == id }?.name ?? id
        if let variant = ref.variant { return "\(name) · \(variant)" }
        return name
    }
}

// MARK: - Tabs

private struct TabsStrip: View {
    @ObservedObject var store: OpenCodeStore
    let palette: AppPalette

    var body: some View {
        if !store.openSessionIds.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.openSessionIds, id: \.self) { id in
                        let session = store.sessions.first { $0.id == id }
                        HStack(spacing: 6) {
                            if store.streamingBySession[id] == true {
                                ProgressView().controlSize(.small)
                            }
                            if store.pendingPermissions.contains(where: { $0.sessionID == id }) {
                                Circle().fill(Color.orange).frame(width: 7, height: 7)
                            }
                            Button(session?.title ?? id) { store.setActiveSession(id) }
                                .buttonStyle(.plain)
                                .lineLimit(1)
                            Button {
                                store.closeTab(id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.mutedForeground.color)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(store.activeSessionId == id ? palette.accent.color : Color.clear)
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .background(palette.background.color)
            Divider()
        }
    }
}

// MARK: - Messages

private struct MessageList: View {
    @ObservedObject var store: OpenCodeStore
    let sessionId: String
    let palette: AppPalette

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(store.messagesBySession[sessionId] ?? []) { message in
                        MessageRow(message: message, palette: palette)
                    }
                    if store.streamingBySession[sessionId] == true {
                        HStack(spacing: 5) {
                            ForEach(0..<3, id: \.self) { _ in
                                Circle().fill(palette.mutedForeground.color).frame(width: 6, height: 6)
                            }
                        }
                        .id("typing-\(sessionId)")
                    }
                }
                .frame(maxWidth: 820, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: store.messagesBySession[sessionId]?.count) { _, _ in
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: store.messagesBySession[sessionId]?.last?.text) { _, _ in
                scrollToBottom(proxy: proxy)
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        guard let last = store.messagesBySession[sessionId]?.last else { return }
        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
    }
}

private struct MessageRow: View {
    let message: OCDisplayMessage
    let palette: AppPalette

    var body: some View {
        switch message.kind {
        case .user:
            HStack {
                Spacer(minLength: 80)
                Text(message.text)
                    .font(.appFont(size: 14.5))
                    .foregroundStyle(palette.secondaryForeground.color)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(palette.secondary.color)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        case .modelSwitched:
            HStack {
                Spacer()
                Text("Model switched to \(message.modelLabel ?? "")")
                    .font(.appFont(size: 11.5))
                    .foregroundStyle(palette.mutedForeground.color)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(palette.muted.color)
                    .clipShape(Capsule())
                Spacer()
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 10) {
                if !message.reasoning.isEmpty {
                    DisclosureGroup("Thinking") {
                        Text(message.reasoning)
                            .font(.appFont(size: 13))
                            .foregroundStyle(palette.mutedForeground.color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .font(.appFont(size: 12.5, weight: .medium))
                }
                if !message.text.isEmpty {
                    Text(attributed(message.text))
                        .font(.appFont(size: 14.5))
                        .foregroundStyle(palette.foreground.color)
                        .lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                ForEach(message.toolCalls) { call in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "wrench.and.screwdriver")
                                .foregroundStyle(palette.mutedForeground.color)
                            Text(call.name).font(.monoFont(size: 12.5, weight: .semibold))
                            if !call.state.isEmpty {
                                Text(call.state)
                                    .font(.appFont(size: 10.5))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(palette.muted.color)
                                    .clipShape(Capsule())
                            }
                        }
                        if !call.inputText.isEmpty {
                            Text(call.inputText)
                                .font(.monoFont(size: 11.5))
                                .lineLimit(6)
                                .foregroundStyle(palette.mutedForeground.color)
                        }
                        if !call.outputText.isEmpty {
                            Text(call.outputText)
                                .font(.monoFont(size: 11.5))
                                .lineLimit(10)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.card.color)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border.color, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if let errorText = message.errorText, !errorText.isEmpty {
                    Text(errorText)
                        .font(.appFont(size: 13))
                        .foregroundStyle(palette.destructive.color)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.destructive.color.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func attributed(_ markdown: String) -> AttributedString {
        (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
    }
}

// MARK: - Composer

private struct Composer: View {
    @ObservedObject var store: OpenCodeStore
    let palette: AppPalette
    @State private var text: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let activeId = store.activeSessionId {
                ForEach(store.pendingPermissions.filter { $0.sessionID == activeId }) { permission in
                    permissionCard(permission)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $text)
                    .font(.appFont(size: 14.5))
                    .frame(minHeight: 44, maxHeight: 140)
                    .scrollContentBackground(.hidden)
                    .onKeyPress(keys: [.return]) { press in
                        if press.modifiers.contains(.shift) {
                            return .ignored
                        }
                        submit()
                        return .handled
                    }
                HStack(spacing: 8) {
                    modelMenu
                    reasoningMenu
                    agentMenu
                    Spacer()
                    sendStopButton
                }
            }
            .padding(10)
            .background(palette.card.color)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.border.color, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
    }

    private func submit() {
        let value = text
        text = ""
        Task { await store.sendPrompt(value) }
    }

    @ViewBuilder
    private var sendStopButton: some View {
        if let activeId = store.activeSessionId, store.streamingBySession[activeId] == true {
            Button {
                Task { await store.stopSession(activeId) }
            } label: {
                Image(systemName: "square.fill")
            }
            .help("Stop")
        } else {
            Button {
                submit()
            } label: {
                Image(systemName: "arrow.up")
            }
            .disabled(store.activeSessionId == nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Send")
        }
    }

    private var selectedModel: OCModel? {
        store.models.first {
            $0.providerID == store.selection?.providerID && $0.id == store.selection?.modelID
        }
    }

    private var modelMenu: some View {
        Menu {
            ForEach(groupModelsByProvider(store.models, store.providers), id: \.providerId) { group in
                Section(group.providerName) {
                    ForEach(group.models, id: \.id) { model in
                        Button(model.name) {
                            let keepVariant = store.selection?.modelID == model.id ? store.selection?.variant : nil
                            Task {
                                await store.switchModel(OCModelRef(
                                    id: model.id,
                                    providerID: model.providerID,
                                    variant: keepVariant
                                ))
                            }
                        }
                    }
                }
            }
        } label: {
            Label(modelPickerLabel, systemImage: "cpu")
                .lineLimit(1)
        }
        .help("Model")
    }

    private var modelPickerLabel: String {
        guard let selection = store.selection, !selection.modelID.isEmpty else { return "Select a model" }
        let name = selectedModel?.name ?? selection.modelID
        if let variant = selection.variant { return "\(name) · \(variant)" }
        return name
    }

    private var reasoningMenu: some View {
        Menu {
            ForEach(variantOptionsFor(selectedModel), id: \.label) { option in
                Button(option.id == nil ? "Default" : option.label) {
                    guard let selection = store.selection, !selection.modelID.isEmpty else { return }
                    Task {
                        await store.switchModel(OCModelRef(
                            id: selection.modelID,
                            providerID: selection.providerID,
                            variant: option.id
                        ))
                    }
                }
            }
        } label: {
            Label(store.selection?.variant ?? "Default", systemImage: "brain")
        }
        .help("Reasoning level")
    }

    private var agentMenu: some View {
        Menu {
            Button("Default agent") {
                store.setSelection(OCPersistedSelection(
                    providerID: store.selection?.providerID ?? "",
                    modelID: store.selection?.modelID ?? "",
                    variant: store.selection?.variant,
                    agentID: nil
                ))
            }
            ForEach(store.agents.filter { $0.hidden != true }, id: \.id) { agent in
                Button(agent.name) {
                    store.setSelection(OCPersistedSelection(
                        providerID: store.selection?.providerID ?? "",
                        modelID: store.selection?.modelID ?? "",
                        variant: store.selection?.variant,
                        agentID: agent.id
                    ))
                }
            }
        } label: {
            Label(store.selection?.agentID ?? "Agent", systemImage: "person.crop.circle.badge.checkmark")
                .lineLimit(1)
        }
        .help("Agent (applies to new chats)")
    }

    private func permissionCard(_ permission: OCPendingPermission) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(.orange)
                Text("Permission requested")
                    .font(.appFont(size: 13, weight: .semibold))
            }
            if !permission.detail.isEmpty {
                Text(permission.detail)
                    .font(.monoFont(size: 12))
                    .foregroundStyle(palette.mutedForeground.color)
            }
            HStack(spacing: 8) {
                Button("Allow once") { Task { await store.replyPermission(permission, reply: "once") } }
                    .buttonStyle(.borderedProminent)
                Button("Always allow") { Task { await store.replyPermission(permission, reply: "always") } }
                Button("Deny") { Task { await store.replyPermission(permission, reply: "reject") } }
                    .foregroundStyle(palette.destructive.color)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
