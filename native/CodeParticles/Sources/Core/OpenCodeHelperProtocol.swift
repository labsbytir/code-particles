import Foundation

/// File-based request/result protocol between the sandboxed main app and
/// the unsandboxed assistant helper (the only process allowed to look
/// outside the container and execute the opencode binary). The helper
/// acts only on requests the main app writes after user consent prompts.
public struct HelperRequest: Codable, Sendable {
    public var id: String
    public var action: String // "detect" | "spawn" | "stop"
    public var binary: String?
    public var password: String?

    public init(id: String = UUID().uuidString, action: String, binary: String? = nil, password: String? = nil) {
        self.id = id
        self.action = action
        self.binary = binary
        self.password = password
    }
}

public struct HelperResult: Codable, Sendable {
    public var id: String
    public var state: String // "detect" | "ready" | "error" | "stopped"
    public var binaryPath: String?
    public var version: String?
    public var checked: [String] = []
    public var locatedPaths: [String] = []
    public var baseURL: String?
    public var error: String?
    public var logTail: [String] = []
}

public enum OpenCodeHelperFiles {
    public static func stateDir() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("CodeParticlesAssistant")
    }

    public static func requestURL(in dir: URL) -> URL { dir.appendingPathComponent("request.json") }
    public static func resultURL(in dir: URL) -> URL { dir.appendingPathComponent("result.json") }
    public static func pidURL(in dir: URL) -> URL { dir.appendingPathComponent("helper.pid") }

    @discardableResult
    public static func writeJSON<T: Encodable>(_ value: T, to url: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            try FileManager.default.replaceItem(at: url, withItemAt: tmp, backupItemName: nil, options: [], resultingItemURL: nil)
            return true
        } catch {
            return false
        }
    }

    public static func readJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public static func helperIsAlive(in dir: URL) -> Bool {
        guard let text = try? String(contentsOf: pidURL(in: dir), encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 0
        else { return false }
        return kill(pid, 0) == 0
    }
}
