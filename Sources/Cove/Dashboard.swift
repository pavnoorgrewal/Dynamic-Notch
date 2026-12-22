import AppKit
import SwiftUI

enum DashboardWidget: String, Codable, CaseIterable, Identifiable {
    case media, agenda, weather, notes, focus, camera, clipboard, shelf, system, shortcuts, awake, agents, tools, reminders, timer, month
    var id: Self { self }
    var homeSizes: [HomeWidgetSize] {
        self == .media || self == .agenda || self == .month ? [.regular, .wide] : HomeWidgetSize.allCases
    }
    var title: String {
        switch self {
        case .media: "Now Playing"
        case .agenda: "Calendar"
        case .weather: "Weather"
        case .notes: "Notes"
        case .focus: "Focus"
        case .timer: "Timers"
        case .month: "Month"
        case .camera: "Camera"
        case .clipboard: "Clipboard"
        case .shelf: "File Shelf"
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
        case .notes: "note.text"
        case .focus: "moon.fill"
        case .timer: "timer"
        case .month: "calendar"
        case .camera: "camera.fill"
        case .clipboard: "clipboard"
        case .shelf: "folder.fill"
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
        case .weather, .camera, .system, .awake: "System"
        case .shortcuts, .agents: "Automation"
        case .tools: "Utilities"
        }
    }
    var tint: Color {
        switch self {
        case .agenda, .month: Color(red: 1, green: 0.46, blue: 0.45)
        case .media, .focus, .camera: Color(red: 0.72, green: 0.63, blue: 1)
        case .weather, .notes, .awake, .timer: Color(red: 1, green: 0.80, blue: 0.39)
        case .shelf, .tools: Color(red: 0.55, green: 0.74, blue: 1)
        case .clipboard, .system: Color(red: 0.52, green: 0.87, blue: 0.76)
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
        [.media, .agenda, .weather, .notes, .focus, .camera, .clipboard, .tools, .agents, .shelf].map { Tile(widget: $0) },
        [.system, .shortcuts, .awake, .reminders].map { Tile(widget: $0) }, []
    ])

    static let essentials = Self(pages: [
        [.media, .agenda, .focus, .shelf, .clipboard, .reminders].map { Tile(widget: $0) }, [], []
    ])

    static func load(_ data: Data?) -> Self {
        guard let data, let saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.pages.count == pageCount,
              saved.pages.allSatisfy({ $0.reduce(0) { $0 + ($1.wide ? 2 : 1) } <= capacity }) else { return .standard }
        let ids = saved.pages.flatMap { $0.map(\.widget) }
        guard Set(ids).count == ids.count else { return .standard }
        return saved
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

struct DashboardIcon: View {
    let tile: DashboardLayout.Tile
    var unit: CGFloat = 74
    var highlighted = false
    private var tileSide: CGFloat { min(43, unit * 0.69) }
    private var tileRadius: CGFloat { tileSide * 0.26 }

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if tile.widget == .agenda {
                    Text(Date.now, format: .dateTime.day())
                        .font(.system(size: tileSide * 0.45, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                } else {
                    Image(systemName: tile.widget.icon)
                        .font(.system(size: tileSide * 0.43, weight: .medium))
                }
            }
            .foregroundStyle(LinearGradient(colors: [tile.widget.tint.opacity(0.96), tile.widget.tint.opacity(0.69)],
                                            startPoint: .top, endPoint: .bottom))
            .shadow(color: tile.widget.tint.opacity(0.21), radius: 6, y: 2)
            .frame(width: tile.wide ? tileSide + unit : tileSide, height: tileSide)
            .background {
                RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                    .fill(LinearGradient(colors: [tile.widget.tint.opacity(highlighted ? 0.34 : 0.22),
                                                  Color(white: highlighted ? 0.15 : 0.09)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: tileRadius, style: .continuous).strokeBorder(.white.opacity(highlighted ? 0.15 : 0.065))
            }
            .accessibilityHidden(true)
            Text(tile.widget.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(paper.opacity(0.93))
                .lineLimit(1)
        }
        .frame(width: tile.wide ? unit * 2 + 8 : unit, height: tileSide + 20)
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct DashboardView: View {
    @ObservedObject var state: CoveState
    var edit: () -> Void
    var editLibrary: () -> Void = {}
    var settings: (DashboardWidget) -> Void = { _ in }
    @State private var hovered: DashboardWidget?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button {
                    state.dashboardPage = 0
                } label: {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 23, height: 23)
                        .background(.white.opacity(0.055), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("First dashboard page")
                .help("First dashboard page")
                Spacer()
                IconAction("Arrange Widget Library", icon: "arrow.up.arrow.down", diameter: 23, action: editLibrary)
                IconAction("Edit Home", icon: "slider.horizontal.3", diameter: 23, action: edit)
            }
            let layout = state.libraryLayout
            GeometryReader { geometry in
                let unit = min(84, max(45, (geometry.size.width - 32) / 5))
                ScrollView {
                    VStack(spacing: 6) {
                        if layout.pages[state.dashboardPage].isEmpty {
                            Text("This page is empty.").foregroundStyle(muted).padding(24)
                        }
                        ForEach(Array(layout.rows(page: state.dashboardPage).enumerated()), id: \.offset) { _, row in
                            HStack(spacing: 8) {
                                ForEach(row) { tile in
                                    Button { state.openWidget(tile.widget) } label: {
                                        DashboardIcon(tile: tile, unit: unit, highlighted: hovered == tile.widget)
                                    }
                                    .buttonStyle(NotchButtonStyle(radius: 13))
                                    .contextMenu {
                                        if state.homeLayout.contains(tile.widget) {
                                            Button("Remove from Home") { state.setOnHome(tile.widget, included: false) }
                                        } else {
                                            Button("Add to Home") { state.setOnHome(tile.widget, included: true) }
                                        }
                                        Button("Widget Settings") { settings(tile.widget) }
                                    }
                                    .onHover { inside in
                                        if inside { hovered = tile.widget }
                                        else if hovered == tile.widget { hovered = nil }
                                    }
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.bottom, 4)
                }
                .scrollIndicators(.hidden)
                .id(state.dashboardPage)
                .transition(.opacity)
            }
            .animation(reduceMotion ? nil : NotchDesign.routeMotion, value: state.dashboardPage)
            .simultaneousGesture(DragGesture(minimumDistance: 36).onEnded { gesture in
                let move = gesture.translation
                guard abs(move.width) > 1.7 * abs(move.height) else { return }
                state.dashboardPage = min(DashboardLayout.pageCount - 1,
                                          max(0, state.dashboardPage + (move.width < 0 ? 1 : -1)))
            })
            HStack(spacing: 3) {
                ForEach(0..<DashboardLayout.pageCount, id: \.self) { page in
                    Button { state.dashboardPage = page } label: {
                        Capsule().fill(.white.opacity(page == state.dashboardPage ? 0.83 : 0.25))
                            .frame(width: page == state.dashboardPage ? 9 : 4, height: 4)
                            .frame(width: 18, height: 11)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dashboard page \(page + 1)")
                    .accessibilityAddTraits(page == state.dashboardPage ? .isSelected : [])
                }
            }
        }
    }
}

struct DashboardEditor: View {
    @State var draft: DashboardLayout
    @State var page: Int
    let cancel: () -> Void
    let save: (DashboardLayout) -> Void
    @State private var query = ""
    @State private var category = "All"
    @State private var blocked = false
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Widgets").font(.title3.weight(.semibold))
                Spacer()
                Picker("Page", selection: $page) {
                    ForEach(0..<DashboardLayout.pageCount, id: \.self) { Text("Page \($0 + 1)").tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 202)
            }
            ScrollView {
                VStack {
                    ForEach(Array(draft.rows(page: page).enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 8) {
                            ForEach(row) { tile in
                                DashboardIcon(tile: tile)
                                    .overlay(alignment: .topTrailing) {
                                        Button { draft.resize(tile.widget, page: page) } label: {
                                            Image(systemName: tile.wide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                                .font(.caption2)
                                        }.buttonStyle(.borderless).help("Change tile width")
                                    }
                                    .draggable(tile.widget.rawValue)
                                    .dropDestination(for: String.self) { values, _ in place(values.first, before: tile.widget) }
                                    .contextMenu {
                                        Button("Remove") { draft.remove(tile.widget) }
                                        ForEach(0..<DashboardLayout.pageCount, id: \.self) { target in
                                            Button("Move to page \(target + 1)") {
                                                blocked = !draft.place(tile.widget, page: target)
                                            }.disabled(target == page)
                                        }
                                    }
                            }
                        }
                    }
                    Text("Drop a widget here").font(.caption).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        .dropDestination(for: String.self) { values, _ in place(values.first) }
                }.padding(8)
            }
            .frame(height: 193)
            .foregroundStyle(paper)
            .background(ink, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            HStack {
                TextField("Search widgets", text: $query)
                Picker("Category", selection: $category) {
                    ForEach(["All", "Media", "Productivity", "System", "Automation", "Utilities"], id: \.self) { Text($0) }
                }.fixedSize()
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 137))]) {
                    ForEach(DashboardWidget.allCases.filter {
                        (category == "All" || $0.category == category) &&
                            (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))
                    }) { widget in
                        Button { _ = place(widget.rawValue) } label: {
                            HStack(spacing: 7) {
                                Image(systemName: widget.icon)
                                    .foregroundStyle(widget.tint)
                                    .frame(width: 18)
                                Text(widget.title).lineLimit(1)
                            }
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                        .padding(6)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                        .draggable(widget.rawValue)
                    }
                }
            }
            HStack {
                Menu("Presets") {
                    Button("Standard") { draft = .standard; blocked = false }
                    Button("Essentials") { draft = .essentials; blocked = false }
                }.fixedSize()
                Button("Reset…") { confirmReset = true }
                    .confirmationDialog("Reset the dashboard draft?", isPresented: $confirmReset) {
                        Button("Reset", role: .destructive) { draft = .standard; blocked = false }
                    } message: {
                        Text("Choose Done to save the reset.")
                    }
                if blocked { Text("Page is full").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Done") { save(draft) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 552, height: 427)
    }

    private func place(_ value: String?, before: DashboardWidget? = nil) -> Bool {
        guard let value, let widget = DashboardWidget(rawValue: value) else { return false }
        if widget == before { return true }
        let placed = draft.place(widget, page: page, before: before)
        blocked = !placed
        return placed
    }
}
