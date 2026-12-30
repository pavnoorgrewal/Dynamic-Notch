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
    @State private var copied: UUID?
    @State private var editing: UUID?
    @State private var tags = ""
    @Environment(\.notchMotionReduced) private var reduceMotion

    private var entries: [WorkspaceClip] {
        store.clips.filter { entry in
            let entryTags = entry.tags ?? []
            let matchesFilter = store.clipboardFilter == "All" || (store.clipboardFilter == "Favorites" && entry.favorite == true) ||
                store.clipboardFilter == entry.category.rawValue || entryTags.contains(store.clipboardFilter)
            return matchesFilter && (store.clipboardQuery.isEmpty || entry.text.localizedCaseInsensitiveContains(store.clipboardQuery) ||
                entryTags.contains { $0.localizedCaseInsensitiveContains(store.clipboardQuery) })
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                if showsHeader { Label("Clipboard", systemImage: "clipboard").font(.system(size: 14, weight: .semibold)) }
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
                    TextField("Search", text: $store.clipboardQuery).textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .accessibilityLabel("Search clipboard")
                    if !store.clipboardQuery.isEmpty {
                        Button { store.clipboardQuery = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(NotchButtonStyle())
                            .accessibilityLabel("Clear clipboard search")
                    }
                }
                .padding(.horizontal, 8).frame(height: 23)
                .notchGlass(in: Capsule(), tint: NotchDesign.clipboard.opacity(0.12))

                Toggle("Capture", isOn: $store.capture).toggleStyle(.switch).controlSize(.small)
                    .font(NotchDesign.caption)
                    .disabled(!store.captureAvailable)
                    .help("Save copied content locally. Pause and retention are in Clipboard Settings.")
            }
            filterBar
            ZStack {
                if entries.isEmpty {
                    EmptyNotice(icon: "clipboard", title: store.clipboardQuery.isEmpty && store.clipboardFilter == "All" ? "No saved clips" : "No matching clips",
                                detail: emptyMessage, tint: NotchDesign.clipboard)
                        .transition(reduceMotion ? .identity : .opacity)
                } else {
                    GeometryReader { geometry in
                        let height = min(132, max(0, geometry.size.height - 4))
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 9) {
                                ForEach(entries) { entry in
                                    Group {
                                        if height >= 78 { card(entry, height: height) }
                                        else { compactCard(entry, height: height) }
                                    }
                                    .transition(reduceMotion ? .identity : NotchMotion.itemRemoval)
                                }
                            }
                            .padding(.vertical, 2)
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.viewAligned)
                        .scrollIndicators(.hidden)
                    }
                    .id(store.clipboardFilter)
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: store.clipboardFilter)
        .onAppear { store.trimHistory() }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = nil
        }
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

    private var emptyMessage: String {
        if !store.clipboardQuery.isEmpty || store.clipboardFilter != "All" { return "Try another search or filter." }
        if !store.captureAvailable { return "Enable Clipboard in Settings to capture new clips." }
        if store.paused && store.capture { return "Capture is paused in Clipboard Settings." }
        return store.isCapturing ? "Copied content appears here." : "Turn on Capture to save new clipboard entries."
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(["All", "Favorites"] + ClipKind.allCases.map(\.rawValue), id: \.self) { name in
                        Button { store.clipboardFilter = name } label: {
                            Text(name).font(.system(size: 10, weight: .medium))
                                .foregroundStyle(store.clipboardFilter == name ? paper : muted)
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(.white.opacity(store.clipboardFilter == name ? 0.17 : 0.055), in: Capsule())
                        }
                        .buttonStyle(NotchButtonStyle(radius: 11))
                        .accessibilityAddTraits(store.clipboardFilter == name ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            let tagNames = Set(store.clips.flatMap { $0.tags ?? [] }).sorted()
            if !tagNames.isEmpty {
                Menu(tagNames.contains(store.clipboardFilter) ? store.clipboardFilter : "Tags") {
                    ForEach(tagNames, id: \.self) { tag in Button(tag) { store.clipboardFilter = tag } }
                }.fixedSize()
            }
        }
        .frame(height: 23)
    }

    private func card(_ entry: WorkspaceClip, height: CGFloat) -> some View {
        let width: CGFloat = 132
        let previewHeight = height - 27
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                preview(entry, width: width - ItemRemovalButton.hitSize, height: previewHeight)
                    .frame(width: width - ItemRemovalButton.hitSize, height: previewHeight)
                    .clipped()
                    .contentShape(Rectangle())
                    .onDrag { drag(entry) }
                removalButton(entry)
            }
            HStack(spacing: 4) {
                Text(entry.category.rawValue).font(.system(size: 10, weight: .medium))
                if let date = entry.date {
                    Text(date, style: .relative).font(.system(size: 9)).lineLimit(1)
                }
                Spacer(minLength: 1)
                clipActions(entry)
            }
            .foregroundStyle(muted)
            .padding(.horizontal, 6)
            .frame(height: 27)
        }
        .frame(width: width, height: height)
        .background(NotchDesign.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12)
            .strokeBorder(NotchDesign.clipboard.opacity(copied == entry.id ? 0.45 : 0)).allowsHitTesting(false) }
        .contextMenu { clipMenu(entry) }
    }

    private func compactCard(_ entry: WorkspaceClip, height: CGFloat) -> some View {
        let summary = switch entry.category {
        case .file: URL(string: entry.text)?.lastPathComponent ?? entry.text
        case .link: URL(string: entry.text)?.host() ?? entry.text
        default: entry.text
        }
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(summary).font(NotchDesign.caption).foregroundStyle(paper).lineLimit(1)
                if height >= 31 {
                    Text(entry.category.rawValue)
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onDrag { drag(entry) }
            clipActions(entry)
        }
        .padding(.horizontal, 7)
        .frame(width: 153 - ItemRemovalButton.hitSize, height: height)
        .frame(width: 153, alignment: .leading)
        .overlay(alignment: .topTrailing) { removalButton(entry) }
        .background(NotchDesign.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contextMenu { clipMenu(entry) }
    }

    private func removalButton(_ entry: WorkspaceClip) -> some View {
        ItemRemovalButton(title: "Remove from Clipboard History") { remove(entry.id) }
    }

    private func remove(_ id: UUID) {
        withAnimation(reduceMotion ? nil : NotchMotion.selection) { store.remove(id) }
    }

    @ViewBuilder private func clipActions(_ entry: WorkspaceClip) -> some View {
        IconAction(entry.favorite == true ? "Remove favorite" : "Add favorite",
                   icon: entry.favorite == true ? "star.fill" : "star", diameter: 20) {
            store.toggleFavorite(entry.id)
        }
        IconAction(copied == entry.id ? "Copied" : "Copy",
                   icon: copied == entry.id ? "checkmark" : "document.on.document", diameter: 20) {
            store.copy(entry)
            copied = entry.id
        }
    }

    @ViewBuilder private func clipMenu(_ entry: WorkspaceClip) -> some View {
        Button("Edit tags…") {
            tags = (entry.tags ?? []).joined(separator: ", ")
            editing = entry.id
        }
        Button("Delete", role: .destructive) { remove(entry.id) }
    }

    @ViewBuilder private func preview(_ entry: WorkspaceClip, width: CGFloat, height: CGFloat) -> some View {
        if entry.category == .image, let payload = entry.payload, let image = NSImage(data: payload) {
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: width, height: height)
                .accessibilityLabel(entry.text)
        } else if entry.category == .color, let rgb = ClipKind.colorComponents(entry.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            ZStack {
                Color(red: rgb[0], green: rgb[1], blue: rgb[2])
                Text(entry.text).font(.system(.caption, design: .monospaced).bold())
                    .foregroundStyle(0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2] > 0.48 ? .black : .white)
                    .lineLimit(1)
            }
        } else if entry.category == .link, let host = URL(string: entry.text)?.host() {
            VStack(spacing: 7) {
                Image(systemName: "link").font(.system(size: 16, weight: .medium)).foregroundStyle(accent)
                Text(host).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }.padding(7).accessibilityLabel(entry.text)
        } else {
            let text = entry.category == .file ? (URL(string: entry.text)?.lastPathComponent ?? entry.text) : entry.text
            Text(text)
                .font(.system(size: 11, design: entry.category == .code ? .monospaced : .default))
                .lineLimit(5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(9)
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
