import AppKit
import Foundation

/// Main-app side of the assistant helper protocol. The helper is a tiny
/// unsandboxed app inside the bundle; it is the ONLY process allowed to
/// search outside the container and execute the opencode binary, and it
/// only acts on request files written after user permission prompts.
public enum OpenCodeHelperClient {
    public static func isSandboxed() -> Bool {
        NSHomeDirectory() != FileManager.default.homeDirectoryForCurrentUser.path
    }

    public static func stateDir() -> URL {
        OpenCodeHelperFiles.stateDir()
    }

    static func helperURL() -> URL? {
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/CodeParticlesAssistant.app")
        if FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return nil
    }

    public static func ensureRunning() throws {
        let dir = stateDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if OpenCodeHelperFiles.helperIsAlive(in: dir) {
            return
        }
        guard let helper = helperURL() else {
            throw OpenCodeAPIError.transport("Assistant helper is missing from the app bundle.")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = [dir.path]
        config.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: helper, configuration: config) { _, error in
            if let error {
                NSLog("[opencode-helper] launch failed: \(error.localizedDescription)")
            }
        }
        // Wait until the helper writes its pid file.
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if OpenCodeHelperFiles.helperIsAlive(in: dir) { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw OpenCodeAPIError.transport("Assistant helper did not start.")
    }

    public static func send(_ request: HelperRequest, timeout: TimeInterval) async throws -> HelperResult {
        try ensureRunning()
        let dir = stateDir()
        guard OpenCodeHelperFiles.writeJSON(request, to: OpenCodeHelperFiles.requestURL(in: dir)) else {
            throw OpenCodeAPIError.transport("Failed to write helper request.")
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let result = OpenCodeHelperFiles.readJSON(HelperResult.self, from: OpenCodeHelperFiles.resultURL(in: dir)),
               result.id == request.id {
                return result
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        throw OpenCodeAPIError.transport("Assistant helper timed out (action: \(request.action)).")
    }

    public static func detect() async throws -> (path: String?, version: String?, checked: [String], located: [String]) {
        let result = try await send(HelperRequest(action: "detect"), timeout: 90)
        return (result.binaryPath, result.version, result.checked, result.locatedPaths)
    }

    public static func spawn(binary: String, password: String) async throws -> HelperResult {
        try await send(
            HelperRequest(action: "spawn", binary: binary, password: password),
            timeout: 40
        )
    }

    /// Fire-and-forget stop request (used on app quit; the helper polls
    /// it every 300ms, kills the server, then exits itself).
    public static func writeStopRequest() {
        let dir = stateDir()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = OpenCodeHelperFiles.writeJSON(HelperRequest(action: "stop"), to: OpenCodeHelperFiles.requestURL(in: dir))
    }
}
