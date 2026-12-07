import Foundation
import TimePlannerCore

/// Talks to `timeplanner app --tailscale` on the Mac — the same endpoints the web page uses.
/// The link printed by `timeplanner app --tailscale --link` holds the address and the key.
struct MacClient {
    let base: URL
    let token: String

    init?(link: String) {
        guard let c = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = c.scheme, ["http", "https"].contains(scheme), let host = c.host, !host.isEmpty,
              let k = c.queryItems?.first(where: { $0.name == "k" })?.value, !k.isEmpty else { return nil }
        var b = URLComponents()
        b.scheme = scheme
        b.host = host
        b.port = c.port
        b.path = "/"
        guard let url = b.url else { return nil }
        base = url
        token = k
    }

    struct Failure: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    private func call(_ path: String, _ body: Data? = nil) async throws -> Data {
        guard let url = URL(string: path, relativeTo: base) else { throw Failure(text: "地址不对") }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpShouldHandleCookies = false
        req.setValue("tp=\(token)", forHTTPHeaderField: "Cookie")
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw Failure(text: "连不上 Mac（Mac 要醒着、开着下一站，两边 Tailscale 都开着）")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw Failure(text: code == 403 ? "钥匙不对：在 Mac 上跑 timeplanner app --tailscale --link，重新粘贴链接" : msg ?? "Mac 回了 \(code)")
        }
        return data
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        try JSONDecoder().decode(type, from: try await call(path))
    }

    private func post<T: Decodable>(_ path: String, _ body: some Encodable, as type: T.Type) async throws -> T {
        try JSONDecoder().decode(type, from: try await call(path, try JSONEncoder().encode(body)))
    }

    // MARK: endpoints

    struct StateDoc: Decodable {
        var rev: Int
        var state: JSONObject?
    }

    struct Rev: Decodable { var rev: Int }

    struct RunInfo: Codable, Equatable {
        var c: String
        var b: String?
        var t: String
        var s: String
    }

    struct RunDoc: Decodable {
        var run: RunInfo?
        var written: Int?
    }

    struct SpanDoc: Decodable {
        var s: String
        var e: String
        var t: String?
        var c: String?
    }

    struct DayDoc: Decodable {
        var meets: [SpanDoc]
        var rec: [SpanDoc]
        var pc: [SpanDoc]
        var note: String?
    }

    struct SplitTask: Decodable {
        var t: String
        var steps: [String]
    }

    struct Tasks: Decodable { var tasks: [SplitTask] }

    func state(rev: Int) async throws -> StateDoc { try await get("api/state?rev=\(rev)", as: StateDoc.self) }
    func push(_ fields: JSONObject) async throws -> Int { try await post("api/state", fields, as: Rev.self).rev }
    func templates() async throws -> [String: [TemplateRow]] { try await get("api/templates", as: [String: [TemplateRow]].self) }

    func saveTemplate(_ kind: DayKind, _ rows: [TemplateRow]) async throws {
        struct Body: Encodable {
            var kind: String
            var rows: [TemplateRow]
        }
        _ = try await call("api/template", try JSONEncoder().encode(Body(kind: kind.rawValue, rows: rows)))
    }

    func running() async throws -> RunInfo? { try await get("api/running", as: RunDoc.self).run }

    func start(bucket: String, summary: String) async throws -> RunInfo? {
        try await post("api/running", ["b": bucket, "t": summary], as: RunDoc.self).run
    }

    func stop() async throws { _ = try await post("api/running", ["stop": true], as: RunDoc.self) }
    func day(_ key: String) async throws -> DayDoc { try await get("api/day?date=\(key)", as: DayDoc.self) }
    func split(_ text: String) async throws -> [SplitTask] { try await post("api/split", ["text": text], as: Tasks.self).tasks }
}

/// Python's isoformat(), with or without microseconds.
func parseISO(_ s: String) -> Date? {
    let plain = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: plain)
}
