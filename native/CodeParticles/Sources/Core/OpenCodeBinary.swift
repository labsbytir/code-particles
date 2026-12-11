import Foundation

public struct OpenCodeBinaryInfo: Sendable {
    public var path: String?
    public var version: String?
    public var checked: [String]
}

public enum OpenCodeInstallPlan: Sendable {
    case curlScript(command: String)
    case manual(commands: [String])
}

/// Discovery of the user's on-device OpenCode CLI. The newest binary wins
/// (e.g. the desktop app's managed 2.x CLI over an older Homebrew 1.x),
/// because it matches the user's config/DB schema.
public enum OpenCodeBinary {
    /// Ordered candidate paths. Pure (home injected) for testing.
    public static func candidatePaths(overridePath: String?, home: URL) -> [URL] {
        var paths: [URL] = []
        if let override = overridePath?.trimmingCharacters(in: .whitespaces), !override.isEmpty {
            paths.append(URL(fileURLWithPath: override))
        }
        paths.append(home.appendingPathComponent(".opencode/bin/opencode"))
        // OpenCode desktop app managed CLI: newest version dir first.
        let cliRoot = home.appendingPathComponent(
            "Library/Application Support/ai.opencode.desktop/cli")
        if let dirs = try? FileManager.default.contentsOfDirectory(
            at: cliRoot, includingPropertiesForKeys: [.isDirectoryKey]
        ) {
            for dir in dirs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                paths.append(dir.appendingPathComponent("opencode-cli"))
            }
        }
        paths.append(URL(fileURLWithPath: "/opt/homebrew/bin/opencode"))
        paths.append(URL(fileURLWithPath: "/usr/local/bin/opencode"))
        paths.append(home.appendingPathComponent(".bun/bin/opencode"))
        paths.append(home.appendingPathComponent(".local/bin/opencode"))
        return paths
    }

    public static func pathLookupCandidates() -> [URL] {
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return pathEnv.split(separator: ":").map {
            URL(fileURLWithPath: String($0)).appendingPathComponent("opencode")
        }
    }

    /// Dotted-numeric comparison: "2.4.10" > "2.4.6".
    public static func isVersion(_ a: String, greaterThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    public static func parseVersionOutput(_ stdout: String) -> String? {
        for token in stdout.split(whereSeparator: { $0.isWhitespace }) {
            let trimmed = token.trimmingCharacters(in: CharacterSet(charactersIn: "v()[]"))
            let parts = trimmed.split(separator: ".")
            if parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
                return trimmed
            }
        }
        return nil
    }

    /// Probe every existing candidate (PATH first unless overridden) and
    /// pick the newest version.
    public static func detect(overridePath: String?) async -> OpenCodeBinaryInfo {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let override = overridePath?.trimmingCharacters(in: .whitespaces)
        let hasOverride = override?.isEmpty == false
        var searchOrder: [URL] = []
        if !hasOverride {
            searchOrder.append(contentsOf: pathLookupCandidates())
        }
        searchOrder.append(contentsOf: candidatePaths(overridePath: overridePath, home: home))

        let checked = searchOrder.map(\.path)
        var best: (url: URL, version: String?)? = nil
        for url in searchOrder {
            guard FileManager.default.isExecutableFile(atPath: url.path) else { continue }
            let version = await probeVersion(url)
            if let current = best {
                let currentVersion = current.version ?? "0"
                if isVersion(version ?? "0", greaterThan: currentVersion) {
                    best = (url, version)
                }
            } else {
                best = (url, version)
            }
            // With an explicit override, only that path is considered.
            if hasOverride { break }
        }
        return OpenCodeBinaryInfo(
            path: best?.url.path,
            version: best?.version,
            checked: checked
        )
    }

    public static func probeVersion(_ binary: URL) async -> String? {
        guard let output = await ProcessRunner.run(
            executable: binary.path, arguments: ["--version"], timeout: 5
        ), output.status == 0 else { return nil }
        return parseVersionOutput(output.stdout)
    }

    public static func installPlan() -> OpenCodeInstallPlan {
        .curlScript(command: "curl -fsSL https://opencode.ai/v2/install | bash")
    }
}

/// Minimal process helpers: one-shot runs with timeout, and streamed runs
/// whose stdout+stderr lines arrive as an AsyncStream.
public enum ProcessRunner {
    public struct Output: Sendable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
    }

    private final class DataBox: @unchecked Sendable {
        private var data = Data()
        private let lock = NSLock()
        func append(_ chunk: Data) {
            lock.lock(); defer { lock.unlock() }
            data.append(chunk)
        }
        var string: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }

    public static func run(
        executable: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 30
    ) async -> Output? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            if let environment {
                process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
            }
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            let stdoutBox = DataBox()
            let stderrBox = DataBox()
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                stdoutBox.append(data)
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                stderrBox.append(data)
            }
            process.terminationHandler = { proc in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: Output(
                    status: proc.terminationStatus,
                    stdout: stdoutBox.string,
                    stderr: stderrBox.string
                ))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
                return
            }
            if timeout > 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning { process.terminate() }
                }
            }
        }
    }

    /// Spawn a long-running process, streaming combined stdout+stderr lines.
    public static func spawnStreaming(
        executable: String,
        arguments: [String] = [],
        environment: [String: String]? = nil
    ) throws -> (process: Process, lines: AsyncStream<String>) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()

        let (stream, continuation) = AsyncStream<String>.makeStream()
        for pipe in [outPipe, errPipe] {
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                let text = String(decoding: data, as: UTF8.self)
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    continuation.yield(String(line))
                }
            }
        }
        process.terminationHandler = { _ in
            continuation.finish()
        }
        return (process, stream)
    }
}
