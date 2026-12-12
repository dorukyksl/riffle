import Cocoa

/// How many fingers swipe through the switcher on a trackpad (Settings → General); off by default, since macOS uses
/// three- and four-finger swipes for itself until they're turned off in System Settings → Trackpad.
enum SwipeFingers: String, Codable, CaseIterable {
    case off, three, four

    init(from decoder: Decoder) throws {
        self = SwipeFingers(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .off
    }

    var count: Int? {
        switch self {
        case .off: return nil
        case .three: return 3
        case .four: return 4
        }
    }
}

/// What Settings says about the swipe.
enum SwipeText {
    static var title: String { L.t("İzleme dörtgeninde kaydır", "Swipe on the trackpad") }
    static var caption: String {
        L.t("Seçilen sayıda parmakla yana kaydırınca panel açılır, kaydırdıkça seçim ilerler, parmakları kaldırınca seçili pencereye geçilir. Sistem Ayarları → İzleme Dörtgeni → Diğer Hareketler'de aynı kaydırmayı kapat, yoksa macOS da masaüstü değiştirir.",
            "Swipe sideways with that many fingers to open the switcher, keep swiping to move the selection, and lift your fingers to switch. Turn off the same swipe in System Settings → Trackpad → More Gestures, or macOS will switch desktops too.")
    }
}

/// Turns the fingers on a trackpad into the switcher's steps: a sideways swipe with the chosen number of fingers opens
/// it, every further stretch of the swipe moves the selection a card (right for the next), and lifting the fingers
/// switches. Fed the fingers' sideways positions (0 at the trackpad's left edge, 1 at its right), event by event. Pure,
/// so it can be tested without a trackpad.
struct SwipeTracker: Equatable {
    enum Signal: Equatable {
        /// The swipe went far enough to open the switcher; +1 to the right, -1 to the left.
        case began(Int)
        case step(Int)
        /// The fingers left the trackpad after the switcher opened.
        case ended
        /// The switcher opened, then the gesture turned into something else (more or fewer fingers stayed down).
        case cancelled
    }

    let fingers: Int
    /// How far the fingers travel (in trackpad widths) before the switcher opens, then between steps.
    var opening: CGFloat = 0.08
    var stepping: CGFloat = 0.06

    private var base: CGFloat?
    private(set) var isActive = false

    init(fingers: Int) {
        self.fingers = fingers
    }

    /// The fingers on the trackpad now (those not lifted), each by its sideways position.
    mutating func update(_ positions: [CGFloat]) -> [Signal] {
        guard !positions.isEmpty else {
            defer { reset() }
            return isActive ? [.ended] : []
        }
        guard positions.count == fingers else {
            // Another gesture (or fingers being put down or lifted one by one): nothing to follow until it's ours.
            if isActive, positions.count > fingers {
                reset()
                return [.cancelled]
            }
            if !isActive { base = nil }
            return []
        }
        let x = positions.reduce(0, +) / CGFloat(positions.count)
        guard let start = base else {
            base = x
            return []
        }
        var signals = [Signal]()
        if !isActive {
            guard abs(x - start) >= opening else { return [] }
            isActive = true
            let direction = x > start ? 1 : -1
            signals.append(.began(direction))
            base = x
            return signals
        }
        var anchor = start
        while abs(x - anchor) >= stepping {
            let direction = x > anchor ? 1 : -1
            signals.append(.step(direction))
            anchor += CGFloat(direction) * stepping
        }
        base = anchor
        return signals
    }

    private mutating func reset() {
        base = nil
        isActive = false
    }
}

/// Listens to the trackpad for the swipe (`SwipeTracker`) while the setting is on: a listen-only tap on gesture events,
/// which never changes or holds them up. Main thread.
final class TrackpadSwipe {
    static let shared = TrackpadSwipe()

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tracker: SwipeTracker?
    /// The switcher this swipe opened, to switch when the fingers lift.
    private var opened = false
    /// A switcher already open (⌥ Tab) that the swipe moves through; letting go of the keys still decides.
    private var steering = false

    /// Turns listening on or off for the current setting.
    func update() {
        let fingers = Prefs.shared.swipeFingers.count
        guard let fingers, Permissions.accessibility else { return stop() }
        if tracker?.fingers != fingers { tracker = SwipeTracker(fingers: fingers) }
        guard tap == nil else { return }
        // NSEvent.EventType.gesture: the trackpad's touches, as the app under the pointer receives them.
        let mask = CGEventMask(1) << CGEventMask(NSEvent.EventType.gesture.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: riffleSwipeTapCallback, userInfo: nil),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            Log.warn("trackpad swipe: no event tap")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        Log.info("trackpad swipe on (\(fingers) fingers)")
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        tracker = nil
        opened = false
        steering = false
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard tracker != nil, let ns = NSEvent(cgEvent: event), ns.type == .gesture else { return }
        let positions = ns.allTouches().filter { $0.phase != .ended && $0.phase != .cancelled }.map { $0.normalizedPosition.x }
        guard var tracker = self.tracker else { return }
        let signals = tracker.update(positions)
        self.tracker = tracker
        for signal in signals { act(on: signal) }
    }

    private func act(on signal: SwipeTracker.Signal) {
        let switcher = SwitcherController.shared
        switch signal {
        case .began(let direction):
            if switcher.isActive {
                steering = true
                switcher.swipeStepped(direction)
            } else {
                opened = switcher.swipeBegan(reverse: direction < 0)
            }
        case .step(let direction):
            guard opened || steering else { return }
            switcher.swipeStepped(direction)
        case .ended:
            steering = false
            guard opened else { return }
            opened = false
            switcher.swipeEnded()
        case .cancelled:
            steering = false
            guard opened else { return }
            opened = false
            switcher.cancel()
        }
    }
}

private func riffleSwipeTapCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    TrackpadSwipe.shared.handle(type: type, event: event)
    return Unmanaged.passUnretained(event)
}
