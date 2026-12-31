import SwiftUI

struct SavedTextLibrary: View {
    @State private var items = [SavedText]()
    @State private var draft: SavedText?
    @State private var observer: SavedTextStore.Observation?
    @State private var revealID: UUID?
    @State private var failed = false
    @Environment(\.scenePhase) private var phase
    private let store = SavedTextStore()

    private func load(revealNew: Bool = true) {
        // An open editor must compare against the version it started with.
        guard draft == nil else { return }
        do {
            let latest = try store.load()
            if revealNew, let id = SavedTextStore.addedID(in: latest, since: items) {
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

    private var library: some View {
        List {
            Section {
                Button { draft = SavedText() } label: { Label("Add text", systemImage: "plus") }
                    .disabled(items.count >= SavedTextStore.limit)
            } footer: {
                Text("သိမ်းထားသောစာများ · Stored on this device. Avoid passwords or codes. Use MBoard Menu → Saved Text to insert.")
            }
            Section {
                ForEach(items) { item in
                    Button { draft = item } label: {
                        HStack {
                            if item.pinned { Image(systemName: "pin.fill") }
                            VStack(alignment: .leading, spacing: 4) {
                                if !item.displayTitle.isEmpty { Text(verbatim: item.displayTitle).bold() }
                                Text(verbatim: item.preview).lineLimit(3)
                            }
                            .burmeseLineSpacing()
                            .padding(.vertical, 4)
                            .foregroundStyle(.primary)
                        }
                    }
                }
                .onMove { source, destination in
                    var next = items
                    next.move(fromOffsets: source, toOffset: destination)
                    if !save(next) { failed = true }
                }
            } footer: {
                Text("\(items.count) / 128 · Drag to reorder within pinned or regular items.")
            }
        }
        .burmeseLineSpacing(relativeTo: .footnote)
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
                revealID = updated?.id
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
