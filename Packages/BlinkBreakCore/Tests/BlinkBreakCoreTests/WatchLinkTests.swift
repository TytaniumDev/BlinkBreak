//
//  WatchLinkTests.swift
//  BlinkBreakCoreTests
//
//  SessionController keeps the Watch in step: it sends the session's alarm
//  whenever it changes, and handles taps from the Watch like taps on the
//  phone's own alarm.
//

import Foundation
import Testing
@testable import BlinkBreakCore

@MainActor
@Suite("SessionController — keeping the Watch in step")
struct WatchLinkTests {

    typealias Fixture = SessionControllerFixture
    let interval = BlinkBreakConstants.breakInterval
    let lookAway = BlinkBreakConstants.lookAwayDuration

    private func expectWatchMirrors(_ f: Fixture, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(f.watch.latest == WatchSnapshot(record: f.record), sourceLocation: sourceLocation)
    }

    // MARK: - Phone → Watch

    @Test("on launch the Watch gets the stored session")
    func launch() {
        let id = UUID()
        let firesAt = monday(10, 20)
        let f = Fixture(session: SessionRecord(phase: .running, alarmId: id, alarmFiresAt: firesAt))
        #expect(f.watch.snapshots == [WatchSnapshot(alert: WatchAlert(alarmId: id, kind: .breakDue, firesAt: firesAt))])
    }

    @Test("start sends the first break")
    func start() async {
        let f = Fixture()
        let alarm = await f.startRunning()
        #expect(f.watch.latest?.alert?.alarmId == alarm)
        #expect(f.watch.latest?.alert?.kind == .breakDue)
    }

    @Test("stop clears the Watch")
    func stop() async {
        let f = Fixture()
        await f.startRunning()
        await f.controller.stop()
        #expect(f.watch.latest == WatchSnapshot(alert: nil))
    }

    @Test("every step of the cycle reaches the Watch")
    func cycle() async {
        let f = Fixture()
        await f.startRunning()
        expectWatchMirrors(f)
        f.advance(by: interval)
        await f.controller.startBreak()
        expectWatchMirrors(f)
        #expect(f.watch.latest?.alert?.kind == .lookAwayDone)
        f.advance(by: lookAway)
        await f.controller.respond(to: .confirm, alarmId: f.record.alarmId!)
        expectWatchMirrors(f)
        #expect(f.watch.latest?.alert?.kind == .breakDue)
    }

    @Test("an unchanged alarm isn't sent twice")
    func noDuplicates() async {
        let f = Fixture()
        await f.startRunning()
        let count = f.watch.snapshots.count
        await f.controller.reconcile()
        #expect(f.watch.snapshots.count == count)
    }

    @Test("pausing sends the Watch the pre-booked first break of the next window")
    func pause() async {
        let f = Fixture(schedule: .workweekOn)
        await f.startRunning()
        await f.controller.pause()
        expectWatchMirrors(f)
        #expect(f.record.phase == .scheduled)
    }

    // MARK: - Watch → phone

    @Test("Start break on the Watch stops the phone's alarm and starts the break")
    func startBreakFromWatch() async {
        let f = Fixture()
        let alarm = await f.startRunning()
        f.advance(by: interval)
        f.alarms.simulateAlerting(alarm)
        await f.settle()

        f.watch.simulateTap(.confirm, alarmId: alarm)
        await f.settle()

        #expect(f.alarms.cancelled.contains(alarm))
        #expect(f.record.phase == .lookingAway)
        #expect(f.alarms.systemAlarmIds == [f.record.alarmId!])
        expectWatchMirrors(f)
    }

    @Test("Skip break on the Watch books the next break")
    func skipFromWatch() async {
        let f = Fixture()
        let alarm = await f.startRunning()
        f.advance(by: interval)

        f.watch.simulateTap(.skip, alarmId: alarm)
        await f.settle()

        #expect(f.record.phase == .running)
        #expect(f.record.alarmId != alarm)
        #expect(f.alarms.systemAlarmIds == [f.record.alarmId!])
    }

    @Test("the same tap from the Watch and the phone books one look-away")
    func tapOnBoth() async {
        let f = Fixture()
        let alarm = await f.startRunning()
        f.advance(by: interval)

        f.watch.simulateTap(.confirm, alarmId: alarm)
        await f.settle()
        await f.controller.respond(to: .confirm, alarmId: alarm)

        #expect(f.alarms.scheduled.filter { $0.kind == .lookAwayDone }.count == 1)
        #expect(f.record.phase == .lookingAway)
    }

    @Test("a late Watch tap for an alarm the session moved past only stops that alarm")
    func staleTapFromWatch() async {
        let f = Fixture()
        let first = await f.startRunning()
        f.advance(by: interval)
        await f.controller.respond(to: .skip, alarmId: first)
        let before = f.record

        f.watch.simulateTap(.confirm, alarmId: first)
        await f.settle()

        #expect(f.record == before)
    }

    @Test("a Watch tap after the session stopped changes nothing")
    func tapWhileIdle() async {
        let f = Fixture()
        let alarm = await f.startRunning()
        await f.controller.stop()

        f.watch.simulateTap(.confirm, alarmId: alarm)
        await f.settle()

        #expect(f.controller.state == .idle)
        #expect(f.alarms.systemAlarmIds.isEmpty)
    }

    // MARK: - Both sides together

    @Test("phone and Watch planner stay in step through a full cycle answered on the Watch")
    func endToEnd() async {
        let f = Fixture()
        var planner = WatchAlertPlanner()
        func deliver() {
            if let snapshot = f.watch.latest {
                _ = planner.apply(snapshot, now: f.now.value)
            }
        }

        await f.startRunning()
        deliver()
        #expect(planner.current?.alarmId == f.record.alarmId)

        // Break rings; the user taps Start break on the Watch.
        f.advance(by: interval)
        let breakAlarm = f.record.alarmId!
        for action in planner.userResponded(.confirm, alarmId: breakAlarm, now: f.now.value) {
            if case .send(let command) = action { f.watch.simulateTap(command.response, alarmId: command.alarmId) }
        }
        await f.settle()
        deliver()
        #expect(f.record.phase == .lookingAway)
        #expect(planner.current?.alarmId == f.record.alarmId, "the real look-away replaced the provisional one")

        // Look-away ends; the user taps End break on the Watch.
        f.advance(by: lookAway)
        let lookAwayAlarm = f.record.alarmId!
        for action in planner.userResponded(.confirm, alarmId: lookAwayAlarm, now: f.now.value) {
            if case .send(let command) = action { f.watch.simulateTap(command.response, alarmId: command.alarmId) }
        }
        await f.settle()
        deliver()
        #expect(f.record.phase == .running)
        #expect(planner.current?.alarmId == f.record.alarmId)
        #expect(planner.current?.kind == .breakDue)
    }
}
