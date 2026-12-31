import SwiftUI

struct HomeDynamicWeather: View {
    @ObservedObject var store: DynamicWeatherStore
    let compact: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: compact ? .center : .leading, spacing: compact ? 3 : 5) {
                Image(systemName: store.activeKind?.symbol ?? DashboardWidget.dynamicWeather.icon)
                    .font(.system(size: compact ? 14 : 21, weight: .medium))
                    .foregroundStyle(store.isActive ? store.activeKind?.accent ?? NotchDesign.weather : .white.opacity(0.66))
                    .accessibilityHidden(true)
                if !compact {
                    Text("Dynamic Weather").font(NotchDesign.supporting.weight(.semibold))
                }
                Text(compact ? compactStatus : store.statusSummary)
                    .font(NotchDesign.caption)
                    .foregroundStyle(NotchDesign.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, compact ? 3 : 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .center : .leading)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
            .contentShape(.rect(cornerRadius: 11))
        }
        .buttonStyle(NotchButtonStyle(radius: 11))
        .help("Dynamic Weather")
        .accessibilityLabel("Dynamic Weather")
        .accessibilityValue(store.statusSummary)
    }

    private var compactStatus: String {
        if store.mode == .off { return "Off" }
        if store.runtimePauseReason != nil || store.presentationPaused { return "Paused" }
        return store.activeKind?.title ?? (store.mode == .forecast ? "Forecast" : "Idle")
    }
}

struct DynamicWeatherControls: View {
    @ObservedObject var store: DynamicWeatherStore

    var body: some View {
        Picker("Mode", selection: Binding(get: { store.mode }, set: store.setMode)) {
            ForEach(DynamicWeatherMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Dynamic Weather mode")

        if store.mode == .manual {
            Picker("Effect", selection: Binding(get: { store.configuration.kind }, set: store.select)) {
                ForEach(DynamicWeatherKind.allCases) { kind in
                    Label(kind.title, systemImage: kind.symbol).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Manual weather effect")
        }

        LabeledContent("Intensity") {
            HStack(spacing: 8) {
                Slider(value: $store.configuration.intensity, in: 0...1)
                    .accessibilityLabel("Weather intensity")
                Text(store.configuration.intensity, format: .percent.precision(.fractionLength(0)))
                    .font(NotchDesign.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .disabled(store.mode == .off)
    }
}

struct DynamicWeatherDetail: View {
    @ObservedObject var store: DynamicWeatherStore
    let openLocation: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion
    @State private var previewStart: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Label(store.statusSummary, systemImage: store.activeKind?.symbol ?? DashboardWidget.dynamicWeather.icon)
                        .font(NotchDesign.supporting.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if store.needsForecastLocation {
                        Button("Choose City…", action: openLocation)
                            .controlSize(.small)
                    }
                    if store.presentationPaused {
                        Button("Resume") { store.presentationPaused = false }
                            .controlSize(.small)
                    }
                }
                DynamicWeatherControls(store: store)
                    .controlSize(.small)
                HStack {
                    Text(store.configuration.layer.title)
                        .font(NotchDesign.caption)
                        .foregroundStyle(NotchDesign.secondaryText)
                    Spacer()
                    Button(previewStart == nil ? "Preview" : "Stop Preview",
                           systemImage: previewStart == nil ? "play.fill" : "stop.fill") {
                        previewStart = previewStart == nil ? .now : nil
                    }
                    .controlSize(.small)
                }
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || previewStart == nil)) { context in
                    let time = previewStart.map { context.date.timeIntervalSince($0) } ?? 1
                    DynamicWeatherSample(kind: store.activeKind ?? store.configuration.kind, time: reduceMotion ? 1 : time)
                }
                .frame(height: 42)
                .clipShape(.rect(cornerRadius: 9))
                .accessibilityLabel("Sample desktop weather")
                .task(id: previewStart) {
                    guard previewStart != nil else { return }
                    do {
                        try await Task.sleep(for: .seconds(6))
                        previewStart = nil
                    } catch {}
                }
            }
            .padding(.bottom, 3)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }
}

private struct DynamicWeatherSample: View {
    let kind: DynamicWeatherKind
    let time: TimeInterval

    var body: some View {
        Canvas { context, size in
            let panel = CGRect(x: size.width * 0.33, y: 20, width: size.width * 0.34, height: 31)
            let rain = kind == .rainy
            let speed = rain ? 65.0 : 19.0
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(kind.accent.opacity(0.09)))
            context.fill(Path(roundedRect: panel, cornerRadius: 6), with: .color(.black.opacity(0.65)))
            let deposits = Path(roundedRect: CGRect(x: panel.minX + 5, y: panel.minY - 1.5,
                                                     width: max(0, panel.width - 10), height: rain ? 1 : 2.4),
                                cornerRadius: 1.3)
            context.fill(deposits, with: .color(kind.accent.opacity(0.49)))
            for index in 0..<(rain ? 54 : 35) {
                let x = Double((index * 73 + 23) % 113) / 113 * size.width
                let height = (x > panel.minX && x < panel.maxX) ? panel.minY : size.height
                let y = (Double(index * 13) + max(0, time) * speed).truncatingRemainder(dividingBy: height + 7) - 5
                guard y >= 0, y < height else { continue }
                if rain {
                    let line = Path { path in
                        path.move(to: CGPoint(x: x - 1.5, y: max(0, y - 7)))
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                    context.stroke(line, with: .color(kind.accent.opacity(index.isMultiple(of: 4) ? 0.73 : 0.35)), lineWidth: 0.7)
                } else {
                    let radius = Double(index % 3 + 1) * 0.7
                    let flake = Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 1.5))
                    context.fill(flake, with: .color(kind.accent.opacity(0.55)))
                }
            }
        }
    }
}
