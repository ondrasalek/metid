import AppKit
import Observation
import SwiftUI

enum Mode: String, CaseIterable, Identifiable {
    case single, batch, settings
    var id: String { rawValue }
}

struct Toast: Identifiable, Equatable {
    enum Kind { case success, error }
    let id = UUID()
    var kind: Kind
    var title: String
    var detail: String?
}

/// Native alerts and panels.
@MainActor
enum Dialogs {
    /// True when the user chooses to discard.
    static func confirmDiscard(_ message: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Unsaved changes"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Discard").hasDestructiveAction = true
        alert.addButton(withTitle: "Keep editing")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func openFiles(multiple: Bool) -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = multiple
        return panel.runModal() == .OK ? panel.urls.map(\.path) : []
    }
}

/// Window-level state: which view is showing, the settings, and the two editors. Menu commands are routed to
/// whichever editor is active.
@MainActor @Observable
final class AppModel {
    var mode = Mode.single
    var settings: MetidSettings
    var toasts: [Toast] = []
    /// Bumped to ask the active view to focus its filter field / open its tag picker.
    var focusFilterRequest = 0
    var openPickerRequest = 0

    let service: ExifToolService
    @ObservationIgnored private let settingsStore: SettingsStore
    @ObservationIgnored private(set) var single: SingleFileModel!
    @ObservationIgnored private(set) var batch: BatchModel!

    init(service: ExifToolService = ExifToolService(), settingsStore: SettingsStore = SettingsStore()) {
        self.service = service
        self.settingsStore = settingsStore
        settings = settingsStore.load()
        single = SingleFileModel(app: self)
        batch = BatchModel(app: self)
        applyTheme()
    }

    var isDirty: Bool { single.hasPending || batch.dirtyFileCount > 0 }

    // MARK: Toasts

    func toast(_ kind: Toast.Kind, _ title: String, detail: String? = nil, duration: Double = 4) {
        let item = Toast(kind: kind, title: title, detail: detail)
        toasts.append(item)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(kind == .error ? max(duration, 7) : duration))
            self?.toasts.removeAll { $0.id == item.id }
        }
    }

    func toastError(_ title: String, _ error: Error) { toast(.error, title, detail: error.localizedDescription) }

    // MARK: Navigation

    /// Switches view unless unsaved edits would be lost and the user declines.
    func switchMode(_ next: Mode) {
        guard next != mode else { return }
        if isDirty, !Dialogs.confirmDiscard("Switching views will discard your unsaved changes.") { return }
        mode = next
    }

    // MARK: Commands

    func open() {
        switch mode {
        case .single: Task { await single.pickAndRead() }
        case .batch: Task { await batch.pickFiles() }
        case .settings: break
        }
    }

    func save() {
        switch mode {
        case .single: Task { await single.save() }
        case .batch: Task { await batch.saveAll() }
        case .settings: break
        }
    }

    func revert() {
        switch mode {
        case .single: single.discard()
        case .batch: batch.discard()
        case .settings: break
        }
    }

    func requestTagPicker() { if mode != .settings { openPickerRequest += 1 } }
    func requestFind() { if mode == .single { focusFilterRequest += 1 } }

    /// Opens files dropped onto the window in whichever editor is showing.
    func handleDrop(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        switch mode {
        case .single: Task { await single.openDropped(paths[0]) }
        case .batch: Task { await batch.addFiles(paths) }
        case .settings: break
        }
    }

    // MARK: Settings & theme

    func updateSettings(_ change: (inout MetidSettings) -> Void) {
        change(&settings)
        do { try settingsStore.save(settings) } catch { toastError("Could not save settings", error) }
        applyTheme()
    }

    func applyTheme() {
        switch settings.theme {
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        case .system: NSApp?.appearance = nil
        }
    }
}
