//
//  AlarmEventDifferTests.swift
//  BlinkBreakCoreTests
//
//  Which events each snapshot of the system alarm list produces. The app's
//  AlarmKitScheduler feeds `AlarmManager.alarmUpdates` through this differ, so
//  these tests stand in for "did the controller hear about the alarm".
//

import Foundation
import Testing
@testable import BlinkBreakCore

@Suite("AlarmEventDiffer — alarm list snapshots to events")
struct AlarmEventDifferTests {

    let a = UUID()
    let b = UUID()

    private func scheduled(_ id: UUID) -> ScheduledAlarm { ScheduledAlarm(alarmId: id) }
    private func ringing(_ id: UUID) -> ScheduledAlarm { ScheduledAlarm(alarmId: id, isAlerting: true) }

    @Test("the first snapshot is a baseline: scheduled alarms produce nothing")
    func baselineQuiet() {
        var differ = AlarmEventDiffer()
        #expect(differ.events(for: [scheduled(a), scheduled(b)]).isEmpty)
    }

    @Test("an alarm already ringing in the first snapshot is reported (app launched by the alarm)")
    func baselineRinging() {
        var differ = AlarmEventDiffer()
        #expect(differ.events(for: [scheduled(a), ringing(b)]) == [.alerting(alarmId: b)])
    }

    @Test("an empty first snapshot reports no removals")
    func baselineEmpty() {
        var differ = AlarmEventDiffer()
        #expect(differ.events(for: []).isEmpty)
    }

    @Test("a scheduled alarm that starts ringing is reported once, not on every snapshot")
    func alertingOnce() {
        var differ = AlarmEventDiffer()
        _ = differ.events(for: [scheduled(a)])
        #expect(differ.events(for: [ringing(a)]) == [.alerting(alarmId: a)])
        #expect(differ.events(for: [ringing(a)]).isEmpty)
    }

    @Test("an alarm that appears already ringing is reported")
    func appearsRinging() {
        var differ = AlarmEventDiffer()
        _ = differ.events(for: [])
        #expect(differ.events(for: [ringing(a)]) == [.alerting(alarmId: a)])
    }

    @Test("an alarm that disappears is reported as removed")
    func removed() {
        var differ = AlarmEventDiffer()
        _ = differ.events(for: [ringing(a)])
        #expect(differ.events(for: []) == [.removed(alarmId: a)])
        #expect(differ.events(for: []).isEmpty, "a removal is reported once")
    }

    @Test("a newly booked alarm produces nothing until it rings")
    func newlyBooked() {
        var differ = AlarmEventDiffer()
        _ = differ.events(for: [])
        #expect(differ.events(for: [scheduled(a)]).isEmpty)
    }

    @Test("Stop on one device then the next break booked: removal of the old, nothing for the new")
    func swapAlarms() {
        var differ = AlarmEventDiffer()
        _ = differ.events(for: [ringing(a)])
        #expect(differ.events(for: [scheduled(b)]) == [.removed(alarmId: a)])
    }

    @Test("an alarm that stops ringing but stays listed, then rings again, is reported again")
    func ringsAgain() {
        var differ = AlarmEventDiffer()
        _ = differ.events(for: [ringing(a)])
        #expect(differ.events(for: [scheduled(a)]).isEmpty)
        #expect(differ.events(for: [ringing(a)]) == [.alerting(alarmId: a)])
    }

    @Test("several changes in one snapshot come out in order: alerting, then removed")
    func ordering() {
        var differ = AlarmEventDiffer()
        let c = UUID()
        _ = differ.events(for: [scheduled(a), scheduled(c)])
        #expect(differ.events(for: [ringing(b), ringing(a)]) == [
            .alerting(alarmId: b),
            .alerting(alarmId: a),
            .removed(alarmId: c)
        ])
    }

    @Test("a duplicate ID in one snapshot counts once")
    func duplicates() {
        var differ = AlarmEventDiffer()
        _ = differ.events(for: [])
        #expect(differ.events(for: [ringing(a), ringing(a)]) == [.alerting(alarmId: a)])
        #expect(differ.events(for: []) == [.removed(alarmId: a)])
    }
}
