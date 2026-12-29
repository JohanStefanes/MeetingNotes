import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Claude Messages API over plain HTTP (there is no Swift SDK).
public struct Claude: Sendable {
    public static let defaultModel = "claude-opus-5-6"
    public var key: String, model: String

    public init(key: String, model: String = "") {
        self.key = key
        self.model = model.trimmed.isEmpty ? Self.defaultModel : model.trimmed
    }

    public enum Failure: LocalizedError, Equatable {
        case badKey, busy, refused, truncated, schema, http(Int, String)
        public var errorDescription: String? {
            switch self {
            case .badKey: "The Claude API key was rejected. Check it in Settings."
            case .busy: "Claude is busy right now. Try again in a minute."
            case .refused: "Claude declined this request."
            case .truncated: "The answer was too long and got cut off."
            case .schema: "Claude didn't return a usable summary. Try again."
            case .http(let code, let msg): "Claude API error \(code)\(msg.isEmpty ? "" : ": \(msg)")"
            }
        }
    }

    public func text(system: String, user: String) async throws -> String { try await send(system, user, schema: false) }

    public func summary(system: String, user: String) async throws -> Summary {
        for attempt in 0... {
            do {
                let json = try await send(system, user, schema: true)
                guard let s = try? JSONDecoder().decode(Summary.self, from: Data(json.utf8)) else { throw Failure.schema }
                return s
            } catch Failure.schema where attempt == 0 { continue }   // resending can succeed
        }
        throw Failure.schema
    }

    func request(_ system: String, _ user: String, schema: Bool) throws -> URLRequest {
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 600)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.setValue(key.trimmed, forHTTPHeaderField: "x-api-key")
        r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        var config: [String: Any] = ["effort": "medium"]
        if schema { config["format"] = ["type": "json_schema", "schema": Summary.schema] as [String: Any] }
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "max_tokens": 16000, "system": system, "output_config": config,
            "fallbacks": "default",   // a refused request is re-run on a fallback model instead of failing
            "messages": [["role": "user", "content": user]],
        ] as [String: Any])
        return r
    }

    static func parse(_ data: Data, status: Int) throws -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard status == 200 else {
            switch status {
            case 401, 403: throw Failure.badKey
            case 429, 503, 529: throw Failure.busy
            default: throw Failure.http(status, (json["error"] as? [String: Any])?["message"] as? String ?? "")
            }
        }
        switch json["stop_reason"] as? String {
        case "refusal": throw Failure.refused
        case "max_tokens": throw Failure.truncated
        case "schema_enforcement_failed": throw Failure.schema
        default: break
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.trimmed.isEmpty else { throw Failure.http(status, "empty answer") }
        return text.trimmed
    }

    private func send(_ system: String, _ user: String, schema: Bool) async throws -> String {
        let r = try request(system, user, schema: schema)
        for attempt in 0..<3 {
            let (data, response) = try await URLSession.shared.data(for: r)
            do { return try Self.parse(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0) }
            catch Failure.busy where attempt < 2 { try await Task.sleep(for: .seconds(2 << attempt)) }
        }
        throw Failure.busy
    }
}
