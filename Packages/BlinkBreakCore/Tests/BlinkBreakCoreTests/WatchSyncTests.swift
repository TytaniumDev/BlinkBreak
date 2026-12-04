//
//  WatchSyncTests.swift
//  BlinkBreakCoreTests
//
//  The phone ↔ Watch messages: what the phone sends for each session phase,
//  and that both sides read back exactly what the other wrote.
//

import Foundation
import Testing
@testable import BlinkBreakCore

@Suite("WatchSync — phone and Watch messages")
struct WatchSyncTests {

    let id = UUID()
    let firesAt = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("an idle record sends no alert")
    func idle() {
        #expect(WatchSnapshot(record: SessionRecord()).alert == nil)
    }

    @Test("running and pre-booked records send the break alarm")
    func breakDue() {
        for phase in [SessionRecord.Phase.running, .scheduled] {
            let record = SessionRecord(phase: phase, alarmId: id, alarmFiresAt: firesAt)
            #expect(WatchSnapshot(record: record).alert == WatchAlert(alarmId: id, kind: .breakDue, firesAt: firesAt))
        }
    }

    @Test("a look-away record sends the look-away alarm")
    func lookAway() {
        let record = SessionRecord(phase: .lookingAway, alarmId: id, alarmFiresAt: firesAt)
        #expect(WatchSnapshot(record: record).alert?.kind == .lookAwayDone)
    }

    @Test("an incomplete record sends no alert")
    func incomplete() {
        #expect(WatchSnapshot(record: SessionRecord(phase: .running, alarmId: id)).alert == nil)
        #expect(WatchSnapshot(record: SessionRecord(phase: .running, alarmFiresAt: firesAt)).alert == nil)
    }

    @Test("snapshots and commands survive the trip over the wire")
    func roundTrip() throws {
        let snapshot = WatchSnapshot(alert: WatchAlert(alarmId: id, kind: .lookAwayDone, firesAt: firesAt))
        let empty = WatchSnapshot(alert: nil)
        let command = WatchCommand(response: .skip, alarmId: id)

        #expect(try WatchMessageCoding.decode(WatchSnapshot.self, from: WatchMessageCoding.encode(snapshot)) == snapshot)
        #expect(try WatchMessageCoding.decode(WatchSnapshot.self, from: WatchMessageCoding.encode(empty)) == empty)
        #expect(try WatchMessageCoding.decode(WatchCommand.self, from: WatchMessageCoding.encode(command)) == command)
    }

    @Test("garbage on the wire throws instead of crashing")
    func garbage() {
        #expect(throws: (any Error).self) {
            try WatchMessageCoding.decode(WatchCommand.self, from: Data("nope".utf8))
        }
    }
}
