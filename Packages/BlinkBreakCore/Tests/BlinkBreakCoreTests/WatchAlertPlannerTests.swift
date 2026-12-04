//
//  WatchAlertPlannerTests.swift
//  BlinkBreakCoreTests
//
//  The Watch app's logic: which local alert to book for each snapshot from
//  the phone and each tap on the Watch.
//

import Foundation
import Testing
@testable import BlinkBreakCore

@Suite("WatchAlertPlanner — the Watch mirrors the phone's alarm")
struct WatchAlertPlannerTests {

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let lookAway = BlinkBreakConstants.lookAwayDuration

    private func breakAlert(in seconds: TimeInterval = 1200, id: UUID = UUID()) -> WatchAlert {
        WatchAlert(alarmId: id, kind: .breakDue, firesAt: now.addingTimeInterval(seconds))
    }

    private func lookAwayAlert(in seconds: TimeInterval = 20, id: UUID = UUID()) -> WatchAlert {
        WatchAlert(alarmId: id, kind: .lookAwayDone, firesAt: now.addingTimeInterval(seconds))
    }

    // MARK: - Snapshots from the phone

    @Test("a booked alarm on the phone books the same alert on the Watch")
    func booksAlert() {
        var planner = WatchAlertPlanner()
        let alert = breakAlert()
        #expect(planner.apply(WatchSnapshot(alert: alert), now: now) == [.schedule(alert)])
        #expect(planner.current == alert)
    }

    @Test("the same snapshot twice does nothing the second time")
    func idempotent() {
        var planner = WatchAlertPlanner()
        let snapshot = WatchSnapshot(alert: breakAlert())
        _ = planner.apply(snapshot, now: now)
        #expect(planner.apply(snapshot, now: now).isEmpty)
    }

    @Test("a new alarm replaces the old one")
    func replaces() {
        var planner = WatchAlertPlanner()
        let old = breakAlert()
        let new = breakAlert(in: 2400)
        _ = planner.apply(WatchSnapshot(alert: old), now: now)
        #expect(planner.apply(WatchSnapshot(alert: new), now: now) == [.cancel(alarmId: old.alarmId), .schedule(new)])
    }

    @Test("the session stopping on the phone clears the Watch")
    func stopClears() {
        var planner = WatchAlertPlanner()
        let alert = breakAlert()
        _ = planner.apply(WatchSnapshot(alert: alert), now: now)
        #expect(planner.apply(WatchSnapshot(alert: nil), now: now) == [.cancel(alarmId: alert.alarmId)])
        #expect(planner.current == nil)
    }

    @Test("a phone alarm ringing right now rings on the Watch too")
    func ringingNow() {
        var planner = WatchAlertPlanner()
        let alert = breakAlert(in: -10)
        #expect(planner.apply(WatchSnapshot(alert: alert), now: now) == [.schedule(alert)])
    }

    @Test("an alarm that fired long ago doesn't ring when its snapshot finally arrives")
    func tooLate() {
        var planner = WatchAlertPlanner()
        let alert = breakAlert(in: -(WatchAlertPlanner.lateRingTolerance + 1))
        #expect(planner.apply(WatchSnapshot(alert: alert), now: now).isEmpty)
        #expect(planner.current == nil)
    }

    // MARK: - Taps on the Watch

    @Test("Start break on the Watch tells the phone and books a provisional look-away at once")
    func startBreak() {
        var planner = WatchAlertPlanner()
        let alert = breakAlert(in: 0)
        _ = planner.apply(WatchSnapshot(alert: alert), now: now)

        let actions = planner.userResponded(.confirm, alarmId: alert.alarmId, now: now)

        let provisional = planner.current
        #expect(provisional?.kind == .lookAwayDone)
        #expect(provisional?.firesAt == now.addingTimeInterval(lookAway))
        #expect(actions == [
            .send(WatchCommand(response: .confirm, alarmId: alert.alarmId)),
            .cancel(alarmId: alert.alarmId),
            .schedule(provisional!)
        ])
    }

    @Test("the phone's real look-away replaces the provisional one")
    func realLookAwayReplaces() {
        var planner = WatchAlertPlanner()
        let alert = breakAlert(in: 0)
        _ = planner.apply(WatchSnapshot(alert: alert), now: now)
        _ = planner.userResponded(.confirm, alarmId: alert.alarmId, now: now)
        let provisional = planner.current!
        let real = lookAwayAlert(in: 21)

        #expect(planner.apply(WatchSnapshot(alert: real), now: now) == [.cancel(alarmId: provisional.alarmId), .schedule(real)])
    }

    @Test("a snapshot sent before the phone heard about the tap doesn't ring the answered alarm again")
    func staleSnapshotAfterTap() {
        var planner = WatchAlertPlanner()
        let alert = breakAlert(in: 0)
        let snapshot = WatchSnapshot(alert: alert)
        _ = planner.apply(snapshot, now: now)
        _ = planner.userResponded(.skip, alarmId: alert.alarmId, now: now)

        #expect(planner.apply(snapshot, now: now).isEmpty)
        #expect(planner.current == nil)
    }

    @Test("Skip break on the Watch tells the phone and clears the alert")
    func skip() {
        var planner = WatchAlertPlanner()
        let alert = breakAlert(in: 0)
        _ = planner.apply(WatchSnapshot(alert: alert), now: now)

        #expect(planner.userResponded(.skip, alarmId: alert.alarmId, now: now) == [
            .send(WatchCommand(response: .skip, alarmId: alert.alarmId)),
            .cancel(alarmId: alert.alarmId)
        ])
        #expect(planner.current == nil)
    }

    @Test("End break on the Watch tells the phone and clears the alert")
    func endBreak() {
        var planner = WatchAlertPlanner()
        let alert = lookAwayAlert(in: 0)
        _ = planner.apply(WatchSnapshot(alert: alert), now: now)

        #expect(planner.userResponded(.confirm, alarmId: alert.alarmId, now: now) == [
            .send(WatchCommand(response: .confirm, alarmId: alert.alarmId)),
            .cancel(alarmId: alert.alarmId)
        ])
        #expect(planner.current == nil)
    }

    @Test("a tap on an older alert still on screen is reported but keeps the current alert")
    func tapOnOlderAlert() {
        var planner = WatchAlertPlanner()
        let current = breakAlert()
        _ = planner.apply(WatchSnapshot(alert: current), now: now)
        let older = UUID()

        #expect(planner.userResponded(.skip, alarmId: older, now: now) == [
            .send(WatchCommand(response: .skip, alarmId: older)),
            .cancel(alarmId: older)
        ])
        #expect(planner.current == current)
    }

    @Test("the planner survives being saved and restored between Watch app launches")
    func codable() throws {
        var planner = WatchAlertPlanner()
        let alert = breakAlert(in: 0)
        _ = planner.apply(WatchSnapshot(alert: alert), now: now)
        _ = planner.userResponded(.skip, alarmId: alert.alarmId, now: now)

        var restored = try JSONDecoder().decode(WatchAlertPlanner.self, from: JSONEncoder().encode(planner))

        #expect(restored == planner)
        #expect(restored.apply(WatchSnapshot(alert: alert), now: now).isEmpty, "the answered alarm is still remembered")
    }
}
