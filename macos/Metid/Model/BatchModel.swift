import Foundation
import Observation

/// Many files side by side: a spreadsheet of files × tag columns with per-cell edits, templates resolved per
/// file when saving.
@MainActor @Observable
final class BatchModel {
    @ObservationIgnored unowned let app: AppModel

    var items: [BatchReadItem] = []
    /// path → tag → edited value
    var edits: [String: [String: String]] = [:]
    var columns: [String]
    var loading = false
    var saving = false

    init(app: AppModel) {
        self.app = app
        columns = app.settings.defaultBatchColumns
    }

    // MARK: Derived

    var dirtyFileCount: Int { edits.count }
    var dirtyEditCount: Int { edits.values.reduce(0) { $0 + $1.count } }

    /// The category every loaded file shares; nil when empty or mixed (format gating only applies to uniform batches).
    var batchCategory: TagFormat? {
        let categories = Set(items.map { FileKinds.category(of: $0.filePath) })
        return categories.count == 1 ? categories.first ?? nil : nil
    }

    var availableTags: [CommonTag] {
        CommonTags.all.filter { tag in
            if columns.contains(tag.name) { return false }
            if let formats = tag.formats, let category = batchCategory, !formats.contains(category) { return false }
            return true
        }
    }

    func original(_ item: BatchReadItem, _ tag: String) -> String {
        item.metadata?.value(forTag: tag)?.displayText ?? ""
    }

    func cellValue(_ item: BatchReadItem, _ tag: String) -> String {
        edits[item.filePath]?[tag] ?? original(item, tag)
    }

    func isEdited(_ item: BatchReadItem, _ tag: String) -> Bool { edits[item.filePath]?[tag] != nil }

    /// For an edited cell containing a template, what it will resolve to for that file.
    func preview(_ item: BatchReadItem, _ tag: String) -> String? {
        guard let value = edits[item.filePath]?[tag], Templates.containsTemplate(value) else { return nil }
        return Templates.resolve(value, filePath: item.filePath)
    }

    // MARK: Loading

    func pickFiles() async {
        if dirtyFileCount > 0, !Dialogs.confirmDiscard("Selecting new files will discard your unsaved changes.") { return }
        let selected = Dialogs.openFiles(multiple: true)
        guard !selected.isEmpty else { return }
        loading = true
        defer { loading = false }
        items = await app.service.readBatch(selected.sorted(by: Paths.naturalLess))
        edits = [:]
    }

    /// Dropped files join the current selection; existing edits are kept.
    func addFiles(_ paths: [String]) async {
        let existing = Set(items.map(\.filePath))
        let new = paths.filter { !existing.contains($0) }.sorted(by: Paths.naturalLess)
        guard !new.isEmpty else { return }
        loading = true
        defer { loading = false }
        let added = await app.service.readBatch(new)
        items = (items + added).sorted { Paths.naturalLess($0.filePath, $1.filePath) }
    }

    // MARK: Editing

    func setCell(_ item: BatchReadItem, _ tag: String, _ value: String) {
        var fileEdits = edits[item.filePath] ?? [:]
        if value == original(item, tag) { fileEdits[tag] = nil } else { fileEdits[tag] = value }
        edits[item.filePath] = fileEdits.isEmpty ? nil : fileEdits
    }

    func applyToAll(_ tag: String, _ value: String) {
        for item in items where item.error == nil { setCell(item, tag, value) }
        app.toast(.success, "Applied value to all editable files for \(tag)")
    }

    func addColumn(_ tag: String) {
        guard !columns.contains(tag) else { return }
        columns.append(tag)
    }

    func removeColumn(_ tag: String) {
        columns.removeAll { $0 == tag }
        for path in Array(edits.keys) {
            edits[path]?[tag] = nil
            if edits[path]?.isEmpty == true { edits[path] = nil }
        }
    }

    func discard() { edits = [:] }

    // MARK: Saving

    func saveAll() async {
        guard dirtyFileCount > 0, !saving else { return }
        saving = true
        defer { saving = false }

        // Templates resolve per file; read-only tags are never written.
        let updates: [FileUpdate] = edits.compactMap { path, tags in
            let resolved = tags.filter { TagNames.isWritable($0.key) }.mapValues { Templates.resolve($0, filePath: path) }
            return resolved.isEmpty ? nil : FileUpdate(path: path, updates: resolved)
        }.sorted { Paths.naturalLess($0.path, $1.path) }
        guard !updates.isEmpty else { return }
        let totalEdits = updates.reduce(0) { $0 + $1.updates.count }

        let results = await app.service.bulkSave(updates, keepBackups: app.settings.keepBackups)
        let failed = results.filter { !$0.ok }

        // Reload so the table shows what is really in the files; a failure here is not fatal.
        items = await app.service.readBatch(items.map(\.filePath))
        edits = [:]

        if failed.isEmpty {
            app.toast(.success, "Saved \(results.count) file\(results.count == 1 ? "" : "s")", detail: "\(totalEdits) edit\(totalEdits == 1 ? "" : "s") written.")
        } else {
            app.toast(
                .error, "Saved \(results.count - failed.count)/\(results.count) files.",
                detail: failed.map { "\(Paths.basename($0.path)): \($0.error?.message ?? "unknown")" }.joined(separator: "; "))
        }
    }
}
