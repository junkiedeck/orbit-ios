import ARKit
import Foundation

// ORBIT SPATIAL MEMORY, the storage half: saved spaces live in Application Support/SpatialSpaces/<id>/
// (map.arworldmap + meta.json). Private to the app (not in Files), on this phone only, never uploaded, and
// deletable one by one from the Spaces sheet. A saved space is ARKit's map of the room's visual features plus the
// pins in it; no camera images are stored.

final class SpatialMapStore {
    static let shared = SpatialMapStore()

    private let fm = FileManager.default

    private var root: URL? {
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir: URL = base.appendingPathComponent("SpatialSpaces", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var d = dir
            try? d.setResourceValues(values)
        }
        return dir
    }

    func list() -> [SpatialSpaceMeta] {
        guard let root, let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        return dirs.compactMap { dir -> SpatialSpaceMeta? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")) else { return nil }
            return try? decoder.decode(SpatialSpaceMeta.self, from: data)
        }.sorted { $0.created > $1.created }
    }

    /// Saves `map` with its pin names. Returns the stored meta, or nil on failure.
    func save(_ map: ARWorldMap, name: String, pins: [String: String]) -> SpatialSpaceMeta? {
        guard let root else { return nil }
        let id = UUID()
        let dir: URL = root.appendingPathComponent(id.uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let data: Data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
            try data.write(to: dir.appendingPathComponent("map.arworldmap"), options: [.atomic, .completeFileProtection])
            let meta = SpatialSpaceMeta(id: id, name: name, created: Date(), pins: pins,
                                        featurePoints: map.rawFeaturePoints.points.count, mapBytes: data.count)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(meta).write(to: dir.appendingPathComponent("meta.json"), options: .atomic)
            return meta
        } catch {
            try? fm.removeItem(at: dir)
            return nil
        }
    }

    func load(_ id: UUID) -> (ARWorldMap, SpatialSpaceMeta)? {
        guard let root else { return nil }
        let dir: URL = root.appendingPathComponent(id.uuidString, isDirectory: true)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("map.arworldmap")),
              let map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data),
              let metaData = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
              let meta = try? JSONDecoder().decode(SpatialSpaceMeta.self, from: metaData) else { return nil }
        return (map, meta)
    }

    func delete(_ id: UUID) {
        guard let root else { return }
        try? fm.removeItem(at: root.appendingPathComponent(id.uuidString, isDirectory: true))
    }
}
