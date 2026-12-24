import AppKit
import SwiftUI

struct ShortcutLink {
    static func run(_ name: String) -> URL? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var link = URLComponents()
        link.scheme = "shortcuts"
        link.host = "run-shortcut"
        link.queryItems = [URLQueryItem(name: "name", value: clean)]
        return link.url
    }
}

struct ShortcutsView: View {
    @AppStorage("Notch.shortcuts") private var saved = Data()
    @State private var title = ""

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                TextField("Name of an Apple Shortcut", text: $title).textFieldStyle(.roundedBorder).onSubmit(pin)
                Action("Pin", icon: "pin", action: pin).disabled(ShortcutLink.run(title) == nil)
            }
            if names.isEmpty {
                EmptyNotice(icon: "square.on.square", title: "Run your Shortcuts", detail: "Pin a shortcut by the name it has in Apple Shortcuts.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 6)], spacing: 6) {
                        ForEach(names, id: \.self) { name in
                            Button {
                                if let url = ShortcutLink.run(name) { NSWorkspace.shared.open(url) }
                            } label: {
                                HStack {
                                    Image(systemName: "bolt.circle")
                                        .foregroundStyle(accent)
                                    Text(name).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(muted)
                                }
                                .font(.system(size: 11, weight: .medium))
                                .padding(7)
                                .background(raised, in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Run \(name)")
                            .contextMenu {
                                Button("Unpin") { save(names.filter { $0 != name }) }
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

    private var names: [String] { (try? JSONDecoder().decode([String].self, from: saved)) ?? [] }

    private func pin() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ShortcutLink.run(name) != nil, !names.contains(name) else { return }
        save(names + [name])
        title = ""
    }

    private func save(_ names: [String]) {
        if let data = try? JSONEncoder().encode(names) { saved = data }
    }
}
