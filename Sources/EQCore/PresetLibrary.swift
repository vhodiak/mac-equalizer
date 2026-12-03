import Foundation

/// Everything the app persists between launches.
public struct EQSettings: Codable, Equatable, Sendable {
    public var userPresets: [EQPreset] = []
    /// Device UID -> preset ID. Applied automatically when that output becomes active.
    public var deviceProfiles: [String: UUID] = [:]
    /// Preset used for devices without their own profile.
    public var defaultPresetID: UUID = EQPreset.flatID
    /// Unsaved edits for the current session ("Custom").
    public var workingPreset: EQPreset?
    public var isEnabled: Bool = true
    public var followDeviceProfiles: Bool = true

    public init() {}

    public var allPresets: [EQPreset] { EQPreset.builtIns + userPresets }

    public func preset(withID id: UUID) -> EQPreset? {
        allPresets.first { $0.id == id }
    }

    /// The preset that should be active for the given output device.
    public func presetForDevice(uid: String?) -> EQPreset {
        if followDeviceProfiles, let uid, let id = deviceProfiles[uid], let preset = preset(withID: id) {
            return preset
        }
        return preset(withID: defaultPresetID) ?? EQPreset.builtIns[0]
    }

    /// Saves (or overwrites by name) a user preset and returns it.
    @discardableResult
    public mutating func saveUserPreset(_ preset: EQPreset, name: String) -> EQPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = userPresets.firstIndex(where: { $0.name == trimmed }) {
            var updated = preset
            updated.id = userPresets[index].id
            updated.name = trimmed
            updated.isBuiltIn = false
            userPresets[index] = updated
            return updated
        }
        var new = preset
        new.id = UUID()
        new.name = trimmed
        new.isBuiltIn = false
        userPresets.append(new)
        return new
    }

    /// Adds an imported preset, renaming it ("Name 2", "Name 3"…) if the name is taken.
    @discardableResult
    public mutating func addUserPreset(_ preset: EQPreset) -> EQPreset {
        var new = preset
        new.isBuiltIn = false
        if allPresets.contains(where: { $0.id == new.id }) { new.id = UUID() }
        let base = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = base.isEmpty ? "Imported" : base
        var n = 2
        while allPresets.contains(where: { $0.name == name }) {
            name = "\(base) \(n)"
            n += 1
        }
        new.name = name
        userPresets.append(new)
        return new
    }

    public mutating func deleteUserPreset(id: UUID) {
        userPresets.removeAll { $0.id == id }
        deviceProfiles = deviceProfiles.filter { $0.value != id }
        if defaultPresetID == id { defaultPresetID = EQPreset.flatID }
    }
}

/// JSON persistence in ~/Library/Application Support/MacEqualizer/settings.json
public struct SettingsStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.fileURL = base.appendingPathComponent("MacEqualizer/settings.json")
        }
    }

    public func load() -> EQSettings {
        guard let data = try? Data(contentsOf: fileURL),
              let settings = try? JSONDecoder().decode(EQSettings.self, from: data) else {
            return EQSettings()
        }
        return settings
    }

    public func save(_ settings: EQSettings) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}
