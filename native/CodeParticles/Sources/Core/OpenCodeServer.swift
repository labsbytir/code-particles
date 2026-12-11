import Foundation

public enum OpenCodeServerError: Error, LocalizedError {
    case notReady(String)
    case spawnFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .notReady(message): return message
        case let .spawnFailed(message): return message
        }
    }
}

/// Thread-safe holder for the spawned child so app termination can kill
/// it synchronously (actor-isolated async stop races process exit and
/// previously orphaned servers on every relaunch).
public final class OpenCodeChildBox: @unchecked Sendable {
    private var process: Process?
    private let lock = NSLock()

    public init() {}

    public func set(_ process: Process?) {
        lock.lock(); defer { lock.unlock() }
        self.process = process
    }

    public func terminateCurrent() {
        lock.lock(); defer { lock.unlock() }
        process?.terminate()
        process = nil
    }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return process?.isRunning ?? false
    }
}

/// Attach-or-spawn lifecycle for the OpenCode server.
///
/// Attach order: manual URL (Settings) → listening opencode ports found
/// via `lsof` → 127.0.0.1:4096. A candidate answering 200 on
/// `GET /api/model` without auth is attached as a client (never killed by
/// us). A 401 candidate is remembered as "locked" but we fall through to
/// spawning our own background instance — separate port and password, so
/// other apps sharing the machine keep working untouched. Only a server
/// we spawned (`owned`) is ever terminated. Spawning is gated by the
/// caller's permission prompt (see OpenCodeStore.ensureSpawnConsent).
public actor OpenCodeServer {
    public nonisolated let childBox = OpenCodeChildBox()

    public private(set) var baseURL: URL?
    public private(set) var password: String?
    public private(set) var owned: Bool = false
    public private(set) var logTail: [String] = []
    public private(set) var lockedServerFound = false

    private var process: Process?
    private var listenURL: URL?

    public enum AttachError: Error {
        case notFound
        case locked
    }

    public init() {}

    /// Try existing servers only. Returns (baseURL, nil password) on attach.
    public func attachOnly(manualURLString: String?) async throws -> (baseURL: URL, password: String?) {
        if let baseURL, !owned {
            return (baseURL, nil)
        }
        lockedServerFound = false

        var candidates: [URL] = []
        if let manual = manualURLString?.trimmingCharacters(in: .whitespaces), !manual.isEmpty,
           let url = URL(string: manual) {
            candidates.append(url)
        }
        for port in await Self.listeningOpencodePorts() {
            candidates.append(URL(string: "http://127.0.0.1:\(port)")!)
        }
        candidates.append(URL(string: "http://127.0.0.1:4096")!)

        for candidate in candidates {
            let status = await Self.probeStatus(baseURL: candidate, password: nil)
            if status == 200 {
                baseURL = candidate
                password = nil
                owned = false
                return (candidate, nil)
            }
            if status == 401 {
                lockedServerFound = true
            }
        }
        throw lockedServerFound ? AttachError.locked : AttachError.notFound
    }

    /// Spawn our own background instance and wait until ready.
    public func spawn(binary: URL) async throws -> (baseURL: URL, password: String) {
        if owned, let baseURL, let password {
            return (baseURL, password)
        }
        listenURL = nil
        let generatedPassword = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let (spawnedProcess, lines) = try ProcessRunner.spawnStreaming(
            executable: binary.path,
            arguments: ["serve", "--hostname", "127.0.0.1", "--port", "0"],
            environment: ["OPENCODE_SERVER_PASSWORD": generatedPassword]
        )
        process = spawnedProcess
        childBox.set(spawnedProcess)

        Task { [weak self] in
            for await line in lines {
                guard let self else { return }
                await self.appendLog(line)
            }
        }
        let deadline = Date().addingTimeInterval(30)
        while listenURL == nil, Date() < deadline {
            if !spawnedProcess.isRunning { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        guard let discovered = listenURL ?? baseURL else {
            let tail = logTail.suffix(12).joined(separator: "\n")
            spawnedProcess.terminate()
            childBox.set(nil)
            process = nil
            throw OpenCodeServerError.notReady(
                "OpenCode server did not report a listen URL.\n\(tail)")
        }

        var ready = false
        while Date() < deadline {
            if await Self.probeIsModelsEndpoint(baseURL: discovered, password: generatedPassword) {
                ready = true
                break
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard ready else {
            let tail = logTail.suffix(12).joined(separator: "\n")
            spawnedProcess.terminate()
            childBox.set(nil)
            process = nil
            throw OpenCodeServerError.notReady(
                "OpenCode server started but never became ready.\n\(tail)")
        }

        baseURL = discovered
        password = generatedPassword
        owned = true
        return (discovered, generatedPassword)
    }

    public func stop() async {
        if owned {
            childBox.terminateCurrent()
            process?.terminate()
        }
        process = nil
        baseURL = nil
        password = nil
        owned = false
        listenURL = nil
    }

    private func appendLog(_ line: String) {
        logTail.append(line)
        if logTail.count > 80 { logTail.removeFirst(logTail.count - 80) }
        if listenURL == nil {
            listenURL = Self.parseListenURL(line)
        }
    }

    public static func parseListenURL(_ line: String) -> URL? {
        guard let range = line.range(of: "http://127.0.0.1:") else { return nil }
        let rest = line[range.lowerBound...]
        let token = rest.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
        return URL(string: cleaned)
    }

    static func probeStatus(baseURL: URL, password: String?) async -> Int {
        guard let url = URL(string: "/api/model?types=chat", relativeTo: baseURL)?.absoluteURL else {
            return -1
        }
        var request = URLRequest(url: url)
        if let password {
            let token = Data("opencode:\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 4
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode ?? -1
        } catch {
            return -1
        }
    }

    static func probeIsModelsEndpoint(baseURL: URL, password: String) async -> Bool {
        var request = URLRequest(
            url: URL(string: "/api/model?types=chat", relativeTo: baseURL)?.absoluteURL
                ?? baseURL.appendingPathComponent("api/model"))
        let token = Data("opencode:\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 4
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              parsed["data"] is [[String: Any]]
        else { return false }
        return true
    }

    /// Ports of listening processes whose command mentions opencode.
    static func listeningOpencodePorts() async -> [Int] {
        guard let output = await ProcessRunner.run(
            executable: "/usr/sbin/lsof",
            arguments: ["-iTCP", "-sTCP:LISTEN", "-nP"],
            timeout: 10
        ) else { return [] }
        var ports = Set<Int>()
        for line in (output.stdout + output.stderr).split(separator: "\n") {
            guard line.lowercased().contains("opencode") else { continue }
            if let colon = line.lastIndex(of: ":"),
               let port = Int(line[line.index(after: colon)...].prefix(while: { $0.isNumber })) {
                ports.insert(port)
            }
        }
        return ports.sorted()
    }
}
