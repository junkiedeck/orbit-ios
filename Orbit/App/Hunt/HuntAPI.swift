import Foundation

// ORBIT 3.0 phase 4, Hunt: what the phone knows about hot previews (#5), street leads (#6, #14) and spotted work
// trucks (#45), and how it asks the PC (the portal's /api/orbit/hunt, jarvisx/orbit_hunt.py).

struct HotPage: Identifiable {
    let slug: String
    let name: String
    let phone: String
    let path: String
    let preview: Bool
    let opens: Int
    let visitors: Int
    let week: Int
    let depth: Int
    let seconds: Double
    let last: Double
    let heat: Double
    let sections: [String]
    var id: String { slug }

    init(_ d: [String: Any]) {
        slug = EarsAPI.str(d["slug"])
        name = EarsAPI.str(d["name"])
        phone = EarsAPI.str(d["phone"])
        path = EarsAPI.str(d["path"])
        preview = EarsAPI.flag(d["preview"])
        opens = Int(EarsAPI.num(d["opens"]))
        visitors = Int(EarsAPI.num(d["visitors"]))
        week = Int(EarsAPI.num(d["week"]))
        depth = Int(EarsAPI.num(d["depth"]))
        seconds = EarsAPI.num(d["seconds"])
        last = EarsAPI.num(d["last"])
        heat = EarsAPI.num(d["heat"])
        sections = EarsAPI.strings(d["sections"])
    }
}

struct StreetLead: Identifiable {
    let id: String
    let name: String
    let phone: String
    let banner: String
    let kind: String
    let lat: Double?
    let lon: Double?
    let seen: Int
    let last: Double
    let lines: [String]

    init(_ d: [String: Any]) {
        id = EarsAPI.str(d["id"])
        name = EarsAPI.str(d["name"])
        phone = EarsAPI.str(d["phone"])
        banner = EarsAPI.str(d["banner"])
        kind = EarsAPI.str(d["kind"])
        lat = d["lat"] as? Double
        lon = d["lon"] as? Double
        seen = Int(EarsAPI.num(d["seen"]))
        last = EarsAPI.num(d["last"])
        lines = EarsAPI.strings(d["lines"])
    }

    var map: URL? {
        guard let lat, let lon else { return nil }
        return URL(string: "https://maps.apple.com/?ll=\(lat),\(lon)&q=" + (name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))
    }
}

struct SpottedTruck: Identifiable {
    let license: String
    let name: String
    let owner: String
    let phone: String
    let city: String
    let trade: String
    let site: String
    let years: Double
    let isNew: Bool
    let seen: Int
    let last: Double
    var id: String { license }

    init(_ d: [String: Any]) {
        license = EarsAPI.str(d["license"])
        name = EarsAPI.str(d["name"])
        owner = EarsAPI.str(d["owner"])
        phone = EarsAPI.str(d["phone"])
        city = EarsAPI.str(d["city"])
        trade = EarsAPI.str(d["trade"])
        site = EarsAPI.str(d["site"])
        years = EarsAPI.num(d["years"])
        isNew = EarsAPI.flag(d["new"])
        seen = Int(EarsAPI.num(d["seen"]))
        last = EarsAPI.num(d["last"])
    }
}

enum HuntAPI {
    static func load() async throws -> (hot: [HotPage], street: [StreetLead], spotted: [SpottedTruck]) {
        let d = try await EarsAPI.call("/api/orbit/hunt", timeout: 20)
        let hot = ((d["hot"] as? [[String: Any]]) ?? []).map { HotPage($0) }
        let street = ((d["street"] as? [[String: Any]]) ?? []).map { StreetLead($0) }
        let spotted = ((d["spotted"] as? [[String: Any]]) ?? []).map { SpottedTruck($0) }
        return (hot, street, spotted)
    }

    /// A licence number read off a truck: the line Rose says (owner, phone, years licensed, website).
    static func ccb(_ n: String, lat: Double?, lon: Double?) async throws -> String {
        var body: [String: Any] = ["op": "ccb", "n": n]
        if let lat, let lon {
            body["lat"] = lat
            body["lon"] = lon
        }
        return EarsAPI.str(try await EarsAPI.call("/api/orbit/hunt", body: body, timeout: 25)["say"])
    }

    /// What a sign said and where: kept as a street lead when it's new to the lists.
    static func sight(_ lines: [String], lat: Double?, lon: Double?, kind: String) async throws
        -> (kept: Bool, isNew: Bool, say: String) {
        var body: [String: Any] = ["op": "sight", "lines": lines, "kind": kind]
        if let lat, let lon {
            body["lat"] = lat
            body["lon"] = lon
        }
        let d = try await EarsAPI.call("/api/orbit/hunt", body: body, timeout: 20)
        return (EarsAPI.flag(d["kept"]), EarsAPI.flag(d["new"]), EarsAPI.str(d["say"]))
    }

    static func dismiss(_ id: String) async throws {
        _ = try await EarsAPI.call("/api/orbit/hunt", body: ["op": "dismiss", "id": id])
    }

    static func forget(_ slug: String) async throws {
        _ = try await EarsAPI.call("/api/orbit/hunt", body: ["op": "forget", "slug": slug])
    }

    /// tel: link for a phone number as the PC writes it (555-555-0100).
    static func call(_ phone: String) -> URL? {
        let digits = phone.filter { $0.isNumber }
        return digits.count >= 10 ? URL(string: "tel:" + digits) : nil
    }
}
