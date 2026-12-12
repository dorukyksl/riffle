import Cocoa

/// "Only the preview" (Settings → Appearance): instead of the panel, the selected window shows in place (PreviewOverlay)
/// and this small label near the bottom of the screen says what it is and where in the list, so cycling is never blind,
/// even for what has no picture in place (an app without windows, a minimized window without Screen Recording).
/// What Settings says about it.
enum PreviewOnlyText {
    static var title: String { L.t("Paneli gösterme, yalnızca önizle", "Only the preview, no panel") }
    static var caption: String {
        L.t("Gezinirken yalnızca seçili pencere yerinde görünür, adı ekranın altında yazar. Arama yine paneli açar.",
            "While you cycle, only the selected window shows, in place, with its name at the bottom of the screen. Search still opens the panel.")
    }
}

enum PreviewOnly {
    /// Whether a session shows the chip and the in-place preview instead of the panel: only while its keys or fingers
    /// are held. Search, and a switcher nobody holds (menu bar, link, stays open once let go), always get the panel.
    static func isOn(previewOnly: Bool, preview: Bool, searching: Bool, held: Bool) -> Bool {
        previewOnly && preview && !searching && held
    }

    /// The chip's second line: the app, what state the window is in, and the place in the list ("Mail · Minimized · 3 / 8").
    static func detail(of item: SwitcherItem, position: Int, count: Int) -> String {
        var parts = [item.appName]
        if item.isWindowless { parts.append(L.t("Açık pencere yok", "No open windows")) }
        if item.isMinimized { parts.append(L.t("Küçültülmüş", "Minimized")) }
        if item.isHidden { parts.append(L.t("Gizli", "Hidden")) }
        if item.isFullscreen { parts.append(L.t("Tam ekran", "Full screen")) }
        if let space = item.otherSpaceIndex { parts.append(L.f("%1$@. masaüstünde", "On desktop %1$@", space)) }
        // Isolated left to right, or Arabic and Hebrew would read "3 / 8" as "8 / 3".
        parts.append("\u{2066}\(position + 1) / \(count)\u{2069}")
        return parts.joined(separator: " · ")
    }

    /// The chip's main line: the window's title, or the app's name when it has none.
    static func title(of item: SwitcherItem) -> String { item.title.isEmpty ? item.appName : item.title }
}

final class SelectionChip {
    let panel: NSPanel
    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let stack: NSStackView

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        // Above the in-place preview, which sits just under the panel's level.
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false

        let material = NSVisualEffectView()
        material.material = .hudWindow
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 16
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true

        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 36), icon.heightAnchor.constraint(equalToConstant: 36)])
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.font = .systemFont(ofSize: 11.5)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        for label in [titleLabel, detailLabel] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let lines = NSStackView(views: [titleLabel, detailLabel])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 2
        stack = NSStackView(views: [icon, lines])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: material.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: material.trailingAnchor),
            stack.topAnchor.constraint(equalTo: material.topAnchor),
            stack.bottomAnchor.constraint(equalTo: material.bottomAnchor),
        ])
        panel.contentView = material
    }

    var isVisible: Bool { panel.isVisible }

    /// `offscreen`: under the desktop picture (where the WindowServer still draws it), for the language audit's picture.
    func show(_ item: SwitcherItem, position: Int, count: Int, on screen: NSScreen, offscreen: Bool = false) {
        let rightToLeft = Prefs.shared.language.isRightToLeft
        stack.userInterfaceLayoutDirection = rightToLeft ? .rightToLeft : .leftToRight
        for label in [titleLabel, detailLabel] { label.alignment = rightToLeft ? .right : .left }
        panel.appearance = NSAppearance(named: .vibrantDark)
        icon.image = item.icon
        titleLabel.stringValue = PreviewOnly.title(of: item)
        detailLabel.stringValue = PreviewOnly.detail(of: item, position: position, count: count)
        panel.setAccessibilityLabel(TitleFormat.spokenDescription(of: item))

        let area = screen.visibleFrame
        let fitting = stack.fittingSize
        let width = min(max(fitting.width, 220), min(560, area.width - 40))
        let height = max(fitting.height, 56)
        let frame = NSRect(x: (area.midX - width / 2).rounded(), y: area.minY + 56, width: width, height: height)
        panel.setFrame(frame, display: true)
        if offscreen {
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            panel.alphaValue = 1
            panel.orderBack(nil)
            return
        }
        panel.level = .popUpMenu
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            if SwitcherUI.animatesFades {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
            } else {
                panel.alphaValue = 1
            }
        }
    }

    func hide() {
        panel.orderOut(nil)
    }
}
