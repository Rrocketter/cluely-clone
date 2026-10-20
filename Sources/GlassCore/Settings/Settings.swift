import Foundation
import CoreGraphics

public enum BackendKind: String, Codable, Sendable { case api, cli }
public enum Effort: String, Codable, Sendable, CaseIterable { case low, medium, high }
public enum PresetID: String, Codable, Sendable, CaseIterable { case interview, meeting, sales, general }

public struct Settings: Codable, Equatable, Sendable {
    public var backend: BackendKind = .api
    public var model: String = "claude-sonnet-5-5"
    public var effort: Effort = .low
    public var cliPath: String = ""                      // "" = auto-resolve
    public var hotkeys: HotkeyBindings = .defaults
    public var overlayOpacity: Double = 0.92             // 0.4...1.0
    public var presetTexts: [PresetID: String] = [:]     // missing key = built-in text
    public var selectedPreset: PresetID = .general
    public var transcriptMinutes: Int = 3
    public var includeScreenshotInSay: Bool = false
    public var autoMode: Bool = false
    public var launchAtLogin: Bool = false
    public var overlayFrame: CGRect? = nil
    public var transcriptionEngine: String = "speechAnalyzer"

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case backend, model, effort, cliPath, hotkeys, overlayOpacity, presetTexts, selectedPreset
        case transcriptMinutes, includeScreenshotInSay, autoMode, launchAtLogin, overlayFrame
        case transcriptionEngine
    }

    public init(from decoder: Decoder) throws {
        let d = Settings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backend = try c.decodeIfPresent(BackendKind.self, forKey: .backend) ?? d.backend
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        effort = try c.decodeIfPresent(Effort.self, forKey: .effort) ?? d.effort
        cliPath = try c.decodeIfPresent(String.self, forKey: .cliPath) ?? d.cliPath
        hotkeys = try c.decodeIfPresent(HotkeyBindings.self, forKey: .hotkeys) ?? d.hotkeys
        overlayOpacity = try c.decodeIfPresent(Double.self, forKey: .overlayOpacity) ?? d.overlayOpacity
        presetTexts = try c.decodeIfPresent([PresetID: String].self, forKey: .presetTexts) ?? d.presetTexts
        selectedPreset = try c.decodeIfPresent(PresetID.self, forKey: .selectedPreset) ?? d.selectedPreset
        transcriptMinutes = try c.decodeIfPresent(Int.self, forKey: .transcriptMinutes) ?? d.transcriptMinutes
        includeScreenshotInSay = try c.decodeIfPresent(Bool.self, forKey: .includeScreenshotInSay) ?? d.includeScreenshotInSay
        autoMode = try c.decodeIfPresent(Bool.self, forKey: .autoMode) ?? d.autoMode
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        overlayFrame = try c.decodeIfPresent(CGRect.self, forKey: .overlayFrame) ?? d.overlayFrame
        transcriptionEngine = try c.decodeIfPresent(String.self, forKey: .transcriptionEngine) ?? d.transcriptionEngine
    }
}
