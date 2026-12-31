import AppKit
import SwiftUI

enum DashboardWidget: String, Codable, CaseIterable, Identifiable {
    case media, agenda, weather, notes, focus, camera, clipboard, shelf, system, shortcuts, awake, agents, tools, reminders, timer, month, dynamicWeather
    static let visibleCases = allCases.filter {
        $0 != .focus && $0 != .month && $0 != .agents && $0 != .shortcuts && $0 != .tools
    }
    static let removedWidgets: Set<DashboardWidget> = [.agents, .shortcuts, .tools]
    var id: Self { self }
    var homeSizes: [HomeWidgetSize] {
        self == .media || self == .agenda || self == .month ? [.regular, .wide] : HomeWidgetSize.allCases
    }
    var title: String {
        switch self {
        case .media: "Now Playing"
        case .agenda: "Calendar"
        case .weather: "Weather"
        case .dynamicWeather: "Dynamic Weather"
        case .notes: "Notes"
        case .focus: "Focus"
        case .timer: "Timer"
        case .month: "Month"
        case .camera: "Camera"
        case .clipboard: "Clipboard"
        case .shelf: "Drop Box"
        case .system: "System Monitor"
        case .shortcuts: "Shortcuts"
        case .awake: "Stay Awake"
        case .agents: "Agents"
        case .tools: "Tools"
        case .reminders: "Reminders"
        }
    }
    var icon: String {
        switch self {
        case .media: "music.note"
        case .agenda: "calendar"
        case .weather: "cloud.sun.fill"
        case .dynamicWeather: "cloud.drizzle.fill"
        case .notes: "note.text"
        case .focus: "moon.fill"
        case .timer: "timer"
        case .month: "calendar"
        case .camera: "camera.fill"
        case .clipboard: "clipboard"
        case .shelf: "tray.fill"
        case .system: "chart.xyaxis.line"
        case .shortcuts: "square.stack"
        case .awake: "cup.and.saucer"
        case .agents: "terminal"
        case .tools: "wrench.and.screwdriver"
        case .reminders: "checklist"
        }
    }
    var category: String {
        switch self {
        case .media: "Media"
        case .agenda, .notes, .focus, .clipboard, .shelf, .reminders, .timer, .month: "Productivity"
        case .weather, .dynamicWeather, .camera, .system, .awake: "System"
        case .shortcuts, .agents: "Automation"
        case .tools: "Utilities"
        }
    }
    var tint: Color {
        switch self {
        case .agenda, .month: Color(nsColor: .systemRed)
        case .focus: FocusMode.focus.tint
        case .media: Color(nsColor: .systemPurple)
        case .camera: NotchDesign.camera
        case .timer: FocusMode.timerTint
        case .weather, .dynamicWeather: NotchDesign.weather
        case .notes: NotchDesign.notes
        case .awake: Color(nsColor: .systemOrange)
        case .shelf, .tools: Color(nsColor: .systemBlue)
        case .clipboard: NotchDesign.clipboard
        case .system: NotchDesign.system
        case .shortcuts, .agents, .reminders: Color(red: 0.88, green: 0.87, blue: 1)
        }
    }
}

struct DashboardLayout: Codable, Equatable {
    struct Tile: Codable, Identifiable, Equatable {
        var id: DashboardWidget { widget }
        let widget: DashboardWidget
        var wide = false
    }

    static let pageCount = 3
    static let capacity = 10
    var pages: [[Tile]]

    static let standard = Self(pages: [
        [.media, .agenda, .weather, .notes, .timer, .camera, .clipboard, .shelf, .system, .awake].map { Tile(widget: $0) },
        [.reminders].map { Tile(widget: $0) }, []
    ])

    static let essentials = Self(pages: [
        [.media, .agenda, .timer, .shelf, .clipboard, .reminders].map { Tile(widget: $0) }, [], []
    ])

    var isValid: Bool {
        let ids = pages.flatMap { $0.map(\.widget) }
        return pages.count == Self.pageCount && Set(ids).count == ids.count &&
            pages.allSatisfy { $0.reduce(0) { $0 + ($1.wide ? 2 : 1) } <= Self.capacity }
    }

    static func load(_ data: Data?) -> Self {
        guard let data, let saved = try? JSONDecoder().decode(Self.self, from: data), saved.isValid else { return .standard }
        return saved.migratingRemovedWidgets().migratingTimer().migratingCalendar()
    }

    func migratingRemovedWidgets() -> Self {
        Self(pages: pages.map { page in
            page.filter { !DashboardWidget.removedWidgets.contains($0.widget) }
        })
    }

    func migratingTimer() -> Self {
        var usedTimer = false
        return Self(pages: pages.map { page in
            page.compactMap { tile in
                guard tile.widget == .focus || tile.widget == .timer else { return tile }
                guard !usedTimer else { return nil }
                usedTimer = true
                return Tile(widget: .timer, wide: tile.wide)
            }
        })
    }

    func migratingCalendar() -> Self {
        func isCalendar(_ tile: Tile) -> Bool { tile.widget == .agenda || tile.widget == .month }
        guard let firstPage = pages.firstIndex(where: { $0.contains(where: isCalendar) }) else { return self }
        let widePage = pages.firstIndex { $0.contains { isCalendar($0) && $0.wide } }
        let occupied = pages[firstPage].filter { !isCalendar($0) }.reduce(0) { $0 + ($1.wide ? 2 : 1) }
        // If the early page has no room for a wide Calendar, keep the original wide placement.
        let wideInOriginalSlot = widePage != nil && occupied + 2 > Self.capacity
        let destination = wideInOriginalSlot ? (widePage ?? firstPage) : firstPage
        var placed = false
        return Self(pages: pages.enumerated().map { pageIndex, page in
            page.compactMap { tile in
                guard isCalendar(tile) else { return tile }
                guard pageIndex == destination, !placed, !wideInOriginalSlot || tile.wide else { return nil }
                placed = true
                return Tile(widget: .agenda, wide: widePage != nil)
            }
        })
    }

    @discardableResult
    mutating func place(_ widget: DashboardWidget, page: Int, before target: DashboardWidget? = nil) -> Bool {
        guard pages.indices.contains(page), widget != target else { return false }
        var candidate = self
        let tile = pages.lazy.flatMap { $0 }.first { $0.widget == widget } ?? Tile(widget: widget)
        candidate.remove(widget)
        let size = candidate.pages[page].reduce(0) { $0 + ($1.wide ? 2 : 1) }
        guard size + (tile.wide ? 2 : 1) <= Self.capacity else { return false }
        let position = candidate.pages[page].firstIndex { $0.widget == target } ?? candidate.pages[page].endIndex
        candidate.pages[page].insert(tile, at: position)
        self = candidate
        return true
    }

    mutating func remove(_ widget: DashboardWidget) {
        for page in pages.indices { pages[page].removeAll { $0.widget == widget } }
    }

    mutating func resize(_ widget: DashboardWidget, page: Int) {
        guard let position = pages[page].firstIndex(where: { $0.widget == widget }) else { return }
        let used = pages[page].reduce(0) { $0 + ($1.wide ? 2 : 1) }
        if pages[page][position].wide || used < Self.capacity { pages[page][position].wide.toggle() }
    }

    func rows(page: Int) -> [[Tile]] {
        pages[page].reduce(into: [[Tile]]()) { rows, tile in
            let width = tile.wide ? 2 : 1
            let used = rows.last?.reduce(0) { $0 + ($1.wide ? 2 : 1) } ?? 5
            if used + width > 5 { rows.append([tile]) }
            else { rows[rows.count - 1].append(tile) }
        }
    }
}

struct DashboardGlyph: View {
    let widget: DashboardWidget
    let side: CGFloat

    var body: some View {
        switch widget {
        case .agenda, .month:
            VStack(spacing: 4) {
                Rectangle().fill(LinearGradient(colors: [widget.tint, .red.opacity(0.72)],
                                                 startPoint: .top, endPoint: .bottom))
                    .frame(height: side * 0.24)
                Text(Date.now, format: .dateTime.day())
                    .font(.system(size: side * 0.46, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
        case .notes:
            VStack(spacing: 5) {
                Rectangle().fill(widget.tint).frame(height: side * 0.20)
                ForEach(0..<3) { index in
                    Capsule().fill(.white.opacity(0.43)).frame(width: side * (index == 2 ? 0.37 : 0.59), height: 1.5)
                }
                Spacer(minLength: 0)
            }
        case .weather:
            Image(systemName: "cloud.sun.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white.opacity(0.91), widget.tint)
                .font(.system(size: side * 0.51, weight: .medium))
        case .camera:
            ZStack {
                Circle().fill(.black).overlay { Circle().strokeBorder(.white.opacity(0.30), lineWidth: 1) }
                Circle().fill(RadialGradient(colors: [widget.tint, .indigo, .black],
                                              center: .topLeading, startRadius: 1, endRadius: side * 0.52))
                    .padding(4)
                Circle().fill(.white.opacity(0.90)).frame(width: 4, height: 4).offset(x: -5, y: -5)
            }
            .frame(width: side * 0.70, height: side * 0.70)
        default:
            Image(systemName: widget.icon)
                .font(.system(size: side * 0.48, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(widget.tint)
        }
    }
}
