import SwiftUI
import UIKit

// ORBIT 3.0 #16 Shape-shifter: the look Rose's PC rendered ("make ORBIT red and gold tonight"), a new Home loop and
// an accent colour, put on without a reinstall. A look's files live in Application Support/skins/<id>/; no look
// means the original one built into the app.

enum ChromeSkin {
    struct Look: Codable, Equatable {
        var id: String
        var name: String
        var accent: String            // "#FF4D4D"
    }

    static let original = Color(red: 0.624, green: 0.780, blue: 1.0)          // #9FC7FF
    private static let key = "orbit.skin.look"
    private(set) static var current: Look? = saved()
    private static var tint: Color? = nil

    /// The accent (Color.chromeIce): the worn look's, or the original ice blue.
    static var accent: Color {
        if let t = tint { return t }
        let t: Color = current.flatMap { color($0.accent) } ?? original
        tint = t
        return t
    }

    static func folder(_ id: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("skins", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }

    /// One of the worn look's files (home_bg.mp4, home_bg.jpg), if it has it.
    static func file(_ name: String, ext: String) -> URL? {
        guard let look = current, let dir = folder(look.id) else { return nil }
        let u = dir.appendingPathComponent(name + "." + ext)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func wear(_ look: Look?) {
        current = look
        tint = nil
        ChromeAssets.forget()
        if let look, let data = try? JSONEncoder().encode(look) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// "#RRGGBB" -> a Color.
    static func color(_ hex: String) -> Color? {
        let h: String = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                     blue: Double(v & 0xFF) / 255)
    }

    private static func saved() -> Look? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Look.self, from: data)
    }
}

/// Keeps the phone wearing the look the PC says, checked whenever ORBIT comes to the front. A new look is downloaded
/// first (a 6 s loop of a few MB and its still), then worn; `worn` changing redraws the whole app. The app creates
/// it, so only its methods run on the main actor.
final class ChromeLooks: ObservableObject {
    static let shared = ChromeLooks()
    @Published private(set) var worn: String = ChromeSkin.current?.id ?? "original"
    private var syncing = false

    @MainActor
    func sync() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        guard let j = try? await RoseAPI.json("/api/orbit/skin", timeout: 10), (j["ok"] as? Bool) == true else { return }
        prune()
        guard let cur = j["current"] as? [String: Any], let id = cur["id"] as? String, ChromeLooks.safe(id) else {
            if ChromeSkin.current != nil { put(nil) }          // the PC went back to the original look
            return
        }
        if ChromeSkin.current?.id == id { return }
        guard let dir = ChromeSkin.folder(id) else { return }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for f in ["home_bg.mp4", "home_bg.jpg"] {
                let data = try await RoseAPI.data("/api/orbit/skin/file?id=\(id)&f=\(f)", timeout: 90)
                try data.write(to: dir.appendingPathComponent(f), options: .atomic)
            }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            return
        }
        put(ChromeSkin.Look(id: id, name: cur["name"] as? String ?? "New look",
                            accent: cur["accent"] as? String ?? "#9FC7FF"))
    }

    @MainActor
    private func put(_ look: ChromeSkin.Look?) {
        ChromeSkin.wear(look)
        worn = look?.id ?? "original"
    }

    /// The folders of looks not worn any more (the PC keeps every look; wearing one again downloads it again).
    private func prune() {
        guard let base = ChromeSkin.folder("x")?.deletingLastPathComponent(),
              let names = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return }
        for n in names where n != ChromeSkin.current?.id {
            try? FileManager.default.removeItem(at: base.appendingPathComponent(n))
        }
    }

    static func safe(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }
}
