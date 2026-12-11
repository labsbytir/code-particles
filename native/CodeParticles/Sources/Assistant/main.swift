import Foundation

// CodeParticlesAssistant: tiny unsandboxed helper (separate bundle, no
// entitlements) whose only jobs are (1) finding the user's opencode binary
// anywhere on the Mac and (2) running it in the background on request from
// the sandboxed main app. It never acts without a request file written by
// the main app after a user permission prompt, and it exits when asked to
// stop or after 30s idle with no server running.

nonisolated let stateDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/tmp/CodeParticlesAssistant")
let fm = FileManager.default
try? fm.createDirectory(at: stateDir, withIntermediateDirectories: true)
try? "\(getpid())".write(to: OpenCodeHelperFiles.pidURL(in: stateDir), atomically: true, encoding: .utf8)

var serveProcess: Process?
var lastRequestAt = Date()

func writeResult(_ result: HelperResult) {
    _ = OpenCodeHelperFiles.writeJSON(result, to: OpenCodeHelperFiles.resultURL(in: stateDir))
}

final class DataBox: @unchecked Sendable {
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

func runProcess(executable: String, arguments: [String], timeout: TimeInterval = 10) -> (status: Int32, stdout: String, stderr: String)? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe
    let outBox = DataBox()
    let errBox = DataBox()
    outPipe.fileHandleForReading.readabilityHandler = { handle in
        let d = handle.availableData
        guard !d.isEmpty else { return }
        outBox.append(d)
    }
    errPipe.fileHandleForReading.readabilityHandler = { handle in
        let d = handle.availableData
        guard !d.isEmpty else { return }
        errBox.append(d)
    }
    do {
        try process.run()
    } catch {
        return nil
    }
    let deadline = Date().addingTimeInterval(timeout)
    while process.isRunning && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.05)
    }
    if process.isRunning { process.terminate() }
    process.waitUntilExit()
    outPipe.fileHandleForReading.readabilityHandler = nil
    errPipe.fileHandleForReading.readabilityHandler = nil
    return (process.terminationStatus, outBox.string, errBox.string)
}

func probeVersion(_ binary: URL) -> String? {
    guard let output = runProcess(executable: binary.path, arguments: ["--version"], timeout: 5),
          output.status == 0
    else { return nil }
    for token in output.stdout.split(whereSeparator: { $0.isWhitespace }) {
        let trimmed = token.trimmingCharacters(in: CharacterSet(charactersIn: "v()[]"))
        let parts = trimmed.split(separator: ".")
        if parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
            return trimmed
        }
    }
    return nil
}

func isNewer(_ a: String, than b: String) -> Bool {
    let pa = a.split(separator: ".").map { Int($0) ?? 0 }
    let pb = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(pa.count, pb.count) {
        let x = i < pa.count ? pa[i] : 0
        let y = i < pb.count ? pb[i] : 0
        if x != y { return x > y }
    }
    return false
}

@MainActor
func scanForBinary() -> (path: String?, version: String?, checked: [String], located: [String]) {
    let home = fm.homeDirectoryForCurrentUser
    var candidates: [URL] = []
    let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
    candidates.append(contentsOf: pathEnv.split(separator: ":").map {
        URL(fileURLWithPath: String($0)).appendingPathComponent("opencode")
    })
    for dir in ["/opt/homebrew/bin", "/usr/local/bin"] {
        candidates.append(URL(fileURLWithPath: dir).appendingPathComponent("opencode"))
    }
    for sub in [".opencode/bin/opencode", ".local/bin/opencode", ".volta/bin/opencode", ".bun/bin/opencode", ".npm-global/bin/opencode", ".asdf/shims/opencode", ".local/share/mise/shims/opencode"] {
        candidates.append(home.appendingPathComponent(sub))
    }
    // Desktop-app managed CLI, newest first.
    let cliRoot = home.appendingPathComponent("Library/Application Support/ai.opencode.desktop/cli")
    if let dirs = try? fm.contentsOfDirectory(at: cliRoot, includingPropertiesForKeys: [.isDirectoryKey]) {
        for dir in dirs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            candidates.append(dir.appendingPathComponent("opencode-cli"))
        }
    }
    // Volta tool images + mise installs (globbed).
    for (root, leaf) in [
        (home.appendingPathComponent(".volta/tools/image"), "bin/opencode"),
        (home.appendingPathComponent(".local/share/mise/installs/opencode"), "bin/opencode"),
        (home.appendingPathComponent(".nvm/versions/node"), "bin/opencode"),
    ] {
        if let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) {
            for dir in dirs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                candidates.append(dir.appendingPathComponent(leaf))
            }
        }
    }

    var seen = Set<String>()
    candidates = candidates.filter { seen.insert($0.path).inserted }
    let checked = candidates.map(\.path)

    var best: (url: URL, version: String?)? = nil
    for url in candidates where fm.isExecutableFile(atPath: url.path) {
        let version = probeVersion(url)
        if let current = best {
            if isNewer(version ?? "0", than: current.version ?? "0") {
                best = (url, version)
            }
        } else {
            best = (url, version)
        }
    }

    var located: [String] = []
    if best == nil {
        // Spotlight trace (mdfind) as the last resort.
        for name in ["opencode", "opencode-cli"] {
            guard let output = runProcess(executable: "/usr/bin/mdfind", arguments: ["-name", name], timeout: 15),
                  output.status == 0 else { continue }
            for line in output.stdout.split(separator: "\n") {
                let path = String(line).trimmingCharacters(in: .whitespaces)
                guard !path.isEmpty else { continue }
                let url = URL(fileURLWithPath: path)
                guard url.lastPathComponent == "opencode" || url.lastPathComponent == "opencode-cli" else { continue }
                if fm.isExecutableFile(atPath: path) {
                    let version = probeVersion(url)
                    if let current = best {
                        if isNewer(version ?? "0", than: current.version ?? "0") { best = (url, version) }
                    } else {
                        best = (url, version)
                    }
                } else {
                    located.append(path)
                }
            }
        }
        located = Array(Set(located)).sorted()
    }

    return (best?.url.path, best?.version, checked, located)
}

@MainActor
func handleSpawn(_ request: HelperRequest) async {
    guard let binary = request.binary, let password = request.password else {
        writeResult(HelperResult(id: request.id, state: "error", error: "spawn requires binary + password"))
        return
    }
    if serveProcess?.isRunning == true {
        writeResult(HelperResult(id: request.id, state: "error", error: "server already running"))
        return
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = ["serve", "--hostname", "127.0.0.1", "--port", "0"]
    var env = ProcessInfo.processInfo.environment
    env["OPENCODE_SERVER_PASSWORD"] = password
    process.environment = env
    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe
    final class SpawnLogBox: @unchecked Sendable {
        private var lines: [String] = []
        private var url: String?
        private let lock = NSLock()
        func append(_ line: String) {
            lock.lock(); defer { lock.unlock() }
            lines.append(line)
            if lines.count > 80 { lines.removeFirst(lines.count - 80) }
            if url == nil, let range = line.range(of: "http://127.0.0.1:") {
                let token = line[range.lowerBound...].split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
                url = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
            }
        }
        var discoveredURL: String? {
            lock.lock(); defer { lock.unlock() }
            return url
        }
        var tail: [String] {
            lock.lock(); defer { lock.unlock() }
            return Array(lines.suffix(12))
        }
    }
    let logBox = SpawnLogBox()
    for pipe in [outPipe, errPipe] {
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                logBox.append(String(line))
            }
        }
    }
    do {
        try process.run()
    } catch {
        writeResult(HelperResult(id: request.id, state: "error", error: "failed to launch \(binary): \(error.localizedDescription)"))
        return
    }
    serveProcess = process
    let deadline = Date().addingTimeInterval(30)
    while Date() < deadline {
        if let url = logBox.discoveredURL, !url.isEmpty {
            writeResult(HelperResult(id: request.id, state: "ready", baseURL: url, logTail: logBox.tail))
            return
        }
        if !process.isRunning { break }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    let tail = logBox.tail
    process.terminate()
    serveProcess = nil
    writeResult(HelperResult(id: request.id, state: "error", error: "server did not report a listen URL", logTail: tail))
}

// Main loop: poll requests until told to stop, or idle-exit when no
// server is running.
while true {
        if let request = OpenCodeHelperFiles.readJSON(HelperRequest.self, from: OpenCodeHelperFiles.requestURL(in: stateDir)) {
            lastRequestAt = Date()
            try? fm.removeItem(at: OpenCodeHelperFiles.requestURL(in: stateDir))
            switch request.action {
            case "detect":
                let found = scanForBinary()
                writeResult(HelperResult(
                    id: request.id,
                    state: "detect",
                    binaryPath: found.path,
                    version: found.version,
                    checked: found.checked,
                    locatedPaths: found.located
                ))
            case "spawn":
                await handleSpawn(request)
            case "stop":
                serveProcess?.terminate()
                if let serveProcess {
                    let deadline = Date().addingTimeInterval(3)
                    while serveProcess.isRunning && Date() < deadline {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                    if serveProcess.isRunning { kill(serveProcess.processIdentifier, SIGKILL) }
                }
                serveProcess = nil
                writeResult(HelperResult(id: request.id, state: "stopped"))
                try? fm.removeItem(at: OpenCodeHelperFiles.pidURL(in: stateDir))
                exit(0)
            default:
                writeResult(HelperResult(id: request.id, state: "error", error: "unknown action \(request.action)"))
            }
        }
    let serving = serveProcess?.isRunning == true
    if !serving && Date().timeIntervalSince(lastRequestAt) > 30 {
        break
    }
    try? await Task.sleep(nanoseconds: 300_000_000)
}
try? fm.removeItem(at: OpenCodeHelperFiles.pidURL(in: stateDir))
