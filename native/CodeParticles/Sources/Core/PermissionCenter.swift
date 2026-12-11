import Foundation

/// Decisions for a container-boundary prompt.
public enum PermissionDecision: Sendable {
    case denied
    case once
    case always
}

/// One crossing of the sandbox boundary that needs explicit user consent:
/// reading a folder outside the container, executing an external binary,
/// or running an installer/upgrade command.
public struct AccessRequest: Identifiable, Sendable {
    public var id = UUID()
    public var title: String
    public var message: String
    public var paths: [String]
    public var command: String?
    /// UserDefaults key suffix for "always allow" memory (nil = no option).
    public var consentKey: String?

    public init(
        title: String,
        message: String,
        paths: [String] = [],
        command: String? = nil,
        consentKey: String? = nil
    ) {
        self.title = title
        self.message = message
        self.paths = paths
        self.command = command
        self.consentKey = consentKey
    }
}

/// Serializes permission prompts (one at a time) and remembers
/// "always allow" choices in the app's own (container) preferences.
@MainActor
public final class PermissionCenter: ObservableObject {
    public static let shared = PermissionCenter()

    @Published public private(set) var pending: AccessRequest?

    private var continuation: CheckedContinuation<PermissionDecision, Never>?
    private var queue: [(AccessRequest, CheckedContinuation<PermissionDecision, Never>)] = []
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func hasConsent(_ key: String) -> Bool {
        defaults.bool(forKey: "perm." + key)
    }

    public func rememberConsent(_ key: String) {
        defaults.set(true, forKey: "perm." + key)
    }

    /// True when `path` is the container root or inside it (no prompt needed).
    public static func isInside(path: String, containerRoot: String) -> Bool {
        path == containerRoot || path.hasPrefix(containerRoot.hasSuffix("/") ? containerRoot : containerRoot + "/")
    }

    /// Suspends until the user answers the prompt (or immediately returns
    /// `.always` semantics when standing consent exists: callers treat
    /// `.always` and `.once` the same for the current action).
    public func prompt(_ request: AccessRequest) async -> PermissionDecision {
        if let key = request.consentKey, hasConsent(key) {
            return .always
        }
        return await withCheckedContinuation { cont in
            if pending == nil {
                pending = request
                continuation = cont
            } else {
                queue.append((request, cont))
            }
        }
    }

    public func respond(_ decision: PermissionDecision) {
        guard let current = pending, let cont = continuation else { return }
        if decision == .always, let key = current.consentKey {
            rememberConsent(key)
        }
        if queue.isEmpty {
            pending = nil
            continuation = nil
        } else {
            let next = queue.removeFirst()
            pending = next.0
            continuation = next.1
        }
        cont.resume(returning: decision)
    }

    /// Deny whatever is showing (used when the sheet is dismissed via Esc).
    public func denyPending() {
        respond(.denied)
    }
}
