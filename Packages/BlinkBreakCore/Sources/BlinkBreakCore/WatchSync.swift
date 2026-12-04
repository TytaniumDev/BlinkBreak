//
//  WatchSync.swift
//  BlinkBreakCore
//
//  The messages the iPhone and the Apple Watch exchange. The phone owns the
//  session; the Watch only mirrors the one alarm the session has booked.
//
//  - Phone → Watch: `WatchSnapshot`, "the alarm to ring for is X at time T"
//    (or nothing). Sent whenever the session's alarm changes. Latest wins, so a
//    lost or late snapshot is fixed by the next one, and the two devices can't
//    drift into different states.
//  - Watch → phone: `WatchCommand`, "the user tapped this button on alarm X".
//    The phone treats it exactly like a tap on its own alarm, so duplicates
//    and stale taps are already handled by `SessionController.respond`.
//
//  Both travel as JSON `Data`, which WatchConnectivity carries as-is.
//
//  Flutter analogue: the DTOs you'd send over a platform channel between two
//  isolates, with the phone isolate as the single owner of state.
//

import Foundation

/// The one alert the Watch should ring for: a copy of the alarm the phone's
/// session owns.
public struct WatchAlert: Codable, Equatable, Sendable {
    /// The phone's AlarmKit alarm ID. The Watch reports taps against it.
    public let alarmId: UUID
    public let kind: AlarmKind
    public let firesAt: Date

    public init(alarmId: UUID, kind: AlarmKind, firesAt: Date) {
        self.alarmId = alarmId
        self.kind = kind
        self.firesAt = firesAt
    }
}

/// Phone → Watch: everything the Watch needs to know.
public struct WatchSnapshot: Codable, Equatable, Sendable {
    /// Nil when no session alarm is booked (idle, paused, permission denied).
    public let alert: WatchAlert?

    public init(alert: WatchAlert?) {
        self.alert = alert
    }

    /// The snapshot for a persisted session record.
    public init(record: SessionRecord) {
        guard let kind = record.alarmKind, let id = record.alarmId, let firesAt = record.alarmFiresAt else {
            self.alert = nil
            return
        }
        self.alert = WatchAlert(alarmId: id, kind: kind, firesAt: firesAt)
    }
}

/// Watch → phone: a button the user tapped on the Watch's alert.
public struct WatchCommand: Codable, Equatable, Sendable {
    public let response: AlarmResponse
    public let alarmId: UUID

    public init(response: AlarmResponse, alarmId: UUID) {
        self.response = response
        self.alarmId = alarmId
    }
}

// MARK: - Wire format

/// JSON encoding shared by both sides, so they always agree on the format.
public enum WatchMessageCoding {

    /// The key the encoded payload travels under in WatchConnectivity's
    /// `[String: Any]` dictionaries.
    public static let payloadKey = "payload"

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}

// MARK: - Phone side

/// The phone's connection to the Watch. `WCSessionWatchLink` in the app,
/// `MockWatchLink` in tests, nil when there's no Watch support.
public protocol WatchLinkProtocol: Sendable {

    /// Send the latest snapshot. Delivered even if the Watch app isn't running;
    /// a newer snapshot replaces an undelivered one.
    func publish(_ snapshot: WatchSnapshot)

    /// Taps reported by the Watch. SessionController is the only subscriber.
    var commands: AsyncStream<WatchCommand> { get }
}
