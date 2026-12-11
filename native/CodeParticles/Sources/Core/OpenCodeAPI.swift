import Foundation

/// Generic JSON value for passthrough fields (parts, cost, capabilities).
public enum JSONValue: Codable, Sendable, Equatable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .object(v): try container.encode(v)
        case let .array(v): try container.encode(v)
        case let .string(v): try container.encode(v)
        case let .number(v): try container.encode(v)
        case let .bool(v): try container.encode(v)
        case .null: try container.encodeNil()
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case let .object(dict) = self { return dict[key] }
        return nil
    }

    public var stringValue: String? {
        if case let .string(s) = self { return s }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case let .array(a) = self { return a }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case let .object(o) = self { return o }
        return nil
    }
}

public struct OCModelVariant: Decodable, Sendable, Equatable {
    public var id: String

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let s = try? container.decode(String.self) {
            id = s
            return
        }
        let obj = try container.decode([String: JSONValue].self)
        id = obj["id"]?.stringValue ?? ""
    }
}

public struct OCModelLimit: Decodable, Sendable {
    public var context: Int?
    public var output: Int?
}

public struct OCModel: Decodable, Sendable {
    public var id: String
    public var providerID: String
    public var name: String
    public var variants: [OCModelVariant]
    public var capabilities: JSONValue?
    public var cost: JSONValue?
    public var limit: OCModelLimit?
    public var enabled: Bool
    public var status: String

    enum CodingKeys: String, CodingKey {
        case id, providerID, name, variants, capabilities, cost, limit, enabled, status
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        providerID = try c.decode(String.self, forKey: .providerID)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        variants = try c.decodeIfPresent([OCModelVariant].self, forKey: .variants) ?? []
        capabilities = try c.decodeIfPresent(JSONValue.self, forKey: .capabilities)
        cost = try c.decodeIfPresent(JSONValue.self, forKey: .cost)
        limit = try c.decodeIfPresent(OCModelLimit.self, forKey: .limit)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
    }
}

public struct OCProvider: Decodable, Sendable {
    public var id: String
    public var name: String?
}

public struct OCAgent: Decodable, Sendable {
    public var id: String
    public var name: String
    public var description: String?
    public var hidden: Bool?
}

public struct OCModelRef: Codable, Sendable, Equatable {
    public var id: String?
    public var providerID: String
    public var variant: String?

    public init(id: String?, providerID: String, variant: String? = nil) {
        self.id = id
        self.providerID = providerID
        self.variant = variant
    }

    enum CodingKeys: String, CodingKey {
        case id, providerID, variant
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        providerID = try c.decode(String.self, forKey: .providerID)
        variant = try c.decodeIfPresent(String.self, forKey: .variant)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encode(providerID, forKey: .providerID)
        // Null variant is rejected by the server — omit the key entirely.
        try c.encodeIfPresent(variant, forKey: .variant)
    }

    public var jsonObject: [String: Any] {
        var obj: [String: Any] = ["providerID": providerID]
        if let id { obj["id"] = id }
        if let variant { obj["variant"] = variant }
        return obj
    }
}

public struct OCSession: Decodable, Sendable {
    public var id: String
    public var title: String?
    public var model: OCModelRef?
    public var time: JSONValue?
}

public struct OCMessageError: Decodable, Sendable {
    public var type: String?
    public var message: String?
}

public struct OCMessage: Decodable, Sendable {
    public var id: String
    public var type: String
    public var text: String?
    public var parts: [JSONValue]?
    public var content: [JSONValue]?
    public var agent: String?
    public var model: OCModelRef?
    public var finish: String?
    public var error: OCMessageError?
    public var time: JSONValue?

    enum CodingKeys: String, CodingKey {
        case id, type, text, parts, content, agent, model, finish, error, time
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text)
        parts = try c.decodeIfPresent([JSONValue].self, forKey: .parts)
        content = try c.decodeIfPresent([JSONValue].self, forKey: .content)
        agent = try c.decodeIfPresent(String.self, forKey: .agent)
        model = try c.decodeIfPresent(OCModelRef.self, forKey: .model)
        finish = try c.decodeIfPresent(String.self, forKey: .finish)
        error = try c.decodeIfPresent(OCMessageError.self, forKey: .error)
        time = try c.decodeIfPresent(JSONValue.self, forKey: .time)
    }
}

public enum OpenCodeAPIError: Error, LocalizedError {
    case http(Int, String)
    case transport(String)
    case decode(String)

    public var errorDescription: String? {
        switch self {
        case let .http(status, body): return "OpenCode API \(status): \(body)"
        case let .transport(message): return message
        case let .decode(message): return "Unexpected server response: \(message)"
        }
    }
}

/// HTTP client for the OpenCode V2 API (contracts in
/// plans/opencode-spike-notes.md). Envelope: `{"data": ...}`.
public struct OpenCodeAPI: Sendable {
    public var baseURL: URL
    public var password: String?

    public init(baseURL: URL, password: String?) {
        self.baseURL = baseURL
        self.password = password
    }

    public static func encodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    public static func locationQuery(directory: String) -> String {
        "location[directory]=\(encodeQueryValue(directory))"
    }

    /// Build a request URL via URLComponents so query keys/values encode
    /// exactly once (URL(string:relativeTo:) double-encodes `%` and `[`).
    public static func buildURL(base: URL, path: String, query: [(String, String)] = []) -> URL? {
        var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        comps?.path = path
        if !query.isEmpty {
            comps?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        return comps?.url
    }

    /// Unwrap a `{"data": {...}}` envelope (test-facing, dictionary form).
    public static func unwrapData(_ text: String) throws -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw OpenCodeAPIError.decode("not a JSON object")
        }
        if let inner = parsed["data"] as? [String: Any] {
            return inner
        }
        return parsed
    }

    private func makeRequest(path: String, query: [(String, String)] = [], method: String, body: [String: Any]? = nil) throws -> URLRequest {
        guard let url = Self.buildURL(base: baseURL, path: path, query: query) else {
            throw OpenCodeAPIError.transport("Invalid URL: \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let password {
            let token = Data("opencode:\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// Raw request returning (status, body-string).
    public func requestRaw(path: String, query: [(String, String)] = [], method: String = "GET", body: [String: Any]? = nil) async throws -> (Int, String) {
        let request = try makeRequest(path: path, query: query, method: method, body: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            return (status, String(decoding: data, as: UTF8.self))
        } catch {
            throw OpenCodeAPIError.transport(error.localizedDescription)
        }
    }

    /// Request expecting a `{data}` envelope; returns the inner JSON value.
    public func requestData(path: String, query: [(String, String)] = [], method: String = "GET", body: [String: Any]? = nil) async throws -> Any {
        let (status, text) = try await requestRaw(path: path, query: query, method: method, body: body)
        guard (200..<300).contains(status) else {
            throw OpenCodeAPIError.http(status, String(text.prefix(300)))
        }
        guard let data = text.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            throw OpenCodeAPIError.decode("invalid JSON")
        }
        if let dict = parsed as? [String: Any], let inner = dict["data"] {
            return inner
        }
        return parsed
    }

    private func decode<T: Decodable>(_ value: Any, as type: T.Type) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: value)
        return try JSONDecoder().decode(T.self, from: data)
    }

    public func models(directory: String) async throws -> [OCModel] {
        let value = try await requestData(
            path: "/api/model",
            query: [("types", "chat"), ("location[directory]", directory)]
        )
        let models: [OCModel] = try decode(value, as: [OCModel].self)
        return models.filter { $0.enabled }
    }

    public func providers() async throws -> [OCProvider] {
        let value = try await requestData(path: "/api/provider")
        return (try? decode(value, as: [OCProvider].self)) ?? []
    }

    public func agents() async throws -> [OCAgent] {
        let value = try await requestData(path: "/api/agent")
        return (try? decode(value, as: [OCAgent].self)) ?? []
    }

    public func sessions(directory: String) async throws -> [OCSession] {
        let value = try await requestData(path: "/api/session", query: [("directory", directory)])
        return (try? decode(value, as: [OCSession].self)) ?? []
    }

    public func createSession(directory: String, title: String?, agentID: String?, model: OCModelRef?) async throws -> OCSession {
        var body: [String: Any] = ["location": ["directory": directory]]
        if let title, !title.isEmpty { body["title"] = title }
        if let agentID, !agentID.isEmpty { body["agent"] = agentID }
        if let model { body["model"] = model.jsonObject }
        let value = try await requestData(path: "/api/session", method: "POST", body: body)
        return try decode(value, as: OCSession.self)
    }

    public func sendPrompt(sessionID: String, text: String) async throws {
        let path = "/api/session/\(Self.encodeQueryValue(sessionID))/prompt"
        let (status, bodyText) = try await requestRaw(path: path, method: "POST", body: ["prompt": ["text": text]])
        if (200..<300).contains(status) { return }
        if status == 400 {
            // Newer builds accept the flat documented shape; retry once.
            let (status2, body2) = try await requestRaw(path: path, method: "POST", body: ["text": text])
            if (200..<300).contains(status2) { return }
            throw OpenCodeAPIError.http(status2, String(body2.prefix(300)))
        }
        throw OpenCodeAPIError.http(status, String(bodyText.prefix(300)))
    }

    public func switchModel(sessionID: String, model: OCModelRef) async throws {
        let path = "/api/session/\(Self.encodeQueryValue(sessionID))/model"
        _ = try await requestData(path: path, method: "POST", body: ["model": model.jsonObject])
    }

    public func interrupt(sessionID: String) async throws {
        let path = "/api/session/\(Self.encodeQueryValue(sessionID))/interrupt"
        let (status, text) = try await requestRaw(path: path, method: "POST", body: [:])
        guard (200..<300).contains(status) else {
            throw OpenCodeAPIError.http(status, String(text.prefix(300)))
        }
    }

    public func messages(sessionID: String) async throws -> [OCMessage] {
        let path = "/api/session/\(Self.encodeQueryValue(sessionID))/message"
        let value = try await requestData(path: path)
        return (try? decode(value, as: [OCMessage].self)) ?? []
    }

    public func replyPermission(sessionID: String, requestID: String, reply: String) async throws {
        let path = "/api/session/\(Self.encodeQueryValue(sessionID))/permission/\(Self.encodeQueryValue(requestID))/reply"
        let (status, text) = try await requestRaw(path: path, method: "POST", body: ["reply": reply])
        guard (200..<300).contains(status) else {
            throw OpenCodeAPIError.http(status, String(text.prefix(300)))
        }
    }
}

public struct OCModelGroup: Identifiable {
    public var id: String { providerId }
    public var providerId: String
    public var providerName: String
    public var models: [OCModel]
}

public func groupModelsByProvider(_ models: [OCModel], _ providers: [OCProvider]) -> [OCModelGroup] {
    let names = Dictionary(uniqueKeysWithValues: providers.map { ($0.id, $0.name ?? $0.id) })
    var order: [String] = []
    var grouped: [String: [OCModel]] = [:]
    for model in models {
        if grouped[model.providerID] == nil {
            order.append(model.providerID)
            grouped[model.providerID] = []
        }
        grouped[model.providerID]?.append(model)
    }
    return order.map { providerID in
        OCModelGroup(providerId: providerID, providerName: names[providerID] ?? providerID, models: grouped[providerID] ?? [])
    }
}

public struct OCVariantOption: Identifiable, Equatable {
    public var id: String? { variantId }
    public var variantId: String?
    public var label: String
}

/// "Default" (no variant) first, then the model's reasoning variants.
public func variantOptionsFor(_ model: OCModel?) -> [OCVariantOption] {
    guard let model else { return [OCVariantOption(variantId: nil, label: "Default")] }
    return [OCVariantOption(variantId: nil, label: "Default")]
        + model.variants.map { OCVariantOption(variantId: $0.id, label: $0.id) }
}

/// SSE line helpers shared by the event bridge.
public enum OpenCodeEvents {
    public static func payload(fromLine line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload.isEmpty || payload == "[DONE]" { return nil }
        return payload
    }
}
