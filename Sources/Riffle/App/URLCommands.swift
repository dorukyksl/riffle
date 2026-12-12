import Foundation

/// What a `riffle://` link asks for, so Shortcuts, Raycast, Alfred, a script (`open riffle://show`) or a keyboard tool
/// can drive Riffle. Every command is harmless: nothing is switched to, closed or quit without the person picking it.
///
///   riffle://show                 the switcher, open until a window is picked (the first shortcut's windows)
///   riffle://show?shortcut=2      the same with the second shortcut's windows, layout and order
///   riffle://search               the switcher, straight into search
///   riffle://settings             Settings
///   riffle://pause, riffle://resume, riffle://toggle-pause    Riffle's shortcuts
enum URLCommand: Equatable {
    /// `shortcut`: counted from 1, as Settings lists them; nil for the first.
    case show(shortcut: Int?)
    case search(shortcut: Int?)
    case settings
    case pause
    case resume
    case togglePause

    static let scheme = "riffle"

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == URLCommand.scheme else { return nil }
        // riffle://show and riffle:show both name the command.
        let name = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let shortcut = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name.lowercased() == "shortcut" }?.value.flatMap(Int.init).flatMap { $0 >= 1 ? $0 : nil }
        switch name {
        case "show": self = .show(shortcut: shortcut)
        case "search": self = .search(shortcut: shortcut)
        case "settings", "preferences": self = .settings
        case "pause": self = .pause
        case "resume": self = .resume
        case "toggle-pause", "togglepause": self = .togglePause
        default: return nil
        }
    }
}
