import SwiftUI

/// The Setlist tab of the song list: a song order for a gig. Previous / Next (buttons, pedal, MIDI) and
/// Program Change follow the active setlist; "None" goes back to the library order.
struct SetlistTab: View {
    @ObservedObject var model: PedalViewModel
    @State private var naming: Naming?
    @State private var nameText = ""
    @State private var confirmDelete = false

    private enum Naming: Identifiable {
        case new, rename(UUID)
        var id: String { if case .rename(let u) = self { u.uuidString } else { "new" } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SetlistMenu(model: model, onNew: { startNaming(.new) },
                        onRename: { if let id = model.activeSetlistID { startNaming(.rename(id)) } },
                        onDelete: { confirmDelete = true })
            if let list = model.activeSetlist {
                if list.entries.isEmpty {
                    SetlistEmptyNote()
                } else {
                    SetlistList(model: model)
                }
                AddToSetlistButton(model: model)
            } else {
                NoSetlistNote(onNew: { startNaming(.new) })
            }
        }
        .alert(naming.map { if case .new = $0 { "New Setlist" } else { "Rename Setlist" } } ?? "",
               isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $nameText)
            Button(naming.map { if case .new = $0 { "Create" } else { "Rename" } } ?? "OK") { commitName() }
            Button("Cancel", role: .cancel) { naming = nil }
        } message: {
            Text("For example the gig or the venue.")
        }
        .confirmationDialog("Delete “\(model.activeSetlist?.name ?? "")”?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete Setlist", role: .destructive) {
                if let id = model.activeSetlistID { model.deleteSetlist(id) }
            }
        } message: {
            Text("The songs stay in the library.")
        }
    }

    private func startNaming(_ n: Naming) {
        if case .new = n { guard model.requirePro(.setlists) else { return } }
        if case .rename = n { nameText = model.activeSetlist?.name ?? "" } else { nameText = "" }
        naming = n
    }

    private func commitName() {
        switch naming {
        case .new: model.newSetlist(named: nameText)
        case .rename(let id): model.renameSetlist(id, to: nameText)
        case nil: break
        }
        naming = nil
    }
}

/// Which setlist plays, and New / Rename / Delete.
private struct SetlistMenu: View {
    @ObservedObject var model: PedalViewModel
    var onNew: () -> Void
    var onRename: () -> Void
    var onDelete: () -> Void

    var body: some View {
        Menu {
            Button { model.activateSetlist(nil) } label: {
                item("None (library order)", selected: model.activeSetlistID == nil)
            }
            if !model.setlists.isEmpty {
                Section("Setlists") {
                    ForEach(model.setlists) { list in
                        Button { model.activateSetlist(list.id) } label: {
                            item("\(list.name) (\(list.entries.count))", selected: list.id == model.activeSetlistID)
                        }
                    }
                }
            }
            Divider()
            Button(action: onNew) { Label("New Setlist…", systemImage: "plus") }
            if let list = model.activeSetlist {
                Button(action: onRename) { Label("Rename…", systemImage: "pencil") }
                // A file with the setlist and the user's own songs in it (to keep, or for a bandmate).
                Button { model.exportSetlist(list.id) } label: { Label("Export Setlist…", systemImage: "square.and.arrow.up") }
                Button(role: .destructive, action: onDelete) { Label("Delete…", systemImage: "trash") }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "list.number")
                Text(model.activeSetlist?.name ?? "No Setlist").lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.dim)
            }
            .frame(maxWidth: .infinity)
            .menuAccessibility("Setlist", value: model.activeSetlist?.name ?? "None")
        }
        .menuStyle(.button)
        .buttonStyle(PanelButtonStyle())
        .help("The setlist Previous / Next Song follow (buttons, pedal, MIDI). Kept with the project.")
    }

    @ViewBuilder private func item(_ title: String, selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}

/// The setlist's songs in order: tap plays one, drag (or the context menu) reorders, swipe removes.
private struct SetlistList: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        let entries = model.setlistEntries
        List {
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                SetlistRow(model: model, index: i, entry: e)
                    .contentShape(Rectangle())
                    .onTapGesture { model.playSetlistEntry(i) }
                    .accessibilityAction { model.playSetlistEntry(i) }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4))
                    .contextMenu {
                        Button { model.playSetlistEntry(i) } label: { Label("Play", systemImage: "play") }
                        if i > 0 {
                            Button { model.moveInSetlist(from: [i], to: i - 1) } label: { Label("Move Up", systemImage: "arrow.up") }
                        }
                        if i < entries.count - 1 {
                            Button { model.moveInSetlist(from: [i], to: i + 2) } label: { Label("Move Down", systemImage: "arrow.down") }
                        }
                        Button(role: .destructive) { model.removeFromSetlist(at: [i]) } label: {
                            Label("Remove from Setlist", systemImage: "minus.circle")
                        }
                    }
            }
            .onMove { model.moveInSetlist(from: $0, to: $1) }
            .onDelete { model.removeFromSetlist(at: $0) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, max(36, Theme.touch))
    }
}

/// Number, title (and artist or style), tempo; the song the gig is at is lit.
private struct SetlistRow: View {
    @ObservedObject var model: PedalViewModel
    let index: Int
    let entry: SetlistEntry

    var body: some View {
        // The pedal moves the position too: read it on a timer.
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let here = model.setlistPosition == index
            HStack(spacing: 10) {
                Text("\(index + 1)")
                    .font(.system(size: Theme.small(12), weight: .bold, design: .monospaced))
                    .frame(minWidth: 26)
                    .padding(.vertical, 3)
                    .background(here ? Theme.accent : Theme.panelHi, in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(here ? Color.black : Theme.dim)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title).font(.callout.weight(here ? .semibold : .regular)).lineLimit(1)
                    Text(entry.subtitle).font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(Int(entry.tempo.rounded()))").font(.callout.monospacedDigit()).foregroundStyle(Theme.dim)
            }
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(index + 1). \(entry.title), \(entry.subtitle), \(Int(entry.tempo.rounded())) BPM")
        .accessibilityAddTraits(.isButton)
    }
}

/// Adds what plays now at the end.
private struct AddToSetlistButton: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        let entry = model.currentSetlistEntry
        Button { model.addCurrentToSetlist() } label: {
            Label(entry.map { "Add “\($0.title)”" } ?? "Add the Current Song", systemImage: "plus")
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(PanelButtonStyle())
        .disabled(entry == nil)
        .help("Adds the song that is selected now, at its current tempo. In Beats and Songs, a song's context menu adds it too.")
    }
}

private struct SetlistEmptyNote: View {
    var body: some View {
        Text("Empty. Choose a song in Beats or Songs and add it here (or with “Add to Setlist” in its context menu). Each song keeps the tempo it had when you added it.")
            .font(.callout)
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 8)
    }
}

private struct NoSetlistNote: View {
    var onNew: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A setlist is your song order for a gig. Previous / Next Song (buttons, pedal, MIDI) then go through it, each song at its own tempo, and Program Change 0, 1, 2 … picks its songs.")
                .font(.callout)
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onNew) { Label("New Setlist…", systemImage: "plus") }
                .buttonStyle(PanelButtonStyle(highlight: true))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 8)
    }
}

/// "Add to Setlist" for a song's context menu in Beats and Songs.
struct AddToSetlistMenuItem: View {
    @ObservedObject var model: PedalViewModel
    let entry: SetlistEntry?

    var body: some View {
        if let list = model.activeSetlist, let entry {
            Button { model.addToSetlist(entry) } label: {
                Label("Add to “\(list.name)”", systemImage: "text.badge.plus")
            }
        }
    }
}
