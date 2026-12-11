import AppKit
import Foundation

public struct OCToolCall: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var state: String
    public var inputText: String
    public var outputText: String
}

public struct OCDisplayMessage: Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: Kind
    public var text: String = ""
    public var reasoning: String = ""
    public var toolCalls: [OCToolCall] = []
    public var errorText: String?
    public var modelLabel: String?

    public enum Kind: Sendable {
        case user
        case assistant
        case modelSwitched
    }
}

public struct OCPendingPermission: Identifiable, Sendable {
    public var id: String { requestID }
    public var sessionID: String
    public var requestID: String
    public var title: String
    public var detail: String
}

/// Observable state for the OpenCode tab. The server actor owns process
/// lifecycle (attach-or-spawn); this store owns catalog/sessions/messages
/// and the SSE event loop.
@MainActor
public final class OpenCodeStore: ObservableObject {
    public enum Phase: Equatable {
        case idle
        case scanning
        case binaryMissing
        case installing
        case attaching
        case spawning
        case ready(owned: Bool)
        case lockedSharedServer
        case error(String)
    }

    @Published public private(set) var phase: Phase = .idle
    @Published public var binary: OpenCodeBinaryInfo?
    @Published public var binaryLog: [String] = []
    @Published public var serverLog: [String] = []
    @Published public var models: [OCModel] = []
    @Published public var providers: [OCProvider] = []
    @Published public var agents: [OCAgent] = []
    @Published public var sessions: [OCSession] = []
    @Published public var openSessionIds: [String] = []
    @Published public var activeSessionId: String?
    @Published public var messagesBySession: [String: [OCDisplayMessage]] = [:]
    @Published public var streamingBySession: [String: Bool] = [:]
    @Published public var pendingPermissions: [OCPendingPermission] = []
    @Published public var selection: OCPersistedSelection?
    @Published public var errorBySession: [String: String] = [:]
    @Published public var globalError: String?

    public private(set) var projectPath: String?

    private let server = OpenCodeServer()
    private var api: OpenCodeAPI?
    private var promptedForBinaryGrant = false
    private var sessionSpawnConsent: Set<String> = []
    private var usingHelper = false
    /// Kept-alive security-scoped grants (sandbox): project folders and
    /// OpenCode config/data/binary folders the user explicitly granted.
    private var grantedAccessURLs: [URL] = []
    private var eventTask: Task<Void, Never>?
    private var startedForProject: String?

    public init() {
        // Kill the owned server synchronously on app quit so relaunches
        // never accumulate orphaned `opencode serve` processes.
        let box = server.childBox
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { _ in
            box.terminateCurrent()
            OpenCodeHelperClient.writeStopRequest()
        }
    }

    public var isReady: Bool {
        if case .ready = phase { return true }
        return false
    }

    public var serverOwned: Bool {
        if case let .ready(owned) = phase { return owned }
        return false
    }

    // MARK: - Lifecycle

    public func start(projectPath: String) async {
        if startedForProject == projectPath, isReady { return }
        startedForProject = projectPath
        self.projectPath = projectPath
        if selection == nil {
            selection = Self.loadSelection()
        }
        await prepare()
    }

    /// Persist grants for user-picked folders and retry discovery.
    public func grantAccess(urls: [URL]) async {
        for url in urls {
            BookmarkStore.saveBookmark(forPath: url.path)
        }
        grantedAccessURLs = BookmarkStore.startAllGrantedAccess()
        await prepare()
    }

    public func prepare(binaryOverride: String? = nil) async {
        // Re-establish sandbox grants first so detection can stat/exec
        // the real binary locations outside the container.
        if grantedAccessURLs.isEmpty {
            grantedAccessURLs = BookmarkStore.startAllGrantedAccess()
        }
        phase = .scanning
        let override = binaryOverride ?? UserDefaults.standard.string(forKey: "opencodeBinaryPath")
        let info = await OpenCodeBinary.detect(overridePath: override)
        binary = info
        guard let binaryPath = info.path else {
            phase = .binaryMissing
            // Sandboxed detection cannot see binaries outside the
            // container. Ask once per session before showing the card.
            if !promptedForBinaryGrant && grantedAccessURLs.isEmpty {
                promptedForBinaryGrant = true
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                var promptPaths: [String] = []
                var seenPaths = Set<String>()
                let locatedParents = info.locatedPaths.map {
                    URL(fileURLWithPath: $0).deletingLastPathComponent().path
                }
                for path in locatedParents + [
                    "/opt/homebrew/bin",
                    home + "/.opencode",
                    home + "/.config/opencode",
                    home + "/.local/share/opencode",
                ] where seenPaths.insert(path).inserted {
                    promptPaths.append(path)
                }
                let foundNote = info.locatedPaths.isEmpty
                    ? ""
                    : " Found on this Mac: \(info.locatedPaths.joined(separator: ", "))."
                let decision = await PermissionCenter.shared.prompt(AccessRequest(
                    title: "Allow access to your OpenCode installation?",
                    message: "Code Particles runs in a sandbox container and could not find the opencode binary outside it.\(foundNote) With your permission, a small assistant helper outside the container will search this Mac for opencode and run it in the background. The app itself stays contained; the helper only locates and runs opencode.",
                    paths: promptPaths,
                    consentKey: "opencode-folders"
                ))
                if decision != .denied {
                    if OpenCodeHelperClient.isSandboxed() {
                        // The unsandboxed helper can search the real Mac
                        // and run the binary; the main app stays contained.
                        do {
                            let detected = try await OpenCodeHelperClient.detect()
                            binary = OpenCodeBinaryInfo(
                                path: detected.path,
                                version: detected.version,
                                checked: detected.checked,
                                locatedPaths: detected.located
                            )
                            if let binaryPath = detected.path {
                                await connectViaHelper(binaryPath: binaryPath)
                                return
                            }
                        } catch {
                            globalError = error.localizedDescription
                        }
                    }
                    promptForFoldersAndGrant()
                }
            }
            return
        }
        await connect(binaryURL: URL(fileURLWithPath: binaryPath))
    }

    /// System folder panel for sandbox grants (binary/config/data dirs).
    public func promptForFoldersAndGrant() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "Grant access"
        if let first = binary?.locatedPaths.first {
            panel.directoryURL = URL(fileURLWithPath: first).deletingLastPathComponent()
        }
        panel.message = "Choose the folders containing your opencode binary and configuration. Code Particles keeps access only to folders you grant here."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls
        Task { await grantAccess(urls: urls) }
    }

    private func ensureSpawnConsent(_ binaryURL: URL) async -> Bool {
        let key = "spawn:" + binaryURL.path
        if PermissionCenter.shared.hasConsent(key) || sessionSpawnConsent.contains(binaryURL.path) {
            return true
        }
        let decision = await PermissionCenter.shared.prompt(AccessRequest(
            title: "Run OpenCode in the background?",
            message: "Code Particles will start your opencode binary as a background server inside its sandbox container. It can read the folders you granted and your project folder, and listen on a local port. It stops when Code Particles quits.",
            paths: [binaryURL.path],
            command: "\(binaryURL.path) serve --hostname 127.0.0.1 --port 0",
            consentKey: key
        ))
        switch decision {
        case .denied:
            return false
        case .once:
            sessionSpawnConsent.insert(binaryURL.path)
            return true
        case .always:
            return true
        }
    }

    /// Sandboxed path: attach if a server answers, otherwise spawn via
    /// the unsandboxed assistant helper (after spawn consent). The main
    /// app never executes outside its container itself.
    private func connectViaHelper(binaryPath: String) async {
        phase = .attaching
        let manual = UserDefaults.standard.string(forKey: "opencodeServerURL")
        if let attached = try? await server.attachOnly(manualURLString: manual) {
            api = OpenCodeAPI(baseURL: attached.baseURL, password: attached.password)
            phase = .ready(owned: false)
            serverLog = await server.logTail
            startEventLoop(baseURL: attached.baseURL, password: attached.password)
            await loadCatalogAndSessions()
            return
        }
        guard await ensureSpawnConsent(URL(fileURLWithPath: binaryPath)) else {
            phase = .error("Permission denied to run \(binaryPath).")
            return
        }
        phase = .spawning
        let password = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        do {
            let result = try await OpenCodeHelperClient.spawn(binary: binaryPath, password: password)
            guard result.state == "ready", let urlString = result.baseURL, let url = URL(string: urlString) else {
                throw OpenCodeAPIError.transport(result.error ?? "Assistant helper failed to start OpenCode.")
            }
            usingHelper = true
            api = OpenCodeAPI(baseURL: url, password: password)
            phase = .ready(owned: true)
            serverLog = result.logTail
            if await server.lockedServerFound {
                globalError = "A shared OpenCode server was found but is auth-locked; using a separate background instance so other apps are unaffected."
            }
            startEventLoop(baseURL: url, password: password)
            await loadCatalogAndSessions()
        } catch {
            phase = .error(error.localizedDescription)
            serverLog = await server.logTail
        }
    }

    public func connect(binaryURL: URL) async {
        if OpenCodeHelperClient.isSandboxed() {
            await connectViaHelper(binaryPath: binaryURL.path)
            return
        }
        phase = .attaching
        let manual = UserDefaults.standard.string(forKey: "opencodeServerURL")

        // 1) Attach to an already-running server when one answers.
        if let attached = try? await server.attachOnly(manualURLString: manual) {
            api = OpenCodeAPI(baseURL: attached.baseURL, password: attached.password)
            phase = .ready(owned: false)
            serverLog = await server.logTail
            startEventLoop(baseURL: attached.baseURL, password: attached.password)
            await loadCatalogAndSessions()
            return
        }

        // 2) Nothing attachable (absent or auth-locked): spawning our own
        // background instance is a container exit — ask first.
        guard await ensureSpawnConsent(binaryURL) else {
            phase = .error("Permission denied to run \(binaryURL.path).")
            serverLog = await server.logTail
            return
        }
        phase = .spawning
        do {
            let spawned = try await server.spawn(binary: binaryURL)
            api = OpenCodeAPI(baseURL: spawned.baseURL, password: spawned.password)
            phase = .ready(owned: true)
            serverLog = await server.logTail
            if await server.lockedServerFound {
                globalError = "A shared OpenCode server was found but is auth-locked; using a separate background instance so other apps are unaffected."
            }
            startEventLoop(baseURL: spawned.baseURL, password: spawned.password)
            await loadCatalogAndSessions()
        } catch {
            phase = .error(error.localizedDescription)
            serverLog = await server.logTail
        }
    }

    public func stop() async {
        eventTask?.cancel()
        eventTask = nil
        if usingHelper {
            OpenCodeHelperClient.writeStopRequest()
            usingHelper = false
        }
        await server.stop()
        api = nil
        phase = .idle
        streamingBySession = [:]
        pendingPermissions = []
    }

    // MARK: - Binary install / upgrade

    public func installBinary() async {
        guard case .curlScript(let command) = OpenCodeBinary.installPlan() else { return }
        let decision = await PermissionCenter.shared.prompt(AccessRequest(
            title: "Run the OpenCode installer?",
            message: "This downloads and runs the official OpenCode installer, which writes files under your home directory (~/.opencode/bin).",
            command: command,
            consentKey: "install:official-script"
        ))
        guard decision != .denied else {
            binaryLog.append("Cancelled: permission denied.")
            return
        }
        phase = .installing
        binaryLog = []
        let result = await ProcessRunner.run(
            executable: "/bin/bash",
            arguments: ["-c", command],
            timeout: 600
        )
        if let output = result {
            binaryLog.append(contentsOf: (output.stdout + output.stderr).split(separator: "\n").map(String.init))
        }
        await prepare()
    }

    public func upgradeBinary() async {
        guard let binaryPath = binary?.path else { return }
        let decision = await PermissionCenter.shared.prompt(AccessRequest(
            title: "Run OpenCode upgrade?",
            message: "This runs the upgrade command of your installed OpenCode binary, modifying the installation outside the sandbox container.",
            paths: [binaryPath],
            command: "\(binaryPath) upgrade",
            consentKey: "upgrade:" + binaryPath
        ))
        guard decision != .denied else {
            binaryLog.append("Cancelled: permission denied.")
            return
        }
        binaryLog = []
        _ = await ProcessRunner.run(executable: binaryPath, arguments: ["upgrade"], timeout: 600)
        await stop()
        await prepare()
    }

    // MARK: - Catalog & sessions

    public func loadCatalogAndSessions() async {
        guard let api, let projectPath else { return }
        async let providersTask = api.providers()
        async let agentsTask = api.agents()
        async let sessionsTask = api.sessions(directory: projectPath)
        // The server's model catalog warms asynchronously after spawn
        // (models.dev fetch): an immediate fetch can legitimately return
        // an empty list. Retry briefly until it populates.
        var fetched = (try? await api.models(directory: projectPath)) ?? []
        var attempts = 0
        while fetched.isEmpty && attempts < 10 {
            attempts += 1
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            fetched = (try? await api.models(directory: projectPath)) ?? []
        }
        models = fetched
        providers = (try? await providersTask) ?? []
        agents = (try? await agentsTask) ?? []
        sessions = (try? await sessionsTask) ?? []
        if selection == nil, let first = models.first {
            setSelection(OCPersistedSelection(providerID: first.providerID, modelID: first.id))
        }
    }

    public func createSession() async {
        guard let api, let projectPath else { return }
        do {
            let created = try await api.createSession(
                directory: projectPath,
                title: nil,
                agentID: selection?.agentID,
                model: selection.flatMap { sel in
                    guard !sel.providerID.isEmpty, !sel.modelID.isEmpty else { return nil }
                    return OCModelRef(id: sel.modelID, providerID: sel.providerID, variant: sel.variant)
                }
            )
            sessions.insert(created, at: 0)
            openSessionIds.append(created.id)
            activeSessionId = created.id
            messagesBySession[created.id] = []
        } catch {
            globalError = error.localizedDescription
        }
    }

    public func openSession(_ id: String) async {
        if !openSessionIds.contains(id) { openSessionIds.append(id) }
        activeSessionId = id
        syncSelectionFromSession(id)
        if messagesBySession[id] == nil {
            await fetchMessages(sessionId: id)
        }
    }

    public func closeTab(_ id: String) {
        openSessionIds.removeAll { $0 == id }
        if activeSessionId == id {
            activeSessionId = openSessionIds.last
            if let activeSessionId { syncSelectionFromSession(activeSessionId) }
        }
    }

    public func setActiveSession(_ id: String?) {
        activeSessionId = id
        if let id {
            if !openSessionIds.contains(id) { openSessionIds.append(id) }
            syncSelectionFromSession(id)
            if messagesBySession[id] == nil {
                Task { await fetchMessages(sessionId: id) }
            }
        }
    }

    private func syncSelectionFromSession(_ sessionId: String) {
        guard let session = sessions.first(where: { $0.id == sessionId }),
              let ref = session.model, let modelID = ref.id
        else { return }
        selection = OCPersistedSelection(
            providerID: ref.providerID,
            modelID: modelID,
            variant: ref.variant,
            agentID: selection?.agentID
        )
        Self.saveSelection(selection!)
    }

    public func fetchMessages(sessionId: String) async {
        guard let api else { return }
        do {
            let serverMessages = try await api.messages(sessionID: sessionId)
            messagesBySession[sessionId] = serverMessages.reversed().map(Self.displayMessage(from:))
            errorBySession[sessionId] = nil
        } catch {
            errorBySession[sessionId] = error.localizedDescription
        }
    }

    // MARK: - Chat actions

    public func sendPrompt(_ text: String) async {
        guard let api, let sessionId = activeSessionId else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let optimistic = OCDisplayMessage(
            id: "local-\(UUID().uuidString)",
            kind: .user,
            text: trimmed
        )
        messagesBySession[sessionId, default: []].append(optimistic)
        streamingBySession[sessionId] = true
        do {
            try await api.sendPrompt(sessionID: sessionId, text: trimmed)
            errorBySession[sessionId] = nil
        } catch {
            streamingBySession[sessionId] = false
            errorBySession[sessionId] = error.localizedDescription
            messagesBySession[sessionId]?.removeAll { $0.id == optimistic.id }
        }
    }

    public func switchModel(_ ref: OCModelRef) async {
        guard let api, let sessionId = activeSessionId else {
            if let modelID = ref.id {
                setSelection(OCPersistedSelection(providerID: ref.providerID, modelID: modelID, variant: ref.variant, agentID: selection?.agentID))
            }
            return
        }
        do {
            try await api.switchModel(sessionID: sessionId, model: ref)
            if let modelID = ref.id {
                setSelection(OCPersistedSelection(providerID: ref.providerID, modelID: modelID, variant: ref.variant, agentID: selection?.agentID))
            }
            if let index = sessions.firstIndex(where: { $0.id == sessionId }) {
                sessions[index].model = ref
            }
            errorBySession[sessionId] = nil
            await fetchMessages(sessionId: sessionId)
        } catch {
            errorBySession[sessionId] = error.localizedDescription
        }
    }

    public func stopSession(_ sessionId: String) async {
        guard let api else { return }
        try? await api.interrupt(sessionID: sessionId)
        streamingBySession[sessionId] = false
        await fetchMessages(sessionId: sessionId)
    }

    public func replyPermission(_ permission: OCPendingPermission, reply: String) async {
        guard let api else { return }
        do {
            try await api.replyPermission(sessionID: permission.sessionID, requestID: permission.requestID, reply: reply)
            pendingPermissions.removeAll { $0.requestID == permission.requestID }
        } catch {
            errorBySession[permission.sessionID] = error.localizedDescription
        }
    }

    public func setSelection(_ newSelection: OCPersistedSelection?) {
        selection = newSelection
        if let newSelection {
            Self.saveSelection(newSelection)
        }
    }

    // MARK: - Events

    private func startEventLoop(baseURL: URL, password: String?) {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            var backoff: UInt64 = 500_000_000
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    try await self.subscribe(baseURL: baseURL, password: password)
                    backoff = 500_000_000
                } catch {
                    if Task.isCancelled { return }
                    try? await Task.sleep(nanoseconds: backoff)
                    backoff = min(backoff * 2, 8_000_000_000)
                }
            }
        }
    }

    private func subscribe(baseURL: URL, password: String?) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/event"))
        if let password {
            let token = Data("opencode:\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 3600
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw OpenCodeAPIError.transport("Event stream HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
        }
        for try await line in bytes.lines {
            if Task.isCancelled { return }
            guard let payload = OpenCodeEvents.payload(fromLine: line) else { continue }
            handleEventPayload(payload)
        }
    }

    private func handleEventPayload(_ payload: String) {
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        let type = object["type"] as? String ?? ""
        let payloadData = object["data"] as? [String: Any] ?? [:]
        let sessionID = (payloadData["sessionID"] as? String)
            ?? (object["durable"] as? [String: Any])?["aggregateID"] as? String
            ?? (object["sessionID"] as? String)
        guard let sessionID else { return }

        if type.contains("permission.asked"), let requestID = payloadData["id"] as? String {
            let title = (payloadData["permission"] as? String) ?? "permission"
            var detailParts: [String] = []
            if let patterns = payloadData["patterns"] as? [String] {
                detailParts.append(patterns.joined(separator: ", "))
            }
            if let meta = payloadData["metadata"] as? [String: Any],
               let desc = meta["description"] as? String {
                detailParts.append(desc)
            }
            let permission = OCPendingPermission(
                sessionID: sessionID,
                requestID: requestID,
                title: title,
                detail: detailParts.joined(separator: " — ")
            )
            if !pendingPermissions.contains(where: { $0.requestID == requestID }) {
                pendingPermissions.append(permission)
            }
            return
        }

        if type.contains("prompt.admitted") || type.contains("prompted") {
            streamingBySession[sessionID] = true
            return
        }

        // Live deltas mutate (or create) the assistant draft for this step.
        let messageID = (payloadData["messageID"] as? String) ?? (payloadData["assistantMessageID"] as? String)
        if type.contains("text.delta") || type.contains("reasoning.delta") || type.contains("tool.") {
            applyLiveEvent(type: type, data: payloadData, sessionID: sessionID, messageID: messageID)
        }

        if Self.isTerminal(type: type) {
            streamingBySession[sessionID] = false
            Task { await fetchMessages(sessionId: sessionID) }
        }
    }

    private func applyLiveEvent(type: String, data: [String: Any], sessionID: String, messageID: String?) {
        var messages = messagesBySession[sessionID] ?? []
        let targetId = messageID ?? "draft-\(sessionID)"
        var index = messages.firstIndex(where: { $0.id == targetId })
        if index == nil, let messageID {
            messages.append(OCDisplayMessage(id: messageID, kind: .assistant))
            index = messages.count - 1
        }
        guard let idx = index else { return }
        let delta = (data["delta"] as? String) ?? (data["text"] as? String) ?? ""
        if type.contains("reasoning.delta") {
            messages[idx].reasoning += delta
        } else if type.contains("text.delta") {
            messages[idx].text += delta
        } else if type.contains("tool.") {
            let partID = (data["partID"] as? String) ?? "tool-\(messages[idx].toolCalls.count)"
            let name = (data["tool"] as? String)
                ?? ((data["tool"] as? [String: Any])?["name"] as? String)
                ?? (data["name"] as? String)
                ?? "tool"
            let state = type.split(separator: ".").last.map(String.init) ?? ""
            let call = OCToolCall(
                id: partID,
                name: name,
                state: state,
                inputText: Self.stringify(data["input"]),
                outputText: Self.stringify(data["output"] ?? data["result"])
            )
            if let existing = messages[idx].toolCalls.firstIndex(where: { $0.id == partID }) {
                messages[idx].toolCalls[existing] = call
            } else {
                messages[idx].toolCalls.append(call)
            }
        }
        messagesBySession[sessionID] = messages
    }

    static func isTerminal(type: String) -> Bool {
        type.contains("step.ended") || type.contains("step.failed")
            || type.contains("execution.succeeded") || type.contains("execution.failed")
            || type.contains("execution.interrupted") || type.hasSuffix("session.idle")
    }

    static func stringify(_ value: Any?) -> String {
        guard let value else { return "" }
        if let s = value as? String { return s }
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8)
        else { return String(describing: value) }
        return text
    }

    // MARK: - Display conversion

    static func displayMessage(from message: OCMessage) -> OCDisplayMessage {
        switch message.type {
        case "user":
            var display = OCDisplayMessage(id: message.id, kind: .user, text: message.text ?? "")
            if display.text.isEmpty {
                display.text = (message.parts ?? [])
                    .compactMap { part in
                        guard part["type"]?.stringValue == "text" else { return nil }
                        return part["text"]?.stringValue ?? ""
                    }
                    .joined()
            }
            return display
        case "model-switched":
            var display = OCDisplayMessage(id: message.id, kind: .modelSwitched)
            if let model = message.model {
                display.modelLabel = model.id ?? model.providerID
            }
            return display
        default:
            // assistant and everything else with content
            var display = OCDisplayMessage(
                id: message.id,
                kind: .assistant,
                errorText: message.error?.message
            )
            let parts = message.content ?? message.parts ?? []
            for part in parts {
                let partType = part["type"]?.stringValue ?? ""
                if partType == "text" {
                    display.text += part["text"]?.stringValue ?? ""
                } else if partType == "reasoning" {
                    display.reasoning += part["text"]?.stringValue ?? ""
                } else if partType == "tool" {
                    let name = part["tool"]?.stringValue
                        ?? part["tool"]?["name"]?.stringValue
                        ?? "tool"
                    let state = part["state"]?.stringValue
                        ?? part["state"]?["status"]?.stringValue
                        ?? ""
                    display.toolCalls.append(OCToolCall(
                        id: part["id"]?.stringValue ?? UUID().uuidString,
                        name: name,
                        state: state,
                        inputText: stringifyJSONValue(part["input"]),
                        outputText: stringifyJSONValue(part["output"] ?? part["result"])
                    ))
                }
            }
            if display.text.isEmpty, let text = message.text {
                display.text = text
            }
            return display
        }
    }

    static func stringifyJSONValue(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if case let .string(s) = value { return s }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    // MARK: - Persistence

    private static let selectionKey = "opencodeSelection"

    static func loadSelection() -> OCPersistedSelection? {
        guard let data = UserDefaults.standard.data(forKey: selectionKey) else { return nil }
        return try? JSONDecoder().decode(OCPersistedSelection.self, from: data)
    }

    static func saveSelection(_ selection: OCPersistedSelection) {
        if let data = try? JSONEncoder().encode(selection) {
            UserDefaults.standard.set(data, forKey: selectionKey)
        }
    }
}

public struct OCPersistedSelection: Codable, Equatable, Sendable {
    public var providerID: String
    public var modelID: String
    public var variant: String?
    public var agentID: String?

    public init(providerID: String, modelID: String, variant: String? = nil, agentID: String? = nil) {
        self.providerID = providerID
        self.modelID = modelID
        self.variant = variant
        self.agentID = agentID
    }
}
