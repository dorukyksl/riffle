import Cocoa
import ApplicationServices

enum Permissions {
    /// Needed to read windows of other apps, focus them and listen to modifier keys.
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// Needed for live thumbnails and for window titles of apps that don't expose them over accessibility.
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static var allGranted: Bool { accessibility && screenRecording }

    /// Adds Riffle to the Accessibility list and shows the system prompt.
    static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Adds Riffle to the Screen Recording list and shows the system prompt (only the first time).
    static func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openAccessibilitySettings() {
        // From macOS 27.3 the pane this names is another one, and the link may lead nowhere: Privacy & Security itself,
        // where the new pane is the first thing to look for.
        open(addsByHand ? "x-apple.systempreferences:com.apple.preference.security"
                        : "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    /// macOS 27.3 moved apps like Riffle to System & App Protection Override, and there the prompt may add nothing to the
    /// list: Riffle has to be added with + or dragged in. It can also be allowed for chosen apps only, which a switcher
    /// can't work with.
    static var addsByHand: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    /// Riffle selected in a Finder window, to drag into the list.
    static func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}

/// What System Settings calls its two panes, in the Mac's own language, read from System Settings itself: the names
/// changed (Accessibility became Device Control and Data Access in macOS 27, and apps like Riffle move to System & App
/// Protection Override in 27.3), and only the name on screen helps someone looking for it. Nil when it can't be read;
/// the caller then says it in its own words.
enum SettingsPane {
    case control, screen

    var name: String? {
        guard let table = SettingsPane.table else { return nil }
        switch self {
        case .control:
            // 27.3's pane, under whatever key it has, then the one apps used to be listed in.
            if Permissions.addsByHand {
                // Found by its English name, the one thing known about it ahead of time; a short one, so a sentence
                // that merely mentions it isn't taken for the name.
                let english = table.english
                let key = english.keys.sorted().first {
                    guard let value = english[$0] else { return false }
                    return value.localizedCaseInsensitiveContains("Protection Override") && value.count < 48
                }
                return key.flatMap(table.name) ?? "System & App Protection Override"
            }
            return table.name("ACCESSIBILITY")
        case .screen:
            return table.name("SCREENANDAUDIOCAPTURE") ?? table.name("SCREEN_CAPTURE_HEADER")
        }
    }

    /// The pane names in the language System Settings shows, with English to fall back on.
    private struct Table {
        let language: [String: String]
        let english: [String: String]

        func name(_ key: String) -> String? {
            let value = language[key] ?? english[key]
            return value?.isEmpty == false ? value : nil
        }
    }

    private static let table: Table? = {
        let path = "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable"
        guard let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        // Some entries are plural rules, not text: only the text is of use.
        func strings(_ code: String) -> [String: String] {
            (plist[code] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        }
        let english = strings("en")
        guard !english.isEmpty else { return nil }
        let languages = plist.keys.filter { $0 != "LocProvenance" }
        // Its table codes are written with an underscore (pt_BR), Locale's with a hyphen.
        let wanted = Locale.preferredLanguages.map { $0.replacingOccurrences(of: "-", with: "_") }
        let code = Bundle.preferredLocalizations(from: languages, forPreferences: wanted).first ?? "en"
        let language = strings(code)
        return Table(language: language.isEmpty ? english : language, english: english)
    }()
}

/// Whether Accessibility reaches only some apps (macOS 27.3 lets it be limited to chosen ones): apps outside the choice
/// answer "API disabled" though Riffle is trusted. Read from a few apps' answers, so one odd app can't raise it.
enum AccessReach {
    static func isLimited(_ answers: [AXError]) -> Bool {
        // A busy app says nothing either way.
        let heard = answers.filter { $0 != .cannotComplete }
        let disabled = heard.filter { $0 == .apiDisabled }.count
        return disabled >= 2 && disabled * 2 >= heard.count
    }

    /// A cheap question to up to eight running apps. Off the main thread: an app can take its time to answer.
    static func probe(_ pids: [pid_t]) -> [AXError] {
        pids.prefix(8).map { pid in
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.25)
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        }
    }
}

/// What has happened to the two permissions since launch, and what Riffle does about each change. Pure: it's fed
/// readings and answers with effects, so every transition can be tested.
///
/// Accessibility can come and go while Riffle runs: without it Riffle stops its engine (no AX work, no event tap, ⌘⇥ back
/// to macOS) and starts it again when it's back, no relaunch needed. Screen Recording only takes effect at launch:
/// taken away, previews stop; given, they need a restart.
struct PermissionTracker: Equatable {
    enum Accessibility: Equatable {
        /// Not had since launch: the engine hasn't started.
        case waiting
        case granted
        /// Taken away while Riffle ran: the engine stopped until it's back.
        case revoked
    }

    enum ScreenRecording: Equatable {
        case granted
        /// Not had since launch: no previews.
        case missing
        /// Taken away while Riffle ran: previews stopped.
        case revoked
        /// Given while Riffle ran: previews come after a restart.
        case needsRestart
    }

    enum Effect: Equatable {
        /// Start (or start again) the engine and the event tap.
        case startEngine
        /// Stop all AX work and the event tap, and give ⌘⇥ back.
        case stopEngine
        /// Stop capturing and drop the previews taken.
        case stopPreviews
        /// Offer to restart Riffle, for previews.
        case offerRestart
    }

    private(set) var accessibility: Accessibility
    private(set) var screenRecording: ScreenRecording
    private let screenRecordingAtLaunch: Bool

    init(accessibility: Bool, screenRecording: Bool) {
        self.accessibility = accessibility ? .granted : .waiting
        self.screenRecording = screenRecording ? .granted : .missing
        screenRecordingAtLaunch = screenRecording
    }

    /// Takes in a new reading; the effects of whatever changed, in order (none when nothing did).
    mutating func update(accessibility hasAccessibility: Bool, screenRecording hasScreenRecording: Bool) -> [Effect] {
        var effects = [Effect]()
        switch (accessibility, hasAccessibility) {
        case (.waiting, true), (.revoked, true):
            accessibility = .granted
            effects.append(.startEngine)
        case (.granted, false):
            accessibility = .revoked
            effects.append(.stopEngine)
        default:
            break
        }
        switch (screenRecording, hasScreenRecording) {
        case (.granted, false):
            screenRecording = .revoked
            effects.append(.stopPreviews)
        case (.missing, true), (.revoked, true):
            // Capturing starts with the process: whether it was never had or taken back meanwhile, only a restart helps.
            screenRecording = .needsRestart
            effects.append(.offerRestart)
        case (.needsRestart, false):
            // Taken back before the restart: nothing to restart for.
            screenRecording = screenRecordingAtLaunch ? .revoked : .missing
        default:
            break
        }
        return effects
    }

    /// Riffle can't switch windows: the menu bar icon says so, and its menu offers the permission.
    var needsAccessibility: Bool { accessibility != .granted }
    var needsRestart: Bool { screenRecording == .needsRestart }
}

/// Watches both permissions while Riffle runs and acts on every change (`onChange`): within moments of a change in System
/// Settings (it announces Accessibility changes), on every summon, and on a slow timer for whatever slips through.
final class PermissionMonitor: ObservableObject {
    static let shared = PermissionMonitor()

    @Published private(set) var tracker = PermissionTracker(accessibility: Permissions.accessibility,
                                                            screenRecording: Permissions.screenRecording)
    /// Told about each change, with its effects. Main thread.
    var onChange: ([PermissionTracker.Effect]) -> Void = { _ in }
    /// Accessibility is there but reaches only some apps (`AccessReach`); `onReachChange` hears when that changes.
    @Published private(set) var reachesOnlySomeApps = false
    var onReachChange: () -> Void = {}
    private var timer: Timer?
    private var started = false
    private var lastReachCheck: TimeInterval = -.infinity
    private var checkingReach = false

    func start() {
        guard !started else { return }
        started = true
        // Posted whenever the Accessibility list changes, for any app. Delivered at once: AppKit holds back distributed
        // notifications while the app isn't active, and Riffle rarely is.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(accessibilityListChanged),
                                                            name: Notification.Name("com.apple.accessibility.api"), object: nil,
                                                            suspensionBehavior: .deliverImmediately)
        schedule()
    }

    @objc private func accessibilityListChanged(_ notification: Notification) {
        // The notification can come before the change is readable: look again as it settles.
        for delay in [0.25, 1.0, 2.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.lastReachCheck = -.infinity
                self?.check()
            }
        }
    }

    /// Only where Accessibility can be limited to chosen apps, at most every 30 seconds (or right after the list changed).
    private func checkReach() {
        guard Permissions.addsByHand, !checkingReach else { return }
        guard tracker.accessibility == .granted else {
            if reachesOnlySomeApps { reachesOnlySomeApps = false; onReachChange() }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastReachCheck >= 30 else { return }
        lastReachCheck = now
        checkingReach = true
        let own = ProcessInfo.processInfo.processIdentifier
        let pids = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != own }
            .map(\.processIdentifier)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let limited = AccessReach.isLimited(AccessReach.probe(pids))
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingReach = false
                guard limited != self.reachesOnlySomeApps else { return }
                self.reachesOnlySomeApps = limited
                Log.warn(limited ? "accessibility reaches only some apps" : "accessibility reaches every app again")
                self.onReachChange()
            }
        }
    }

    /// Reads both permissions: the state at once, and its effects on the next turn of the run loop (this can run inside a
    /// hotkey's handler, and the effects register hotkeys again). Cheap: fine on every summon.
    @discardableResult
    func check() -> PermissionTracker {
        var next = tracker
        let effects = next.update(accessibility: Permissions.accessibility, screenRecording: Permissions.screenRecording)
        defer { checkReach() }
        guard next != tracker else { return tracker }
        tracker = next
        Log.info("permissions: accessibility \(next.accessibility), screen recording \(next.screenRecording)")
        schedule()
        DispatchQueue.main.async { self.onChange(effects) }
        return tracker
    }

    /// Once a second while Riffle waits for Accessibility, so it starts the moment it's given; every five otherwise.
    private func schedule() {
        guard started else { return }
        let interval: TimeInterval = tracker.needsAccessibility ? 1 : 5
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.check() }
        timer.tolerance = interval / 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
