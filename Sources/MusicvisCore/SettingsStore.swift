import Foundation

public enum SettingsError: Error {
    case invalidJSON
}

public enum SettingsParser {
    private static func isBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func asBool(_ value: Any?) -> Bool? {
        guard let value, isBoolean(value) else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    private static func asFiniteDouble(_ value: Any?) -> Double? {
        guard let value, !isBoolean(value), let number = value as? NSNumber else { return nil }
        let doubleValue = number.doubleValue
        return doubleValue.isFinite ? doubleValue : nil
    }

    private static func asString(_ value: Any?) -> String? {
        value as? String
    }

    /// Merges a raw JSON string onto `AppSettings.default`, dropping unknown keys
    /// and values whose type does not match the default. Throws on invalid JSON.
    public static func parseSettingsJSON(_ raw: String) throws -> AppSettings {
        guard let data = raw.data(using: .utf8) else {
            throw SettingsError.invalidJSON
        }
        let parsed = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        guard let dict = parsed as? [String: Any] else {
            return .default
        }
        return applyingDictionary(dict, to: .default)
    }

    public static func applyingDictionary(_ dict: [String: Any], to base: AppSettings) -> AppSettings {
        var result = base
        if let v = asBool(dict["fullscreen"]) { result.fullscreen = v }
        if let v = asBool(dict["alwaysOnTop"]) { result.alwaysOnTop = v }
        if let v = asBool(dict["clickThrough"]) { result.clickThrough = v }
        if let v = asBool(dict["showAlbum"]) { result.showAlbum = v }
        if let v = asBool(dict["showNothingPlaying"]) { result.showNothingPlaying = v }
        if let v = asFiniteDouble(dict["artworkBlur"]) { result.artworkBlur = v }
        if let v = asFiniteDouble(dict["artworkBrightness"]) { result.artworkBrightness = v }
        if let v = asFiniteDouble(dict["overlayOpacity"]) { result.overlayOpacity = v }
        if let v = asFiniteDouble(dict["waveformWidthPercent"]) { result.waveformWidthPercent = v }
        if let v = asFiniteDouble(dict["waveformHeight"]) { result.waveformHeight = v }
        if let v = asFiniteDouble(dict["lineWidth"]) { result.lineWidth = v }
        if let v = asString(dict["waveformColorStart"]) { result.waveformColorStart = v }
        if let v = asString(dict["waveformColorEnd"]) { result.waveformColorEnd = v }
        if let v = asFiniteDouble(dict["waveformFillOpacity"]) { result.waveformFillOpacity = v }
        if let v = asFiniteDouble(dict["waveformGlow"]) { result.waveformGlow = v }
        if let v = asFiniteDouble(dict["spectrumBucketCount"]) { result.spectrumBucketCount = v }
        if let v = asFiniteDouble(dict["bassLevel"]) { result.bassLevel = v }
        if let v = asFiniteDouble(dict["autoScaleStrength"]) { result.autoScaleStrength = v }
        if let v = asFiniteDouble(dict["autoScaleMaxGain"]) { result.autoScaleMaxGain = v }
        if let v = asFiniteDouble(dict["sensitivity"]) { result.sensitivity = v }
        if let v = asFiniteDouble(dict["smoothing"]) { result.smoothing = v }
        if let v = asFiniteDouble(dict["idleAmplitude"]) { result.idleAmplitude = v }
        if let v = asFiniteDouble(dict["textScale"]) { result.textScale = v }
        return result
    }
}

public final class SettingsStore {
    public let fileURL: URL

    public static var defaultDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("musicvis", isDirectory: true)
    }

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultDirectoryURL.appendingPathComponent("settings.json")
    }

    public func load() -> AppSettings {
        guard let raw = try? String(contentsOf: fileURL, encoding: .utf8),
              let parsed = try? SettingsParser.parseSettingsJSON(raw) else {
            return .default
        }
        return parsed
    }

    public func save(_ settings: AppSettings) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            MusicvisLogger.log("warn", "Settings save failed: \(error.localizedDescription)")
        }
    }
}
