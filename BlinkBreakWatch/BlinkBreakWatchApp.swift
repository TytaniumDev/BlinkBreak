//
//  BlinkBreakWatchApp.swift
//  BlinkBreakWatch
//
//  The Apple Watch app. It has no session of its own: it mirrors the alarm the
//  iPhone has booked and rings for it with local notifications, so a break
//  reaches the wrist even while the iPhone is unlocked and in use (iOS only
//  mirrors iPhone alarms to the Watch while the phone is locked).
//
//  Flutter analogue: `main()` + `runApp()` for a second, much smaller app that
//  talks to the first over a channel.
//

import BlinkBreakCore
import SwiftUI
import UserNotifications
import WatchKit

@main
struct BlinkBreakWatchApp: App {

    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            WatchRootView(
                alert: WatchCoordinator.shared.current,
                onRespond: { response, alarmId in
                    Task { await WatchCoordinator.shared.respond(response, alarmId: alarmId) }
                }
            )
        }
        // watchOS wakes the app in the background when the phone sends a
        // snapshot; stay up until it's been handled.
        .backgroundTask(.watchConnectivity) {
            await WatchCoordinator.shared.waitForPendingContent()
        }
    }
}

/// Runs on every launch, including background ones, so the phone link and the
/// notification buttons work even when the app's UI never appears.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {

    private let notifications = WatchNotificationDelegate()

    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = notifications
        WatchCoordinator.shared.start()
        Task { await WatchAlertCenter.setUp() }
    }
}

/// Routes notification buttons to the coordinator.
final class WatchNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if case let (alarmResponse, alarmId)? = WatchAlertCenter.response(from: response) {
            Task { @MainActor in
                await WatchCoordinator.shared.respond(alarmResponse, alarmId: alarmId)
            }
        }
        completionHandler()
    }

    /// Show the alert even while the app is open.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}
