import ActivityKit
import SwiftUI
import WidgetKit

@main
struct MeetingNotesWidgets: WidgetBundle {
    var body: some Widget {
        RecordingLiveActivity()
        RecordControl()
    }
}

/// Control Center, Lock Screen and Action button.
struct RecordControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.johankoller.MeetingNotes.mobile.record") {
            ControlWidgetButton(action: StartRecordingIntent()) { Label("Record Meeting", systemImage: "waveform") }
        }
        .displayName("Record Meeting")
    }
}

private let green = Color(red: 0.12, green: 0.62, blue: 0.42)

struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingAttributes.self) { context in
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) { Dot(state: context.state); Text(context.state.paused ? "Paused" : "Recording").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                    Text(context.state.title).font(.system(.title3, design: .serif)).lineLimit(1)
                }
                Spacer()
                Elapsed(state: context.state).font(.title3.weight(.medium))
                Buttons(state: context.state)
            }
            .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) { Dot(state: context.state); Elapsed(state: context.state).font(.headline) }.padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) { Buttons(state: context.state) }
                DynamicIslandExpandedRegion(.bottom) { Text(context.state.title).font(.system(.body, design: .serif)).lineLimit(1) }
            } compactLeading: {
                Image(systemName: context.state.paused ? "pause.fill" : "waveform").foregroundStyle(green)
            } compactTrailing: {
                Elapsed(state: context.state).font(.caption.weight(.semibold)).frame(maxWidth: 52)
            } minimal: {
                Image(systemName: context.state.paused ? "pause.fill" : "waveform").foregroundStyle(green)
            }
        }
    }
}

private struct Dot: View {
    let state: RecordingAttributes.ContentState
    var body: some View { Circle().fill(state.paused ? Color.secondary : green).frame(width: 8, height: 8) }
}

private struct Elapsed: View {
    let state: RecordingAttributes.ContentState
    var body: some View {
        Group {
            if state.paused {
                Text(Duration.seconds(state.elapsed).formatted(.time(pattern: state.elapsed >= 3600 ? .hourMinuteSecond : .minuteSecond)))
            } else {
                Text(timerInterval: state.timerStart...Date.distantFuture, countsDown: false)
            }
        }
        .monospacedDigit().multilineTextAlignment(.trailing).frame(maxWidth: 80, alignment: .trailing)
    }
}

private struct Buttons: View {
    let state: RecordingAttributes.ContentState
    var body: some View {
        HStack(spacing: 8) {
            Button(intent: PauseRecordingIntent()) { Image(systemName: state.paused ? "play.fill" : "pause.fill").frame(width: 20, height: 20) }
                .tint(.secondary).accessibilityLabel(state.paused ? "Resume" : "Pause")
            Button(intent: StopRecordingIntent()) { Image(systemName: "stop.fill").frame(width: 20, height: 20) }
                .tint(green).accessibilityLabel("Stop")
        }
        .buttonBorderShape(.circle)
    }
}
