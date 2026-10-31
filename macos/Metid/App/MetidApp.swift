import AppKit
import SwiftUI

/// Asks before quitting with unsaved edits.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var model: AppModel?

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = AppDelegate.model, model.isDirty else { return .terminateNow }
        return Dialogs.confirmDiscard("You have unsaved changes. Quit anyway?") ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MetidApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("Metid", id: "main") {
            RootView().environment(model)
        }
        .defaultSize(width: 1120, height: 740)
        .commands { MetidCommands(model: model) }
    }
}

/// Menu bar: File (open/save/revert), Edit (add tag, find), View (the two editors) and Settings on ⌘,.
struct MetidCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.switchMode(.settings) }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("Open…") { model.open() }.keyboardShortcut("o")
            Button("Save") { model.save() }.keyboardShortcut("s")
            Button("Revert to Saved") { model.revert() }
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Add Tag or Column…") { model.requestTagPicker() }.keyboardShortcut("t")
            Button("Find…") { model.requestFind() }.keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            Button("Single File") { model.switchMode(.single) }.keyboardShortcut("1")
            Button("Batch Edit") { model.switchMode(.batch) }.keyboardShortcut("2")
            Divider()
        }
    }
}
