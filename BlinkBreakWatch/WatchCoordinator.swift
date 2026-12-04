//
//  WatchCoordinator.swift
//  BlinkBreakWatch
//
//  Wires the Watch app together: snapshots from the phone and taps on the
//  Watch go into `WatchAlertPlanner`, and its actions go out to the
//  notification center (`WatchAlertCenter`) and the phone (`WatchPhoneLink`).
//  The planner is saved after every change, because watchOS relaunches the
//  app (often in the background) whenever a snapshot or a tap arrives.
//
//  Flutter analogue: a small ChangeNotifier that owns a pure reducer and runs
//  its side effects.
//

import BlinkBreakCore
import Foundation
import Observation

@MainActor
@Observable
final class WatchCoordinator {

    static let shared = WatchCoordinator()

    /// The alert the Watch has booked, for the UI.
    private(set) var current: WatchAlert?

    @ObservationIgnored private var planner: WatchAlertPlanner
    @ObservationIgnored private let link = WatchPhoneLink()
    @ObservationIgnored private var listenTask: Task<Void, Never>?

    private static let storageKey = "BlinkBreakWatch.Planner.v1"

    private init() {
        planner = Self.loadPlanner()
        current = planner.current
    }

    /// Start listening to the phone. Safe to call more than once.
    func start() {
        guard listenTask == nil else { return }
        let snapshots = link.snapshots
        listenTask = Task { [weak self] in
            for await snapshot in snapshots {
                await self?.apply(snapshot)
            }
        }
        link.activate()
    }

    /// The user tapped a button, in a notification or in the app.
    func respond(_ response: AlarmResponse, alarmId: UUID) async {
        await run(planner.userResponded(response, alarmId: alarmId, now: Date()))
    }

    /// Used by the WatchConnectivity background task: keep the app alive until
    /// every queued snapshot has been handled.
    func waitForPendingContent() async {
        start()
        for _ in 0..<50 where link.hasContentPending {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    // MARK: - Helpers

    private func apply(_ snapshot: WatchSnapshot) async {
        await run(planner.apply(snapshot, now: Date()))
    }

    private func run(_ actions: [WatchAlertAction]) async {
        guard !actions.isEmpty else { return }
        savePlanner()
        current = planner.current
        for case .send(let command) in actions {
            link.send(command)
        }
        await WatchAlertCenter.perform(actions, now: Date())
    }

    private static func loadPlanner() -> WatchAlertPlanner {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let planner = try? JSONDecoder().decode(WatchAlertPlanner.self, from: data) else {
            return WatchAlertPlanner()
        }
        return planner
    }

    private func savePlanner() {
        guard let data = try? JSONEncoder().encode(planner) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}
