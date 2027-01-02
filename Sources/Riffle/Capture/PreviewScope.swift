import CoreGraphics
import Foundation

/// Which windows' pictures the switcher has a use for.
enum PreviewScope: Equatable {
    /// Every card shows one (deck, stage).
    case every
    /// Only the selected window's is on show (the list, and any layout with the preview in place).
    case nearSelection
    /// None is (icons and titles).
    case none

    init(style: SwitcherStyle, previewsInPlace: Bool) {
        switch style {
        case .deck, .stage: self = .every
        case .list: self = .nearSelection
        case .appIcons, .titles: self = previewsInPlace ? .nearSelection : .none
        }
    }

    /// The rows to take a picture of while the switcher is open, the most urgent first: the selected one, then the rest in
    /// the order Tab reaches them, or only the rows one step away, ready for the next press.
    func rows(count: Int, selected: Int) -> [Int] {
        guard count > 0 else { return [] }
        let start = min(max(selected, 0), count - 1)
        switch self {
        case .none: return []
        case .every: return Array(start..<count) + Array(0..<start)
        case .nearSelection:
            var rows = [start]
            for row in [(start + 1) % count, (start + count - 1) % count] where !rows.contains(row) { rows.append(row) }
            return rows
        }
    }

    /// Whether pictures are worth keeping ready while the switcher is closed: some shortcut's layout shows them.
    static func isWarmingUseful(style: SwitcherStyle, shortcutStyles: [SwitcherStyle?], previewsInPlace: Bool) -> Bool {
        ([style] + shortcutStyles.compactMap { $0 }).contains { PreviewScope(style: $0, previewsInPlace: previewsInPlace) != .none }
    }
}

/// How many pictures stay when macOS runs low on memory.
enum PreviewMemory {
    static func kept(critical: Bool) -> Int { critical ? 4 : 16 }

    /// The pictures to let go of: all but the `keeping` newest, and those in `sparing` (a hidden app's windows can't be
    /// captured again until it's shown, so their last pictures stay unless memory is critical).
    static func evictions(of pictures: [(wid: CGWindowID, capturedAt: TimeInterval)], keeping: Int, sparing: Set<CGWindowID>) -> [CGWindowID] {
        pictures.filter { !sparing.contains($0.wid) }
            .sorted { $0.capturedAt != $1.capturedAt ? $0.capturedAt > $1.capturedAt : $0.wid < $1.wid }
            .dropFirst(max(keeping, 0)).map(\.wid)
    }
}
