import SwiftUI

/// Inspect and edit every tag of one file, grouped, filterable, with new tags added from a picker.
struct SingleFileView: View {
    @Environment(AppModel.self) private var app
    @FocusState private var filterFocused: Bool
    @FocusState private var focusedRow: String?

    private var model: SingleFileModel { app.single }

    var body: some View {
        @Bindable var model = model

        VStack(spacing: 0) {
            if model.metadata == nil {
                emptyState
            } else {
                if model.isReadOnlyFormat { readOnlyBanner }
                filterBar
                Divider()
                list
                statusBar
            }
        }
        .navigationTitle(model.filePath.map(Paths.basename) ?? "Single File")
        .navigationSubtitle(model.filePath.map(Paths.dirname) ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.hasPending {
                    Button("Discard", systemImage: "arrow.uturn.backward") { model.discard() }
                        .disabled(model.saving).help("Discard unsaved changes")
                }
                Button(model.loading ? "Reading…" : "Open…", systemImage: "folder") { Task { await model.pickAndRead() } }
                    .disabled(model.loading || model.saving).help("Open file (⌘O)")
                if model.metadata != nil {
                    Button(saveTitle, systemImage: "square.and.arrow.down") { Task { await model.save() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.saving || model.dirtyCount == 0 || model.isReadOnlyFormat)
                        .help(model.isReadOnlyFormat ? "This format has no internal metadata container" : "Save changes (⌘S)")
                }
            }
        }
        .onChange(of: app.focusFilterRequest) { filterFocused = true }
        .onChange(of: model.focusTag) { _, tag in
            guard let tag else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                focusedRow = tag
                model.focusTag = nil
            }
        }
    }

    private var saveTitle: String {
        if model.saving { return "Saving…" }
        return model.dirtyCount > 0 ? "Save \(model.dirtyCount) Change\(model.dirtyCount == 1 ? "" : "s")" : "Save"
    }

    // MARK: Pieces

    private var emptyState: some View {
        ContentUnavailableView {
            Label(model.filePath != nil && model.loading ? "Reading metadata…" : "No File Open", systemImage: "doc.text.magnifyingglass")
        } description: {
            Text("Open a file, or drop one anywhere in this window, to inspect and edit its metadata.")
        } actions: {
            Button("Open File…", systemImage: "folder") { Task { await model.pickAndRead() } }
                .buttonStyle(.borderedProminent).disabled(model.loading)
        }
    }

    private var readOnlyBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            Text("**Read-only format.** Plain-text files (.txt, .md, .rtf) have no metadata container, so only filesystem attributes are shown.")
                .font(.callout)
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.orange.opacity(0.1))
    }

    private var filterBar: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter tags (⌘F)", text: $model.filter).textFieldStyle(.plain).focused($filterFocused)
                if !model.filter.isEmpty {
                    Button { model.filter = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 7))
            .frame(width: 260)

            Picker("", selection: $model.scope) {
                Text("All").tag(SingleFileModel.Scope.all)
                Text("Editable").tag(SingleFileModel.Scope.editable)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 160)

            Spacer()
            TagPicker(tags: model.pickerTags, openRequest: app.openPickerRequest, onPick: model.addTag) {
                Label("Add Tag", systemImage: "plus")
            }
            .disabled(model.isReadOnlyFormat)
            .help(model.isReadOnlyFormat ? "This format has no internal metadata container" : "Add tag (⌘T)")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var list: some View {
        ScrollView {
            if model.matchCount == 0 {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(.tertiary)
                    Text(model.scope == .editable && model.filter.isEmpty ? "No editable tags in this file" : "No tags match your filter")
                        .foregroundStyle(.secondary)
                    Button("Clear filters") { model.filter = ""; model.scope = .all }.buttonStyle(.link)
                }
                .padding(.top, 60)
            } else {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(model.sections) { section in
                        Section {
                            if model.isOpen(section.group) {
                                ForEach(section.rows) { row in
                                    TagRow(row: row, focused: $focusedRow)
                                }
                            }
                        } header: {
                            sectionHeader(section)
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func sectionHeader(_ section: SingleFileModel.Section) -> some View {
        let open = model.isOpen(section.group)
        return Button { model.setOpen(section.group, !open) } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                Text(section.group).font(.system(size: 11, weight: .semibold))
                if TagNames.isReadOnlyGroup(section.group) { Image(systemName: "lock.fill").font(.system(size: 9)) }
                Text("\(section.rows.count)").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12).frame(height: 26)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
    }

    private var statusBar: some View {
        StatusBar {
            Text(model.isFiltering ? "\(model.matchCount) of \(model.totalCount) tags" : "\(model.totalCount) tags")
            if model.hasPending {
                Text("\(model.dirtyCount) unsaved edit\(model.dirtyCount == 1 ? "" : "s")").foregroundStyle(Color.accentColor).fontWeight(.medium)
            }
        } right: {
            Text(app.settings.keepBackups ? "Backups on" : "Backups off")
        }
    }
}

private struct TagRow: View {
    @Environment(AppModel.self) private var app
    let row: SingleFileModel.Row
    var focused: FocusState<String?>.Binding

    private var model: SingleFileModel { app.single }
    private var writable: Bool { row.isNew || TagNames.isWritable(row.key) }
    private var edited: Bool { model.edits[row.key] != nil }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text(row.name).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).help(row.key)
                if row.isNew { Pill(text: "NEW", tint: .green) }
            }
            .frame(width: 190, alignment: .leading)

            TextField(
                "", text: Binding(get: { model.displayValue(for: row) }, set: { model.setEdit(row.key, $0) }),
                prompt: Text(row.isNew ? "Enter value…" : ""))
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .disabled(!writable)
                .foregroundStyle(edited ? Color.accentColor : writable ? Color.primary : Color.secondary)
                .focused(focused, equals: row.key)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(focused.wrappedValue == row.key ? Color(nsColor: .controlBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .onKeyPress(.escape) {
                    guard edited else { return .ignored }
                    model.revertRow(row.key)
                    return .handled
                }
                .help(writable ? "" : "Read-only")

            Group {
                if row.isNew {
                    Button { model.removeNewTag(row.key) } label: { Image(systemName: "trash") }.help("Remove tag")
                } else if edited {
                    Button { model.revertRow(row.key) } label: { Image(systemName: "arrow.uturn.backward") }.help("Revert this edit (Esc)")
                }
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .frame(width: 22)
        }
        .padding(.leading, 14).padding(.trailing, 10).frame(minHeight: 30)
        .background(edited ? Color.accentColor.opacity(0.07) : row.isNew ? Color.green.opacity(0.07) : .clear)
        .overlay(alignment: .leading) {
            if edited || row.isNew { Rectangle().fill(row.isNew ? Color.green : Color.accentColor).frame(width: 2) }
        }
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
}
