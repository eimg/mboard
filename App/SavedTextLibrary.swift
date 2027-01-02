import SwiftUI

struct SavedTextLibrary: View {
    @State private var items = [SavedText]()
    @State private var search = ""
    @State private var draft: SavedText?
    @State private var observer: SavedTextStore.Observation?
    @State private var revealID: UUID?
    @State private var failed = false
    @Environment(\.scenePhase) private var phase
    @ScaledMetric(relativeTo: .body) private var rowSpacing = MyanmarTypography.proseSpacing + 2
    private let store = SavedTextStore()

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func load(revealNew: Bool = true) {
        // An open editor must compare against the version it started with.
        guard draft == nil else { return }
        do {
            let latest = try store.load()
            if latest.isEmpty { search = "" }
            if revealNew, let id = SavedTextStore.addedID(in: latest, since: items),
               latest.contains(where: { $0.id == id && $0.matches(query) }) {
                revealID = id
            }
            items = latest
        } catch { failed = true }
    }

    private func save(_ next: [SavedText]) -> Bool {
        do {
            items = try store.save(next, replacing: items)
            return true
        } catch { return false }
    }

    var body: some View {
        ScrollViewReader { proxy in
            library
                .onChange(of: revealID) { id in
                    guard let id else { return }
                    proxy.scrollTo(id, anchor: .center)
                    revealID = nil
                }
        }
    }

    private func move(_ source: IndexSet, to destination: Int) {
        guard query.isEmpty else { return }
        var next = items
        next.move(fromOffsets: source, toOffset: destination)
        if !save(next) { failed = true }
    }

    private var library: some View {
        let filter = query
        let results = items.filter { $0.matches(filter) }
        return List {
            Section {
                if !items.isEmpty {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search saved text", text: $search)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                        if !search.isEmpty {
                            Button { search = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 4))
                }
                if filter.isEmpty {
                    Button { draft = SavedText() } label: { Label("Add text", systemImage: "plus") }
                        .disabled(items.count >= SavedTextStore.limit)
                }
            } footer: {
                if filter.isEmpty {
                    Text("သိမ်းထားသောစာများ · Stored on this device. Avoid passwords or codes.")
                        .burmeseLineSpacing(relativeTo: .footnote)
                }
            }
            Section {
                if !filter.isEmpty && results.isEmpty {
                    Text("No matching saved text").foregroundStyle(.secondary)
                }
                ForEach(results) { item in
                    Button { draft = item } label: {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: rowSpacing) {
                                if !item.displayTitle.isEmpty {
                                    Text(verbatim: item.displayTitle).font(.headline)
                                }
                                Text(verbatim: item.preview)
                                    .foregroundStyle(item.displayTitle.isEmpty ? Color.primary : Color.secondary)
                                    .lineLimit(3)
                            }
                            .lineSpacing(rowSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if item.pinned {
                                Image(systemName: "pin.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Pinned")
                            }
                        }
                        .padding(.vertical, rowSpacing / 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onMove(perform: filter.isEmpty ? move : nil)
            } footer: {
                if filter.isEmpty { Text("\(items.count) / \(SavedTextStore.limit)") }
            }
        }
        .setupColumn()
        .onAppear {
            observer = SavedTextStore.Observation { load() }
            load(revealNew: false)
        }
        .onDisappear { observer = nil }
        .onChange(of: phase) { phase in
            if phase == .active {
                observer = SavedTextStore.Observation { load() }
                load()
            } else { observer = nil }
        }
        .alert("Couldn’t update Saved Text. Reopen the list and try again.", isPresented: $failed) {
            Button("OK") {}
        }
        .sheet(item: $draft, onDismiss: { load() }) { item in
            let existing = items.contains { $0.id == item.id }
            SavedTextEditor(item: item, existing: existing) { updated in
                var next = items
                if let index = next.firstIndex(where: { $0.id == item.id }) {
                    if let updated { next[index] = updated } else { next.remove(at: index) }
                } else if let updated { next.append(updated) }
                guard save(next) else { return false }
                if items.isEmpty { search = "" }
                if let updated, updated.matches(query) { revealID = updated.id }
                return true
            }
        }
    }
}

private struct SavedTextEditor: View {
    @State var item: SavedText
    let existing: Bool
    let save: (SavedText?) -> Bool
    @State private var confirmDelete = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    private func commit(_ update: SavedText?) {
        if save(update) { dismiss() } else { failed = true }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title (optional)", text: $item.title)
                    TextEditor(text: $item.text).burmeseLineSpacing().frame(minHeight: 125)
                        .accessibilityLabel("Saved text").accessibilityIdentifier("savedTextBody")
                    Toggle("Pin to top", isOn: $item.pinned)
                } footer: {
                    Text("Title \(item.title.utf16.count)/80 · Text \(item.text.utf16.count)/4096")
                }
                if existing {
                    Button("Delete", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("Delete saved text?", isPresented: $confirmDelete) {
                            Button("Delete", role: .destructive) { commit(nil) }
                        }
                }
            }
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .navigationTitle(existing ? "Edit text" : "Add text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { commit(item) }.disabled(!item.valid) }
            }
            .alert("Couldn’t save. Reopen the list and try again.", isPresented: $failed) { Button("OK") {} }
        }
    }
}
