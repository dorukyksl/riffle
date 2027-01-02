import Carbon
import AppKit
import XCTest
@testable import Riffle

final class FuzzySearchTests: XCTestCase {
    private func item(_ app: String, _ title: String, wid: CGWindowID) -> SwitcherItem {
        SwitcherItem(kind: .window(wid), pid: 1, appName: app, title: title, icon: NSImage(), isMinimized: false, isHidden: false,
                     isFullscreen: false, otherSpaceIndex: nil, frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), bundleID: nil)
    }

    func testTurkishFolding() {
        XCTAssertEqual(String(FuzzySearch.fold("İSTANBUL Görüntü Şeker Ilık")), "istanbul goruntu seker ilik")
    }

    func testDiacriticInsensitiveMatch() {
        let items = [item("Notlar", "Görüntü ayarları", wid: 1), item("Safari", "GitHub", wid: 2)]
        let result = FuzzySearch.rank(items, query: "goruntu")
        XCTAssertEqual(result.map(\.wid), [1])
        XCTAssertEqual(result.first?.titleMatches, Array(0..<7))
    }

    func testAppNameBeatsScatteredTitleMatch() {
        let items = [item("Xcode", "Some Advanced Feature Ideas", wid: 1), item("Safari", "Start Page", wid: 2)]
        XCTAssertEqual(FuzzySearch.rank(items, query: "saf").first?.wid, 2)
    }

    func testEveryTokenMustMatch() {
        let items = [item("Google Chrome", "GitHub — riffle/releases", wid: 1), item("Google Chrome", "YouTube", wid: 2)]
        XCTAssertEqual(FuzzySearch.rank(items, query: "chrome git").map(\.wid), [1])
        XCTAssertTrue(FuzzySearch.rank(items, query: "chrome zzz").isEmpty)
    }

    func testEmptyQueryKeepsOrder() {
        let items = [item("A", "1", wid: 1), item("B", "2", wid: 2)]
        XCTAssertEqual(FuzzySearch.rank(items, query: "  ").map(\.wid), [1, 2])
    }

    func testWordStartBeatsMidWord() {
        let items = [item("Mesajlar", "", wid: 1), item("Terminal", "robin — swift build", wid: 2)]
        XCTAssertEqual(FuzzySearch.rank(items, query: "s").first?.wid, 2)
    }

    func testWordStartsPreferred() {
        let items = [item("Terminal", "robin — zsh", wid: 1), item("Mail", "Inbox — robinsmith", wid: 2)]
        // "rz" = "robin — zsh": two word starts.
        XCTAssertEqual(FuzzySearch.rank(items, query: "rz").first?.wid, 1)
    }
}

final class TileLayoutTests: XCTestCase {
    func testWrapsIntoRowsThatFit() {
        let rows = TileLayout.wrap([100, 100, 100, 100], maxWidth: 320)
        XCTAssertEqual(rows, [0..<3, 3..<4])
    }

    func testOldGridSettingBecomesTheDeck() throws {
        let decoded = try JSONDecoder().decode([SwitcherStyle].self, from: Data(#"["thumbnails","stage","nonsense"]"#.utf8))
        XCTAssertEqual(decoded, [.deck, .stage, .deck])
    }

    func testDeckShrinksToFitHeight() {
        let available = CGSize(width: 1300, height: 700)
        let few = TileLayout.compute(aspects: Array(repeating: 1.6, count: 4), style: .deck, size: .medium, available: available)
        let many = TileLayout.compute(aspects: Array(repeating: 1.6, count: 40), style: .deck, size: .medium, available: available)
        XCTAssertLessThan(many.thumbnailHeight, few.thumbnailHeight)
        XCTAssertEqual(many.frames.count, 40)
        for frame in many.frames { XCTAssertLessThanOrEqual(frame.maxX, 1300.5) }
        XCTAssertLessThanOrEqual(many.viewportHeight, 700.5)
    }

    func testDeckCellsAreLarge() {
        // A 14" MacBook screen: 16:10 thumbnails at least 170 pt tall, four on one row.
        let layout = TileLayout.compute(aspects: Array(repeating: 1.6, count: 4), style: .deck, size: .medium,
                                        available: CGSize(width: 1330, height: 700))
        XCTAssertGreaterThanOrEqual(layout.thumbnailHeight, 170)
        XCTAssertEqual(layout.rows.count, 1)
        XCTAssertEqual(Set(layout.frames.map(\.height)).count, 1)
    }

    func testUpToFourWindowsSitSideBySide() {
        // Wide windows that would wrap at full size shrink to stay on one row.
        let layout = TileLayout.compute(aspects: [2.0, 2.0, 1.8, 2.2], style: .deck, size: .large, available: CGSize(width: 1300, height: 760))
        XCTAssertEqual(layout.rows, [0..<4])
        XCTAssertLessThanOrEqual(layout.contentSize.width, 1300.5)
        XCTAssertEqual(Set(layout.frames.map(\.minY)), [0])
        // A fifth window brings back the rows.
        let five = TileLayout.compute(aspects: [2.0, 2.0, 1.8, 2.2, 1.6], style: .deck, size: .large, available: CGSize(width: 1300, height: 760))
        XCTAssertGreaterThan(five.rows.count, 1)
    }

    func testDeckRowsAreBalanced() {
        // 8 windows that need two rows: 4 + 4, not 7 + 1, both centered.
        let layout = TileLayout.compute(aspects: Array(repeating: 1.6, count: 8), style: .deck, size: .large,
                                        available: CGSize(width: 1400, height: 900))
        XCTAssertEqual(layout.rows.count, 2)
        XCTAssertEqual(layout.rows[0].count, layout.rows[1].count)
    }

    func testDeckKeepsNarrowWindowsReadable() {
        let layout = TileLayout.compute(aspects: [0.5, 2.2, 1.5], style: .deck, size: .medium, available: CGSize(width: 1400, height: 900))
        // The portrait window's cell is wider than its thumbnail would need, so its title fits; the widest window
        // takes at most a third of the row.
        XCTAssertGreaterThan(layout.frames[0].width, layout.thumbnailHeight * 0.5 + 2 * TileLayout.cellInset)
        XCTAssertLessThanOrEqual(layout.frames[1].width, (1400 - 2 * TileLayout.deckSpacing) / 3 + 1)
    }

    func testBalancedRowsPreferFullerTopRows() {
        let rows = TileLayout.balancedRows(Array(repeating: 100, count: 7), maxWidth: 450, spacing: 10)
        XCTAssertEqual(rows, [0..<4, 4..<7])
    }

    func testArrowNavigationAcrossRows() {
        let layout = TileLayout.compute(aspects: Array(repeating: 1.6, count: 7), style: .deck, size: .medium,
                                        available: CGSize(width: 800, height: 900))
        XCTAssertGreaterThan(layout.rows.count, 1)
        let first = layout.rows[0].lowerBound
        let below = layout.target(from: first, .down)
        XCTAssertTrue(layout.rows[1].contains(below))
        XCTAssertEqual(layout.target(from: below, .up), first)
        XCTAssertEqual(layout.target(from: 0, .left), 6)
        XCTAssertEqual(layout.target(from: 6, .right), 0)
    }

    func testAutomaticSizeGrowsForFewWindowsAndFitsMany() {
        let screen = CGSize(width: 1330, height: 760)
        let few = TileLayout.compute(aspects: Array(repeating: 1.6, count: 3), style: .deck, size: .auto, available: screen)
        let medium = TileLayout.compute(aspects: Array(repeating: 1.6, count: 3), style: .deck, size: .medium, available: screen)
        XCTAssertGreaterThan(few.thumbnailHeight, medium.thumbnailHeight)
        // Twelve windows: smaller cells, but every one of them on screen.
        let twelve = TileLayout.compute(aspects: Array(repeating: 1.6, count: 12), style: .deck, size: .auto, available: screen)
        XCTAssertLessThan(twelve.thumbnailHeight, few.thumbnailHeight)
        XCTAssertFalse(twelve.needsScrolling)
        for frame in twelve.frames {
            XCTAssertLessThanOrEqual(frame.maxX, screen.width + 0.5)
            XCTAssertLessThanOrEqual(frame.maxY, screen.height + 0.5)
        }
        // The header follows the cells down.
        XCTAssertLessThanOrEqual(twelve.iconSize, few.iconSize)
    }

    func testTitlesStyleIsCompactAndScrollsByWholeRows() {
        let layout = TileLayout.compute(aspects: Array(repeating: 1.6, count: 40), style: .titles, size: .auto,
                                        available: CGSize(width: 500, height: 700))
        XCTAssertEqual(Set(layout.frames.map(\.minX)), [0])
        XCTAssertEqual(Set(layout.frames.map(\.width)), [500])
        XCTAssertLessThan(layout.frames[0].height, 44)
        XCTAssertTrue(layout.needsScrolling)
        XCTAssertLessThanOrEqual(layout.viewportHeight, 700)
        // Whole rows: the viewport ends at a row's bottom.
        XCTAssertTrue(layout.frames.contains { abs($0.maxY - layout.viewportHeight) < 0.5 })
        XCTAssertEqual(layout.target(from: 0, .up), 39)
    }

    func testOldSizesStillDecode() throws {
        let decoded = try JSONDecoder().decode([SwitcherSize].self, from: Data(#"["small","medium","large","auto"]"#.utf8))
        XCTAssertEqual(decoded, [.small, .medium, .large, .auto])
    }

    func testTheListGrowsWithItsWidthSettingAndStaysOnScreen() {
        for screen in [CGFloat(1024), 1280, 1512, 1920, 2560, 3440, 5120] {
            let limit = (screen * 0.9 - 2 * SwitcherUI.padding).rounded()
            var last: CGFloat = 0
            for width in [ListWidth.regular, .wide, .extraWide] {
                let columns = TileLayout.listColumns(width, screen: screen, limit: limit)
                let total = columns.rows + TileLayout.listGap + columns.preview
                XCTAssertLessThanOrEqual(total, limit, "\(width) on \(screen)")
                XCTAssertGreaterThan(columns.preview, 300, "\(width) on \(screen)")
                XCTAssertGreaterThanOrEqual(total, last, "\(width) on \(screen)")
                last = total
            }
        }
        // The standard list is as it was before there was a setting.
        let usual = TileLayout.listColumns(.regular, screen: 1512, limit: 1320)
        XCTAssertEqual(usual.rows, 454)
        XCTAssertEqual(usual.preview, 544)
        // On an ultrawide display the widest list makes use of the room.
        let wide = TileLayout.listColumns(.extraWide, screen: 3440, limit: 3050)
        XCTAssertGreaterThan(wide.rows + wide.preview, 2000)
    }

    func testListStyleIsOneColumn() {
        let layout = TileLayout.compute(aspects: Array(repeating: 1, count: 5), style: .list, size: .medium, available: CGSize(width: 1400, height: 800))
        XCTAssertEqual(Set(layout.frames.map(\.minX)).count, 1)
        XCTAssertEqual(layout.target(from: 2, .down), 3)
        XCTAssertEqual(layout.target(from: 0, .up), 4)
    }
}

final class ShortcutProfileTests: XCTestCase {
    private func profile(_ id: Int, _ key: UInt32 = KeyCodes.tab) -> ShortcutProfile {
        ShortcutProfile(id: id, isEnabled: true, holdModifiers: .option, keyCode: key, scope: .allWindows,
                        showMinimized: true, showHidden: true, showWindowlessApps: false, startInSearch: false)
    }

    func testSanitizedKeepsIdsUniqueAndCountsInRange() {
        let fixed = Prefs.sanitized([profile(2), profile(2), profile(5), profile(2)])
        XCTAssertEqual(Set(fixed.map(\.id)).count, 4)
        XCTAssertEqual(Prefs.sanitized((0..<12).map { profile($0) }).count, ShortcutProfile.maximum)
        XCTAssertEqual(Prefs.sanitized([]).count, 1)
    }

    func testAddedShortcutStartsOffWithAFreeKey() {
        let existing = [profile(0, KeyCodes.tab), profile(1, KeyCodes.keyAboveTab)]
        let added = ShortcutProfile.added(id: 2, besides: existing)
        XCTAssertFalse(added.isEnabled)
        XCTAssertEqual(added.keyCode, KeyCodes.space)
        XCTAssertEqual(added.id, 2)
    }
}

final class KeyCodeTests: XCTestCase {
    func testModifierSymbolsOrder() {
        XCTAssertEqual(CarbonModifiers([.command, .option, .control, .shift]).symbols, "⌃⌥⇧⌘")
    }

    func testNamedKeys() {
        XCTAssertEqual(KeyCodes.name(for: KeyCodes.tab), "⇥")
        XCTAssertEqual(KeyCodes.name(for: KeyCodes.space), L.t("Boşluk", "Space"))
    }
}

final class WindowEligibilityTests: XCTestCase {
    private let element = AXUIElementCreateApplication(getpid())

    private func snapshot(role: String? = kAXWindowRole, subrole: String?, title: String = "Doc", main: Bool = false, fullscreen: Bool = false,
                          modal: Bool = false) -> AXWindowSnapshot {
        AXWindowSnapshot(element: element, wid: 42, role: role, subrole: subrole, title: title, isMinimized: false,
                         isFullscreen: fullscreen, isMain: main, frame: CGRect(x: 0, y: 0, width: 800, height: 600), saysModal: modal)
    }

    private func description(layer: Int = 0, size: CGSize = CGSize(width: 800, height: 600)) -> CGWindowDescription {
        CGWindowDescription(wid: 42, pid: 1, layer: layer, bounds: CGRect(origin: .zero, size: size), alpha: 1, isOnScreen: true, name: nil)
    }

    func testStandardWindowAdmitted() {
        XCTAssertTrue(WindowEligibility.admit(snapshot(subrole: kAXStandardWindowSubrole), description()))
    }

    func testPalettesAndSystemDialogsRejected() {
        XCTAssertFalse(WindowEligibility.admit(snapshot(subrole: "AXFloatingWindow"), description()))
        XCTAssertFalse(WindowEligibility.admit(snapshot(subrole: "AXSystemDialog"), description()))
    }

    func testDialogsNeedATitle() {
        XCTAssertTrue(WindowEligibility.admit(snapshot(subrole: kAXDialogSubrole, title: "Save"), description(), displays: []) { _ in false })
        XCTAssertFalse(WindowEligibility.admit(snapshot(subrole: kAXDialogSubrole, title: ""), description(), displays: []) { _ in false })
    }

    /// Only above the other windows while its app is in front: it must not come and go with that.
    func testADialogThatHoldsUpItsAppIsKnownAtEveryLevel() {
        let open = snapshot(subrole: kAXDialogSubrole, title: "Open", modal: true)
        XCTAssertTrue(WindowEligibility.admit(open, description(layer: 8), displays: []) { _ in false })
        XCTAssertTrue(WindowEligibility.admit(open, description(), displays: []) { _ in false })
        XCTAssertFalse(WindowEligibility.admit(snapshot(subrole: kAXDialogSubrole, title: "Inspector"), description(layer: 8), displays: []) { _ in false })
        XCTAssertFalse(WindowEligibility.admit(open, description(layer: 1000), displays: []) { _ in false }, "an overlay, not a dialog of macOS")
        XCTAssertFalse(WindowEligibility.admit(snapshot(subrole: "AXUnknown", title: "Popup", modal: true), description(layer: 8), displays: []) { _ in false })
    }

    func testAboveNormalLevelOnlyMainOrFullscreen() {
        XCTAssertFalse(WindowEligibility.admit(snapshot(subrole: kAXStandardWindowSubrole), description(layer: 3)))
        XCTAssertTrue(WindowEligibility.admit(snapshot(subrole: kAXStandardWindowSubrole, main: true), description(layer: 3)))
        XCTAssertTrue(WindowEligibility.admit(snapshot(subrole: kAXStandardWindowSubrole, fullscreen: true), description(layer: 3)))
    }

    func testCustomRootsNeedTitleAndSize() {
        func admit(_ snapshot: AXWindowSnapshot, _ size: CGWindowDescription) -> Bool {
            WindowEligibility.admit(snapshot, size, displays: []) { _ in false }
        }
        XCTAssertTrue(admit(snapshot(subrole: nil, title: "Game"), description()))
        XCTAssertFalse(admit(snapshot(subrole: nil, title: ""), description()))
        XCTAssertFalse(admit(snapshot(subrole: nil, title: "Tiny"), description(size: CGSize(width: 40, height: 20))))
        XCTAssertFalse(admit(snapshot(role: "AXGroup", subrole: nil, title: "Group"), description()))
    }

    /// Chrome's find bar as macOS 27.3 reports it: a titled window of no known kind, attached to the browser window.
    func testPartsOfAnotherWindowAreNotWindows() {
        let screen = [CGRect(x: 0, y: 0, width: 1512, height: 982)]
        let bar = snapshot(subrole: "AXUnknown", title: "Find in page")
        let size = description(size: CGSize(width: 403, height: 84))
        XCTAssertFalse(WindowEligibility.admit(bar, size, displays: screen) { _ in true })
        XCTAssertTrue(WindowEligibility.admit(bar, size, displays: screen) { _ in false })
        // Windows that say what they are stay, attached or not.
        for window in [snapshot(subrole: kAXStandardWindowSubrole), snapshot(subrole: kAXDialogSubrole, title: "Save"),
                       snapshot(subrole: nil, title: "Game", main: true)] {
            XCTAssertTrue(WindowEligibility.admit(window, description(), displays: screen) { _ in true })
        }
    }

    func testUnknownToWindowServerRejected() {
        XCTAssertFalse(WindowEligibility.admit(snapshot(subrole: kAXStandardWindowSubrole), nil))
    }
}

final class LocalizationTests: XCTestCase {
    func testSystemLanguagesMapToTheTwentyOne() {
        XCTAssertEqual(AppLanguage.allCases.count, 21)
        XCTAssertEqual(AppLanguage.matching("de-DE"), .de)
        XCTAssertEqual(AppLanguage.matching("pt-PT"), .ptBR)
        XCTAssertEqual(AppLanguage.matching("zh-Hans-CN"), .zhCN)
        XCTAssertEqual(AppLanguage.matching("zh-Hant-TW"), .zhTW)
        XCTAssertEqual(AppLanguage.matching("zh-Hant-HK"), .zhHK)
        XCTAssertEqual(AppLanguage.matching("zh-HK"), .zhHK)
        XCTAssertEqual(AppLanguage.matching("iw-IL"), .he)
        XCTAssertEqual(AppLanguage.matching("tr_TR"), .tr)
        XCTAssertNil(AppLanguage.matching("fi-FI"))
        // Settings saved before there were 21 still load.
        XCTAssertEqual(try JSONDecoder().decode([AppLanguage].self, from: Data(#"["tr","en","pt-BR","zh-TW"]"#.utf8)),
                       [.tr, .en, .ptBR, .zhTW])
    }

    func testEveryTableHasEveryStringWithItsPlaceholders() {
        let english = Set(Translations.table(for: .de).keys)
        XCTAssertGreaterThan(english.count, 100)
        let placeholder = try! NSRegularExpression(pattern: "%(\\d+\\$)?@")
        func placeholders(_ text: String) -> [String] {
            placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }.sorted()
        }
        for language in AppLanguage.allCases where language != .tr && language != .en {
            let table = Translations.table(for: language)
            XCTAssertEqual(Set(table.keys), english, "\(language.rawValue) has different strings")
            for (key, value) in table {
                XCTAssertFalse(value.trimmingCharacters(in: .whitespaces).isEmpty, "\(language.rawValue): empty \(key)")
                XCTAssertEqual(placeholders(value), placeholders(key), "\(language.rawValue): \(key) -> \(value)")
            }
        }
    }

    func testFormatsFillInEveryLanguage() {
        for language in AppLanguage.allCases {
            let template = L.text("%1$@ / %2$@ pencere", "%1$@ of %2$@ windows", in: language)
            let filled = String(format: template, arguments: ["2" as NSString, "12" as NSString])
            XCTAssertTrue(filled.contains("2") && filled.contains("12"), "\(language.rawValue): \(filled)")
            XCTAssertFalse(filled.contains("%"), "\(language.rawValue): \(filled)")
        }
    }
}

final class NotchedScreenTests: XCTestCase {
    /// Notched Mac displays in points, at their default and their most- and least-dense scaled resolutions, with the
    /// camera housing's height in points at that scale.
    private let screens: [(name: String, size: CGSize, notch: CGFloat)] = [
        ("13-inch Air, larger text", CGSize(width: 1147, height: 745), 25),
        ("13-inch Air", CGSize(width: 1470, height: 956), 32),
        ("13-inch Air, more space", CGSize(width: 1710, height: 1112), 37),
        ("14-inch Pro", CGSize(width: 1512, height: 982), 32),
        ("14-inch Pro, more space", CGSize(width: 1800, height: 1169), 38),
        ("15-inch Air", CGSize(width: 1710, height: 1112), 32),
        ("16-inch Pro", CGSize(width: 1728, height: 1117), 32),
        ("16-inch Pro, more space", CGSize(width: 2056, height: 1329), 38),
    ]

    func testThePanelStaysUnderTheNotch() {
        for screen in screens {
            let frame = CGRect(origin: .zero, size: screen.size)
            // With the menu bar showing it already sits under the notch; a full-screen app hides it.
            let withMenuBar = CGRect(x: 0, y: 0, width: frame.width, height: frame.height - screen.notch - 1)
            for visible in [withMenuBar, frame] {
                let usable = SwitcherUI.usableFrame(visible: visible, frame: frame, topInset: screen.notch)
                XCTAssertLessThanOrEqual(usable.maxY, frame.maxY - screen.notch, screen.name)
                for searching in [false, true] {
                    let limits = SwitcherUI.contentLimits(in: usable, searching: searching)
                    // The tallest panel the content allows, centered: its top edge still clears the notch.
                    let panelHeight = limits.height + 2 * SwitcherUI.padding + (searching ? 46 + SwitcherUI.sectionGap : 0)
                    let top = usable.midY + panelHeight / 2
                    XCTAssertLessThan(top, frame.maxY - screen.notch, "\(screen.name), searching: \(searching)")
                }
            }
        }
    }

    func testEveryStyleFitsEveryNotchedScreen() {
        for screen in screens {
            let usable = SwitcherUI.usableFrame(visible: CGRect(origin: .zero, size: screen.size),
                                                frame: CGRect(origin: .zero, size: screen.size), topInset: screen.notch)
            let limits = SwitcherUI.contentLimits(in: usable, searching: false)
            let deckRoom = CGSize(width: limits.width - 2 * TileLayout.deckInset, height: limits.height - 2 * TileLayout.deckInset)
            for count in [1, 2, 3, 4, 5, 8, 12, 20, 40] {
                let aspects: [CGFloat] = (0..<count).map { [1.6, 1.33, 0.78, 2.1][$0 % 4] }
                for size in SwitcherSize.allCases {
                    let deck = TileLayout.compute(aspects: aspects, style: .deck, size: size, available: deckRoom)
                    XCTAssertLessThanOrEqual(deck.contentSize.width, deckRoom.width + 0.5, "\(screen.name) deck \(count) \(size)")
                    XCTAssertLessThanOrEqual(deck.viewportHeight, deckRoom.height + 0.5, "\(screen.name) deck \(count) \(size)")
                    let icons = TileLayout.compute(aspects: aspects, style: .appIcons, size: size, available: limits)
                    XCTAssertLessThanOrEqual(icons.contentSize.width, limits.width + 0.5, "\(screen.name) icons \(count)")
                    XCTAssertLessThanOrEqual(icons.viewportHeight, limits.height + 0.5, "\(screen.name) icons \(count)")
                    let titles = TileLayout.compute(aspects: aspects, style: .titles, size: size,
                                                    available: CGSize(width: min(720, limits.width), height: limits.height))
                    XCTAssertLessThanOrEqual(titles.viewportHeight, limits.height + 0.5, "\(screen.name) titles \(count)")
                }
            }
        }
    }
}

/// "Only when the window is on another display": the pointer stays put for a window on its own display.
final class PointerAcrossDisplaysTests: XCTestCase {
    private let displays = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 0, width: 2560, height: 1440)]

    func testAlwaysMovesWithoutTheOption() {
        XCTAssertTrue(PointerFollow.moves(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 700, y: 500), displays: displays, onlyAcross: false))
    }

    func testStaysOnTheSameDisplay() {
        XCTAssertFalse(PointerFollow.moves(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 700, y: 500), displays: displays, onlyAcross: true))
    }

    func testMovesToAnotherDisplay() {
        XCTAssertTrue(PointerFollow.moves(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 2000, y: 600), displays: displays, onlyAcross: true))
    }

    func testAPointerOffEveryDisplayMoves() {
        XCTAssertTrue(PointerFollow.moves(from: CGPoint(x: -50, y: -50), to: CGPoint(x: 700, y: 500), displays: displays, onlyAcross: true))
    }
}

/// Extra small and extra large sit outside small and large in every style, and never upset the order between them.
final class ExtraSizeTests: XCTestCase {
    private let order: [SwitcherSize] = [.extraSmall, .small, .medium, .large, .extraLarge]
    private let available = CGSize(width: 2400, height: 1400)

    private func strictlyGrowing(_ values: [CGFloat], _ what: String) {
        for (smaller, bigger) in zip(values, values.dropFirst()) { XCTAssertLessThan(smaller, bigger, what) }
    }

    func testEveryStyleGrowsWithTheSize() {
        strictlyGrowing(order.map { TileLayout.compute(aspects: [1.6, 1.6], style: .deck, size: $0, available: available).frames[0].height }, "deck cell")
        strictlyGrowing(order.map { TileLayout.stripItemSize($0).width }, "stage strip")
        strictlyGrowing(order.map { TileLayout.compute(aspects: [1, 1], style: .appIcons, size: $0, available: available).iconSize }, "icons")
        strictlyGrowing(order.map { TileLayout.compute(aspects: [1, 1], style: .titles, size: $0, available: available).frames[0].height }, "titles")
        strictlyGrowing(order.map { TileLayout.compute(aspects: [1, 1], style: .list, size: $0, available: available).frames[0].height }, "list")
        strictlyGrowing(order.map(SwitcherUI.stageWidthFactor), "stage width")
        strictlyGrowing(order.map(SwitcherUI.stageHeightFactor), "stage height")
    }

    func testTheNewSizesAreStoredAfterTheOldOnes() throws {
        XCTAssertEqual(String(data: try JSONEncoder().encode(SwitcherSize.extraLarge), encoding: .utf8), "\"extraLarge\"")
        XCTAssertEqual(try JSONDecoder().decode(SwitcherSize.self, from: Data("\"extraSmall\"".utf8)), .extraSmall)
    }
}

/// `riffle://` links: what each asks for, and that anything else is turned away.
final class URLCommandTests: XCTestCase {
    private func command(_ text: String) -> URLCommand? { URL(string: text).flatMap(URLCommand.init) }

    func testCommands() {
        XCTAssertEqual(command("riffle://show"), .show(shortcut: nil))
        XCTAssertEqual(command("riffle://show?shortcut=2"), .show(shortcut: 2))
        XCTAssertEqual(command("riffle://search"), .search(shortcut: nil))
        XCTAssertEqual(command("riffle://search?shortcut=3"), .search(shortcut: 3))
        XCTAssertEqual(command("riffle://settings"), .settings)
        XCTAssertEqual(command("riffle://pause"), .pause)
        XCTAssertEqual(command("riffle://resume"), .resume)
        XCTAssertEqual(command("riffle://toggle-pause"), .togglePause)
    }

    func testCaseAndFormDontMatter() {
        XCTAssertEqual(command("RIFFLE://Show"), .show(shortcut: nil))
        XCTAssertEqual(command("riffle:show"), .show(shortcut: nil))
        XCTAssertEqual(command("riffle://show/"), .show(shortcut: nil))
    }

    func testAShortcutNumberMustBeOneOrMore() {
        XCTAssertEqual(command("riffle://show?shortcut=0"), .show(shortcut: nil))
        XCTAssertEqual(command("riffle://show?shortcut=x"), .show(shortcut: nil))
    }

    func testOtherLinksAreTurnedAway() {
        XCTAssertNil(command("riffle://quit"))
        XCTAssertNil(command("riffle://"))
        XCTAssertNil(command("https://appriffle.com/show"))
    }
}

/// An app shortcut: open, bring back the last window, then go round the app's windows while it's in front.
final class AppShortcutTests: XCTestCase {
    func testNotRunningOpensIt() {
        XCTAssertEqual(AppShortcutStep.next(isRunning: false, isFront: false, windows: [], focused: nil), .open)
    }

    func testRunningWithoutWindowsBringsTheAppForward() {
        XCTAssertEqual(AppShortcutStep.next(isRunning: true, isFront: false, windows: [], focused: nil), .activate)
        XCTAssertEqual(AppShortcutStep.next(isRunning: true, isFront: true, windows: [], focused: nil), .activate)
    }

    func testFromAnotherAppItBringsBackTheLastWindow() {
        XCTAssertEqual(AppShortcutStep.next(isRunning: true, isFront: false, windows: [30, 10, 20], focused: 99), .focus(30))
    }

    func testInFrontItGoesRoundEveryWindowInTheOrderTheyOpened() {
        // Opened as 10, 20, 30; 20 is in front: then 30, then 10, then 20 again.
        XCTAssertEqual(AppShortcutStep.next(isRunning: true, isFront: true, windows: [20, 10, 30], focused: 20), .focus(30))
        XCTAssertEqual(AppShortcutStep.next(isRunning: true, isFront: true, windows: [30, 20, 10], focused: 30), .focus(10))
        XCTAssertEqual(AppShortcutStep.next(isRunning: true, isFront: true, windows: [10, 30, 20], focused: 10), .focus(20))
    }

    func testInFrontWithOneWindowItStaysThere() {
        XCTAssertEqual(AppShortcutStep.next(isRunning: true, isFront: true, windows: [10], focused: 10), .focus(10))
    }

    func testInFrontWithNoKnownFocusItTakesThePreviousWindow() {
        XCTAssertEqual(AppShortcutStep.next(isRunning: true, isFront: true, windows: [20, 10], focused: nil), .focus(10))
    }

    func testOnlyACombinationWithCtrlOptionOrCommandCounts() {
        XCTAssertFalse(AppShortcut(bundleID: "a", modifiers: [.shift], keyCode: 1).isComplete)
        XCTAssertFalse(AppShortcut(bundleID: "a", modifiers: [.option]).isComplete)
        XCTAssertTrue(AppShortcut(bundleID: "a", modifiers: [.option, .shift], keyCode: 1).isComplete)
    }

    func testADamagedEntryCostsOnlyItself() throws {
        let data = Data(#"[{"bundleID":"com.a","modifiers":2048,"keyCode":1},"broken",{"bundleID":"com.b","keyCode":"x"}]"#.utf8)
        let list = try XCTUnwrap(AppShortcut.decodeList(from: data))
        XCTAssertEqual(list.map(\.bundleID), ["com.a", "com.b"])
        XCTAssertEqual(list[0].keyCode, 1)
        XCTAssertNil(list[1].keyCode)
    }
}

/// Hold ⌥, Tab to an app, then the key above Tab: that app's windows, not the active app's.
final class DrillIntoAppTests: XCTestCase {
    private let all = ShortcutProfile(id: 0, isEnabled: true, holdModifiers: .option, keyCode: KeyCodes.tab)
    private var sameApp: ShortcutProfile {
        var profile = ShortcutProfile(id: 1, isEnabled: true, holdModifiers: .option, keyCode: 50)
        profile.apps = .activeApp
        return profile
    }

    func testTheActiveAppsShortcutOpensOnTheSelectedApp() {
        XCTAssertEqual(SwitcherController.drilledApp(from: all, selected: 42, pressed: sameApp), 42)
    }

    func testWithoutAnOpenSwitcherItsTheActiveApp() {
        XCTAssertNil(SwitcherController.drilledApp(from: nil, selected: nil, pressed: sameApp))
    }

    func testOtherShortcutsAndTheSameOneDontDrill() {
        XCTAssertNil(SwitcherController.drilledApp(from: sameApp, selected: 42, pressed: sameApp))
        XCTAssertNil(SwitcherController.drilledApp(from: sameApp, selected: 42, pressed: all))
    }
}

/// The trackpad swipe: far enough sideways with the right number of fingers opens, each further stretch steps,
/// lifting switches; anything else is someone else's gesture.
final class SwipeTrackerTests: XCTestCase {
    private func run(_ frames: [[CGFloat]], fingers: Int = 3) -> [SwipeTracker.Signal] {
        var tracker = SwipeTracker(fingers: fingers)
        return frames.flatMap { tracker.update($0) }
    }

    private func three(_ x: CGFloat) -> [CGFloat] { [x - 0.1, x, x + 0.1] }

    func testASwipeRightOpensStepsAndSwitchesOnLift() {
        let signals = run([three(0.30), three(0.34), three(0.39), three(0.46), three(0.52), []])
        // Opens past 0.38, then a step at 0.45 and another at 0.51.
        XCTAssertEqual(signals, [.began(1), .step(1), .step(1), .ended])
    }

    func testASwipeLeftGoesBackwards() {
        XCTAssertEqual(run([three(0.7), three(0.6), three(0.5), []]), [.began(-1), .step(-1), .ended])
    }

    func testALongSwipeStepsMoreThanOnceInOneEvent() {
        XCTAssertEqual(run([three(0.2), three(0.3), three(0.5)]), [.began(1), .step(1), .step(1), .step(1)])
    }

    func testTooShortOpensNothingAndLiftingSaysNothing() {
        XCTAssertEqual(run([three(0.5), three(0.53), []]), [])
    }

    func testOtherFingerCountsAreIgnored() {
        XCTAssertEqual(run([[0.2, 0.3], [0.4, 0.5], [0.6, 0.7], []]), [])
        XCTAssertEqual(run([three(0.2), three(0.4)], fingers: 4), [])
    }

    func testAFifthFingerTurnsItIntoAnotherGesture() {
        XCTAssertEqual(run([three(0.2), three(0.3), [0.1, 0.2, 0.3, 0.4], three(0.6)]), [.began(1), .cancelled])
    }

    func testLiftingOneFingerFirstStillEndsTheSwipe() {
        XCTAssertEqual(run([three(0.2), three(0.3), [0.3, 0.4], []]), [.began(1), .ended])
    }
}

/// Browser tabs in search: what a browser's answer becomes, that nothing would start a browser, and that tabs join the
/// results only once something is typed.
final class BrowserTabTests: XCTestCase {
    private let fs = String(UnicodeScalar(31)), rs = String(UnicodeScalar(30))

    func testABrowsersAnswerBecomesTabs() {
        let output = "4172" + fs + "2" + fs + "Riffle on GitHub" + fs + "https://github.com/dorukyksl/riffle" + rs
            + "4172" + fs + "5" + fs + "" + fs + "https://appriffle.com/" + rs + "\n"
        let tabs = BrowserTabs.parse(output, pid: 77, bundleID: "com.google.Chrome")
        XCTAssertEqual(tabs.count, 2)
        XCTAssertEqual(tabs[0].ref, BrowserTab.Ref(pid: 77, window: 4172, index: 2))
        XCTAssertEqual(tabs[0].title, "Riffle on GitHub")
        XCTAssertEqual(tabs[0].host, "github.com")
        // No title: its address stands in.
        XCTAssertEqual(tabs[1].title, "https://appriffle.com/")
    }

    func testBrokenRowsAreSkipped() {
        // No window id, a window id that isn't a number, a tab index that isn't one, too few fields.
        let output = "" + fs + "1" + fs + "a" + fs + "b" + rs + "w1" + fs + "1" + fs + "a" + fs + "b" + rs
            + "12" + fs + "x" + fs + "a" + fs + "b" + rs + "12" + fs + "3" + rs + rs
        XCTAssertEqual(BrowserTabs.parse(output, pid: 1, bundleID: "com.apple.Safari"), [])
        XCTAssertEqual(BrowserTabs.parse("", pid: 1, bundleID: "com.apple.Safari"), [])
    }

    /// Swift 6.3's optimizer (Xcode 26, what CI builds with) crashes on SwitcherUI when SwitcherItem.Kind holds anything
    /// that needs reference counting, such as a String: a tab's reference must stay plain numbers.
    func testARowsKindStaysAPlainValue() {
        XCTAssertTrue(_isPOD(SwitcherItem.Kind.self))
        XCTAssertTrue(_isPOD(BrowserTab.Ref.self))
    }

    func testScriptsNeverStartABrowser() {
        for (id, family) in BrowserTabs.browsers {
            XCTAssertTrue(BrowserTabs.listScript(bundleID: id, family: family).hasPrefix("if application id \"\(id)\" is running then"))
            let tab = BrowserTab(ref: .init(pid: 1, window: 9, index: 3), bundleID: id, title: "t", url: "u")
            XCTAssertTrue(BrowserTabs.selectScript(tab, family: family).hasPrefix("if application id \"\(id)\" is running then"))
        }
    }

    func testOtherChromiumBrowsersAreRecognisedByTheirScripting() throws {
        let chromium = """
        <class name="tab" code="CrTb"><property name="URL" code="URL " type="text"/></class>
        <property name="active tab index" code="acTI" type="integer"/>
        """
        XCTAssertTrue(BrowserTabs.speaksChromium(chromium))
        XCTAssertFalse(BrowserTabs.speaksChromium(#"<class name="tab" code="bTab"/><property name="current tab" code="cTab"/>"#))
        // A bundle of a browser Riffle has never heard of, and one without any scripting.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("riffle-browser-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func bundle(_ name: String, definition: String?) throws -> URL {
            let app = folder.appendingPathComponent(name + ".app"), resources = app.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            let info: NSDictionary = definition == nil ? [:] : ["OSAScriptingDefinition": "scripting.sdef"]
            try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
            try definition?.write(to: resources.appendingPathComponent("scripting.sdef"), atomically: true, encoding: .utf8)
            return app
        }
        XCTAssertEqual(BrowserTabs.family(of: "org.example.new-browser", bundle: try bundle("New", definition: chromium)), .chromium)
        XCTAssertNil(BrowserTabs.family(of: "org.example.editor", bundle: try bundle("Editor", definition: nil)))
        XCTAssertEqual(BrowserTabs.family(of: "com.apple.Safari", bundle: nil), .safari)
        // An identifier that could end the script's text and go on with a command of its own.
        XCTAssertNil(BrowserTabs.family(of: "org.example\" & do shell script \"x", bundle: try bundle("Bad", definition: chromium)))
        XCTAssertFalse(BrowserTabs.isSafeInScript("a\"b"))
        XCTAssertFalse(BrowserTabs.isSafeInScript(""))
    }

    /// The browsers on this Mac still describe themselves the way the detection expects.
    func testInstalledChromiumBrowsersAreRecognised() throws {
        let installed = BrowserTabs.browsers.filter { $0.value == .chromium }.keys
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        try XCTSkipIf(installed.isEmpty, "no Chromium browser here")
        for app in installed {
            XCTAssertEqual(BrowserTabs.scriptingDefinition(of: app).map(BrowserTabs.speaksChromium), true, app.lastPathComponent)
        }
    }

    func testTheWindowIsNamedTheWayEachBrowserKeepsIt() {
        let safari = BrowserTab(ref: .init(pid: 1, window: 9, index: 3), bundleID: "com.apple.Safari", title: "t", url: "u")
        XCTAssertTrue(BrowserTabs.selectScript(safari, family: .safari).contains("first window whose id is 9)"))
        XCTAssertTrue(BrowserTabs.selectScript(safari, family: .safari).contains("set current tab of"))
        // Chromium compares its window ids as text.
        let chrome = BrowserTab(ref: .init(pid: 1, window: 12, index: 3), bundleID: "com.google.Chrome", title: "t", url: "u")
        XCTAssertTrue(BrowserTabs.selectScript(chrome, family: .chromium).contains("first window whose id is \"12\")"))
        XCTAssertEqual(BrowserTabs.quoted("a\"b\\c"), "\"a\\\"b\\\\c\"")
        XCTAssertTrue(BrowserTabs.selectScript(chrome, family: .chromium).contains("set active tab index of"))
    }

    private func tab(_ title: String, _ url: String, browser: String = "com.google.Chrome", index: Int = 2) -> SwitcherItem {
        SwitcherItem.tab(BrowserTab(ref: .init(pid: 99_901, window: 7, index: index), bundleID: browser, title: title, url: url))
    }

    func testATabIsFoundByItsAddressNotItsBrowsersName() {
        let github = tab("Pull requests", "https://github.com/dorukyksl/riffle")
        let docs = tab("Swift documentation", "https://developer.apple.com/swift", index: 3)
        XCTAssertEqual(FuzzySearch.rank([github, docs], query: "github").map(\.id), [github.id])
        let found = FuzzySearch.rank([github], query: "github")[0]
        XCTAssertEqual(found.hostMatches, Array(0..<6))
        XCTAssertEqual(found.appNameMatches, [])
        // The browser's name matches none of its tabs ("chrome" would otherwise list every one).
        XCTAssertEqual(FuzzySearch.rank([github, docs], query: github.appName).map(\.id), [])
    }

    func testATabGoesByItsTitleWithItsBrowserAndHostUnder() {
        let found = FuzzySearch.rank([tab("Pull requests", "https://github.com/x")], query: "git")[0]
        for content in TitleContent.allCases {
            XCTAssertEqual(TitleFormat.title(of: found, showing: content).text, "Pull requests")
        }
        let lead = found.appName + " · "
        XCTAssertEqual(TitleFormat.listDetail(of: found)?.text, lead + "github.com")
        XCTAssertEqual(TitleFormat.listDetail(of: found)?.matches, [0, 1, 2].map { $0 + lead.count })
        XCTAssertEqual(TitleFormat.stageDetail(of: found, showing: .appName)?.text, lead + "github.com")
        XCTAssertTrue(TitleFormat.spokenDescription(of: found).contains(TitleFormat.tabWord))
    }

    func testTabsJoinSearchOnlyOnceSomethingIsTyped() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let session = SwitcherSession(profile: ShortcutProfile.defaults[0], hold: .option, items: [], screen: screen, searching: true, sticky: true)
        let tab = SwitcherItem.tab(BrowserTab(ref: .init(pid: 1, window: 9, index: 3), bundleID: "com.apple.Safari", title: "Docs", url: "https://x.org"))
        session.tabs = [tab]
        XCTAssertTrue(session.searchPool(for: "").isEmpty)
        XCTAssertTrue(session.searchPool(for: "  ").isEmpty)
        XCTAssertEqual(session.searchPool(for: "do").map(\.id), [tab.id])
        session.query = "do"
        XCTAssertEqual(session.searchTotal, 1)
        XCTAssertEqual(tab.browserTab?.ref, BrowserTab.Ref(pid: 1, window: 9, index: 3))
        XCTAssertTrue(tab.isTab)
        XCTAssertNil(tab.wid)
        XCTAssertFalse(tab.isWindowless)
    }
}

/// "Only the preview": when the panel stands aside, and what the chip that replaces it says.
final class PreviewOnlyTests: XCTestCase {
    func testOnlyWhileHeldWithThePreviewOnAndNeverInSearch() {
        XCTAssertTrue(PreviewOnly.isOn(previewOnly: true, preview: true, searching: false, held: true))
        XCTAssertFalse(PreviewOnly.isOn(previewOnly: true, preview: true, searching: true, held: true))
        // Nobody holding it (menu bar, riffle://show, a shortcut that stays open): the panel, or nothing could be clicked.
        XCTAssertFalse(PreviewOnly.isOn(previewOnly: true, preview: true, searching: false, held: false))
        // The setting is a refinement of the in-place preview: without it, the panel shows.
        XCTAssertFalse(PreviewOnly.isOn(previewOnly: true, preview: false, searching: false, held: true))
        XCTAssertFalse(PreviewOnly.isOn(previewOnly: false, preview: true, searching: false, held: true))
    }

    private func item(_ kind: SwitcherItem.Kind, title: String, minimized: Bool = false, space: Int? = nil) -> SwitcherItem {
        SwitcherItem(kind: kind, pid: 42, appName: "Mail", title: title, icon: NSImage(), isMinimized: minimized, isHidden: false,
                     isFullscreen: false, otherSpaceIndex: space, frame: .zero, bundleID: "com.apple.mail")
    }

    func testTheChipSaysWhatIsSelectedAndWhere() {
        let inbox = item(.window(7), title: "Inbox", minimized: true, space: 2)
        XCTAssertEqual(PreviewOnly.title(of: inbox), "Inbox")
        let detail = PreviewOnly.detail(of: inbox, position: 2, count: 8)
        XCTAssertTrue(detail.hasPrefix("Mail · "))
        XCTAssertTrue(detail.hasSuffix(" · \u{2066}3 / 8\u{2069}"))
        XCTAssertEqual(detail.components(separatedBy: " · ").count, 4)
        // An app without windows has no picture in place: the chip is all there is, so it says so.
        let app = item(.app(42), title: "")
        XCTAssertEqual(PreviewOnly.title(of: app), "Mail")
        XCTAssertEqual(PreviewOnly.detail(of: app, position: 0, count: 1).components(separatedBy: " · ").count, 3)
    }
}
