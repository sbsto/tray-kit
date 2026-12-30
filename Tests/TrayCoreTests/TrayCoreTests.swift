import Foundation
import XCTest
@testable import TrayCore

final class TrayMachineTests: XCTestCase {
    func testOpeningKeepsTheGenerationAndClosingMovesIt() {
        var m = TrayMachine()
        m.presented(true)
        XCTAssertEqual(m.generation, 0, "a new id as it rises would throw away the rise")
        m.presented(false)
        XCTAssertEqual(m.generation, 1)
        m.presented(true)
        XCTAssertEqual(m.generation, 1)
    }

    func testRepeatedBindingValuesChangeNothing() {
        var m = TrayMachine()
        m.presented(false)
        XCTAssertEqual(m.generation, 0)
        m.presented(true)
        m.presented(true)
        XCTAssertEqual(m.generation, 0)
    }

    func testRapidCloseAndReopenLeavesTheOldShowingStale() {
        var m = TrayMachine()
        m.presented(true)
        let first = m.generation
        m.presented(false)
        m.presented(true)
        XCTAssertFalse(m.owns(first))
        // A late save from the first showing can't lock the second.
        m.setBusy(UUID(), true, generation: first)
        XCTAssertFalse(m.locked)
        // Nor drag, resize, expand or confirm in it.
        m.dragChanged(80, generation: first)
        XCTAssertEqual(m.offset, 0)
        XCTAssertNil(m.dragEnded(400, predicted: 900, generation: first))
        XCTAssertEqual(m.fitting(300, generation: first, reduceMotion: false), .none)
        XCTAssertFalse(m.expanding(true, generation: first))
        XCTAssertFalse(m.present(nested: UUID(), generation: first))
    }

    func testTenRapidTogglesEndClean() {
        var m = TrayMachine()
        for i in 0..<10 {
            m.presented(i % 2 == 0)
            m.setBusy(UUID(), true, generation: m.generation)
            m.dragChanged(50, generation: m.generation)
        }
        XCTAssertFalse(m.isPresented)
        XCTAssertEqual(m.generation, 5)
        m.presented(true)
        XCTAssertTrue(m.isPresented)
        XCTAssertFalse(m.locked)
        XCTAssertEqual(m.offset, 0)
        XCTAssertNil(m.nested)
        XCTAssertFalse(m.expanded)
    }

    func testBusyRefusesHandCloseUntilCleared() {
        var m = TrayMachine()
        m.presented(true)
        let key = UUID()
        m.setBusy(key, true, generation: m.generation)
        XCTAssertEqual(m.handClose, .refuse)
        m.setBusy(key, false, generation: m.generation)
        XCTAssertEqual(m.handClose, .close)
    }

    func testClearingBusyLandsEvenFromAStaleShowing() {
        var m = TrayMachine()
        m.presented(true)
        let key = UUID()
        let gen = m.generation
        m.setBusy(key, true, generation: gen)
        m.replaced()
        m.setBusy(key, false, generation: gen)
        XCTAssertFalse(m.locked)
    }

    func testClosingDropsEveryHolder() {
        var m = TrayMachine()
        m.presented(true)
        m.setBusy(UUID(), true, generation: m.generation)
        m.presented(false)
        m.presented(true)
        XCTAssertFalse(m.locked)
    }

    func testBusyCantLandOnAClosedTray() {
        var m = TrayMachine()
        m.setBusy(UUID(), true, generation: m.generation)
        XCTAssertFalse(m.locked)
    }

    func testDragFollowsDownAndResistsUp() {
        var m = TrayMachine()
        m.presented(true)
        m.dragChanged(90, generation: m.generation)
        XCTAssertEqual(m.offset, 90)
        m.dragChanged(-60, generation: m.generation)
        XCTAssertEqual(m.offset, -10)
    }

    func testShortSlowDragSettlesBack() {
        var m = TrayMachine()
        m.presented(true)
        m.dragChanged(60, generation: m.generation)
        XCTAssertEqual(m.dragEnded(60, predicted: 120, generation: m.generation), .settle)
        XCTAssertEqual(m.offset, 0)
    }

    func testLongDragOrFlickCloses() {
        var m = TrayMachine()
        m.presented(true)
        XCTAssertEqual(m.dragEnded(111, predicted: 111, generation: m.generation), .close)
        XCTAssertEqual(m.dragEnded(20, predicted: 261, generation: m.generation), .close)
        XCTAssertEqual(m.dragEnded(110, predicted: 260, generation: m.generation), .settle)
    }

    func testBusyTrayNeverMovesOrClosesByDrag() {
        var m = TrayMachine()
        m.presented(true)
        m.setBusy(UUID(), true, generation: m.generation)
        m.dragChanged(200, generation: m.generation)
        XCTAssertEqual(m.offset, 0)
        XCTAssertEqual(m.dragEnded(400, predicted: 900, generation: m.generation), .settle)
    }

    func testConfirmationTakesTheCloseAndTheDrag() {
        var m = TrayMachine()
        m.presented(true)
        let id = UUID()
        XCTAssertTrue(m.present(nested: id, generation: m.generation))
        XCTAssertEqual(m.handClose, .nested)
        m.dragChanged(200, generation: m.generation)
        XCTAssertEqual(m.offset, 0)
        XCTAssertEqual(m.dragEnded(400, predicted: 900, generation: m.generation), .settle)
        XCTAssertEqual(m.closeNested(), id)
        XCTAssertNil(m.closeNested())
        XCTAssertEqual(m.handClose, .close)
    }

    func testWithdrawOnlyTakesBackItsOwnConfirmation() {
        var m = TrayMachine()
        m.presented(true)
        let mine = UUID()
        _ = m.present(nested: mine, generation: m.generation)
        XCTAssertFalse(m.withdraw(UUID()))
        XCTAssertEqual(m.nested, mine)
        XCTAssertTrue(m.withdraw(mine))
        XCTAssertNil(m.nested)
    }

    func testFirstHeightLandsAtOnceThenSprings() {
        var m = TrayMachine()
        m.presented(true)
        XCTAssertEqual(m.fitting(nil, generation: m.generation, reduceMotion: false), .none)
        XCTAssertEqual(m.fitting(420, generation: m.generation, reduceMotion: false), .instant)
        m.fit(420)
        XCTAssertEqual(m.fitting(420, generation: m.generation, reduceMotion: false), .none)
        XCTAssertEqual(m.fitting(300, generation: m.generation, reduceMotion: false), .spring)
        XCTAssertEqual(m.fitting(300, generation: m.generation, reduceMotion: true), .instant)
    }

    func testHeightSurvivesClosingSoReopeningStartsThatTall() {
        var m = TrayMachine()
        m.presented(true)
        m.fit(420)
        m.presented(false)
        m.presented(true)
        XCTAssertEqual(m.fitted, 420)
        XCTAssertEqual(m.fitting(300, generation: m.generation, reduceMotion: false), .spring)
    }

    func testAllTheRoomUntilMeasuredDoesNotSettle() {
        var m = TrayMachine()
        m.presented(true)
        m.fit(nil)
        XCTAssertFalse(m.settled)
        XCTAssertEqual(m.fitting(380, generation: m.generation, reduceMotion: false), .instant)
    }

    func testFullScreenResetsOnEveryShowing() {
        var m = TrayMachine()
        m.presented(true)
        XCTAssertTrue(m.expanding(true, generation: m.generation))
        m.expand(true)
        XCTAssertFalse(m.expanding(true, generation: m.generation))
        m.presented(false)
        XCTAssertFalse(m.expanded)
    }

    func testReplacementIsOnlyAnotherItemWhileUp() {
        XCTAssertTrue(TrayMachine.isReplacement(old: "a", new: "b", presented: true))
        XCTAssertFalse(TrayMachine.isReplacement(old: nil, new: "b", presented: true))
        XCTAssertFalse(TrayMachine.isReplacement(old: "a", new: nil, presented: true))
        XCTAssertFalse(TrayMachine.isReplacement(old: "a", new: "b", presented: false))
        XCTAssertFalse(TrayMachine.isReplacement(old: "a", new: "a", presented: true))
    }

    func testReplacingStartsFreshInPlace() {
        var m = TrayMachine()
        m.presented(true)
        let gen = m.generation
        m.setBusy(UUID(), true, generation: gen)
        _ = m.present(nested: UUID(), generation: gen)
        m.replaced()
        XCTAssertTrue(m.isPresented)
        XCTAssertFalse(m.owns(gen))
        XCTAssertFalse(m.locked)
        XCTAssertNil(m.nested)
    }

    func testDragVerdicts() {
        XCTAssertTrue(TrayDrag.isVertical(dx: 3, dy: 20))
        XCTAssertFalse(TrayDrag.isVertical(dx: 20, dy: 20))
        XCTAssertFalse(TrayDrag.isVertical(dx: -30, dy: 10))
    }
}

final class TrayPageHeightTests: XCTestCase {
    func testOnlyThePageOnTopSizesTheTray() {
        var h = TrayPageHeight()
        XCTAssertTrue(h.measured(400, under: false))
        XCTAssertFalse(h.measured(400, under: false))
        // Under a full-screen step its safe area changes what it measures.
        XCTAssertFalse(h.measured(760, under: true))
        XCTAssertEqual(h.height, 400)
        XCTAssertEqual(h.latest, 760)
    }

    func testMeasuredAgainOnTopWinsOverWhatItSawUnder() {
        var h = TrayPageHeight()
        h.measured(400, under: false)
        h.measured(760, under: true)
        XCTAssertTrue(h.measured(410, under: false))
        XCTAssertFalse(h.settledOnTop())
        XCTAssertEqual(h.height, 410)
    }

    func testBackOnTopAndUnmeasuredTakesWhatItSawUnder() {
        var h = TrayPageHeight()
        h.measured(400, under: false)
        // Its list loaded while it was under.
        h.measured(520, under: true)
        XCTAssertTrue(h.settledOnTop())
        XCTAssertEqual(h.height, 520)
        XCTAssertFalse(h.settledOnTop())
    }

    func testWantedIsThePageAndTheHeader() {
        XCTAssertEqual(TrayPageHeight.wanted(page: 400, header: 62), 462)
        XCTAssertNil(TrayPageHeight.wanted(page: nil, header: 62))
    }
}

final class TrayStepStackTests: XCTestCase {
    func testPopTakesEverythingOverItNewestFirst() {
        var s = TrayStepStack<Int>()
        s.push(1)
        s.push(2)
        s.push(3)
        XCTAssertEqual(s.pop(2), [3, 2])
        XCTAssertEqual(s.steps, [1])
        XCTAssertEqual(s.pop(2), [])
    }

    func testBackIsTheTopOnly() {
        var s = TrayStepStack<Int>()
        XCTAssertEqual(s.back(), [])
        s.push(1)
        s.push(2)
        XCTAssertEqual(s.back(), [2])
        XCTAssertEqual(s.top, 1)
    }

    func testPushingAStepAgainMovesItToTheTop() {
        var s = TrayStepStack<Int>()
        s.push(1)
        s.push(2)
        s.push(1)
        XCTAssertEqual(s.steps, [2, 1])
    }

    func testUnderIsEveryPageBelowTheTop() {
        var s = TrayStepStack<Int>()
        XCTAssertFalse(s.isUnder(depth: 0))
        s.push(7)
        XCTAssertTrue(s.isUnder(depth: 0))
        XCTAssertFalse(s.isUnder(depth: 1))
    }
}

final class TrayItemMemoryTests: XCTestCase {
    func testAClosingTrayKeepsShowingItsItem() {
        var m = TrayItemMemory<String>()
        XCTAssertNil(m.shown(nil))
        XCTAssertEqual(m.shown("spaces"), "spaces")
        XCTAssertEqual(m.shown(nil), "spaces")
        XCTAssertEqual(m.shown("new space"), "new space")
        XCTAssertEqual(m.shown(nil), "new space")
    }
}
