import Cocoa
import XCTest
@testable import Riffle

/// What came of quitting an app or closing a window from the switcher.
final class DepartureTests: XCTestCase {
    private let app = Departures.Subject.app(7)
    private let window = Departures.Subject.window(70)

    func testAskingAgainRightAwayDoesNothing() {
        var departures = Departures()
        XCTAssertTrue(departures.ask(app, at: 100))
        XCTAssertFalse(departures.ask(app, at: 100.2))
        XCTAssertTrue(departures.ask(.app(8), at: 100.2), "another app has nothing to do with it")
        XCTAssertTrue(departures.ask(app, at: 100 + Departures.patience), "its time is up: the user may ask again")
    }

    func testWhatIsStillThereWhenItsTimeIsUpIsMarked() {
        var departures = Departures()
        _ = departures.ask(app, at: 100)
        XCTAssertFalse(departures.hasStayed(app, at: 101))
        XCTAssertTrue(departures.ranOut(app, askedAt: 100, at: 101.5))
        XCTAssertTrue(departures.hasStayed(app, at: 102))
        XCTAssertFalse(departures.hasStayed(app, at: 101.5 + Departures.memory), "not forever")
    }

    func testAnOlderRequestSaysNothingAboutANewerOne() {
        var departures = Departures()
        _ = departures.ask(app, at: 100)
        _ = departures.ask(app, at: 102)
        XCTAssertFalse(departures.ranOut(app, askedAt: 100, at: 102.1))
        XCTAssertFalse(departures.hasStayed(app, at: 102.1))
    }

    func testAskingAgainTakesTheMarkOff() {
        var departures = Departures()
        _ = departures.ask(app, at: 100)
        _ = departures.ranOut(app, askedAt: 100, at: 101.5)
        XCTAssertTrue(departures.ask(app, at: 103))
        XCTAssertFalse(departures.hasStayed(app, at: 103))
    }

    func testGoingThereSettlesIt() {
        var departures = Departures()
        _ = departures.ask(window, at: 100)
        XCTAssertEqual(departures.forget(window), 100)
        XCTAssertFalse(departures.ranOut(window, askedAt: 100, at: 101.5), "the user is looking at it already")
        XCTAssertNil(departures.forget(window))
    }

    /// An app that wants to ask something comes forward by itself, before its time is up: that isn't the user going there.
    func testComingForwardToAskKeepsTheRequest() {
        var departures = Departures()
        _ = departures.ask(app, at: 100)
        departures.appCameForward(7)
        XCTAssertTrue(departures.ranOut(app, askedAt: 100, at: 101.5))
        departures.appCameForward(7)
        XCTAssertFalse(departures.hasStayed(app, at: 102), "marked and then visited")
    }

    func testAnAppWithoutWindowsComesBackToTheListIfItStays() {
        var departures = Departures()
        XCTAssertFalse(departures.isLeavingWithoutWindows(7, at: 100))
        _ = departures.ask(app, at: 100)
        XCTAssertTrue(departures.isLeavingWithoutWindows(7, at: 102))
        XCTAssertFalse(departures.isLeavingWithoutWindows(7, at: 100 + Departures.windowlessPatience))
    }

    func testAFullScreenWindowGetsLonger() {
        var departures = Departures()
        _ = departures.ask(window, patience: Departures.fullscreenPatience, at: 100)
        XCTAssertFalse(departures.ask(window, at: 102))
    }

    /// Word with its Grant File Access dialog open ignores being asked to quit.
    func testQuittingGivesUpOnADialogThatWasAlreadyOpen() {
        let dialog = HoldingDialog(wid: 9, isModal: true, canCancel: true, showsProgress: false)
        XCTAssertTrue(dialog.shouldCancel(openBefore: [8, 9]))
        XCTAssertFalse(dialog.shouldCancel(openBefore: [8]), "it came up after the request: the app is asking the user something")
        XCTAssertFalse(HoldingDialog(wid: 9, isModal: true, canCancel: true, showsProgress: true).shouldCancel(openBefore: [9]), "an export is running")
        XCTAssertFalse(HoldingDialog(wid: 9, isModal: true, canCancel: false, showsProgress: false).shouldCancel(openBefore: [9]))
        XCTAssertFalse(HoldingDialog(wid: 9, isModal: false, canCancel: true, showsProgress: false).shouldCancel(openBefore: [9]))
    }

    func testARequestStopsWaitingWhenTheUserGoesThereOrAsksAgain() {
        var departures = Departures()
        _ = departures.ask(app, at: 100)
        XCTAssertTrue(departures.isWaiting(app, askedAt: 100))
        _ = departures.ask(app, at: 100 + Departures.patience)
        XCTAssertFalse(departures.isWaiting(app, askedAt: 100))
        departures.forget(app)
        XCTAssertFalse(departures.isWaiting(app, askedAt: 100 + Departures.patience))
    }

    // MARK: - Closing

    private func close(_ kept: CloseAnswer, found: CloseAnswer? = nil, cancels: Bool = false) -> (CloseAnswer, String) {
        var steps = ""
        let answer = CloseSequence.run(kept: { steps += "k"; return kept }, found: { steps += "f"; return found },
                                       cancel: { steps += "c"; return cancels })
        return (answer, steps)
    }

    func testAWindowThatClosesIsAskedOnce() {
        XCTAssertTrue(close(.pressed) == (.pressed, "k"))
    }

    func testAnOldElementIsLookedUpAgain() {
        XCTAssertTrue(close(.failed(.invalidUIElement), found: .pressed) == (.pressed, "kf"))
        XCTAssertTrue(close(.noButton, found: .pressed) == (.pressed, "kf"))
        XCTAssertTrue(close(.failed(.invalidUIElement)) == (.failed(.invalidUIElement), "kf"))
    }

    func testOnlyADialogWithoutACloseButtonIsCancelled() {
        XCTAssertTrue(close(.noButton, found: .noButton, cancels: true) == (.pressed, "kfc"))
        XCTAssertTrue(close(.noButton, found: .noButton) == (.noButton, "kfc"))
        XCTAssertTrue(close(.failed(.cannotComplete), found: .failed(.cannotComplete), cancels: true) == (.failed(.cannotComplete), "kf"),
                      "a busy window may well have a close button")
    }

    /// The press arrived even when no answer came in time; a second one could answer the app's "save changes?".
    func testAPressWithoutAnAnswerIsNotRepeated() {
        XCTAssertEqual(CloseAnswer.pressing(.cannotComplete), .pressed)
        XCTAssertEqual(CloseAnswer.pressing(.success), .pressed)
        XCTAssertEqual(CloseAnswer.pressing(.invalidUIElement), .failed(.invalidUIElement))
        XCTAssertEqual(CloseAnswer.reading(.cannotComplete), .failed(.cannotComplete))
        XCTAssertEqual(CloseAnswer.reading(.noValue), .noButton)
        XCTAssertNil(CloseAnswer.reading(.success))
    }

    // MARK: - Keys and cards

    func testHoldingAKeyOnlyRepeatsMoves() {
        XCTAssertTrue(PanelCommand.move(.left).repeats)
        for action in [SwitcherAction.close, .quit, .minimize, .fullscreen, .hide] {
            XCTAssertFalse(PanelCommand.perform(action).repeats)
        }
        XCTAssertFalse(PanelCommand.search.repeats)
    }

    private func item(stillOpen: Bool) -> SwitcherItem {
        SwitcherItem(kind: .window(1), pid: 1, appName: "Notes", title: "List", icon: NSImage(), isMinimized: true, isHidden: false,
                     isFullscreen: false, otherSpaceIndex: nil, frame: .zero, bundleID: nil, isStillOpen: stillOpen)
    }

    func testTheCardSaysSoEvenWithoutStatusSymbols() {
        let before = (Prefs.persists, Prefs.shared.showBadges)
        Prefs.persists = false
        defer { Prefs.shared.showBadges = before.1; Prefs.persists = before.0 }
        Prefs.shared.showBadges = false
        XCTAssertNil(TileView.statusText(for: item(stillOpen: false), size: 13))
        XCTAssertTrue(TileView.statusText(for: item(stillOpen: true), size: 13)?.string.contains(TitleFormat.stillOpenWord) == true)
        XCTAssertTrue(TitleFormat.spokenDescription(of: item(stillOpen: true)).contains(TitleFormat.stillOpenHint))
    }
}
