import Foundation

public struct OpenCodeBinaryInfo: Sendable {
    public var path: String?
    public var version: String?
    public var checked: [String]
    /// Paths found by the Spotlight trace that exist on disk but are not
    /// yet accessible (sandbox grant needed before they can be used).
    public var locatedPaths: [String] = []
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

    /// Extra bin dirs GUI-launched processes often miss in PATH
    /// (Homebrew, Volta, Bun, mise/asdf shims, npm-global).
    public static func augmentedPathDirs(home: URL) -> [URL] {
        [
            URL(fileURLWithPath: "/opt/homebrew/bin"),
            URL(fileURLWithPath: "/usr/local/bin"),
            home.appendingPathComponent(".volta/bin"),
            home.appendingPathComponent(".local/bin"),
            home.appendingPathComponent(".bun/bin"),
            home.appendingPathComponent(".opencode/bin"),
            home.appendingPathComponent(".npm-global/bin"),
            home.appendingPathComponent(".asdf/shims"),
            home.appendingPathComponent(".local/share/mise/shims"),
            home.appendingPathComponent(".deno/bin"),
        ]
    }

    /// Version-manager and desktop-app install locations whose exact
    /// subpaths vary (globbed, newest directory first).
    public static func globbedCandidates(home: URL) -> [URL] {
        var out: [URL] = []
        let fm = FileManager.default
        let patterns: [(URL, String)] = [
            (home.appendingPathComponent("Library/Application Support/ai.opencode.desktop/cli"), "opencode-cli"),
            (home.appendingPathComponent(".volta/tools/image"), "bin/opencode"),
            (home.appendingPathComponent(".local/share/mise/installs/opencode"), "bin/opencode"),
            (home.appendingPathComponent(".nvm/versions/node"), "bin/opencode"),
        ]
        for (root, leaf) in patterns {
            guard let entries = try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey]
            ) else { continue }
            for dir in entries.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                out.append(dir.appendingPathComponent(leaf))
            }
        }
        return out
    }

    /// Spotlight-index trace (fast, system-wide filename search). Returns
    /// candidate paths; access to them still requires sandbox grants.
    @MainActor
    public static func spotlightSearch(timeout: TimeInterval = 4) async -> [URL] {
        await withCheckedContinuation { continuation in
            let query = NSMetadataQuery()
            query.searchScopes = [NSMetadataQueryLocalComputerScope]
            query.predicate = NSPredicate(
                format: "kMDItemFSName == 'opencode' || kMDItemFSName == 'opencode-cli'")
            var observer: NSObjectProtocol?
            var resumed = false
            let finish: () -> Void = {
                query.stop()
                if let observer { NotificationCenter.default.removeObserver(observer) }
            }
            let collect: () -> [URL] = {
                (query.results ?? [])
                    .compactMap { $0 as? NSMetadataItem }
                    .compactMap { $0.value(forAttribute: "kMDItemPath") as? String }
                    .map { URL(fileURLWithPath: $0) }
            }
            observer = NotificationCenter.default.addObserver(
                forName: .NSMetadataQueryDidFinishGathering,
                object: query, queue: .main
            ) { _ in
                guard !resumed else { return }
                resumed = true
                finish()
                continuation.resume(returning: collect())
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                guard !resumed else { return }
                resumed = true
                finish()
                continuation.resume(returning: collect())
            }
            query.start()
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

    /// Tiered discovery: override → PATH + augmented dirs → known install
    /// locations (incl. globs) → Spotlight trace. Picks the newest version
    /// among executable candidates; paths found by the trace but not yet
    /// accessible (sandbox) are reported in `locatedPaths` for granting.
    public static func detect(overridePath: String?) async -> OpenCodeBinaryInfo {
        // Real home, not the sandbox container path: candidate locations
        // are absolute user paths; sandbox grants mediate access to them.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let override = overridePath?.trimmingCharacters(in: .whitespaces)
        let hasOverride = override?.isEmpty == false

        var candidates: [URL] = []
        if !hasOverride {
            candidates.append(contentsOf: pathLookupCandidates())
            candidates.append(contentsOf: augmentedPathDirs(home: home).map { $0.appendingPathComponent("opencode") })
        }
        candidates.append(contentsOf: candidatePaths(overridePath: overridePath, home: home))
        candidates.append(contentsOf: globbedCandidates(home: home))

        var seen = Set<String>()
        candidates = candidates.filter { seen.insert($0.path).inserted }
        var checked = candidates.map(\.path)

        var probed: [(url: URL, version: String?)] = []
        var located: [String] = []
        for url in candidates {
            if FileManager.default.isExecutableFile(atPath: url.path) {
                probed.append((url, await probeVersion(url)))
                if hasOverride { break }
            }
        }

        if probed.isEmpty && !hasOverride {
            // Search inside whatever folders the user has granted access to.
            let grantedRoots = BookmarkStore.startAllGrantedAccess()
            let grantedHits = findExecutables(in: grantedRoots)
            for url in grantedHits where !seen.contains(url.path) {
                seen.insert(url.path)
                checked.append(url.path)
                probed.append((url, await probeVersion(url)))
            }
        }

        if probed.isEmpty && !hasOverride {
            var hits = await spotlightSearch()
            if hits.isEmpty {
                hits = await Self.mdfindSearch()
            }
            for url in hits where !seen.contains(url.path) {
                seen.insert(url.path)
                checked.append(url.path)
            }
            for url in hits {
                if FileManager.default.isExecutableFile(atPath: url.path) {
                    probed.append((url, await probeVersion(url)))
                } else {
                    located.append(url.path)
                }
            }
        } else if hasOverride, let override, probed.isEmpty {
            located.append(override)
        }
        // Candidates that stat as executable but cannot be probed (exec
        // denied by the sandbox) are still "located": granting their
        // parent folder is what the prompt flow needs.
        for entry in probed where entry.version == nil {
            located.append(entry.url.path)
        }

        var best: (url: URL, version: String?)? = nil
        for entry in probed {
            if let current = best {
                if isVersion(entry.version ?? "0", greaterThan: current.version ?? "0") {
                    best = entry
                }
            } else {
                best = entry
            }
            if hasOverride { break }
        }

        return OpenCodeBinaryInfo(
            path: best?.url.path,
            version: best?.version,
            checked: checked,
            locatedPaths: located.filter { $0 != best?.url.path }
        )
    }

    /// Bounded walk of user-granted folders for `opencode` /
    /// `opencode-cli` executables (custom install locations). Depth-capped
    /// and symlink-safe so a grant can never turn into a full-disk crawl.
    public static func findExecutables(in roots: [URL], maxDepth: Int = 4) -> [URL] {
        var found: [URL] = []
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isExecutableKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator {
                if enumerator.level > maxDepth {
                    enumerator.skipDescendants()
                    continue
                }
                guard url.lastPathComponent == "opencode" || url.lastPathComponent == "opencode-cli" else { continue }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isExecutableKey])
                if values?.isDirectory == true || values?.isSymbolicLink == true { continue }
                if values?.isExecutable == true {
                    found.append(url)
                }
            }
        }
        return found
    }

    /// Fallback trace via the system Spotlight index daemon (`mdfind`),
    /// used when NSMetadataQuery returns nothing (e.g. inside the sandbox).
    public static func mdfindSearch() async -> [URL] {
        var urls: [URL] = []
        for name in ["opencode", "opencode-cli"] {
            guard let output = await ProcessRunner.run(
                executable: "/usr/bin/mdfind",
                arguments: ["-name", name],
                timeout: 10
            ), output.status == 0 else { continue }
            for line in output.stdout.split(separator: "\n") {
                let path = String(line).trimmingCharacters(in: .whitespaces)
                guard !path.isEmpty else { continue }
                let url = URL(fileURLWithPath: path)
                // mdfind also matches bundles and docs; keep plausible bins.
                if url.lastPathComponent == "opencode" || url.lastPathComponent == "opencode-cli" {
                    urls.append(url)
                }
            }
        }
        return urls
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
