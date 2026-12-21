import AppKit
import SwiftUI

struct NamedTimer: Codable, Identifiable {
    var id = UUID()
    let title: String
    let duration: Int
    var remaining: Int
    var deadline: Date?

    func seconds(at date: Date) -> Int {
        deadline.map { max(0, Int(ceil($0.timeIntervalSince(date)))) } ?? remaining
    }
}

final class TimerBoardStore: ObservableObject {
    private let defaults: UserDefaults
    @Published private(set) var timers: [NamedTimer] {
        didSet {
            if let data = try? JSONEncoder().encode(timers) { defaults.set(data, forKey: "Notch.timers") }
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        timers = defaults.data(forKey: "Notch.timers")
            .flatMap { try? JSONDecoder().decode([NamedTimer].self, from: $0) } ?? []
        finishExpired(playSound: false)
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
        if timer.deadline != nil {
            timer.remaining = timer.seconds(at: now)
            timer.deadline = nil
        } else {
            if timer.remaining == 0 { timer.remaining = timer.duration }
            timer.deadline = now.addingTimeInterval(Double(timer.remaining))
        }
        timers[index] = timer
    }

    func remove(_ id: UUID) { timers.removeAll { $0.id == id } }

    func finishExpired(at now: Date = .now, playSound: Bool = true) {
        guard timers.contains(where: { $0.deadline.map { $0 <= now } ?? false }) else { return }
        timers = timers.map { item in
            guard let deadline = item.deadline, deadline <= now else { return item }
            var finished = item
            finished.remaining = 0
            finished.deadline = nil
            return finished
        }
        if playSound { (NSSound(named: "Glass") ?? NSSound(named: "Ping"))?.play() }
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

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                TextField("Timer name", text: $name).textFieldStyle(.roundedBorder).onSubmit(add)
                Stepper("\(minutes) min", value: $minutes, in: 1...180)
                    .font(.system(size: 11, design: .monospaced)).fixedSize()
                Action("Start timer", icon: "plus", color: peach, action: add).disabled(store.timers.count >= 12)
            }
            if store.timers.isEmpty {
                EmptyNotice(icon: "timer", title: "Set another timer", detail: "Named timers can run alongside a focus session.")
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
        .coveCard()
    }

    private func add() { if store.add(name, minutes: minutes) { name = "" } }
}
