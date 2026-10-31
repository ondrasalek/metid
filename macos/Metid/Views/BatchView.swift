import SwiftUI

/// A spreadsheet of many files: one row per file, one column per tag. Enter moves down the column; a header's
/// "Apply to all" field fills a whole column; values may use `{filename}`, `{ext}` and `{filename|match:regex}`.
struct BatchView: View {
    @Environment(AppModel.self) private var app

    private struct CellID: Hashable {
        let path: String
        let column: String
    }

    @FocusState private var focusedCell: CellID?

    private var model: BatchModel { app.batch }

    private static let fileColumnWidth: CGFloat = 260
    private static let columnWidth: CGFloat = 210

    var body: some View {
        VStack(spacing: 0) {
            if model.items.isEmpty {
                ContentUnavailableView {
                    Label("No Files Selected", systemImage: "tablecells")
                } description: {
                    Text("Select multiple files, or drop them anywhere in this window, to edit their metadata side by side.")
                } actions: {
                    Button("Select Files…", systemImage: "folder") { Task { await model.pickFiles() } }
                        .buttonStyle(.borderedProminent).disabled(model.loading)
                }
            } else {
                sheet
                StatusBar {
                    Text("\(model.items.count) file\(model.items.count == 1 ? "" : "s")")
                    if model.dirtyEditCount > 0 {
                        Text("\(model.dirtyEditCount) unsaved edit\(model.dirtyEditCount == 1 ? "" : "s")")
                            .foregroundStyle(Color.accentColor).fontWeight(.medium)
                    }
                } right: {
                    Text("{filename} · {ext} · {filename|match:S(\\d+)}").font(.system(.caption, design: .monospaced))
                        .help("Template variables usable in any cell")
                }
            }
        }
        .navigationTitle("Batch Edit")
        .navigationSubtitle(model.items.isEmpty ? "Edit many files side by side" : "\(model.items.count) file\(model.items.count == 1 ? "" : "s")")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.dirtyFileCount > 0 {
                    Button("Discard", systemImage: "arrow.uturn.backward") { model.discard() }
                        .disabled(model.saving).help("Discard all unsaved edits")
                }
                if !model.items.isEmpty {
                    TagPicker(tags: model.availableTags, emptyText: "All tags already added", openRequest: app.openPickerRequest, onPick: model.addColumn) {
                        Label("Add Column", systemImage: "plus")
                    }
                    .help("Add column (⌘T)")
                }
                Button(model.loading ? "Reading…" : "Select Files…", systemImage: "folder") { Task { await model.pickFiles() } }
                    .disabled(model.loading || model.saving).help("Select files (⌘O)")
                Button(saveTitle, systemImage: "square.and.arrow.down") { Task { await model.saveAll() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.saving || model.dirtyFileCount == 0).help("Save all changes (⌘S)")
            }
        }
    }

    private var saveTitle: String {
        if model.saving { return "Saving…" }
        return model.dirtyFileCount > 0 ? "Save \(model.dirtyFileCount) File\(model.dirtyFileCount == 1 ? "" : "s")" : "Save All"
    }

    // MARK: Sheet

    private var sheet: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { row, item in
                        HStack(spacing: 0) {
                            fileCell(item)
                            ForEach(Array(model.columns.enumerated()), id: \.element) { column, tag in
                                cell(item, tag: tag, row: row)
                            }
                        }
                    }
                } header: {
                    HStack(alignment: .bottom, spacing: 0) {
                        Text("File").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: Self.fileColumnWidth, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
                        ForEach(model.columns, id: \.self) { tag in
                            ColumnHeader(tag: tag, width: Self.columnWidth)
                        }
                    }
                    .background(.bar)
                    .overlay(alignment: .bottom) { Divider() }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func fileCell(_ item: BatchReadItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc").foregroundStyle(.tertiary)
            Text(Paths.basename(item.filePath)).font(.callout).lineLimit(1).truncationMode(.middle)
            if let error = item.error {
                Label(error.kind.rawValue, systemImage: "exclamationmark.circle.fill")
                    .font(.caption).foregroundStyle(.red).help(error.message)
            }
        }
        .frame(width: Self.fileColumnWidth, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .help(item.filePath)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }

    private func cell(_ item: BatchReadItem, tag: String, row: Int) -> some View {
        let edited = model.isEdited(item, tag)
        let id = CellID(path: item.filePath, column: tag)
        return VStack(alignment: .leading, spacing: 0) {
            TextField(
                "", text: Binding(get: { model.cellValue(item, tag) }, set: { model.setCell(item, tag, $0) })
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(edited ? Color.accentColor : Color.primary)
            .disabled(item.error != nil)
            .focused($focusedCell, equals: id)
            .onSubmit { focusedCell = nextCell(row: row, tag: tag) }
            .padding(.horizontal, 6).padding(.vertical, 5)
            if let preview = model.preview(item, tag) {
                Text("→ \(preview.isEmpty ? "(empty)" : preview)").font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.accentColor.opacity(0.7)).lineLimit(1).padding(.horizontal, 6).padding(.bottom, 3)
            }
        }
        .frame(width: Self.columnWidth, alignment: .leading)
        .background(edited ? Color.accentColor.opacity(0.08) : .clear)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        .overlay(alignment: .trailing) { Divider().opacity(0.5) }
        .opacity(item.error != nil ? 0.4 : 1)
    }

    /// Spreadsheet navigation: Enter goes to the same column on the next row.
    private func nextCell(row: Int, tag: String) -> CellID? {
        let next = row + 1
        guard model.items.indices.contains(next) else { return nil }
        return CellID(path: model.items[next].filePath, column: tag)
    }
}

private struct ColumnHeader: View {
    @Environment(AppModel.self) private var app
    let tag: String
    let width: CGFloat
    @State private var bulkValue = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(tag).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { app.batch.removeColumn(tag) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove column")
            }
            HStack(spacing: 4) {
                TextField("Apply to all…", text: $bulkValue)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11, design: .monospaced)).controlSize(.small)
                    .onSubmit(apply)
                Button("Apply", action: apply).controlSize(.small).disabled(bulkValue.isEmpty)
            }
        }
        .frame(width: width - 16)
        .padding(8)
        .overlay(alignment: .trailing) { Divider() }
    }

    private func apply() {
        guard !bulkValue.isEmpty else { return }
        app.batch.applyToAll(tag, bulkValue)
        bulkValue = ""
    }
}
