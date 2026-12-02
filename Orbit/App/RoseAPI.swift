import Foundation

/// Talks to Rose on the PC through the portal (same key and rules as the phone web app).
enum RoseAPI {
    enum Failure: LocalizedError {
        case notPaired, rejected, server(Int), offline

        var errorDescription: String? {
            switch self {
            case .notPaired: return "ORBIT isn't paired with Rose's PC yet. On the PC, double-click Pair ORBIT and scan the code."
            case .rejected: return "Rose's PC said no: this phone isn't allowed to do that, or its key was revoked. If it keeps happening, pair again from the PC."
            case .server(let c): return "Rose's PC answered with an error (\(c)). Try again in a moment."
            case .offline: return "I can't reach your PC right now. Check that it's on and online."
            }
        }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }()

    private static func request(_ path: String, timeout: TimeInterval) throws -> URLRequest {
        guard RoseStore.isPaired, let base = RoseStore.baseURL, let key = RoseStore.key,
              let url = URL(string: base + path) else { throw Failure.notPaired }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.setValue(key, forHTTPHeaderField: "X-Device")
        return r
    }

    /// Plain text in, Rose's answer out (the portal's /api/siri). `wait` = seconds Rose may think before replying.
    static func ask(_ text: String, wait: Int = 20, boss: Bool = true) async throws -> String {
        // voice=boss: Rose calls Ethan boss, acts on jobs, and texts him on Telegram when a long one finishes
        var r = try request("/api/siri?wait=\(wait)" + (boss ? "&voice=boss" : ""), timeout: TimeInterval(wait + 10))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: r) } catch { throw Failure.offline }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 403 { throw Failure.rejected }
        guard code == 200 else { throw Failure.server(code) }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Never throws: a sentence Siri can say either way.
    static func say(_ text: String, wait: Int = 20, boss: Bool = true) async -> String {
        do {
            let a = try await ask(text, wait: wait, boss: boss)
            return a.isEmpty ? "Done." : a
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "Something went wrong reaching Rose."
        }
    }

    /// Rose's own voice for a reply (mp3), nil if the PC can't make it.
    static func voice(_ text: String) async -> Data? {
        var ok = CharacterSet.urlQueryAllowed
        ok.remove(charactersIn: "&+=?#")
        let t = text.addingPercentEncoding(withAllowedCharacters: ok) ?? ""
        guard let r = try? request("/api/tts?text=\(t)", timeout: 30),
              let res = try? await session.data(for: r),
              (res.1 as? HTTPURLResponse)?.statusCode == 200, res.0.count > 500 else { return nil }
        return res.0
    }

    /// "Yes, boss?" in Rose's own voice: fetched once, then played instantly from the cache.
    static func greeting() async -> Data? {
        let f = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("greet-v1.mp3")
        if let d = try? Data(contentsOf: f), d.count > 500 { return d }
        guard let d = await voice("Yes, boss?") else { return nil }
        try? d.write(to: f)
        return d
    }

    /// JSON GET (or POST when `body` is given) to the portal with this phone's key.
    static func json(_ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 15) async throws -> [String: Any] {
        var r = try request(path, timeout: timeout)
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let res: (Data, URLResponse)
        do { res = try await session.data(for: r) } catch { throw trail(path, .offline) }
        let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 403 { throw trail(path, .rejected) }
        if code >= 500 { throw trail(path, .server(code)) }
        return (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any] ?? [:]
    }

    /// A streamed POST (server-sent events, ORBIT 3.0 #1 Rose Live): the reply's lines as they arrive. Cancelling the
    /// task that reads them hangs up, which stops Rose's PC too.
    static func lines(_ path: String, body: [String: Any], timeout: TimeInterval = 60) async throws -> AsyncLineSequence<URLSession.AsyncBytes> {
        var r = try request(path, timeout: timeout)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let res: (URLSession.AsyncBytes, URLResponse)
        do { res = try await session.bytes(for: r) } catch { throw trail(path, .offline) }
        let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 403 { throw trail(path, .rejected) }
        guard code == 200 else { throw trail(path, .server(code)) }
        return res.0.lines
    }

    /// Raw bytes (audio, images) from the portal with this phone's key.
    static func data(_ path: String, timeout: TimeInterval = 30) async throws -> Data {
        let r = try request(path, timeout: timeout)
        let res: (Data, URLResponse)
        do { res = try await session.data(for: r) } catch { throw trail(path, .offline) }
        let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 403 { throw trail(path, .rejected) }
        guard code == 200 else { throw trail(path, .server(code)) }
        return res.0
    }

    /// A raw body to the portal (ORBIT 3.0 Studio: a photo, a take, a voice note), streamed from disk when it is a
    /// file. Answers the portal's JSON.
    static func send(_ path: String, file: URL? = nil, data: Data? = nil, type: String,
                     timeout: TimeInterval = 300) async throws -> [String: Any] {
        var r = try request(path, timeout: timeout)
        r.httpMethod = "POST"
        r.setValue(type, forHTTPHeaderField: "Content-Type")
        let res: (Data, URLResponse)
        do {
            if let file {
                res = try await session.upload(for: r, fromFile: file)
            } else {
                res = try await session.upload(for: r, from: data ?? Data())
            }
        } catch { throw trail(path, .offline) }
        let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 403 { throw trail(path, .rejected) }
        if code >= 500 { throw trail(path, .server(code)) }
        return (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any] ?? [:]
    }

    /// A failed call goes on the bug trail (ORBIT 3.0 #0: shake to report), then is thrown.
    private static func trail(_ path: String, _ f: Failure) -> Failure {
        let short = path.components(separatedBy: "?").first ?? path
        let why: String
        switch f {
        case .notPaired: why = "not paired"
        case .rejected: why = "rejected (403)"
        case .server(let c): why = "error \(c)"
        case .offline: why = "offline"
        }
        BugTrail.add("PC \(short): \(why)")
        return f
    }

    /// Send a photo/video to Rose (the portal's /api/media); she looks at it and acts on the caption.
    static func upload(_ data: Data, type: String, name: String, caption: String) async throws -> [String: Any] {
        var r = try request("/api/media", timeout: 90)
        r.httpMethod = "POST"
        r.setValue(type, forHTTPHeaderField: "Content-Type")
        r.setValue(name, forHTTPHeaderField: "X-Filename")
        r.setValue(caption.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "", forHTTPHeaderField: "X-Caption")
        r.httpBody = data
        let res: (Data, URLResponse)
        do { res = try await session.data(for: r) } catch { throw Failure.offline }
        let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 403 { throw Failure.rejected }
        guard code == 200 else { throw Failure.server(code) }
        return (try? JSONSerialization.jsonObject(with: res.0)) as? [String: Any] ?? [:]
    }

    /// Quick health check: true when the PC answers with this phone's key.
    static func ping() async -> Bool {
        guard var r = try? request("/api/siri", timeout: 8) else { return false }
        r.httpMethod = "POST"
        r.httpBody = Data()
        guard let res = try? await session.data(for: r) else { return false }
        return (res.1 as? HTTPURLResponse)?.statusCode == 200
    }
}
