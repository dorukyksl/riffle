import Cocoa

/// What was asked to go from the switcher (an app to quit, a window to close), and whether it went. macOS only says that
/// it asked: an app that wants to save first, or won't quit at all, gets the same "yes" as one that's gone a moment
/// later. So whatever is still there once its time is up is marked on its card, until it's visited or a minute passes.
/// Pure: it's told the time, so every step can be tested.
struct Departures {
    enum Subject: Hashable {
        case app(pid_t)
        case window(CGWindowID)
    }

    /// Most apps are gone within a few tenths of a second.
    static let patience: TimeInterval = 1.5
    /// A full-screen window leaves full screen before it closes.
    static let fullscreenPatience: TimeInterval = 3
    /// An app that closed its windows first is usually about to exit: it isn't listed without windows for this long.
    static let windowlessPatience: TimeInterval = 4
    static let memory: TimeInterval = 60

    private var asked = [Subject: (at: TimeInterval, patience: TimeInterval)]()
    private var stayed = [Subject: TimeInterval]()

    /// Whether to ask now: not again while an earlier request still has time.
    mutating func ask(_ subject: Subject, patience: TimeInterval = Departures.patience, at now: TimeInterval) -> Bool {
        if let earlier = asked[subject], now - earlier.at < earlier.patience { return false }
        asked[subject] = (now, patience)
        stayed[subject] = nil
        return true
    }

    /// The time given to the request made at `time` is up and its subject is still there. False when it doesn't count any
    /// more: asked again since, or visited.
    mutating func ranOut(_ subject: Subject, askedAt time: TimeInterval, at now: TimeInterval) -> Bool {
        guard asked[subject]?.at == time else { return false }
        stayed[subject] = now
        return true
    }

    /// Whether the request made at `time` is still the latest one, and the user hasn't been there since.
    func isWaiting(_ subject: Subject, askedAt time: TimeInterval) -> Bool {
        asked[subject]?.at == time
    }

    func isLeavingWithoutWindows(_ pid: pid_t, at now: TimeInterval) -> Bool {
        asked[.app(pid)].map { now - $0.at < Departures.windowlessPatience } ?? false
    }

    func hasStayed(_ subject: Subject, at now: TimeInterval) -> Bool {
        stayed[subject].map { now - $0 < Departures.memory } ?? false
    }

    /// It's gone, or the user went to it. When it had been asked, if it had.
    @discardableResult
    mutating func forget(_ subject: Subject) -> TimeInterval? {
        stayed[subject] = nil
        return asked.removeValue(forKey: subject)?.at
    }

    /// The app came forward by itself or was switched to: a mark already on it has done its job. A request still running
    /// keeps going, since an app that wants to ask something often comes forward to do it.
    mutating func appCameForward(_ pid: pid_t) {
        if stayed[.app(pid)] != nil { forget(.app(pid)) }
    }
}

/// Why an app ignores being asked to quit: macOS lets nothing through while a dialog holds up the app. When the dialog was
/// there before the request, quitting means giving up on it, so it gets its own Cancel button pressed and the app is asked
/// once more. One that came up after the request is the app's answer to it ("Save changes?"): that's for the user.
struct HoldingDialog: Equatable {
    var wid: CGWindowID
    var isModal: Bool
    var canCancel: Bool
    /// Something is running in it (an export, a download): its Cancel would undo work.
    var showsProgress: Bool

    func shouldCancel(openBefore: Set<CGWindowID>) -> Bool {
        isModal && canCancel && !showsProgress && openBefore.contains(wid)
    }
}

/// What pressing a window's close button came to.
enum CloseAnswer: Equatable {
    case pressed
    /// The window answered: it has no close button (many dialogs don't).
    case noButton
    case failed(AXError)

    /// Reading the button and pressing it tell different things: a press that got no answer in time did arrive (the app is
    /// busy, often because it's asking about unsaved changes), and pressing again could answer that question.
    static func pressing(_ error: AXError) -> CloseAnswer {
        error == .success || error == .cannotComplete ? .pressed : .failed(error)
    }

    static func reading(_ error: AXError) -> CloseAnswer? {
        switch error {
        case .success: return nil
        case .noValue, .attributeUnsupported: return .noButton
        default: return .failed(error)
        }
    }
}

enum CloseSequence {
    /// The element Riffle keeps first. Apps sometimes rebuild their windows' elements, and an old one answers with an
    /// error or without a button: then the window is found again by its id. A dialog without a close button closes the way
    /// ⎋ closes it, with its Cancel button.
    static func run(kept: () -> CloseAnswer, found: () -> CloseAnswer?, cancel: () -> Bool) -> CloseAnswer {
        let first = kept()
        guard first != .pressed else { return first }
        let answer = found() ?? first
        return answer == .noButton && cancel() ? .pressed : answer
    }
}
