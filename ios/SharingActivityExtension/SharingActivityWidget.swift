import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SharingActivityBundle: WidgetBundle {
    var body: some Widget {
        SharingActivityWidget()
    }
}

struct SharingActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SharingActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                Text(context.state.statusLine)
                    .font(.headline)
                Text(timerInterval: context.state.startedAt...Date.distantFuture, countsDown: false)
                    .font(.caption.monospacedDigit())
                HStack {
                    Text(AppCopy.Status.pause)
                    Text(AppCopy.Status.stop)
                }
                .font(.caption)
            }
            .padding()
            .activityBackgroundTint(.black.opacity(0.7))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "record.circle.fill")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.statusLine)
                        .font(.caption)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(AppCopy.Status.pause)
                        Spacer()
                        Text(AppCopy.Status.stop)
                    }
                    .font(.caption)
                }
            } compactLeading: {
                Image(systemName: "record.circle.fill")
                    .accessibilityLabel(AppCopy.Status.compactSharing)
            } compactTrailing: {
                Image(systemName: glyph(for: context.state.subState))
            } minimal: {
                Image(systemName: "record.circle.fill")
            }
        }
    }

    private func glyph(for subState: String) -> String {
        switch SharingSubState(rawValue: subState) {
        case .listening: return "waveform"
        case .thinking: return "brain"
        case .acting: return "safari"
        case .needsYou: return "hand.raised"
        case .paused: return "pause.circle"
        case .offline: return "wifi.slash"
        case .onDeviceOnly: return "iphone"
        default: return "eye"
        }
    }
}

/// Minimal copy for the extension target (cannot import the app module).
private enum AppCopy {
    enum Status {
        static let pause = "Pause"
        static let stop = "Stop"
        static let compactSharing = "OpenSky is sharing your screen"
    }
}
