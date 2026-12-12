import Cocoa

/// Runs an app shortcut (`AppShortcut`): the app's last window forward, the next of its windows when it's already in
/// front, or the app opened when it isn't running.
enum AppShortcuts {
    static func run(_ shortcut: AppShortcut) {
        let store = WindowStore.shared
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: shortcut.bundleID).first { !$0.isTerminated }
        let pid = running?.processIdentifier
        let windows = pid.map { pid in
            store.windows.values.filter { $0.pid == pid }.sorted { $0.focusStamp > $1.focusStamp }.map(\.wid)
        } ?? []
        let isFront = pid != nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        let step = AppShortcutStep.next(isRunning: running != nil, isFront: isFront, windows: windows, focused: store.currentFocusedWID)
        Log.info("app shortcut → \(shortcut.bundleID): \(step)")
        switch step {
        case .open:
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: shortcut.bundleID) else { return NSSound.beep() }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        case .activate:
            guard let running else { return }
            store.markActivated(pid: running.processIdentifier)
            WindowActions.activate(pid: running.processIdentifier, bundleURL: running.bundleURL)
        case .focus(let wid):
            guard let window = store.windows[wid] else { return }
            store.markFocused(wid)
            let target = WindowActions.FocusTarget(wid: wid, pid: window.pid, element: window.element,
                                                   isMinimized: window.isMinimized, spaceIDs: window.spaceIDs)
            WindowActions.focus(target) { PointerFollow.windowFronted(at: window.frame) }
        }
    }
}
