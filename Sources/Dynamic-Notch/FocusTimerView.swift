import SwiftUI

extension FocusMode {
    static let timerTint = NotchDesign.timer
    var tint: Color { Self.timerTint }
}

struct FocusTimerView: View {
    @ObservedObject var state: DynamicNotchState
    let size: HomeWidgetSize
    var interactive = true
    var prominent = false
    @Environment(\.notchMotionReduced) private var reduceMotion
    @State private var scroll = RulerScrollInput()

    private var large: Bool { size == .wide || prominent }
    private var adjustable: Bool { interactive && !state.timerRunning && !state.timerPaused }
    private let tint = FocusMode.timerTint

    var body: some View {
        let seconds = adjustable ? state.duration : state.remaining
        VStack(spacing: prominent ? 5 : 3) {
            FocusRuler(minutes: Binding(get: { state.duration / 60 }, set: state.setTimerMinutes),
                       color: tint, large: large, interactive: adjustable, scroll: scroll)
            .opacity(adjustable || !interactive ? 1 : 0.62)

            HStack(spacing: 5) {
                Button {
                    if adjustable {
                        scroll.selectionLocked = true
                        state.setTimerMinutes(seconds / 60)
                    }
                    state.toggleTimer()
                } label: {
                    Text(state.timerRunning ? "Pause" : state.timerPaused ? "Resume" : "Start Timer")
                        .font(.system(size: prominent ? 14 : 11, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, prominent ? 14 : 8)
                        .frame(height: prominent ? 34 : 27)
                        .foregroundStyle(tint)
                        .background(tint.opacity(0.16), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(NotchButtonStyle(radius: prominent ? 17 : 14))
                .disabled(!interactive)
                if state.timerRunning || state.timerPaused {
                    timerAction("Reset timer", symbol: "arrow.counterclockwise") { state.resetTimer() }
                    timerAction("Cancel timer", symbol: "xmark") { state.cancelTimer() }
                }
                Spacer(minLength: 2)
                Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                    .font(.system(size: prominent ? 38 : 23, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(reduceMotion || !state.timerRunning ? .identity : .numericText(value: Double(seconds)))
                    .animation(reduceMotion || !state.timerRunning ? nil : .easeOut(duration: 0.14), value: seconds)
                    .transaction { if adjustable { $0.animation = nil } }
                    .accessibilityLabel("\(seconds / 60) minutes \(seconds % 60) seconds")
            }
        }
        .padding(.horizontal, prominent ? 7 : 2)
        .padding(.vertical, 2)
        .onChange(of: state.duration) { _, _ in
            NotchPerformance.signpost.emitEvent("Timer selection view updated")
        }
        .onChange(of: adjustable, initial: true) { _, enabled in scroll.selectionLocked = !enabled }
    }

    private func timerAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint.opacity(0.85))
                .frame(width: prominent ? 25 : 19, height: prominent ? 25 : 19)
                .contentShape(Circle())
        }
        .buttonStyle(NotchButtonStyle(radius: 11))
        .accessibilityLabel(title)
        .help(title)
    }
}

struct FocusCompletionGlyph: View {
    @Environment(\.notchMotionReduced) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        Image(systemName: "timer")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(FocusMode.timerTint)
            .opacity(appeared || reduceMotion ? 1 : 0.35)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.87)
            .onAppear {
                withAnimation(reduceMotion ? nil : NotchDesign.selection) { appeared = true }
            }
            .accessibilityHidden(true)
    }
}
