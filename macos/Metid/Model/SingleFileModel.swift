import Foundation
import Observation

/// One open file: its metadata, the edits and new tags not yet saved, and what the list should show.
@MainActor @Observable
final class SingleFileModel {
    static let addedGroup = "Added"

    struct Row: Identifiable, Equatable {
        let key: String
        let group: String
        let name: String
        let value: JSONValue?
        let isNew: Bool
        var id: String { key }
    }

    struct Section: Identifiable, Equatable {
        let group: String
        let rows: [Row]
        var id: String { group }
    }

    enum Scope: String, CaseIterable { case all, editable }

    @ObservationIgnored unowned let app: AppModel

    var filePath: String?
    var metadata: Metadata?
    var edits: [String: String] = [:]
    var newTags: [String] = []
    var loading = false
    var saving = false
    var filter = ""
    var scope = Scope.all
    /// Per-group open/closed overrides; read-only groups default to collapsed.
    var openGroups: [String: Bool] = [:]
    /// The tag whose value field should take focus (a tag was just added).
    var focusTag: String?

    init(app: AppModel) { self.app = app }

    // MARK: Derived

    var dirtyCount: Int { edits.count }
    var hasPending: Bool { !edits.isEmpty || !newTags.isEmpty }
    var isReadOnlyFormat: Bool { filePath.map { !FileKinds.hasWritableMetadata($0) } ?? false }
    var fileCategory: TagFormat? { filePath.flatMap(FileKinds.category(of:)) }
    var totalCount: Int { metadata?.count ?? 0 }

    var pickerTags: [CommonTag] {
        var taken = Set(newTags)
        if let metadata { taken.formUnion(metadata.keys.map(TagNames.shortName)) }
        return CommonTags.available(for: fileCategory, excluding: taken)
    }

    /// Rows grouped by tag group. New (unsaved) tags float to the top, read-only groups sink to the bottom.
    var sections: [Section] {
        guard let metadata else { return [] }
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()
        var rows: [Row] = []
        for entry in metadata.entries {
            if scope == .editable && !TagNames.isWritable(entry.key) { continue }
            if !query.isEmpty, !entry.key.lowercased().contains(query), !entry.value.displayText.lowercased().contains(query) { continue }
            rows.append(Row(key: entry.key, group: TagNames.group(entry.key), name: TagNames.shortName(entry.key), value: entry.value, isNew: false))
        }
        for tag in newTags where metadata[tag] == nil {
            if !query.isEmpty, !tag.lowercased().contains(query) { continue }
            rows.append(Row(key: tag, group: Self.addedGroup, name: tag, value: nil, isNew: true))
        }
        var order: [String] = []
        var byGroup: [String: [Row]] = [:]
        for row in rows {
            if byGroup[row.group] == nil { order.append(row.group) }
            byGroup[row.group, default: []].append(row)
        }
        func rank(_ group: String) -> Int { group == Self.addedGroup ? 0 : TagNames.isReadOnlyGroup(group) ? 2 : 1 }
        return order.enumerated()
            .sorted { rank($0.element) != rank($1.element) ? rank($0.element) < rank($1.element) : $0.offset < $1.offset }
            .map { Section(group: $0.element, rows: byGroup[$0.element] ?? []) }
    }

    var matchCount: Int { sections.reduce(0) { $0 + $1.rows.count } }
    var isFiltering: Bool { !filter.trimmingCharacters(in: .whitespaces).isEmpty || scope == .editable }

    func isOpen(_ group: String) -> Bool {
        if !filter.trimmingCharacters(in: .whitespaces).isEmpty { return true }  // searching: show every match
        return openGroups[group] ?? !TagNames.isReadOnlyGroup(group)
    }

    func setOpen(_ group: String, _ open: Bool) { openGroups[group] = open }

    // MARK: Loading

    private static let discardMessage = "Opening another file will discard your unsaved changes."

    func pickAndRead() async {
        if hasPending, !Dialogs.confirmDiscard(Self.discardMessage) { return }
        guard let path = Dialogs.openFiles(multiple: false).first else { return }
        await load(path)
    }

    func openDropped(_ path: String) async {
        if hasPending, !Dialogs.confirmDiscard(Self.discardMessage) { return }
        await load(path)
    }

    func load(_ path: String) async {
        filePath = path
        loading = true
        defer { loading = false }
        do {
            metadata = try await app.service.read(path)
            edits = [:]
            newTags = []
        } catch {
            app.toast(.error, (error as? MetidError)?.kind.rawValue ?? "Error reading metadata", detail: error.localizedDescription)
            metadata = nil
        }
    }

    // MARK: Editing

    /// What a row shows: the pending edit if there is one, otherwise the file's value.
    func displayValue(for row: Row) -> String { edits[row.key] ?? row.value?.displayText ?? "" }

    func setEdit(_ key: String, _ value: String) {
        let original = metadata?[key]?.displayText ?? ""
        if value == original { edits[key] = nil } else { edits[key] = value }
    }

    func revertRow(_ key: String) { edits[key] = nil }

    func removeNewTag(_ key: String) {
        newTags.removeAll { $0 == key }
        edits[key] = nil
    }

    func addTag(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard TagNames.isValid(trimmed), !newTags.contains(trimmed) else { return }
        newTags.append(trimmed)
        filter = ""
        scope = .all
        openGroups[Self.addedGroup] = true
        focusTag = trimmed
    }

    func discard() {
        edits = [:]
        newTags = []
    }

    func save() async {
        guard let path = filePath, !saving, !isReadOnlyFormat else { return }
        let writable = edits.filter { TagNames.isWritable($0.key) }
        // Counted before reloading resets the edits.
        let count = writable.count
        guard count > 0 else { return }
        saving = true
        defer { saving = false }
        do {
            try await app.service.save(paths: [path], updates: writable, keepBackups: app.settings.keepBackups)
            await load(path)
            app.toast(.success, "Metadata saved", detail: "Updated \(count) field\(count == 1 ? "" : "s") in \(Paths.basename(path))")
        } catch {
            app.toast(.error, "Failed to save changes", detail: error.localizedDescription)
        }
    }
}
