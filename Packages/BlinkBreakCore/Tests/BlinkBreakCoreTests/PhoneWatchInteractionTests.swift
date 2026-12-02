//
//  PhoneWatchInteractionTests.swift
//  BlinkBreakCoreTests
//
//  The same alarm rings on the iPhone and a paired Apple Watch, and either
//  device's buttons run the same App Intent. So the controller can hear about
//  one alarm twice, in any order, alongside its own view of the alarm list.
//  These tests cover those overlaps: whatever order the taps and system events
//  arrive in, exactly one next alarm is booked and nothing is left ringing.
//
//  Whether the Watch shows the alarm at all is up to iOS (it mirrors iPhone
//  alarms only while the iPhone is locked), so that part needs a device.
//

import Foundation
import Testing
@testable import BlinkBreakCore

@MainActor
@Suite("Phone and Watch — the same alarm answered from two devices")
struct PhoneWatchInteractionTests {

    typealias Fixture = SessionControllerFixture
    let interval = BlinkBreakConstants.breakInterval
    let lookAway = BlinkBreakConstants.lookAwayDuration

    /// Start a session and let its break alarm ring.
    private func ringingBreak(_ f: Fixture) async -> UUID {
        let alarm = await f.startRunning()
        f.advance(by: interval)
        f.alarms.simulateAlerting(alarm)
        await f.settle()
        return alarm
    }

    @Test("Stop tapped on both devices: one look-away is booked")
    func sameButtonTwice() async {
        let f = Fixture()
        let alarm = await ringingBreak(f)

        await f.controller.respond(to: .confirm, alarmId: alarm)
        let afterFirst = f.record
        await f.controller.respond(to: .confirm, alarmId: alarm)

        #expect(f.record == afterFirst)
        #expect(f.alarms.scheduled.filter { $0.kind == .lookAwayDone }.count == 1)
        #expect(f.alarms.systemAlarmIds == [afterFirst.alarmId!])
    }

    @Test("Skip break tapped on both devices: one next break is booked")
    func skipTwice() async {
        let f = Fixture()
        let alarm = await ringingBreak(f)

        await f.controller.respond(to: .skip, alarmId: alarm)
        let afterFirst = f.record
        await f.controller.respond(to: .skip, alarmId: alarm)

        #expect(f.record == afterFirst)
        #expect(f.alarms.scheduled.count == 2, "the first break, then exactly one next break")
        #expect(f.alarms.systemAlarmIds == [afterFirst.alarmId!])
    }

    @Test("Stop on the Watch and Skip break on the phone at the same moment: the first wins, one alarm booked")
    func conflictingTapsAtOnce() async {
        let f = Fixture()
        let alarm = await ringingBreak(f)

        async let watch: Void = f.controller.respond(to: .confirm, alarmId: alarm)
        async let phone: Void = f.controller.respond(to: .skip, alarmId: alarm)
        _ = await (watch, phone)
        await f.settle()

        #expect(f.alarms.scheduled.count == 2, "the first break, then one follow-up alarm")
        #expect(f.alarms.systemAlarmIds.count == 1)
        #expect(f.alarms.systemAlarmIds == [f.record.alarmId!])
        #expect(f.alarms.systemAlarmIds.contains(alarm) == false, "the answered alarm stops ringing")
    }

    @Test("the system's removal event arriving between the two taps changes nothing")
    func removalBetweenTaps() async {
        let f = Fixture()
        let alarm = await ringingBreak(f)

        await f.controller.respond(to: .confirm, alarmId: alarm)
        let afterFirst = f.record
        f.alarms.simulateRemoval(alarm)
        await f.controller.respond(to: .confirm, alarmId: alarm)
        await f.releaseSleepsAndSettle()

        #expect(f.record == afterFirst)
        #expect(f.record.phase == .lookingAway)
    }

    @Test("a tap that arrives after the no-response fallback already skipped doesn't book a second alarm")
    func tapAfterFallback() async {
        let f = Fixture()
        let alarm = await ringingBreak(f)
        f.alarms.simulateRemoval(alarm)
        await f.releaseSleepsAndSettle()
        let afterFallback = f.record
        #expect(afterFallback.phase == .running)
        let scheduledCount = f.alarms.scheduled.count

        await f.controller.respond(to: .confirm, alarmId: alarm)

        #expect(f.record == afterFallback)
        #expect(f.alarms.scheduled.count == scheduledCount)
    }

    @Test("End break on the Watch while the phone app already rolled on: no double roll, nothing left ringing")
    func endBreakOnWatchAfterRoll() async {
        let f = Fixture()
        let lookAwayAlarm = await f.startLookingAway()
        f.advance(by: lookAway + BlinkBreakConstants.lookAwayCompletionMargin)
        f.alarms.simulateAlerting(lookAwayAlarm)
        await f.settle()
        let afterRoll = f.record

        await f.controller.respond(to: .confirm, alarmId: lookAwayAlarm)
        await f.controller.respond(to: .confirm, alarmId: lookAwayAlarm)

        #expect(f.record == afterRoll)
        #expect(f.alarms.systemAlarmIds == [afterRoll.alarmId!])
    }

    @Test("a tap after the app was killed is handled by a fresh launch from stored state")
    func tapAfterAppKilled() async {
        let running = Fixture()
        let alarm = await ringingBreak(running)

        // iOS launches a new process to run the intent: same stored record,
        // same system alarm list, no in-memory state.
        let relaunched = Fixture(now: running.now.value, session: running.record)
        relaunched.alarms.addSystemAlarm(alarm, isAlerting: true)

        await relaunched.controller.respond(to: .confirm, alarmId: alarm)

        #expect(relaunched.record.phase == .lookingAway)
        #expect(relaunched.alarms.systemAlarmIds == [relaunched.record.alarmId!])
    }

    @Test("Stop in the app while the alarm rings on the Watch stops it everywhere")
    func stopInAppWhileRinging() async {
        let f = Fixture()
        let alarm = await ringingBreak(f)

        await f.controller.stop()

        #expect(f.alarms.cancelled.contains(alarm))
        #expect(f.alarms.systemAlarmIds.isEmpty)
        #expect(f.controller.state == .idle)
    }

    @Test("full cycle answered from alternating devices keeps exactly one alarm booked at every step")
    func alternatingDevices() async {
        let f = Fixture()
        await f.startRunning()

        for round in 0..<3 {
            f.advance(by: interval)
            let breakAlarm = f.record.alarmId!
            f.alarms.simulateAlerting(breakAlarm)
            await f.settle()
            // One device answers, then the other device's tap lands too.
            await f.controller.respond(to: .confirm, alarmId: breakAlarm)
            await f.controller.respond(to: .confirm, alarmId: breakAlarm)
            #expect(f.record.phase == .lookingAway, "round \(round)")
            #expect(f.alarms.systemAlarmIds.count == 1, "round \(round)")

            f.advance(by: lookAway)
            let lookAwayAlarm = f.record.alarmId!
            await f.controller.respond(to: .confirm, alarmId: lookAwayAlarm)
            await f.controller.respond(to: .confirm, alarmId: lookAwayAlarm)
            #expect(f.record.phase == .running, "round \(round)")
            #expect(f.alarms.systemAlarmIds.count == 1, "round \(round)")
        }
    }
}
