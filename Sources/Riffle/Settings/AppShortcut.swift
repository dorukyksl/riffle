import CoreGraphics
import Foundation

/// A key combination of its own for one app (Settings → Shortcuts → App Shortcuts): it brings the app's most recent
/// window forward wherever it is, steps through the app's windows when the app is already in front, and opens the app
/// when it isn't running.
struct AppShortcut: Codable, Equatable, Identifiable {
    var id = UUID()
    var bundleID: String
    /// What to call it when the app isn't on this Mac.
    var name = ""
    var modifiers = CarbonModifiers()
    /// Nil until a combination is recorded.
    var keyCode: UInt32?

    /// A combination that can be registered: a key with at least one of ⌃ ⌥ ⌘ (a bare key would type nothing anywhere).
    var isComplete: Bool { keyCode != nil && !modifiers.intersection(.holdable).isEmpty }

    var description: String {
        guard let keyCode else { return "" }
        return modifiers.symbols + KeyCodes.name(for: keyCode)
    }

    /// A saved list, read entry by entry: a damaged one is dropped, the others stay.
    static func decodeList(from data: Data) -> [AppShortcut]? {
        (try? JSONDecoder().decode([LossyElement<AppShortcut>].self, from: data))?.compactMap(\.value)
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleID, name, modifiers, keyCode
    }

    init(id: UUID = UUID(), bundleID: String, name: String = "", modifiers: CarbonModifiers = [], keyCode: UInt32? = nil) {
        self.id = id
        self.bundleID = bundleID
        self.name = name
        self.modifiers = modifiers
        self.keyCode = keyCode
    }

    /// Field by field: one that can't be read takes its default and never costs the rest.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? nil
        }
        self.init(id: value(.id) ?? UUID(), bundleID: value(.bundleID) ?? "", name: value(.name) ?? "",
                  modifiers: value(.modifiers) ?? [], keyCode: value(.keyCode))
    }
}

/// What an app shortcut does this time.
enum AppShortcutStep: Equatable {
    /// Not running: open it.
    case open
    /// Running without a window Riffle knows: bring the app forward (it decides what to show).
    case activate
    case focus(CGWindowID)

    /// `windows`: the app's windows, most recently used first. In front, the shortcut steps on to the next of its windows
    /// in the order they were opened, coming round again after the last, so pressing it again and again visits every
    /// one; elsewhere it brings back the one used last.
    static func next(isRunning: Bool, isFront: Bool, windows: [CGWindowID], focused: CGWindowID?) -> AppShortcutStep {
        guard isRunning else { return .open }
        guard let recent = windows.first else { return .activate }
        guard isFront, windows.count > 1 else { return .focus(recent) }
        let opened = windows.sorted()
        guard let current = focused.flatMap(opened.firstIndex(of:)) else { return .focus(windows[1]) }
        return .focus(opened[(current + 1) % opened.count])
    }
}
