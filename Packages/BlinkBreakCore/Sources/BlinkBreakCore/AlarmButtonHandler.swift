//
//  AlarmButtonHandler.swift
//  BlinkBreakCore
//
//  What happens when the user taps a button on a BlinkBreak alarm, on the
//  iPhone or on a paired Apple Watch. The app's App Intents call this.
//
//  Order matters: the alarm is stopped first, then the session controller is
//  told which button was tapped. The custom "Skip break" button doesn't dismiss
//  the alarm by itself, and the alert on the other device keeps ringing until
//  the alarm is stopped. Stopping it straight away, rather than after the
//  controller's queue gets to it, clears it everywhere at once.
//
//  The two steps are passed in as closures so this stays free of AlarmKit and
//  can be unit-tested with plain recorders.
//
//  Flutter analogue: a notification-action handler that dismisses the
//  notification, then calls into your state class.
//

import Foundation

@MainActor
public enum AlarmButtonHandler {

    /// - Parameters:
    ///   - response: Which button was tapped.
    ///   - alarmID: The alarm's ID as the intent carries it (a UUID string).
    ///   - stopRinging: Silences the alarm on every device. Must be harmless for
    ///     an alarm that's already gone.
    ///   - respond: Hands the tap to the session (`SessionController.respond`).
    public static func handle(
        _ response: AlarmResponse,
        alarmID: String,
        stopRinging: (UUID) -> Void,
        respond: (AlarmResponse, UUID) async -> Void,
        logger: AppLogger = .shared
    ) async {
        guard let id = UUID(uuidString: alarmID) else {
            logger.log(.error, "intent \(response.rawValue): invalid alarm ID")
            return
        }
        stopRinging(id)
        await respond(response, id)
    }
}
