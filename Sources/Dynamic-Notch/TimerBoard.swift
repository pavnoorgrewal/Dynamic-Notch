import AppKit
import SwiftUI

struct NamedTimer: Codable, Identifiable {
    var id = UUID()
    let title: String
    let duration: Int
    var remaining: Int
    var deadline: Date?

    var countdown: TimerCountdown {
        get { TimerCountdown(duration: duration, savedRemaining: Double(remaining), deadline: deadline) }
        set { remaining = Int(ceil(newValue.savedRemaining)); deadline = newValue.deadline }
    }

    func seconds(at date: Date) -> Int { countdown.seconds(at: date) }
}

final class TimerBoardStore: ObservableObject {
    private let defaults: UserDefaults
    @Published private(set) var primary: FocusSession
    private var pendingPrimaryWrite: DispatchWorkItem?
    @Published private(set) var timers: [NamedTimer] { didSet { saveNamedTimers() } }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        primary = FocusSession.restore(from: defaults)
        timers = defaults.data(forKey: "Notch.timers")
            .flatMap { try? JSONDecoder().decode([NamedTimer].self, from: $0) } ?? []
        if defaults.object(forKey: "Notch.focusContinueOnRestart") as? Bool == false {
            timers = timers.map { timer in
                guard timer.deadline != nil else { return timer }
                var stopped = timer
                stopped.deadline = nil
                stopped.remaining = timer.duration
                return stopped
            }
            saveNamedTimers()
        } else {
            finishExpired(playSound: false)
        }
    }

    func updatePrimary(_ session: FocusSession, deferPersistence: Bool = false) {
        primary = session
        pendingPrimaryWrite?.cancel()
        if deferPersistence {
            let write = DispatchWorkItem { [weak self] in self?.persistPrimary() }
            pendingPrimaryWrite = write
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: write)
        } else {
            persistPrimary()
        }
    }

    func persistPrimary() {
        pendingPrimaryWrite?.cancel()
        pendingPrimaryWrite = nil
        if let data = try? JSONEncoder().encode(primary) { defaults.set(data, forKey: FocusSession.storageKey) }
    }

    private func saveNamedTimers() {
        if let data = try? JSONEncoder().encode(timers) { defaults.set(data, forKey: "Notch.timers") }
    }

    @discardableResult
    func add(_ name: String, minutes: Int, at now: Date = .now) -> Bool {
        guard timers.count < 12, (1...180).contains(minutes) else { return false }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(55))
        let duration = minutes * 60
        timers.append(NamedTimer(title: clean.isEmpty ? "Timer" : clean, duration: duration,
                                 remaining: duration, deadline: now.addingTimeInterval(Double(duration))))
        return true
    }

    func toggle(_ id: UUID, at now: Date = .now) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        var timer = timers[index]
        timer.countdown.toggle(at: now)
        timers[index] = timer
    }

    func remove(_ id: UUID) { timers.removeAll { $0.id == id } }

    @discardableResult
    func finishExpired(at now: Date = .now, playSound: Bool = true) -> [NamedTimer] {
        let expired = timers.filter { $0.deadline.map { $0 <= now } ?? false }
        guard !expired.isEmpty else { return [] }
        timers = timers.map { item in
            guard let deadline = item.deadline, deadline <= now else { return item }
            var finished = item
            finished.remaining = 0
            finished.deadline = nil
            return finished
        }
        if playSound { playCompletionSound() }
        return expired
    }

    func playCompletionSound() {
        guard defaults.object(forKey: "Notch.focusSoundEnabled") as? Bool ?? true else { return }
        let sound = defaults.string(forKey: "Notch.focusSound").flatMap(FocusSound.init(rawValue:)) ?? .glass
        NSSound(named: NSSound.Name(sound.rawValue))?.play()
    }

    var nextDeadline: Date? { timers.compactMap(\.deadline).min() }

    static func display(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

struct TimerBoard: View {
    @ObservedObject var store: TimerBoardStore
    @State private var name = ""
    @State private var minutes = 5
    @State private var scroll = RulerScrollInput()

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                TextField("Timer name", text: $name).textFieldStyle(.roundedBorder).onSubmit(add)
                TextField("Minutes", value: $minutes, format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 53)
                    .accessibilityLabel("Duration in minutes").onSubmit(add)
                IconAction("Start timer", icon: "play.fill", action: add)
                    .disabled(store.timers.count >= 12 || !(1...180).contains(minutes))
            }
            if (1...180).contains(minutes) {
                FocusRuler(minutes: $minutes, color: peach, large: false, range: 1...180, scroll: scroll)
            }
            if store.timers.isEmpty {
                EmptyNotice(icon: "timer", title: "No named timers", detail: "Named timers can run alongside the main timer.")
            } else {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(store.timers) { timer in
                                let seconds = timer.seconds(at: context.date)
                                HStack(spacing: 7) {
                                    Text(timer.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Spacer()
                                    Text(seconds == 0 ? "Done" : TimerBoardStore.display(seconds))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(timer.deadline == nil ? muted : peach)
                                    IconAction(timer.deadline == nil ? "Start timer" : "Pause timer",
                                               icon: timer.deadline == nil ? "play.fill" : "pause.fill") { store.toggle(timer.id) }
                                    IconAction("Remove timer", icon: "xmark") { store.remove(timer.id) }
                                }
                                .padding(.leading, 7)
                                .background(raised, in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicNotchCard()
    }

    private func add() { if store.add(name, minutes: minutes) { name = "" } }
}
