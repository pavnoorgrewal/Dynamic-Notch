import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ClipKind: String, Codable, CaseIterable, Identifiable {
    case text = "Text", image = "Image", color = "Color", link = "Link", code = "Code", file = "File"
    var id: Self { self }

    static func classify(_ value: String) -> Self {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if colorComponents(text) != nil { return .color }
        if let link = URL(string: text), ["https", "http"].contains(link.scheme?.lowercased() ?? ""),
           link.host != nil, !text.contains(where: \.isWhitespace) { return .link }
        if text.hasPrefix("```") || (text.contains("\n") && ["func ", "import ", "def ", "class ", "const ", "#!/"].contains(where: text.hasPrefix)) {
            return .code
        }
        return .text
    }

    static func colorComponents(_ text: String) -> [Double]? {
        if text.hasPrefix("#"), [4, 7].contains(text.count), let value = UInt32(text.dropFirst(), radix: 16) {
            if text.count == 4 { return [8, 4, 0].map { Double((value >> $0) & 15) / 15 } }
            return [16, 8, 0].map { Double((value >> $0) & 255) / 255 }
        }
        guard text.lowercased().hasPrefix("rgb("), text.hasSuffix(")") else { return nil }
        let values = text.dropFirst(4).dropLast().split(separator: ",").compactMap {
            Double($0.trimmingCharacters(in: .whitespaces))
        }
        guard values.count == 3, values.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return values.map { $0 / 255 }
    }
}

struct ClipboardSettings: View {
    @ObservedObject var store: WorkspaceStore
    @State private var confirming = false

    var body: some View {
        Toggle("Capture clipboard history locally", isOn: $store.capture)
        Toggle("Pause capture", isOn: $store.paused).disabled(!store.capture)
        Stepper("Keep \(store.captureLimit) unstarred captured items", value: $store.captureLimit, in: 10...200, step: 10)
        Picker("Remove unstarred captured clips after", selection: $store.retentionDays) {
            Text("Keep indefinitely").tag(0)
            Text("1 day").tag(1)
            Text("7 days").tag(7)
            Text("30 days").tag(30)
            Text("90 days").tag(90)
        }
        TextField("Excluded app bundle IDs, comma-separated", text: $store.excludedApps)
        Button("Clear Clipboard History…") { confirming = true }
            .confirmationDialog("Clear all locally saved clipboard entries?", isPresented: $confirming) {
                Button("Clear history", role: .destructive) { store.clearHistory() }
            }
    }
}

struct ClipboardPanel: View {
    @ObservedObject var store: WorkspaceStore
    var showsHeader = true
    @State private var query = ""
    @State private var filter = "All"
    @State private var copied: UUID?
    @State private var editing: UUID?
    @State private var tags = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var entries: [WorkspaceClip] {
        store.clips.filter { entry in
            let entryTags = entry.tags ?? []
            let matchesFilter = filter == "All" || (filter == "Favorites" && entry.favorite == true) ||
                filter == entry.category.rawValue || entryTags.contains(filter)
            return matchesFilter && (query.isEmpty || entry.text.localizedCaseInsensitiveContains(query) ||
                entryTags.contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                if showsHeader { Label("Clipboard", systemImage: "clipboard").font(.system(size: 14, weight: .semibold)) }
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
                    TextField("Search", text: $query).textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .accessibilityLabel("Search clipboard")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(NotchButtonStyle())
                            .accessibilityLabel("Clear clipboard search")
                    }
                }
                .padding(.horizontal, 8).frame(height: 25)
                .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))

                Toggle("Capture", isOn: $store.capture).toggleStyle(.switch).controlSize(.small)
                    .font(.system(size: 10, weight: .medium))
                    .help("Save copied content locally")
            }
            filterBar
            if entries.isEmpty {
                EmptyNotice(icon: "clipboard", title: query.isEmpty && filter == "All" ? "No saved clips" : "No matching clips",
                            detail: store.capture ? "Copied content appears here." : "Turn on Capture to save new clipboard entries.")
            } else {
                GeometryReader { geometry in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 9) {
                            ForEach(entries) { entry in
                                card(entry, height: min(142, max(86, geometry.size.height - 4)))
                            }
                        }
                        .padding(.vertical, 2)
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollIndicators(.hidden)
                }
                .id(filter)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: filter)
        .onAppear { store.trimHistory() }
        .alert("Edit tags", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Tags separated by commas", text: $tags)
            Button("Save") {
                if let editing {
                    store.setTags(tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                                  for: editing)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(["All", "Favorites"] + ClipKind.allCases.map(\.rawValue), id: \.self) { name in
                        Button { filter = name } label: {
                            Text(name).font(.system(size: 10, weight: .medium))
                                .foregroundStyle(filter == name ? paper : muted)
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(.white.opacity(filter == name ? 0.17 : 0.055), in: Capsule())
                        }
                        .buttonStyle(NotchButtonStyle(radius: 11))
                        .accessibilityAddTraits(filter == name ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            let tagNames = Set(store.clips.flatMap { $0.tags ?? [] }).sorted()
            if !tagNames.isEmpty {
                Menu(tagNames.contains(filter) ? filter : "Tags") {
                    ForEach(tagNames, id: \.self) { tag in Button(tag) { filter = tag } }
                }.fixedSize()
            }
        }
        .frame(height: 23)
    }

    private func card(_ entry: WorkspaceClip, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.category.rawValue).font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
                Spacer()
                if let date = entry.date { Text(date, style: .relative).font(.caption2).foregroundStyle(muted) }
                IconAction(entry.favorite == true ? "Remove favorite" : "Add favorite",
                           icon: entry.favorite == true ? "star.fill" : "star") { store.toggleFavorite(entry.id) }
            }
            Group {
                if entry.category == .image, let payload = entry.payload, let image = NSImage(data: payload) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: max(20, height - 66))
                        .accessibilityLabel(entry.text)
                } else if entry.category == .color, let rgb = ClipKind.colorComponents(entry.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(Color(red: rgb[0], green: rgb[1], blue: rgb[2]))
                        Text(entry.text).font(.system(.caption, design: .monospaced).bold())
                            .foregroundStyle(0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2] > 0.58 ? .black : .white)
                            .lineLimit(1)
                    }
                    .frame(height: 43)
                } else if entry.category == .link, let host = URL(string: entry.text)?.host() {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(host, systemImage: "link").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(entry.text).font(.system(size: 10)).foregroundStyle(muted).lineLimit(2)
                    }
                } else {
                    Text(entry.category == .file ? (URL(string: entry.text)?.lastPathComponent ?? entry.text) : entry.text)
                        .font(.system(size: 12, design: entry.category == .code ? .monospaced : .default))
                        .lineLimit(4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onDrag { drag(entry) }
            Spacer(minLength: 2)
            Button {
                store.copy(entry)
                copied = entry.id
            } label: {
                Label(copied == entry.id ? "Copied" : "Copy", systemImage: copied == entry.id ? "checkmark" : "document.on.document")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(copied == entry.id ? accent : muted)
                    .contentTransition(.opacity)
            }
            .buttonStyle(NotchButtonStyle())
        }
        .padding(9).frame(width: 146, height: height).coveCard()
        .overlay { RoundedRectangle(cornerRadius: NotchDesign.cardRadius)
            .strokeBorder(accent.opacity(copied == entry.id ? 0.55 : 0)).allowsHitTesting(false) }
        .contextMenu {
            Button("Edit tags…") { tags = (entry.tags ?? []).joined(separator: ", "); editing = entry.id }
            Button("Delete", role: .destructive) { store.remove(entry.id) }
        }
    }

    private func drag(_ entry: WorkspaceClip) -> NSItemProvider {
        if entry.category == .file, let url = URL(string: entry.text) { return NSItemProvider(object: url as NSURL) }
        if entry.category == .image, let data = entry.payload {
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { complete in
                complete(data, nil)
                return nil
            }
            return provider
        }
        return NSItemProvider(object: entry.text as NSString)
    }
}
