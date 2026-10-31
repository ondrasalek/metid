import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var dragging = false

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { app.mode }, set: { if let mode = $0 { app.switchMode(mode) } })) {
                Section("Editor") {
                    row(.single, "Single File", "doc.text", "⌘1")
                    row(.batch, "Batch Edit", "tablecells", "⌘2")
                }
                Section {
                    row(.settings, "Settings", "gearshape", "⌘,")
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            Group {
                switch app.mode {
                case .single: SingleFileView()
                case .batch: BatchView()
                case .settings: SettingsView()
                }
            }
            .overlay { if dragging && app.mode != .settings { dropOverlay } }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let paths = urls.filter(\.isFileURL).map(\.path)
            guard !paths.isEmpty else { return false }
            app.handleDrop(paths)
            return true
        } isTargeted: { dragging = $0 }
        .overlay(alignment: .bottomTrailing) { ToastStack().padding(16) }
        .frame(minWidth: 860, minHeight: 520)
        .onAppear { app.applyTheme() }
    }

    private func row(_ mode: Mode, _ title: String, _ symbol: String, _ shortcut: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(shortcut).font(.caption).foregroundStyle(.tertiary)
        }
        .tag(mode)
    }

    private var dropOverlay: some View {
        ZStack {
            Rectangle().fill(.background.opacity(0.85))
            VStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 32, weight: .light)).foregroundStyle(Color.accentColor)
                Text("Drop to open").font(.headline).foregroundStyle(Color.accentColor)
                Text(app.mode == .single ? "The first file will be opened" : "Files will be added to the table").font(.caption).foregroundStyle(.secondary)
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [8, 6])).padding(16))
        }
        .allowsHitTesting(false)
    }
}

struct ToastStack: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(app.toasts) { toast in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: toast.kind == .success ? "checkmark.circle.fill" : "exclamationmark.octagon.fill")
                        .foregroundStyle(toast.kind == .success ? Color.green : Color.red).font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(toast.title).font(.callout.weight(.semibold))
                        if let detail = toast.detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(5).textSelection(.enabled) }
                    }
                    Spacer(minLength: 6)
                    Button { app.toasts.removeAll { $0.id == toast.id } } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .padding(12).frame(width: 340, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator))
                .shadow(radius: 8, y: 3)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: app.toasts)
    }
}
