//
//  WatchAlertCenter.swift
//  BlinkBreakWatch
//
//  Turns `WatchAlertPlanner` actions into local notifications on the Watch.
//  There is no AlarmKit on watchOS, so an "alarm" here is a time-sensitive
//  notification repeated a few times until it's answered, which gives a
//  series of haptic taps rather than a single one that's easy to miss.
//
//  Notification identifiers are "<alarm UUID>#<repeat>", so cancelling an
//  alarm removes every repeat, pending or already on screen.
//
//  Flutter analogue: a thin wrapper over flutter_local_notifications.
//

import BlinkBreakCore
import Foundation
import UserNotifications

enum WatchAlertCenter {

    /// Seconds after the first alert at which it repeats while unanswered.
    static let repeatOffsets: [TimeInterval] = [0, 15, 30, 45]

    enum Category {
        static let breakDue = "BREAK_DUE"
        static let lookAwayDone = "LOOK_AWAY_DONE"
    }

    enum Action {
        static let startBreak = "START_BREAK"
        static let skipBreak = "SKIP_BREAK"
        static let endBreak = "END_BREAK"
    }

    /// Register the buttons and ask for permission. Called at launch.
    static func setUp() async {
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Category.breakDue,
                actions: [
                    UNNotificationAction(identifier: Action.startBreak, title: "Start break"),
                    UNNotificationAction(identifier: Action.skipBreak, title: "Skip break")
                ],
                intentIdentifiers: []
            ),
            UNNotificationCategory(
                identifier: Category.lookAwayDone,
                actions: [UNNotificationAction(identifier: Action.endBreak, title: "End break")],
                intentIdentifiers: []
            )
        ])
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// Carry out the planner's notification actions. `.send` is handled by the caller.
    static func perform(_ actions: [WatchAlertAction], now: Date) async {
        let center = UNUserNotificationCenter.current()
        for action in actions {
            switch action {
            case .schedule(let alert):
                for (index, offset) in repeatOffsets.enumerated() {
                    let delay = max(1, alert.firesAt.addingTimeInterval(offset).timeIntervalSince(now))
                    let request = UNNotificationRequest(
                        identifier: identifier(alert.alarmId, index),
                        content: content(for: alert),
                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                    )
                    try? await center.add(request)
                }
            case .cancel(let alarmId):
                let ids = repeatOffsets.indices.map { identifier(alarmId, $0) }
                center.removePendingNotificationRequests(withIdentifiers: ids)
                center.removeDeliveredNotifications(withIdentifiers: ids)
            case .send:
                break
            }
        }
    }

    /// The alarm a notification belongs to, and which button was tapped.
    static func response(from notificationResponse: UNNotificationResponse) -> (AlarmResponse, UUID)? {
        let rawId = notificationResponse.notification.request.identifier.split(separator: "#").first
        guard let rawId, let alarmId = UUID(uuidString: String(rawId)) else { return nil }
        switch notificationResponse.actionIdentifier {
        case Action.startBreak, Action.endBreak: return (.confirm, alarmId)
        case Action.skipBreak: return (.skip, alarmId)
        default: return nil  // Tapped the notification itself: just opens the app.
        }
    }

    private static func identifier(_ alarmId: UUID, _ index: Int) -> String {
        "\(alarmId.uuidString)#\(index)"
    }

    private static func content(for alert: WatchAlert) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        switch alert.kind {
        case .breakDue:
            content.title = "Time to look away"
            content.body = "Look at something 20 feet away for 20 seconds."
            content.categoryIdentifier = Category.breakDue
        case .lookAwayDone:
            content.title = "Look-away complete"
            content.body = "Back to work. Next break in 20 minutes."
            content.categoryIdentifier = Category.lookAwayDone
        }
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        // One alarm's repeats replace each other on screen instead of stacking.
        content.threadIdentifier = alert.alarmId.uuidString
        return content
    }
}
