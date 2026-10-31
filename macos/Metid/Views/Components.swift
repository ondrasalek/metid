import SwiftUI

/// A popover to pick a tag from the common ones (or type any valid tag name). Used for "add tag", "add column"
/// and the default-columns setting. ↑/↓ move, ⏎ picks, ⎋ closes.
struct TagPicker<Label: View>: View {
    let tags: [CommonTag]
    var emptyText = "All common tags already added"
    var allowCustom = true
    /// Bump to open the popover from outside (a menu command).
    var openRequest = 0
    let onPick: (String) -> Void
    @ViewBuilder var label: () -> Label

    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: { label() }
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                TagPickerList(tags: tags, emptyText: emptyText, allowCustom: allowCustom) { name in
                    presented = false
                    onPick(name)
                }
            }
            .onChange(of: openRequest) { presented = true }
    }
}

private struct TagPickerList: View {
    let tags: [CommonTag]
    let emptyText: String
    let allowCustom: Bool
    let onPick: (String) -> Void

    @State private var query = ""
    @State private var cursor = 0
    @FocusState private var searching: Bool

    private struct Entry: Identifiable {
        let name: String
        let hint: String
        var id: String { name }
    }

    private var entries: [Entry] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let lowered = text.lowercased()
        var list = tags
            .filter { lowered.isEmpty || $0.name.lowercased().contains(lowered) || $0.hint.lowercased().contains(lowered) }
            .map { Entry(name: $0.name, hint: $0.hint) }
        if allowCustom, TagNames.isValid(text), !list.contains(where: { $0.name.lowercased() == lowered }) {
            list.append(Entry(name: text, hint: "Add as a custom tag"))
        }
        return list
    }

    var body: some View {
        let items = entries
        VStack(spacing: 0) {
            TextField("Search tags…", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .padding(8)
                .onSubmit { if items.indices.contains(cursor) { onPick(items[cursor].name) } }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if items.isEmpty {
                            Text(emptyText).font(.caption).foregroundStyle(.secondary).padding(20)
                        }
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.system(size: 13, weight: .medium))
                                Text(item.hint).font(.caption).foregroundStyle(index == cursor ? Color.white.opacity(0.8) : Color.secondary)
                            }
                            .foregroundStyle(index == cursor ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(index == cursor ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                            .onTapGesture { onPick(item.name) }
                            .onHover { if $0 { cursor = index } }
                            .id(item.id)
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: 260)
                .onChange(of: cursor) { if items.indices.contains(cursor) { proxy.scrollTo(items[cursor].id) } }
            }
        }
        .frame(width: 280)
        .onAppear { searching = true }
        .onChange(of: query) { cursor = 0 }
        .onKeyPress(.downArrow) { cursor = min(cursor + 1, max(items.count - 1, 0)); return .handled }
        .onKeyPress(.upArrow) { cursor = max(cursor - 1, 0); return .handled }
    }
}

/// A rounded capsule showing a count or short status next to a title.
struct Pill: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text).font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
    }
}

/// A slim bar of status text at the bottom of an editor.
struct StatusBar<Left: View, Right: View>: View {
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right

    var body: some View {
        HStack(spacing: 14) {
            left
            Spacer()
            right
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
