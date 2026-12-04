//
//  WatchRootView.swift
//  BlinkBreakWatch
//
//  The Watch app's only screen. Stateless: it shows the alert the coordinator
//  has booked and reports button taps. While an alert is due it offers the
//  same buttons as the notification; otherwise it shows when the next one is.
//
//  Flutter analogue: a StatelessWidget with a callback.
//

import BlinkBreakCore
import SwiftUI

struct WatchRootView: View {

    let alert: WatchAlert?
    let onRespond: (AlarmResponse, UUID) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(now: context.date)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let alert {
            if alert.firesAt <= now {
                due(alert)
            } else {
                upcoming(alert)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "eye")
                    .font(.title2)
                Text("No session")
                    .font(.headline)
                Text("Start BlinkBreak on your iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func upcoming(_ alert: WatchAlert) -> some View {
        VStack(spacing: 4) {
            Text(alert.kind == .breakDue ? "Next break" : "Looking away")
                .font(.headline)
            Text(alert.firesAt, style: .timer)
                .font(.system(.title, design: .rounded).monospacedDigit())
            Text(alert.firesAt, style: .time)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func due(_ alert: WatchAlert) -> some View {
        switch alert.kind {
        case .breakDue:
            VStack(spacing: 8) {
                Text("Time to look away")
                    .font(.headline)
                Button("Start break") { onRespond(.confirm, alert.alarmId) }
                    .tint(.accentColor)
                Button("Skip break") { onRespond(.skip, alert.alarmId) }
            }
        case .lookAwayDone:
            VStack(spacing: 8) {
                Text("Look-away complete")
                    .font(.headline)
                Button("End break") { onRespond(.confirm, alert.alarmId) }
                    .tint(.accentColor)
            }
        }
    }
}

#Preview("No session") {
    WatchRootView(alert: nil, onRespond: { _, _ in })
}

#Preview("Next break") {
    WatchRootView(
        alert: WatchAlert(alarmId: UUID(), kind: .breakDue, firesAt: .now.addingTimeInterval(1200)),
        onRespond: { _, _ in }
    )
}

#Preview("Break due") {
    WatchRootView(
        alert: WatchAlert(alarmId: UUID(), kind: .breakDue, firesAt: .now.addingTimeInterval(-5)),
        onRespond: { _, _ in }
    )
}

#Preview("Looking away") {
    WatchRootView(
        alert: WatchAlert(alarmId: UUID(), kind: .lookAwayDone, firesAt: .now.addingTimeInterval(15)),
        onRespond: { _, _ in }
    )
}

#Preview("Look-away done") {
    WatchRootView(
        alert: WatchAlert(alarmId: UUID(), kind: .lookAwayDone, firesAt: .now.addingTimeInterval(-1)),
        onRespond: { _, _ in }
    )
}
