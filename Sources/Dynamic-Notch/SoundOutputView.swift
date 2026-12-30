import AppKit
import CoreAudio
import SwiftUI

struct OutputSnapshot: Equatable {
    var devices: [OutputDevice] = []
    var selected = AudioDeviceID(0)
    var volume: Double?
    var muted: Bool?

    static func read(devices: () -> [OutputDevice] = AudioSettings.outputs,
                     current: () -> AudioDeviceID = AudioSettings.currentOutput,
                     volume: (AudioDeviceID) -> Double? = AudioSettings.volume,
                     mute: (AudioDeviceID) -> Bool? = AudioSettings.muted) -> Self {
        let available = devices()
        let route = current()
        guard available.contains(where: { $0.id == route }) else { return Self(devices: available) }
        let snapshot = Self(devices: available, selected: route, volume: volume(route), muted: mute(route))
        return route == current() ? snapshot : Self(devices: available)
    }
}

struct SoundOutputView: View {
    @ObservedObject var media: MediaStore
    @AppStorage("Notch.mediaArtwork") private var showsArtwork = true
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    @State private var snapshot = OutputSnapshot()
    @State private var loaded = false
    @State private var message: String?
    @State private var requestedOutput: AudioDeviceID?
    @State private var readGeneration = 0
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                if let track = media.track {
                    if showsArtwork {
                        MediaSourceArtwork(media: media, size: 42, radius: 9, playing: track.playing)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ScrollingTrackTitle(title: track.title, trackIdentity: media.trackIdentity)
                        ScrollingTrackTitle(title: MediaLabels(track).subtitle, size: 11, weight: .regular, height: 15,
                                            trackIdentity: media.trackIdentity)
                            .foregroundStyle(muted)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: ", "))
                }
                Spacer(minLength: 0)
                if showsIndicator, let track = media.track {
                    PlaybackMark(playing: track.playing, color: muted)
                }
                if let muted = snapshot.muted {
                    Button {
                        let id = snapshot.selected
                        guard AudioSettings.currentOutput() == id else {
                            refresh()
                            return
                        }
                        let accepted = AudioSettings.setMuted(!muted, on: id)
                        refresh()
                        message = accepted ? nil : "Couldn’t change mute on this output."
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
                    VStack(spacing: 6) {
                        ForEach(snapshot.devices) { device in
                            let selected = snapshot.selected == device.id
                            OutputRow(device: device, selected: selected, volume: selected ? snapshot.volume : nil,
                                      opaque: opaque, select: { select(device.id) },
                                      adjust: { adjustVolume($0, on: device.id) })
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: min(5, CGFloat(snapshot.devices.count)) * 42 - 6)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .task(id: snapshot.selected) {
            for await _ in AudioSettings.changes(for: snapshot.selected) {
                guard !Task.isCancelled else { return }
                await readOutputs()
            }
        }
        .task(id: requestedOutput) {
            guard let requested = requestedOutput else { return }
            do { try await Task.sleep(for: .seconds(1.25)) } catch { return }
            guard requestedOutput == requested else { return }
            await readOutputs()
            if requestedOutput == requested {
                requestedOutput = nil
                message = "Couldn’t switch to this output."
            }
        }
    }

    private func refresh() {
        Task { await readOutputs() }
    }

    @MainActor private func readOutputs() async {
        readGeneration += 1
        let generation = readGeneration
        let next = await Task.detached(priority: .userInitiated) { OutputSnapshot.read() }.value
        guard !Task.isCancelled, readGeneration == generation else { return }
        if snapshot != next { snapshot = next }
        if requestedOutput == next.selected {
            requestedOutput = nil
            message = nil
        }
        loaded = true
    }

    private func select(_ id: AudioDeviceID) {
        guard requestedOutput == nil, snapshot.selected != id else { return }
        requestedOutput = id
        message = nil
        Task {
            let accepted = await Task.detached(priority: .userInitiated) { AudioSettings.select(id) }.value
            guard requestedOutput == id else { return }
            if !accepted {
                requestedOutput = nil
                message = "Couldn’t switch to this output."
            }
            await readOutputs()
        }
    }

    private func adjustVolume(_ value: Double, on id: AudioDeviceID) {
        guard AudioSettings.currentOutput() == id else {
            refresh()
            return
        }
        if let volume = snapshot.volume, abs(volume - value) < 0.001 { return }
        let accepted = AudioSettings.setVolume(value, on: id)
        if snapshot.selected == id {
            readGeneration += 1
            snapshot.volume = AudioSettings.volume(on: id)
        }
        message = accepted ? nil : "Couldn’t change volume on this output."
    }
}

private struct OutputRow: View {
    let device: OutputDevice
    let selected: Bool
    let volume: Double?
    let opaque: Bool
    let select: () -> Void
    let adjust: (Double) -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool
    @State private var pointerAdjusted = false
    @State private var keyboardMonitor: Any?

    private var showsKeyboardFocus: Bool { focused && !pointerAdjusted }
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        Group {
            if selected, let volume {
                GeometryReader { bounds in
                    rowLabel
                        .background(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.88)).frame(width: bounds.size.width * volume)
                        }
                        .background(.white.opacity(opaque ? 0.84 : 0.65))
                        .clipShape(Capsule())
                        .notchGlass(in: Capsule(), tint: .white.opacity(0.28), interactive: true)
                        .contentShape(Capsule())
                        .gesture(DragGesture(minimumDistance: 4)
                            .onChanged {
                                pointerAdjusted = true
                                adjust(min(1, max(0, $0.location.x / max(1, bounds.size.width))))
                            }
                            .onEnded {
                                pointerAdjusted = true
                                adjust(min(1, max(0, $0.location.x / max(1, bounds.size.width))))
                            })
                }
                .focusable().focused($focused).focusEffectDisabled()
                .overlay {
                    if showsKeyboardFocus { Capsule().strokeBorder(NotchDesign.focus, lineWidth: 2).allowsHitTesting(false) }
                }
                .onAppear {
                    keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                        if event.window is DynamicNotchPanel { pointerAdjusted = false }
                        return event
                    }
                }
                .onDisappear {
                    if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
                    keyboardMonitor = nil
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                    pointerAdjusted = false
                    adjust(min(1, max(0, volume + (press.key == .rightArrow ? 0.05 : -0.05))))
                    return .handled
                }
                .accessibilityRepresentation {
                    Slider(value: Binding(get: { volume }, set: adjust), in: 0...1) {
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
                .accessibilityValue(selected ? "Selected" : "")
            }
        }
        .frame(height: 36)
        .onHover { hovering = $0 }
    }

    private var rowLabel: some View {
        HStack(spacing: 8) {
            Image(systemName: device.symbol).frame(width: 20)
            Text(device.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if selected {
                Image(systemName: volume != nil && (hovering || showsKeyboardFocus) ? "speaker.wave.2.fill" : "checkmark")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .animation(reduceMotion ? nil : NotchMotion.soundOutput, value: hovering || showsKeyboardFocus)
            }
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(selected ? .black : .white)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
