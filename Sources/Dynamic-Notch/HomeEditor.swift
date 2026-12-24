import SwiftUI
import UniformTypeIdentifiers

struct HomeEditor: View {
    @ObservedObject var state: DynamicNotchState
    @State var draft: HomeLayouts
    let cancel: () -> Void
    let save: (HomeLayouts) -> Void
    @State private var query = ""
    @State private var confirmsReset = false
    @State private var confirmsDelete = false
    @State private var hoveredDrop: DashboardWidget?
    @State private var endDrop = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: Binding<String> {
        Binding(get: { draft.current.name }, set: { name in
            guard let index = draft.layouts.firstIndex(where: { $0.id == draft.selected }) else { return }
            draft.layouts[index].name = String(name.prefix(50))
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Picker("Layout", selection: $draft.selected) {
                    ForEach(draft.layouts) { Text($0.name).tag($0.id) }
                }
                .frame(maxWidth: 255)
                TextField("Layout name", text: name).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Layout name")
                Menu {
                    Button("Duplicate Layout", action: duplicate)
                    Divider()
                    ForEach(HomeLayout.Preset.allCases) { preset in
                        Button("New " + preset.rawValue) {
                            var layout = preset.makeLayout()
                            layout.name = nextName(layout.name)
                            draft.add(layout)
                        }
                    }
                } label: { Label("New Layout", systemImage: "plus") }
                    .disabled(draft.layouts.count >= HomeLayouts.limit)
            }

            HomeComposition(state: state, layout: draft.current, interactive: false)
                .frame(height: 121)
                .padding(12)
                .environment(\.colorScheme, .dark)
                .foregroundStyle(paper)
                .background {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(colors: [.black, ink, Color(red: 0.09, green: 0.11, blue: 0.17)],
                                             startPoint: .top, endPoint: .bottom))
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityLabel("Live Home preview")
                .animation(reduceMotion ? nil : NotchDesign.routeMotion, value: draft.current)

            Text("On Home").font(.system(size: 12, weight: .semibold))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 7) {
                    ForEach(draft.current.columns.compactMap { $0.first }) { first in
                        if let index = draft.current.columnIndex(first.widget) {
                            VStack(spacing: 4) {
                                ForEach(draft.current.columns[index]) { tile in
                                    editorTile(tile, index: index)
                                }
                            }
                            .padding(5)
                            .background(.quaternary.opacity(0.50), in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                    Label("Drop here", systemImage: "plus")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(width: 91, height: 58)
                        .background(endDrop ? Color.accentColor.opacity(0.19) : Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 9))
                        .dropDestination(for: String.self) { values, _ in place(values.first) } isTargeted: {
                            endDrop = $0
                        }
                        .accessibilityLabel("Drop at end of Home")
                }
                .padding(.bottom, 5)
                .animation(reduceMotion ? nil : NotchMotion.selection, value: draft.current.columns)
            }.frame(height: 76)

            HStack {
                Text("Widget Gallery").font(.system(size: 12, weight: .semibold))
                Spacer()
                TextField("Search widgets", text: $query)
                    .textFieldStyle(.roundedBorder).frame(width: 190)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 133), spacing: 7)], spacing: 7) {
                    ForEach(DashboardWidget.visibleCases.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { widget in
                        let included = draft.current.contains(widget)
                        Button {
                            if !included { change { $0.place(widget) } }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: widget.icon)
                                    .foregroundStyle(included ? Color.secondary : widget.tint)
                                    .frame(width: 17)
                                Text(widget.title).lineLimit(1)
                                Spacer(minLength: 0)
                                if included { Image(systemName: "checkmark").font(.system(size: 9)) }
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8).frame(height: 28)
                            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .draggable(widget.rawValue)
                        .help(included ? "Already on Home" : "Add " + widget.title)
                    }
                }
            }.frame(minHeight: 90)

            HStack {
                Menu("Restore Preset") {
                    ForEach(HomeLayout.Preset.allCases) { preset in
                        Button(preset.rawValue) { change { $0.columns = preset.columns } }
                    }
                }.fixedSize()
                Button("Reset Home…") { confirmsReset = true }
                Button("Delete Layout…") { confirmsDelete = true }.disabled(draft.layouts.count <= 1)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Use as Home") { save(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.layouts.allSatisfy(\.isValid))
            }
        }
        .padding(18)
        .frame(width: 862, height: 488)
        .confirmationDialog("Restore the Compact arrangement?", isPresented: $confirmsReset) {
            Button("Restore Compact", role: .destructive) { change { $0.columns = HomeLayout.Preset.compact.columns } }
        }
        .confirmationDialog("Delete the selected layout?", isPresented: $confirmsDelete) {
            Button("Delete Layout", role: .destructive) { draft.remove(draft.selected) }
        }
    }

    private func editorTile(_ tile: HomeLayout.Tile, index: Int) -> some View {
        Menu {
            ForEach(tile.widget.homeSizes) { size in
                Button {
                    change { $0.resize(tile.widget, to: size) }
                } label: {
                    if size == tile.size { Label(size.rawValue, systemImage: "checkmark") }
                    else { Text(size.rawValue) }
                }
            }
            Divider()
            Button("Move Left") { change { $0.shift(tile.widget, by: -1) } }.disabled(index == 0)
            Button("Move Right") { change { $0.shift(tile.widget, by: 1) } }.disabled(index == draft.current.columns.count - 1)
            if draft.current.columns[index].count == 2 {
                Button("Unstack") { change { $0.unstack(tile.widget) } }
            } else {
                Button("Stack with Previous") { change { $0.stack(tile.widget) } }.disabled(!draft.current.canStack(tile.widget))
            }
            Divider()
            Button("Remove from Home", role: .destructive) { change { $0.remove(tile.widget) } }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: tile.widget.icon).foregroundStyle(tile.widget.tint)
                Text(tile.widget.title).lineLimit(1)
            }
            .font(.system(size: 11, weight: .medium))
            .frame(width: 104, height: 23, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .background(hoveredDrop == tile.widget ? Color.accentColor.opacity(0.17) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
        .draggable(tile.widget.rawValue)
        .dropDestination(for: String.self) { values, _ in place(values.first, before: tile.widget) } isTargeted: { targeted in
            if targeted { hoveredDrop = tile.widget }
            else if hoveredDrop == tile.widget { hoveredDrop = nil }
        }
    }

    private func change(_ action: (inout HomeLayout) -> Void) {
        guard let index = draft.layouts.firstIndex(where: { $0.id == draft.selected }) else { return }
        action(&draft.layouts[index])
    }

    private func place(_ value: String?, before target: DashboardWidget? = nil) -> Bool {
        guard let value, let widget = DashboardWidget(rawValue: value), widget != target else { return false }
        change { $0.place(widget, before: target) }
        return true
    }

    private func duplicate() {
        var layout = draft.current
        layout.id = UUID()
        layout.name = nextName(layout.name)
        draft.add(layout)
    }

    private func nextName(_ base: String) -> String {
        let names = Set(draft.layouts.map(\.name))
        let stem = String(base.prefix(44))
        if !names.contains(stem) { return stem }
        return (2...HomeLayouts.limit + 1).map { "\(stem) \($0)" }.first { !names.contains($0) } ?? stem
    }
}
