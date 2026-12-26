import Foundation

struct PreferredG2: Codable, Equatable {
    var group: String
    var right: UUID
    var left: UUID?

    func matches(group: String, right: UUID, left: UUID?, bothArms: Bool) -> Bool {
        self.group == group && self.right == right &&
        (!bothArms || (left != nil && left == self.left))
    }
}

struct PlaybackBookmark: Codable {
    var path: String?
    var time: Double
    var position: ScriptPosition
}

struct Preferences {
    let defaults: UserDefaults
    init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    func read<T: Decodable>(_ key: String, as type: T.Type = T.self) -> T? {
        guard let data = defaults.data(forKey:key) else { return nil }
        return try? JSONDecoder().decode(T.self,from:data)
    }
    func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data,forKey:key) }
    }
    func flag(_ key: String, fallback: Bool = false) -> Bool {
        (defaults.object(forKey:key) as? Bool) ?? fallback
    }
    var layout: Settings {
        if let s: Settings = read("layoutV1"), s.valid { return s }
        return Settings()
    }
}
