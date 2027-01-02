import Cocoa
import SwiftUI

/// The background tabs of the browsers that let a script read them (Safari and the Chromium family), so search finds a
/// tab as it finds a window (Settings → General → Search browser tabs, off until turned on). Only titles and addresses
/// are read, on this Mac, and only while the setting is on; macOS asks once per browser before letting Riffle do it.
/// A tab already showing in its window isn't listed again: that window's card is it.
struct BrowserTab: Equatable {
    struct Ref: Equatable, Hashable {
        let pid: pid_t
        /// The browser's own id for the window, and the tab's place in it, counted from 1. Safari's id is a number,
        /// Chromium's a text of digits, kept as a number here: a reference made only of numbers keeps SwitcherItem.Kind a
        /// plain value, which Swift 6.3's optimizer needs (it crashed on a Kind holding a String, "Found ownership error").
        let window: Int
        let index: Int
    }

    let ref: Ref
    let bundleID: String
    let title: String
    let url: String

    /// Where the address is, for the card's second line: "github.com".
    var host: String { URL(string: url)?.host ?? url }
}

/// What Settings says about it.
enum BrowserTabText {
    static var title: String { L.t("Aramada tarayıcı sekmelerini de bul", "Find browser tabs in search") }
    static func notAllowed(_ names: String) -> String {
        L.f("%1$@ için izin yok. Sistem Ayarları → Gizlilik ve Güvenlik → Otomasyon'da Riffle'ın altından açabilirsin.",
            "Not allowed for %1$@. Turn it on under Riffle in System Settings → Privacy & Security → Automation.", names)
    }
    static var openAutomation: String { L.t("Otomasyon ayarlarını aç", "Open Automation Settings") }
    static var caption: String {
        L.t("Safari, Chrome, Edge, Brave, Vivaldi ve buna izin veren diğer Chromium tarayıcılarının arka plandaki sekmeleri aramada çıkar; seçince sekme öne gelir. Yalnızca sekme başlıkları ve adresleri bu Mac'te okunur. macOS her tarayıcı için bir kez izin ister.",
            "Background tabs of Safari, Chrome, Edge, Brave, Vivaldi and other Chromium browsers that allow it show up in search; picking one brings the tab forward. Only tab titles and addresses are read, on this Mac. macOS asks once for each browser.")
    }
}

enum BrowserTabs {
    enum Family { case safari, chromium }

    /// The best known browsers whose tabs can be read, by bundle identifier. Others are recognised by what they say a
    /// script can do (`family(of:bundle:)`).
    static let browsers: [String: Family] = [
        "com.apple.Safari": .safari, "com.apple.SafariTechnologyPreview": .safari,
        "com.google.Chrome": .chromium, "com.google.Chrome.beta": .chromium, "com.google.Chrome.canary": .chromium,
        "com.brave.Browser": .chromium, "com.microsoft.edgemac": .chromium, "com.vivaldi.Vivaldi": .chromium,
    ]

    /// How a browser's tabs are read; nil for an app that isn't one. One that isn't on the list (Helium, Opera, a beta) counts
    /// when it offers scripts the same tabs as Chromium.
    static func family(of bundleID: String, bundle: URL?) -> Family? {
        if let known = browsers[bundleID] { return known }
        guard let bundle, isSafeInScript(bundleID) else { return nil }
        recognisedLock.lock()
        defer { recognisedLock.unlock() }
        if let answer = recognised[bundleID] { return answer }
        let answer: Family? = scriptingDefinition(of: bundle).map(speaksChromium) == true ? .chromium : nil
        recognised[bundleID] = .some(answer)
        return answer
    }

    private static let recognisedLock = NSLock()
    /// What each app seen so far turned out to be.
    private static var recognised = [String: Family?]()

    /// The identifier goes into a script as it is, so only the characters an identifier is made of are let through.
    static func isSafeInScript(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && bundleID.utf8.allSatisfy {
            (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || $0 == 0x2E || $0 == 0x2D || $0 == 0x5F
        }
    }

    /// What an app lets scripts do, as its bundle describes it.
    static func scriptingDefinition(of bundle: URL) -> String? {
        let contents = bundle.appendingPathComponent("Contents")
        guard let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")),
              let name = info["OSAScriptingDefinition"] as? String, !name.contains("/") else { return nil }
        return try? String(contentsOf: contents.appendingPathComponent("Resources").appendingPathComponent(name), encoding: .utf8)
    }

    /// Chromium's tabs (class CrTb) and the number of the one showing, which `listScript` and `selectScript` go by.
    static func speaksChromium(_ definition: String) -> Bool {
        definition.contains("code=\"CrTb\"") && definition.contains("name=\"active tab index\"")
    }

    private static let fieldSeparator = Character(UnicodeScalar(31))
    private static let rowSeparator = Character(UnicodeScalar(30))

    /// The script that lists one browser's background tabs, a row each: window id, tab index, title, address. Titles and
    /// addresses are read a window at a time (two Apple events per window, not per tab), and a tab without one (a start
    /// page) gets "". It does nothing if the browser has quit meanwhile (telling it anything would start it again).
    static func listScript(bundleID: String, family: Family) -> String {
        let current = family == .safari ? "index of current tab of w" : "active tab index of w"
        let titles = family == .safari ? "name of tabs of w" : "title of tabs of w"
        return """
        if application id "\(bundleID)" is running then
            tell application id "\(bundleID)"
                set out to ""
                set fs to character id 31
                set rs to character id 30
                repeat with w in windows
                    try
                        set wid to id of w
                        set shown to \(current)
                        set ts to \(titles)
                        set us to URL of tabs of w
                        repeat with i from 1 to count of ts
                            if i is not shown then
                                try
                                    set t to item i of ts
                                    set u to item i of us
                                    if t is missing value then set t to ""
                                    if u is missing value then set u to ""
                                    set out to out & wid & fs & i & fs & t & fs & u & rs
                                end try
                            end if
                        end repeat
                    end try
                end repeat
                return out
            end tell
        end if
        """
    }

    /// Reads `listScript`'s output.
    static func parse(_ output: String, pid: pid_t, bundleID: String) -> [BrowserTab] {
        output.split(separator: rowSeparator).compactMap { row in
            let fields = row.split(separator: fieldSeparator, maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, let window = Int(fields[0].trimmingCharacters(in: .whitespacesAndNewlines)),
                  let index = Int(fields[1]) else { return nil }
            let title = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let url = fields[3].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty || !url.isEmpty else { return nil }
            return BrowserTab(ref: BrowserTab.Ref(pid: pid, window: window, index: index), bundleID: bundleID,
                              title: title.isEmpty ? url : title, url: url)
        }
    }

    /// The script that brings one tab forward: shown in its window, the window in front, the browser active.
    static func selectScript(_ tab: BrowserTab, family: Family) -> String {
        // Chromium compares its window ids as text.
        let id = family == .safari ? String(tab.ref.window) : quoted(String(tab.ref.window))
        let window = "(first window whose id is \(id))"
        let show = family == .safari
            ? "set current tab of \(window) to tab \(tab.ref.index) of \(window)"
            : "set active tab index of \(window) to \(tab.ref.index)"
        return """
        if application id "\(tab.bundleID)" is running then
            tell application id "\(tab.bundleID)"
                \(show)
                set index of \(window) to 1
                activate
            end tell
        end if
        """
    }

    enum Consent { case allowed, denied, notAsked }

    /// Whether macOS lets Riffle send `bundleID` Apple events. Asking (when it hasn't been) waits for the person's
    /// answer, so it's only done off the main thread and from Settings, never while the switcher is up and could cover
    /// the question.
    static func consent(_ bundleID: String, ask: Bool) -> Consent? {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return nil }
        switch AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return nil // not running, or no answer
        }
    }

    typealias RunningBrowser = (pid: pid_t, id: String, name: String, family: Family)

    /// The browsers among `apps`. Off the main thread: an app seen for the first time has its bundle looked into.
    private static func browsers(among apps: [NSRunningApplication]) -> [RunningBrowser] {
        apps.compactMap { app in
            guard let id = app.bundleIdentifier, !app.isTerminated, let family = family(of: id, bundle: app.bundleURL) else { return nil }
            return (app.processIdentifier, id, app.localizedName ?? id, family)
        }
    }

    private static var regularApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }

    /// Asks macOS for each open browser that hasn't been asked yet, one question at a time, then reports the names of
    /// those it isn't allowed for (main thread). For Settings, when the setting is turned on or shown.
    static func askOpenBrowsers(_ done: @escaping (_ denied: [String]) -> Void) {
        let apps = regularApps
        DispatchQueue.global(qos: .userInitiated).async {
            var denied = [String]()
            for browser in browsers(among: apps) {
                var answer = consent(browser.id, ask: false)
                if answer == .notAsked { answer = consent(browser.id, ask: true) }
                if answer == .denied { denied.append(browser.name) }
            }
            DispatchQueue.main.async { done(denied) }
        }
    }

    /// An AppleScript string literal.
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Every running browser's background tabs, read side by side in the background; `done` on the main thread. A
    /// browser Riffle isn't allowed to reach yet, or that takes over two seconds, adds none.
    static func fetch(_ done: @escaping ([BrowserTab]) -> Void) {
        let apps = regularApps
        DispatchQueue.global(qos: .userInitiated).async {
            let group = DispatchGroup()
            let lock = NSLock()
            var tabs = [BrowserTab]()
            for (pid, id, _, family) in browsers(among: apps) {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let allowed = consent(id, ask: false)
                    if allowed != .allowed { Log.info("browser tabs: \(id) skipped, Automation is \(allowed.map { "\($0)" } ?? "unknown")") }
                    let found = allowed == .allowed
                        ? run(listScript(bundleID: id, family: family), for: id).map { parse($0, pid: pid, bundleID: id) } ?? [] : []
                    lock.lock()
                    tabs += found
                    lock.unlock()
                    group.leave()
                }
            }
            group.notify(queue: .main) { done(tabs) }
        }
    }

    static func select(_ tab: BrowserTab) {
        let bundle = NSRunningApplication(processIdentifier: tab.ref.pid)?.bundleURL
        DispatchQueue.global(qos: .userInteractive).async {
            guard let family = family(of: tab.bundleID, bundle: bundle) else { return }
            _ = run(selectScript(tab, family: family), for: tab.bundleID)
        }
    }

    /// Runs a script with osascript, giving up after `timeout`. Its output, or nil when it failed or ran out of time. The
    /// output is read as it comes, so a long list of tabs can't fill the pipe and stall the script. A failure is logged
    /// with the browser's bundle identifier and osascript's status only, never a title or an address.
    private static func run(_ script: String, for bundleID: String, timeout: TimeInterval = 2) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        var data = Data()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            data = output.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        let deadline = DispatchTime.now() + timeout
        guard finished.wait(timeout: deadline) == .success else {
            process.terminate()
            Log.warn("browser tabs: \(bundleID) took over \(Int(timeout)) s to answer")
            return nil
        }
        // The script has ended: its output ends with it.
        guard read.wait(timeout: .now() + 0.5) == .success, process.terminationStatus == 0 else {
            Log.warn("browser tabs: \(bundleID) answered with osascript status \(process.terminationStatus)")
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

/// The setting, with the browsers macOS hasn't let Riffle reach. macOS is asked here, while Settings is in front: when it
/// is turned on, and each time it's shown on (a browser opened since gets its question then).
struct BrowserTabsSetting: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var denied: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(BrowserTabText.title, isOn: $prefs.searchBrowserTabs)
            Text(BrowserTabText.caption).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if prefs.searchBrowserTabs, !denied.isEmpty {
                Text(BrowserTabText.notAllowed(ListFormatter.localizedString(byJoining: denied)))
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button(BrowserTabText.openAutomation) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
                .controlSize(.small)
            }
        }
        .onAppear(perform: ask)
        .onChange(of: prefs.searchBrowserTabs) { _, _ in ask() }
    }

    private func ask() {
        guard prefs.searchBrowserTabs else { return denied = [] }
        BrowserTabs.askOpenBrowsers { denied = $0 }
    }
}
