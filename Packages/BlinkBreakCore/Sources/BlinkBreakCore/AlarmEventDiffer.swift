//
//  AlarmEventDiffer.swift
//  BlinkBreakCore
//
//  Turns successive snapshots of the system's alarm list into `AlarmEvent`s.
//  AlarmKit only publishes the whole list (`AlarmManager.alarmUpdates`); the
//  controller wants "this alarm started ringing" and "this alarm is gone".
//  Keeping the diff here, free of AlarmKit, lets the unit tests pin down
//  exactly which events each snapshot produces.
//
//  Rules:
//  - An alarm that is alerting now and wasn't in the previous snapshot (or
//    wasn't alerting then) produces `.alerting`. That includes the first
//    snapshot, so an alarm already ringing when the app launches is reported.
//  - An alarm in the previous snapshot that's missing now produces `.removed`.
//    The first snapshot is only a baseline: alarms that vanished while the app
//    wasn't running are caught up by `SessionController.reconcile()`.
//  - Events come out in snapshot order (alerting first, then removed), and a
//    duplicate ID in one snapshot counts once, so the output is deterministic.
//
//  Flutter analogue: a `StreamTransformer` that compares each list the stream
//  emits with the one before it.
//

import Foundation

public struct AlarmEventDiffer: Sendable {

    private var previous: [ScheduledAlarm]?

    public init() {}

    /// The events between the last snapshot and `snapshot`. Remembers `snapshot`
    /// for the next call.
    public mutating func events(for snapshot: [ScheduledAlarm]) -> [AlarmEvent] {
        var seen = Set<UUID>()
        let current = snapshot.filter { seen.insert($0.alarmId).inserted }

        let wasAlerting = Set((previous ?? []).filter(\.isAlerting).map(\.alarmId))
        var events: [AlarmEvent] = current
            .filter { $0.isAlerting && !wasAlerting.contains($0.alarmId) }
            .map { .alerting(alarmId: $0.alarmId) }

        if let previous {
            events += previous
                .filter { !seen.contains($0.alarmId) }
                .map { .removed(alarmId: $0.alarmId) }
        }
        previous = current
        return events
    }
}
