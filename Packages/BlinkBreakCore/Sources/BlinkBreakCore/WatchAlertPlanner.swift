//
//  WatchAlertPlanner.swift
//  BlinkBreakCore
//
//  The Watch app's only logic: given what the phone says and what the user
//  tapped, decide which local alert the Watch should have booked. The Watch
//  never runs its own session, so it has nothing to drift; it books the one
//  alert in the phone's latest snapshot and forgets the rest.
//
//  Two refinements keep it responsive while messages are in flight:
//  - A tap is remembered, so a snapshot sent before the phone heard about it
//    doesn't make the Watch ring for the same alarm again.
//  - "Start break" tapped on the Watch books a provisional look-away alert
//    straight away (the look-away is only 20 seconds, which a slow message
//    could eat). The phone's snapshot with the real look-away replaces it.
//
//  The planner returns actions; the Watch app carries them out with
//  UserNotifications and WatchConnectivity. Codable so the Watch can keep it
//  across launches.
//
//  Flutter analogue: a pure reducer, (state, event) → (new state, side effects).
//

import Foundation

/// A side effect for the Watch app to carry out.
public enum WatchAlertAction: Equatable, Sendable {
    /// Book a local alert at `alert.firesAt` (at once if that's already past).
    case schedule(WatchAlert)
    /// Remove the alert for this alarm, pending or already showing.
    case cancel(alarmId: UUID)
    /// Tell the phone which button the user tapped.
    case send(WatchCommand)
}

public struct WatchAlertPlanner: Codable, Equatable, Sendable {

    /// How late a snapshot's alert can be and still ring on the Watch. Covers a
    /// phone alarm that's ringing right now; anything older has been answered
    /// or skipped by the time the Watch would ring.
    public static let lateRingTolerance: TimeInterval = 60

    /// How many recent taps to remember. Only the last one or two ever matter.
    static let answeredMemory = 8

    /// The alert currently booked on the Watch.
    public private(set) var current: WatchAlert?

    /// Alarms the user answered on the Watch, newest last.
    private var answered: [UUID] = []

    public init() {}

    /// The phone sent a new snapshot.
    public mutating func apply(_ snapshot: WatchSnapshot, now: Date) -> [WatchAlertAction] {
        var target = snapshot.alert
        if let alert = target {
            if answered.contains(alert.alarmId) {
                // The phone hasn't heard about the tap yet. Keep what we have
                // (possibly the provisional look-away).
                return []
            }
            if alert.firesAt < now.addingTimeInterval(-Self.lateRingTolerance) {
                target = nil
            }
        }
        return replaceCurrent(with: target)
    }

    /// The user tapped a button on the Watch's alert for `alarmId`.
    public mutating func userResponded(_ response: AlarmResponse, alarmId: UUID, now: Date) -> [WatchAlertAction] {
        remember(alarmId)
        var actions: [WatchAlertAction] = [.send(WatchCommand(response: response, alarmId: alarmId))]
        guard current?.alarmId == alarmId, let answeredAlert = current else {
            // A tap on an older alert that was still on screen: clear it, keep the current one.
            actions.append(.cancel(alarmId: alarmId))
            return actions
        }
        if response == .confirm, answeredAlert.kind == .breakDue {
            let provisional = WatchAlert(
                alarmId: UUID(),
                kind: .lookAwayDone,
                firesAt: now.addingTimeInterval(BlinkBreakConstants.lookAwayDuration)
            )
            return actions + replaceCurrent(with: provisional)
        }
        // Skipped the break or ended the look-away: the phone books the next break.
        return actions + replaceCurrent(with: nil)
    }

    // MARK: - Helpers

    private mutating func replaceCurrent(with target: WatchAlert?) -> [WatchAlertAction] {
        guard target != current else { return [] }
        var actions: [WatchAlertAction] = []
        if let current {
            actions.append(.cancel(alarmId: current.alarmId))
        }
        if let target {
            actions.append(.schedule(target))
        }
        current = target
        return actions
    }

    private mutating func remember(_ alarmId: UUID) {
        answered.removeAll { $0 == alarmId }
        answered.append(alarmId)
        if answered.count > Self.answeredMemory {
            answered.removeFirst(answered.count - Self.answeredMemory)
        }
    }
}
