//
//  WatchPhoneLink.swift
//  BlinkBreakWatch
//
//  The Watch's end of WatchConnectivity. Receives the phone's `WatchSnapshot`s
//  (as application context or as a live message) and sends `WatchCommand`s
//  back. All decisions live in `WatchAlertPlanner`; this file only moves bytes.
//
//  Flutter analogue: the Watch side of a platform channel.
//

import BlinkBreakCore
import Foundation
import WatchConnectivity

final class WatchPhoneLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    // @unchecked: the only stored state is immutable, and WCSession is
    // documented as safe to call from any thread.

    /// Snapshots from the phone, in arrival order.
    let snapshots: AsyncStream<WatchSnapshot>
    private let continuation: AsyncStream<WatchSnapshot>.Continuation

    override init() {
        (snapshots, continuation) = AsyncStream.makeStream()
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// True while WatchConnectivity still has data queued for this app. The
    /// background task that woke the app for it should wait for this.
    var hasContentPending: Bool {
        WCSession.default.hasContentPending
    }

    /// Tell the phone which button the user tapped. A live message when the
    /// phone is reachable (it wakes the iPhone app in the background), otherwise
    /// a queued transfer the system delivers as soon as it can.
    func send(_ command: WatchCommand) {
        guard let data = try? WatchMessageCoding.encode(command) else { return }
        let payload = [WatchMessageCoding.payloadKey: data]
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            session.transferUserInfo(payload)
            return
        }
        session.sendMessage(payload, replyHandler: nil) { _ in
            // Not delivered live: queue it instead. A duplicate is harmless.
            WCSession.default.transferUserInfo([WatchMessageCoding.payloadKey: data])
        }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        // Pick up the latest snapshot sent while the app wasn't running.
        receive(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receive(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    private func receive(_ payload: [String: Any]) {
        guard let data = payload[WatchMessageCoding.payloadKey] as? Data,
              let snapshot = try? WatchMessageCoding.decode(WatchSnapshot.self, from: data) else { return }
        continuation.yield(snapshot)
    }
}
