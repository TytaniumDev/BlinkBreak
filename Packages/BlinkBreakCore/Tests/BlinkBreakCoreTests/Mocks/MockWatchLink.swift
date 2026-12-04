//
//  MockWatchLink.swift
//  BlinkBreakCoreTests
//
//  Test double for WatchLinkProtocol. Records every snapshot the controller
//  publishes and lets tests send taps "from the Watch" (`simulateTap`).
//

import Foundation
import Synchronization
@testable import BlinkBreakCore

final class MockWatchLink: WatchLinkProtocol {

    private let published = Mutex<[WatchSnapshot]>([])
    private let continuation: AsyncStream<WatchCommand>.Continuation
    let commands: AsyncStream<WatchCommand>

    init() {
        (commands, continuation) = AsyncStream.makeStream()
    }

    /// Every snapshot sent, oldest first.
    var snapshots: [WatchSnapshot] { published.withLock { $0 } }

    /// What the Watch would be showing now.
    var latest: WatchSnapshot? { snapshots.last }

    func publish(_ snapshot: WatchSnapshot) {
        published.withLock { $0.append(snapshot) }
    }

    func simulateTap(_ response: AlarmResponse, alarmId: UUID) {
        continuation.yield(WatchCommand(response: response, alarmId: alarmId))
    }
}
