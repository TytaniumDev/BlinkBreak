//
//  WCSessionWatchLink.swift
//  BlinkBreak
//
//  The phone's end of WatchConnectivity: the concrete `WatchLinkProtocol`.
//
//  - `publish` sends the session's alarm as the application context (kept by
//    the system and delivered even if the Watch app isn't running; a newer one
//    replaces an undelivered one), and also as a live message when the Watch
//    app is reachable, so an open Watch app updates at once.
//  - Taps on the Watch arrive as live messages (which wake this app in the
//    background) or queued user-info transfers, and come out of `commands`.
//
//  No decisions are made here; `SessionController` and `WatchAlertPlanner`
//  make them.
//
//  Flutter analogue: the phone side of a platform channel.
//

import BlinkBreakCore
import Foundation
import Synchronization
import WatchConnectivity

final class WCSessionWatchLink: NSObject, WatchLinkProtocol, WCSessionDelegate {

    let commands: AsyncStream<WatchCommand>
    private let continuation: AsyncStream<WatchCommand>.Continuation

    /// The newest snapshot not yet handed to WatchConnectivity, because the
    /// session hadn't finished activating.
    private let pending = Mutex<WatchSnapshot?>(nil)

    override init() {
        (commands, continuation) = AsyncStream.makeStream()
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: - WatchLinkProtocol

    func publish(_ snapshot: WatchSnapshot) {
        guard WCSession.isSupported() else { return }
        guard WCSession.default.activationState == .activated else {
            pending.withLock { $0 = snapshot }
            return
        }
        send(snapshot)
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error {
            AppLogger.shared.log(.warning, "watch: activation failed: \(error)")
        }
        let snapshot = pending.withLock { pending -> WatchSnapshot? in
            defer { pending = nil }
            return pending
        }
        guard state == .activated, let snapshot else { return }
        send(snapshot)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(userInfo)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // The user switched to another Watch. Reactivate to talk to the new one.
        WCSession.default.activate()
    }

    // MARK: - Helpers

    private func send(_ snapshot: WatchSnapshot) {
        let session = WCSession.default
        guard session.isPaired, session.isWatchAppInstalled else { return }
        do {
            let payload = [WatchMessageCoding.payloadKey: try WatchMessageCoding.encode(snapshot)]
            try session.updateApplicationContext(payload)
            if session.isReachable {
                session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
            }
        } catch {
            AppLogger.shared.log(.warning, "watch: sending snapshot failed: \(error)")
        }
    }

    private func receive(_ payload: [String: Any]) {
        guard let data = payload[WatchMessageCoding.payloadKey] as? Data,
              let command = try? WatchMessageCoding.decode(WatchCommand.self, from: data) else {
            AppLogger.shared.log(.warning, "watch: unreadable message")
            return
        }
        continuation.yield(command)
    }
}
