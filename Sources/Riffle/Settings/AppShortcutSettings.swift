import Carbon
import Cocoa
import SwiftUI

/// The words about app shortcuts, shared by Settings, its search and export.
enum AppShortcutText {
    static var title: String { L.t("Uygulama Kısayolları", "App Shortcuts") }
    static var add: String { L.t("Uygulama Ekle…", "Add App…") }
    static var explanation: String {
        L.t("Bir uygulamanın kısayolu, son penceresini hangi masaüstünde olursa olsun öne getirir; uygulama öndeyken tekrar basınca pencerelerinde sırayla gezer. Uygulama açık değilse açar.",
            "An app's shortcut brings its last window forward from any desktop; pressed again while the app is in front, it goes through its windows in turn. If the app isn't running, it opens it.")
    }
    static var record: String { L.t("Kısayolu kaydet", "Record Shortcut") }
    static var removeShortcut: String { L.t("Uygulama Kısayolunu Sil", "Delete App Shortcut") }
}

/// Settings → Shortcuts → App Shortcuts: one row per app, with its keys.
struct AppShortcutsSection: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var status = ShortcutStatus.shared

    var body: some View {
        Section {
            ForEach($prefs.appShortcuts) { $shortcut in
                AppShortcutRow(shortcut: $shortcut, failure: status.appFailures[shortcut.id]) {
                    prefs.appShortcuts.removeAll { $0.id == shortcut.id }
                }
            }
            Button {
                chooseApps()
            } label: {
                Label(AppShortcutText.add, systemImage: "plus")
            }
            .settingsAnchor(SettingsAnchor.appShortcuts)
        } header: {
            Text(AppShortcutText.title)
        } footer: {
            Text(AppShortcutText.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let known = Set(prefs.appShortcuts.map(\.bundleID))
        let added = panel.urls.compactMap { url -> AppShortcut? in
            guard let id = Bundle(url: url)?.bundleIdentifier, !known.contains(id) else { return nil }
            return AppShortcut(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
        }
        prefs.appShortcuts.append(contentsOf: added)
    }
}

private struct AppShortcutRow: View {
    @Binding var shortcut: AppShortcut
    let failure: OSStatus?
    let remove: () -> Void

    private var name: String {
        AppLookup.url(shortcut.bundleID) != nil ? AppLookup.name(shortcut.bundleID) : (shortcut.name.isEmpty ? shortcut.bundleID : shortcut.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(nsImage: AppLookup.icon(shortcut.bundleID))
                    .resizable()
                    .frame(width: 22, height: 22)
                Text(name)
                Spacer()
                ComboRecorder(shortcut: $shortcut)
                Button(role: .destructive, action: remove) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help(AppShortcutText.removeShortcut)
                .accessibilityLabel(AppShortcutText.removeShortcut)
            }
            if let failure {
                Label(failure == OSStatus(eventHotKeyExistsErr) && isRiffles
                      ? L.t("Bu tuşları bir Riffle kısayolu kullanıyor. Başka tuşlar seç.",
                            "A Riffle shortcut already uses these keys. Pick other keys.")
                      : L.f("Bu kısayolu başka bir uygulama kullanıyor (%1$@).", "Another app already uses this shortcut (%1$@).", failure),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }
        }
        .settingsAnchor(SettingsAnchor.appShortcut(shortcut.id))
    }

    /// Whether one of Riffle's own shortcuts has the keys (it gets them first).
    private var isRiffles: Bool {
        let prefs = Prefs.shared
        let mine = prefs.profiles.filter(\.isEnabled).flatMap { [($0.keyCode, $0.holdModifiers), ($0.keyCode, $0.holdModifiers.union(.shift))] }
            + prefs.appShortcuts.filter { $0.id != shortcut.id && $0.isComplete }.compactMap { other in other.keyCode.map { ($0, other.modifiers) } }
        return mine.contains { $0.0 == shortcut.keyCode && $0.1 == shortcut.modifiers }
    }
}

/// Records a whole combination: one of ⌃ ⌥ ⌘ (⇧ may join them) with a key, pressed together. ⌫ clears it, ⎋ leaves
/// it as it was. Through `KeyRecording`, so Riffle's own shortcuts can't swallow the keys meanwhile.
struct ComboRecorder: View {
    @Binding var shortcut: AppShortcut
    @ObservedObject private var session = KeyRecording.shared
    @State private var id = UUID()

    private var isRecording: Bool { session.recorder == id }

    var body: some View {
        Button {
            isRecording ? session.stop(id) : start()
        } label: {
            Text(isRecording ? L.t("Tuşlara bas…", "Press the keys…") : (shortcut.isComplete ? shortcut.description : AppShortcutText.record))
                .frame(minWidth: 90)
                .font(.system(.body, design: .rounded).weight(.semibold))
        }
        .buttonStyle(.bordered)
        .tint(isRecording ? .accentColor : nil)
        .accessibilityLabel(AppShortcutText.record)
        .accessibilityValue(shortcut.isComplete ? shortcut.description : "")
        .onDisappear { session.stop(id) }
    }

    private func start() {
        let id = self.id
        session.start(id, events: .keyDown) { event in
            let key = Int(event.keyCode)
            let modifiers = CarbonModifiers(eventFlags: event.modifierFlags)
            if key == kVK_Escape && modifiers.isEmpty {
                session.stop(id)
            } else if (key == kVK_Delete || key == kVK_ForwardDelete) && modifiers.isEmpty {
                shortcut.keyCode = nil
                shortcut.modifiers = []
                session.stop(id)
            } else if !modifiers.intersection(.holdable).isEmpty {
                shortcut.keyCode = UInt32(key)
                shortcut.modifiers = modifiers
                session.stop(id)
            } else {
                NSSound.beep()
            }
            return nil
        }
    }
}
