import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: Binding(get: { app.settings.theme }, set: { theme in app.updateSettings { $0.theme = theme } })) {
                    Label("System", systemImage: "display").tag(ThemePreference.system)
                    Label("Light", systemImage: "sun.max").tag(ThemePreference.light)
                    Label("Dark", systemImage: "moon").tag(ThemePreference.dark)
                }
                .pickerStyle(.segmented)
                Text("Follow the system setting, or pick one.").font(.caption).foregroundStyle(.secondary)
            }

            Section("File Safety") {
                Toggle("Keep original file backups", isOn: Binding(get: { app.settings.keepBackups }, set: { keep in app.updateSettings { $0.keepBackups = keep } }))
                Text("ExifTool writes an `_original` copy beside each file before changing it. Turn off to overwrite in place and save disk space.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Batch Edit") {
                Text("Default columns").font(.headline)
                Text("Shown when you start Batch Edit. You can still add or remove columns per session.").font(.caption).foregroundStyle(.secondary)
                FlowLayout(spacing: 6) {
                    ForEach(app.settings.defaultBatchColumns, id: \.self) { column in
                        HStack(spacing: 4) {
                            Text(column)
                            Button { app.updateSettings { $0.defaultBatchColumns.removeAll { $0 == column } } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove \(column)")
                        }
                        .font(.callout)
                        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                    }
                    TagPicker(
                        tags: CommonTags.all.filter { !app.settings.defaultBatchColumns.contains($0.name) }, emptyText: "All tags added",
                        onPick: { name in app.updateSettings { $0.defaultBatchColumns.append(name) } }
                    ) {
                        Label("Add", systemImage: "plus").font(.callout)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
                if app.settings.defaultBatchColumns.isEmpty {
                    Text("No default columns").font(.caption).italic().foregroundStyle(.tertiary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }
}

/// Lays children out left to right, wrapping to a new line when the row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? 400, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = arrange(width: bounds.width, subviews: subviews)
        for (subview, origin) in zip(subviews, layout.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}
