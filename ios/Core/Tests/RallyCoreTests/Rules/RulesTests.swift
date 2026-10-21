import XCTest
@testable import RallyCore

final class IttfRulesTests: XCTestCase {

    // MARK: Pobjeda u igri

    func testGameWonAtElevenWithTwoLead() {
        XCTAssertEqual(IttfRules.gameWinner(near: 11, far: 5), .near)
        XCTAssertEqual(IttfRules.gameWinner(near: 4, far: 11), .far)
    }

    func testGameNotWonAtElevenTen() {
        XCTAssertNil(IttfRules.gameWinner(near: 11, far: 10), "na 11-10 igra traje dalje")
        XCTAssertNil(IttfRules.gameWinner(near: 10, far: 11))
    }

    func testGameWonAfterDeuce() {
        XCTAssertEqual(IttfRules.gameWinner(near: 13, far: 11), .near)
        XCTAssertNil(IttfRules.gameWinner(near: 13, far: 12))
        XCTAssertEqual(IttfRules.gameWinner(near: 12, far: 14), .far)
    }

    func testDeuceDetection() {
        XCTAssertFalse(IttfRules.isDeuce(near: 9, far: 9))
        XCTAssertTrue(IttfRules.isDeuce(near: 10, far: 10))
        XCTAssertTrue(IttfRules.isDeuce(near: 12, far: 11))
    }

    // MARK: Rotacija servisa

    func testServeRotationEveryTwoPoints() {
        var state = ScoreState(initialServer: .near)
        XCTAssertEqual(state.server, .near)
        state = IttfRules.apply(point: .near, to: state)   // 1-0, ukupno 1
        XCTAssertEqual(state.server, .near, "prvi server servira dva poena")
        state = IttfRules.apply(point: .near, to: state)   // 2-0, ukupno 2
        XCTAssertEqual(state.server, .far, "nakon dva poena servis prelazi")
        state = IttfRules.apply(point: .far, to: state)    // 2-1, ukupno 3
        XCTAssertEqual(state.server, .far)
        state = IttfRules.apply(point: .near, to: state)   // 3-1, ukupno 4
        XCTAssertEqual(state.server, .near)
    }

    func testServeRotationEveryPointAtDeuce() {
        // Dovedi na 10-10 pa provjeri da se servis mijenja svaki poen.
        var state = ScoreState(near: 10, far: 10, initialServer: .near)
        state.server = IttfRules.server(forPointIndex: 20, initialServer: .near, nearScore: 10, farScore: 10)
        // Ukupno 20 poena: 20/2 = 10 blokova → parno → početni server.
        XCTAssertEqual(state.server, .near)

        state = IttfRules.apply(point: .near, to: state)   // 11-10
        XCTAssertEqual(state.server, .far, "na deuce se servis mijenja svaki poen")
        state = IttfRules.apply(point: .near, to: state)   // 12-10 → igra gotova
        XCTAssertEqual(state.gamesNear, 1)
    }

    func testServerFunctionMatchesRotationRule() {
        // Prvih 6 poena: near, near, far, far, near, near
        let expected: [Player] = [.near, .near, .far, .far, .near, .near]
        for pointIndex in 0..<6 {
            let server = IttfRules.server(
                forPointIndex: pointIndex,
                initialServer: .near,
                nearScore: pointIndex, farScore: 0
            )
            XCTAssertEqual(server, expected[pointIndex], "poen \(pointIndex)")
        }
    }

    // MARK: Promjena strana

    func testChangeEndsAtFivePoints() {
        var state = ScoreState(initialServer: .near)
        for _ in 0..<4 {
            state = IttfRules.apply(point: .near, to: state)
        }
        XCTAssertFalse(IttfRules.shouldChangeEnds(state: state), "na 4-0 još nema promjene")
        state = IttfRules.apply(point: .near, to: state)   // 5-0
        XCTAssertTrue(IttfRules.shouldChangeEnds(state: state), "na 5 poena se mijenjaju strane")
        state = IttfRules.markEndsChanged(state)
        XCTAssertFalse(IttfRules.shouldChangeEnds(state: state), "ne mijenja se dvaput")
    }

    func testChangeEndsWhenOpponentReachesFiveFirst() {
        var state = ScoreState(initialServer: .near)
        for _ in 0..<3 { state = IttfRules.apply(point: .far, to: state) }
        for _ in 0..<2 { state = IttfRules.apply(point: .near, to: state) }
        // 2-3 → ukupno 5 poena
        XCTAssertEqual(state.pointsInGame, 5)
        XCTAssertTrue(IttfRules.shouldChangeEnds(state: state))
    }

    // MARK: Igre i mečevi

    func testFirstServerAlternatesPerGame() {
        var state = ScoreState(initialServer: .near)
        for _ in 0..<11 { state = IttfRules.apply(point: .near, to: state) }
        XCTAssertEqual(state.gamesNear, 1)
        XCTAssertEqual(state.initialServer, .far, "u novoj igri prvi servira onaj koji je primao")
        XCTAssertEqual(state.server, .far)
        XCTAssertEqual(state.gameIndex, 1)
        XCTAssertEqual(state.near, 0)
        XCTAssertEqual(state.far, 0)
    }

    func testMatchWinnerBestOfFive() {
        var state = ScoreState(initialServer: .near, bestOf: 5)
        XCTAssertEqual(state.gamesToWinMatch, 3)
        for _ in 0..<3 {
            for _ in 0..<11 { state = IttfRules.apply(point: .near, to: state) }
        }
        XCTAssertEqual(state.gamesNear, 3)
        XCTAssertEqual(state.matchWinner, .near)
    }

    func testDecidingGameDetection() {
        var state = ScoreState(initialServer: .near, bestOf: 5)
        state.gamesNear = 2
        state.gamesFar = 2
        XCTAssertTrue(state.isDecidingGame)
        state.gamesFar = 1
        XCTAssertFalse(state.isDecidingGame)
    }

    // MARK: Let

    func testLetAfterNetThenLegalBounce() {
        let events = [
            RallyEvent(kind: .netHit(height: 0.15), time: 0.1, frameIndex: 24, confidence: 0.9),
            RallyEvent(kind: .bounce(side: .far, onTable: true, position: Vector3(x: 0.4, y: 0, z: 0)),
                       time: 0.3, frameIndex: 72, confidence: 0.9)
        ]
        XCTAssertTrue(IttfRules.isLet(events: events))
    }

    func testNotLetWhenBallNeverLandsAfterNet() {
        let events = [
            RallyEvent(kind: .netHit(height: 0.15), time: 0.1, frameIndex: 24, confidence: 0.9),
            RallyEvent(kind: .bounce(side: .near, onTable: false, position: Vector3(x: -1.4, y: 0, z: 0)),
                       time: 0.3, frameIndex: 72, confidence: 0.9)
        ]
        XCTAssertFalse(IttfRules.isLet(events: events))
    }
}

final class PointAttributorTests: XCTestCase {

    private func bounce(_ side: TableSide, at time: Double, onTable: Bool = true, frame: Int? = nil) -> RallyEvent {
        RallyEvent(
            kind: .bounce(side: side, onTable: onTable, position: Vector3(x: side == .near ? -0.5 : 0.5, y: 0, z: 0)),
            time: time,
            frameIndex: frame ?? Int(time * 240),
            confidence: 0.95
        )
    }

    private func stroke(_ side: TableSide, at time: Double) -> RallyEvent {
        RallyEvent(kind: .stroke(side: side), time: time, frameIndex: Int(time * 240), confidence: 0.9)
    }

    private func netHit(at time: Double) -> RallyEvent {
        RallyEvent(kind: .netHit(height: 0.15), time: time, frameIndex: Int(time * 240), confidence: 0.9)
    }

    private func ballLeft(at time: Double) -> RallyEvent {
        RallyEvent(kind: .ballLeftPlay, time: time, frameIndex: Int(time * 240), confidence: 0.9)
    }

    // MARK: Servis

    func testServeWithoutOwnBounceGivesPointToReceiver() {
        let rally = RallyInput(server: .near, events: [
            bounce(.far, at: 0.20)   // preskočena vlastita strana
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .far)
        XCTAssertEqual(decision.reason, .serveNoBounceOwn)
        XCTAssertFalse(decision.isLet)
    }

    func testServeThatFailsToCrossGivesPointToReceiver() {
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10),
            bounce(.near, at: 0.30)   // drugi skok opet na svojoj strani
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .far)
        XCTAssertEqual(decision.reason, .serveNoBounceOwn)
    }

    func testServeIntoNetGivesPointToReceiver() {
        let rally = RallyInput(server: .near, events: [
            netHit(at: 0.12),
            bounce(.near, at: 0.25, onTable: false)
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .far)
        XCTAssertEqual(decision.reason, .faultNetServe)
    }

    func testServeTouchingNetButLandingLegallyIsLet() {
        let rally = RallyInput(server: .near, events: [
            netHit(at: 0.12),
            bounce(.far, at: 0.30)
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertTrue(decision.isLet)
        XCTAssertNil(decision.winner)
        XCTAssertEqual(decision.reason, .letNetServe)
    }

    // MARK: Rally

    func testLegalServeThenDoubleBounceGivesPointToStriker() {
        // near servira: skok na vlastitoj strani, pa na far strani.
        // far ne vraća, loptica skoči još jednom (i treći put) na far strani.
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10),
            bounce(.far, at: 0.30),
            bounce(.far, at: 0.55),
            bounce(.far, at: 0.75)
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .near, "far nije vratio lopticu")
        XCTAssertEqual(decision.reason, .doubleBounce)
    }

    func testBallLandingOffTableGivesPointToOpponent() {
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10),
            bounce(.far, at: 0.30),
            stroke(.far, at: 0.50),
            bounce(.near, at: 0.70, onTable: false)   // far je poslao lopticu izvan stola
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .near)
        XCTAssertEqual(decision.reason, .ballOutNoBounce)
    }

    func testReturnIntoOwnHalfGivesPointToOpponent() {
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10),
            bounce(.far, at: 0.30),
            stroke(.far, at: 0.50),
            bounce(.far, at: 0.70)   // far je vratio lopticu na svoju stranu
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .near)
        XCTAssertEqual(decision.reason, .doubleBounce)
    }

    func testReturnIntoNetGivesPointToOpponent() {
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10),
            bounce(.far, at: 0.30),
            stroke(.far, at: 0.50),
            netHit(at: 0.65),
            bounce(.far, at: 0.80, onTable: false)
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .near)
        XCTAssertEqual(decision.reason, .faultNetReturn)
    }

    func testBallLeavingPlayAfterLegalBounceGivesPointToStriker() {
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10),
            bounce(.far, at: 0.30),
            ballLeft(at: 0.60)
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .near)
        XCTAssertEqual(decision.reason, .noReturnTimeout)
    }

    func testEmptyEventSequenceIsUndetermined() {
        let decision = PointAttributor.decide(rally: RallyInput(server: .near, events: []))
        XCTAssertNil(decision.winner)
        XCTAssertEqual(decision.reason, .undetermined)
        XCTAssertTrue(decision.needsReview)
    }

    func testIncompleteSequenceGoesToHumanReview() {
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10)
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertTrue(decision.needsReview, "nedovršena sekvenca ne smije dati samouvjerenu odluku")
    }

    func testLowConfidenceDecisionRequiresReview() {
        let lowConfidence = RallyEvent(
            kind: .bounce(side: .far, onTable: true, position: Vector3(x: 0.5, y: 0, z: 0)),
            time: 0.20, frameIndex: 48, confidence: 0.4
        )
        let rally = RallyInput(server: .near, events: [lowConfidence])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.winner, .far)
        XCTAssertTrue(decision.needsReview, "pouzdanost 0.4 mora tražiti provjeru")
    }

    func testConfidenceIsMinimumOfInvolvedEvents() {
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10),
            bounce(.far, at: 0.30),
            RallyEvent(
                kind: .bounce(side: .far, onTable: true, position: Vector3(x: 0.5, y: 0, z: 0)),
                time: 0.55, frameIndex: 132, confidence: 0.7
            )
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.confidence, 0.7, accuracy: 1e-9)
    }

    func testEventsAreSortedByTimeBeforeDeciding() {
        let outOfOrder = RallyInput(server: .near, events: [
            bounce(.far, at: 0.30),
            bounce(.near, at: 0.10)
        ])
        XCTAssertEqual(outOfOrder.events.map(\.time), [0.10, 0.30])
        let decision = PointAttributor.decide(rally: outOfOrder)
        XCTAssertEqual(decision.winner, .near)
    }

    func testSummaryIsReadable() {
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10), bounce(.far, at: 0.30),
            bounce(.far, at: 0.55), bounce(.far, at: 0.75)
        ])
        let summary = PointAttributor.decide(rally: rally).summary
        XCTAssertTrue(summary.contains("poen za near"), "dobiveno: \(summary)")
        XCTAssertTrue(summary.contains("dvostruki skok"), "dobiveno: \(summary)")
    }

    func testServeThatNeverCrossesIsUndetermined() {
        // Servis je skočio na vlastitoj strani, ali nema drugog skoka nikamo
        // (npr. loptica je pala s ruba ili je zaklonjena) — ne dosuđujemo.
        let rally = RallyInput(server: .near, events: [
            bounce(.near, at: 0.10)
        ])
        let decision = PointAttributor.decide(rally: rally)
        XCTAssertEqual(decision.reason, .undetermined)
        XCTAssertTrue(decision.needsReview)
    }
}

final class ScoreReconcilerTests: XCTestCase {

    func testParsesCommonScoreboardFormats() {
        XCTAssertEqual(ScoreReconciler.parseScoreboardText("3-2")?.near, 3)
        XCTAssertEqual(ScoreReconciler.parseScoreboardText("3 : 2")?.far, 2)
        XCTAssertEqual(ScoreReconciler.parseScoreboardText("10 9")?.near, 10)
        XCTAssertEqual(ScoreReconciler.parseScoreboardText("03:02")?.far, 2)
        XCTAssertEqual(ScoreReconciler.parseScoreboardText("0-7")?.near, 0)
    }

    func testRejectsUnparsableText() {
        XCTAssertNil(ScoreReconciler.parseScoreboardText(""))
        XCTAssertNil(ScoreReconciler.parseScoreboardText("abc"))
        XCTAssertNil(ScoreReconciler.parseScoreboardText("7"))
    }

    func testAgreementIsConfirmed() {
        var state = ScoreState(initialServer: .near)
        state.near = 3
        state.far = 2
        let result = ScoreReconciler.reconcile(state: state, scoreboardText: "3-2")
        XCTAssertTrue(result.agrees)
        XCTAssertFalse(result.needsReview)
    }

    func testMismatchRequiresReview() {
        var state = ScoreState(initialServer: .near)
        state.near = 3
        state.far = 2
        let result = ScoreReconciler.reconcile(state: state, scoreboardText: "2-3")
        XCTAssertFalse(result.agrees)
        XCTAssertTrue(result.needsReview)
        XCTAssertTrue(result.summary.contains("NESLAGANJE"))
    }

    func testMissingScoreboardDoesNotBlock() {
        let state = ScoreState(initialServer: .near)
        let result = ScoreReconciler.reconcile(state: state, scoreboardText: nil)
        XCTAssertFalse(result.hasObservedScore)
        XCTAssertFalse(result.needsReview, "nepročitan semafor ne smije blokirati scoring")
    }

    func testUnparsableScoreboardDoesNotBlock() {
        let state = ScoreState(initialServer: .near)
        let result = ScoreReconciler.reconcile(state: state, scoreboardText: "IIIII")
        XCTAssertFalse(result.hasObservedScore)
        XCTAssertFalse(result.needsReview)
    }
}
