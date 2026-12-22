import Foundation

enum HomeWidgetSize: String, Codable, CaseIterable, Identifiable {
    case small = "Small", regular = "Regular", wide = "Wide"
    var id: Self { self }
}

struct HomeLayout: Codable, Equatable, Identifiable {
    struct Tile: Codable, Equatable, Identifiable {
        let widget: DashboardWidget
        var size: HomeWidgetSize
        var id: DashboardWidget { widget }

        var width: CGFloat {
            switch size {
            case .small: 112
            case .regular:
                switch widget {
                case .media: 236
                case .agenda: 185
                case .month: 156
                case .focus: 167
                default: 156
                }
            case .wide:
                switch widget {
                case .media: 288
                case .agenda: 230
                case .month: 190
                case .focus: 215
                default: 207
                }
            }
        }
    }

    enum Preset: String, CaseIterable, Identifiable {
        case compact = "Compact", productivity = "Productivity", minimal = "Minimal"
        var id: Self { self }

        var columns: [[Tile]] {
            switch self {
            case .compact:
                [[.init(widget: .media, size: .regular)], [.init(widget: .agenda, size: .regular)],
                 [.init(widget: .camera, size: .small), .init(widget: .focus, size: .small)]]
            case .productivity:
                [[.init(widget: .media, size: .regular)], [.init(widget: .agenda, size: .regular)],
                 [.init(widget: .month, size: .regular)], [.init(widget: .focus, size: .regular)]]
            case .minimal:
                [[.init(widget: .focus, size: .regular)]]
            }
        }

        func makeLayout() -> HomeLayout { HomeLayout(name: rawValue, columns: columns) }
    }

    var id = UUID()
    var name: String
    var columns: [[Tile]]
    var tiles: [Tile] { columns.flatMap { $0 } }
    var idealWidth: CGFloat {
        max(156, columns.reduce(0) { $0 + ($1.map(\.width).max() ?? 0) } + CGFloat(max(0, columns.count - 1)) * 17)
    }
    var isValid: Bool {
        name.count <= 50 && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        Set(tiles.map(\.id)).count == tiles.count &&
        columns.allSatisfy { column in
            (1...2).contains(column.count) &&
            column.allSatisfy { $0.widget.homeSizes.contains($0.size) && (column.count == 1 || $0.size == .small) }
        }
    }

    func contains(_ widget: DashboardWidget) -> Bool { tiles.contains { $0.widget == widget } }

    mutating func place(_ widget: DashboardWidget, before target: DashboardWidget? = nil) {
        guard widget != target else { return }
        if let target, let index = columnIndex(widget), index == columnIndex(target),
           let from = columns[index].firstIndex(where: { $0.widget == widget }),
           let to = columns[index].firstIndex(where: { $0.widget == target }) {
            columns[index].swapAt(from, to)
            return
        }
        let old = tiles.first { $0.widget == widget }
        remove(widget)
        let destination = columns.firstIndex { $0.contains { $0.widget == target } } ?? columns.endIndex
        columns.insert([old ?? Tile(widget: widget, size: .regular)], at: destination)
    }

    mutating func remove(_ widget: DashboardWidget) {
        for index in columns.indices { columns[index].removeAll { $0.widget == widget } }
        columns.removeAll(where: \.isEmpty)
    }

    mutating func resize(_ widget: DashboardWidget, to size: HomeWidgetSize) {
        guard widget.homeSizes.contains(size), let index = columnIndex(widget),
              let row = columns[index].firstIndex(where: { $0.widget == widget }) else { return }
        if columns[index].count == 2 && size != .small {
            columns[index].remove(at: row)
            columns.insert([Tile(widget: widget, size: size)], at: index + row)
        } else { columns[index][row].size = size }
    }

    mutating func shift(_ widget: DashboardWidget, by offset: Int) {
        guard let from = columnIndex(widget), columns.indices.contains(from + offset) else { return }
        columns.swapAt(from, from + offset)
    }

    func canStack(_ widget: DashboardWidget) -> Bool {
        guard let index = columnIndex(widget), index > 0, columns[index].count == 1,
              columns[index - 1].count == 1 else { return false }
        return [columns[index][0], columns[index - 1][0]].allSatisfy { $0.widget.homeSizes.contains(.small) }
    }

    mutating func stack(_ widget: DashboardWidget) {
        guard canStack(widget), let index = columnIndex(widget) else { return }
        var tile = columns.remove(at: index)[0]
        tile.size = .small
        columns[index - 1][0].size = .small
        columns[index - 1].append(tile)
    }

    mutating func unstack(_ widget: DashboardWidget) {
        guard let index = columnIndex(widget), columns[index].count == 2,
              let row = columns[index].firstIndex(where: { $0.widget == widget }) else { return }
        let tile = columns[index].remove(at: row)
        columns.insert([tile], at: index + row)
    }

    func columnIndex(_ widget: DashboardWidget) -> Int? {
        columns.firstIndex { $0.contains { $0.widget == widget } }
    }
}

struct HomeLayouts: Codable, Equatable {
    static let storageKey = "Notch.home.layouts.v1"
    static let limit = 12
    var layouts: [HomeLayout]
    var selected: UUID

    var current: HomeLayout { layouts.first { $0.id == selected } ?? layouts[0] }

    static func load(_ data: Data?, legacy: DashboardLayout) -> HomeLayouts {
        if let data, let value = try? JSONDecoder().decode(Self.self, from: data),
           (1...limit).contains(value.layouts.count), value.layouts.allSatisfy(\.isValid),
           Set(value.layouts.map(\.id)).count == value.layouts.count,
           value.layouts.contains(where: { $0.id == value.selected }) { return value }

        var layouts = HomeLayout.Preset.allCases.map { $0.makeLayout() }
        if legacy != .standard {
            let firstPage = legacy.pages.first(where: { !$0.isEmpty }) ?? []
            if !firstPage.isEmpty {
                layouts.insert(HomeLayout(name: "Previous Layout", columns: firstPage.map {
                    [HomeLayout.Tile(widget: $0.widget, size: $0.wide ? .wide : .regular)]
                }), at: 0)
            }
        }
        return HomeLayouts(layouts: layouts, selected: layouts[0].id)
    }

    mutating func update(_ draft: HomeLayout) {
        guard draft.isValid, let index = layouts.firstIndex(where: { $0.id == draft.id }) else { return }
        layouts[index] = draft
    }

    mutating func add(_ layout: HomeLayout) {
        guard layouts.count < Self.limit, layout.isValid, !layouts.contains(where: { $0.id == layout.id }) else { return }
        layouts.append(layout)
        selected = layout.id
    }

    mutating func remove(_ id: UUID) {
        guard layouts.count > 1 else { return }
        layouts.removeAll { $0.id == id }
        if selected == id { selected = layouts[0].id }
    }
}
