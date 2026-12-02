//
//  AlarmButtonHandlerTests.swift
//  BlinkBreakCoreTests
//
//  The App Intents behind the alarm buttons go through AlarmButtonHandler.
//  These tests pin down its contract: stop the alarm on every device first,
//  then hand the tap to the session.
//

import Foundation
import Synchronization
import Testing
@testable import BlinkBreakCore

@MainActor
@Suite("AlarmButtonHandler — alarm buttons on iPhone and Watch")
struct AlarmButtonHandlerTests {

    /// Records the calls the handler makes, in order.
    final class Recorder {
        var calls: [String] = []
    }

    @Test("a tap stops the alarm, then tells the session which button it was")
    func stopsThenResponds() async {
        let recorder = Recorder()
        let id = UUID()

        await AlarmButtonHandler.handle(
            .confirm,
            alarmID: id.uuidString,
            stopRinging: { recorder.calls.append("stop \($0)") },
            respond: { recorder.calls.append("respond \($0.rawValue) \($1)") }
        )

        #expect(recorder.calls == ["stop \(id)", "respond confirm \(id)"])
    }

    @Test("Skip break is passed through as a skip")
    func skipPassedThrough() async {
        let recorder = Recorder()
        let id = UUID()

        await AlarmButtonHandler.handle(
            .skip,
            alarmID: id.uuidString,
            stopRinging: { _ in },
            respond: { recorder.calls.append("\($0.rawValue) \($1)") }
        )

        #expect(recorder.calls == ["skip \(id)"])
    }

    @Test("an unreadable alarm ID does nothing and logs an error")
    func invalidID() async {
        let recorder = Recorder()
        let logger = AppLogger()
        let logged = Mutex<[String]>([])
        logger.setSink { level, message in logged.withLock { $0.append("\(level.rawValue): \(message)") } }

        await AlarmButtonHandler.handle(
            .confirm,
            alarmID: "not-a-uuid",
            stopRinging: { _ in recorder.calls.append("stop") },
            respond: { _, _ in recorder.calls.append("respond") },
            logger: logger
        )

        #expect(recorder.calls.isEmpty)
        #expect(logged.withLock { $0 } == ["error: intent confirm: invalid alarm ID"])
    }

    @Test("end to end: Stop on the Watch clears the alarm and starts the break")
    func endToEndWithController() async {
        let f = SessionControllerFixture()
        let alarm = await f.startRunning()
        f.advance(by: BlinkBreakConstants.breakInterval)
        f.alarms.simulateAlerting(alarm)
        await f.settle()

        await AlarmButtonHandler.handle(
            .confirm,
            alarmID: alarm.uuidString,
            stopRinging: { f.alarms.simulateRemoval($0) },
            respond: { await f.controller.respond(to: $0, alarmId: $1) }
        )
        await f.releaseSleepsAndSettle()

        #expect(f.alarms.systemAlarmIds.contains(alarm) == false)
        #expect(f.record.phase == .lookingAway)
        #expect(f.alarms.systemAlarmIds == [f.record.alarmId!], "only the look-away alarm is left")
    }
}
