import AppKit
import SwiftUI

enum DashboardWidget: String, Codable, CaseIterable, Identifiable {
    case media, agenda, weather, notes, focus, camera, clipboard, shelf, system, shortcuts, awake, agents, tools, reminders, timer, month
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
        case .weather, .camera, .system, .awake: "System"
        case .shortcuts, .agents: "Automation"
        case .tools: "Utilities"
        }
    }
    var tint: Color {
        switch self {
        case .agenda, .month: Color(nsColor: .systemRed)
        case .focus: FocusMode.focus.tint
        case .media, .camera: Color(nsColor: .systemPurple)
        case .timer: FocusMode.timerTint
        case .weather: Color(nsColor: .systemBlue)
        case .notes: Color(nsColor: .systemYellow)
        case .awake: Color(nsColor: .systemOrange)
        case .shelf, .tools: Color(nsColor: .systemBlue)
        case .clipboard: Color(nsColor: .systemTeal)
        case .system: Color(nsColor: .systemGreen)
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
        return saved.migratingTimer().migratingCalendar().migratingRemovedWidgets()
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
        let hasWideCalendar = pages.flatMap { $0 }.contains { ($0.widget == .agenda || $0.widget == .month) && $0.wide }
        var placed = false
        return Self(pages: pages.map { page in
            page.compactMap { tile in
                guard tile.widget == .agenda || tile.widget == .month else { return tile }
                guard !placed else { return nil }
                placed = true
                return Tile(widget: .agenda, wide: hasWideCalendar || tile.wide)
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

struct DashboardIcon: View {
    let tile: DashboardLayout.Tile
    var unit: CGFloat = 74
    var highlighted = false
    var showsLabel = true
    @Environment(\.colorSchemeContrast) private var contrast

    private var side: CGFloat { min(49, unit * 0.72) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: side * 0.27, style: .continuous) }

    var body: some View {
        VStack(spacing: 6) {
            DashboardGlyph(widget: tile.widget, side: side)
                .frame(width: tile.wide ? side + unit : side, height: side)
                .background {
                    shape.fill(LinearGradient(colors: [Color(white: 0.21), Color(white: 0.095), .black],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.fill(tile.widget.tint.opacity(highlighted ? 0.17 : 0.045))
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(highlighted || contrast == .increased ? 0.38 : 0.21),
                                                                .white.opacity(0.075)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.22), radius: 3, y: 2)
                .accessibilityHidden(true)

            if showsLabel {
                Text(tile.widget.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(paper)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .frame(width: tile.wide ? unit * 2 + 8 : unit, height: side + (showsLabel ? 19 : 8))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel(tile.widget.title)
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

struct DashboardView: View {
    @ObservedObject var state: DynamicNotchState
    var edit: () -> Void
    var editLibrary: () -> Void = {}
    var settings: (DashboardWidget) -> Void = { _ in }
    @State private var hovered: DashboardWidget?
    @Environment(\.notchMotionReduced) private var reduceMotion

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
                let unit = min(86, max(34, (geometry.size.width - 36) / 5))
                ScrollView {
                    VStack(spacing: 6) {
                        if layout.pages[state.dashboardPage].isEmpty {
                            Text("This page is empty.").foregroundStyle(muted).padding(24)
                        }
                        ForEach(Array(layout.rows(page: state.dashboardPage).enumerated()), id: \.offset) { _, row in
                            HStack(spacing: 8) {
                                ForEach(row) { tile in
                                    Button { settings(tile.widget) } label: {
                                        DashboardIcon(tile: tile, unit: unit, highlighted: hovered == tile.widget,
                                                      showsLabel: state.experience.libraryLabels)
                                    }
                                    .buttonStyle(NotchButtonStyle(radius: 13))
                                    .accessibilityLabel(tile.widget.title)
                                    .help(tile.widget.title)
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
                                    .animation(reduceMotion ? nil : NotchMotion.hover, value: hovered)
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
            .animation(reduceMotion || state.experience.reduceMotion ? nil : NotchDesign.routeMotion, value: state.dashboardPage)
            .simultaneousGesture(DragGesture(minimumDistance: 36).onEnded { gesture in
                let move = gesture.translation
                guard state.experience.navigationGestures, abs(move.width) > 1.7 * abs(move.height) else { return }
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
                    ForEach(DashboardWidget.visibleCases.filter {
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
