import AppKit
import CoreAudio
import SwiftUI

private struct OutputSnapshot {
    var devices: [OutputDevice] = []
    var selected = AudioDeviceID(0)
    var volume: Double?
    var muted: Bool?

    static func read() async -> Self {
        let selected = AudioSettings.currentOutput()
        return Self(devices: AudioSettings.outputs(), selected: selected,
                    volume: AudioSettings.volume(on: selected), muted: AudioSettings.muted(on: selected))
    }
}

struct SoundOutputView: View {
    var track: MediaTrack?
    var artwork: NSImage?
    @State private var snapshot = OutputSnapshot()
    @State private var loaded = false
    @State private var message: String?
    @State private var editing: AudioDeviceID?
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                if let track {
                    NotchArtwork(image: artwork, size: 32, radius: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        ScrollingTrackTitle(title: track.title)
                        Text(track.artist).font(NotchDesign.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: ", "))
                }
                Spacer()
                if let muted = snapshot.muted {
                    Button {
                        let id = snapshot.selected
                        guard AudioSettings.currentOutput() == id else { return }
                        if AudioSettings.setMuted(!muted, on: id) { snapshot.muted = !muted }
                        else { message = "Couldn’t change mute on this output." }
                    } label: {
                        Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2")
                            .frame(width: 22, height: 22)
                    }
                    .accessibilityLabel(muted ? "Unmute output" : "Mute output")
                    .help(muted ? "Unmute output" : "Mute output")
                }
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                } label: { Image(systemName: "gearshape").frame(width: 22, height: 22) }
                .accessibilityLabel("Sound Settings").help("Sound Settings")
            }
            .buttonStyle(.plain)
            if snapshot.devices.isEmpty {
                Text(loaded ? "No available outputs" : "Finding outputs…")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(snapshot.devices) { device in
                            let selected = snapshot.selected == device.id
                            OutputRow(device: device, selected: selected, volume: selected ? snapshot.volume : nil,
                                      opaque: opaque, select: {
                                message = AudioSettings.select(device.id) ? nil : "Couldn’t switch to this output."
                            }, adjust: { value, finished in
                                guard snapshot.selected == device.id, AudioSettings.currentOutput() == device.id else {
                                    editing = nil
                                    return
                                }
                                editing = finished ? nil : device.id
                                if AudioSettings.setVolume(value, on: device.id) {
                                    snapshot.volume = value
                                    message = nil
                                } else {
                                    editing = nil
                                    message = "This output controls its own volume."
                                }
                            })
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .frame(maxHeight: min(6, CGFloat(snapshot.devices.count)) * 39 - 5)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .task(id: snapshot.selected) {
            for await _ in AudioSettings.changes(for: snapshot.selected) {
                var next = await OutputSnapshot.read()
                guard !Task.isCancelled else { return }
                if editing == next.selected { next.volume = snapshot.volume }
                if next.selected != snapshot.selected { editing = nil; message = nil }
                snapshot = next
                loaded = true
            }
        }
    }
}

private struct OutputRow: View {
    let device: OutputDevice
    let selected: Bool
    let volume: Double?
    let opaque: Bool
    let select: () -> Void
    let adjust: (Double, Bool) -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        Group {
            if selected, let volume {
                GeometryReader { bounds in
                    rowLabel
                        .background(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.83)).frame(width: bounds.size.width * volume)
                        }
                        .background(Color(white: 0.66).opacity(opaque ? 1 : 0.82))
                        .clipShape(Capsule())
                        .notchGlass(in: Capsule(), tint: .white.opacity(0.28), interactive: true)
                        .contentShape(Capsule())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { adjust(min(1, max(0, $0.location.x / bounds.size.width)), false) }
                            .onEnded { adjust(min(1, max(0, $0.location.x / bounds.size.width)), true) })
                }
                .focusable().focused($focused).focusEffectDisabled()
                .overlay { if focused { Capsule().strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }
                .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                    adjust(min(1, max(0, volume + (press.key == .rightArrow ? 0.05 : -0.05))), true)
                    return .handled
                }
                .accessibilityRepresentation {
                    Slider(value: Binding(get: { volume }, set: { adjust($0, true) }), in: 0...1) {
                        Text("\(device.name) volume")
                    }.accessibilityValue(volume.formatted(.percent.precision(.fractionLength(0))))
                }
            } else {
                Button(action: select) {
                    rowLabel
                        .background(.white.opacity(selected ? 0.72 : hovering ? 0.12 : 0.02), in: Capsule())
                        .notchGlass(in: Capsule(), interactive: true)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityLabel(device.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(height: 34)
        .onHover { hovering = $0 }
    }

    private var rowLabel: some View {
        HStack(spacing: 8) {
            Image(systemName: device.symbol).frame(width: 20)
            Text(device.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if selected {
                Image(systemName: volume != nil && (hovering || focused) ? "speaker.wave.2.fill" : "checkmark")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .animation(reduceMotion ? nil : NotchMotion.soundOutput, value: hovering || focused)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(selected ? .black : .white)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
