import AppKit
import SwiftUI

struct LibraryView: View {
    let library: CrazyNotesLibrary
    let presentation: LibraryPresentation
    let settings: SettingsModel
    let showSettings: () -> Void
    let openNote: (UUID, NoteFlight.Source?) -> Void
    let dragNote: (UUID, NoteDragUpdate) -> Void
    let renameNote: (UUID) -> Void
    let deleteNote: (UUID) -> Void
    let createFolderForNote: (UUID) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var selection: UUID?
    @State private var folderID: UUID?
    @State private var showsFolders = false
    @State private var showsSort = false
    @State private var showsFormatting = false
    @State private var turnOffLockRequest = 0
    @State private var expanded = false
    @State private var pickup = 0
    @State private var cardOffset = CGSize.zero
    @State private var restOffset = CGSize.zero
    @State private var cardSizes: [UUID: CGSize] = [:]
    @State private var cardSource = NoteCardSource()
    @State private var referenceDay = Date()

    private var notes: [CrazyNote] { library.visibleNotes(folder: folderID) }
    private var selected: CrazyNote? { selection.flatMap(library.note) }
    private var selectedIsOutside: Bool { selection.map(presentation.floatingNotes.contains) ?? false }
    private var selectedIsLocked: Bool { selected.map(library.isLocked) ?? false }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(minWidth: 270, idealWidth: 308, maxWidth: 326)
                .background(.white.opacity(colorScheme == .dark ? 0.06 : 0.32))
            Rectangle().fill(ink.opacity(0.10)).frame(width: 1)
            workspace
        }
        .frame(minWidth: 680, minHeight: 440)
        .overlay(alignment: .top) {
            WindowDragArea(zoom: true)
                .frame(height: 22)
                .accessibilityHidden(true)
        }
        .background { WorkspaceBackdrop() }
        .crazyNotesFont(16)
        .foregroundStyle(ink)
        .tracking(CrazyNotesType.letterSpacing)
        .tint(Color(red: 0.24, green: 0.46, blue: 0.60))
        .onChange(of: notes.map(\.id), initial: true) { _, current in
            if let selection, current.contains(selection) { return }
            selection = current.first
        }
        .onChange(of: selection) { previous, _ in
            if let previous { library.relock(previous) }
            dismissNoteOptions()
            showsSort = false
            resetCardPosition()
        }
        .onChange(of: selectedIsOutside || selectedIsLocked) { _, unavailable in
            if unavailable { dismissNoteOptions() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            if event.object is NotePanel { dismissNoteOptions() }
        }
        .onChange(of: presentation.returnedNote?.request, initial: true) { _, _ in
            guard let id = presentation.returnedNote?.id, let note = library.note(id) else { return }
            if let folderID, folderID != note.folderID { self.folderID = nil }
            selection = id
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in referenceDay = .now }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in referenceDay = .now }
        .environment(\.crazyNotesTextSize, settings.textSize)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                CrazyNotesWordmark()
                    .overlay { WindowDragArea(zoom: true).accessibilityHidden(true) }
                    .padding(.leading, 76)
                Spacer(minLength: 6)
                GlassIcon(symbol: "folder", label: "Folders", action: { showsFolders.toggle() })
                    .accessibilityIdentifier("folders")
                    .popover(isPresented: $showsFolders, arrowEdge: .bottom) {
                        FolderPopover(library: library, selected: folderID) { id in
                            folderID = id
                        }
                    }
            }
            .padding(.top, 23)

            HStack {
                Button {
                    showsSort.toggle()
                } label: {
                    HStack(spacing: 7) {
                        Text(library.sort.name)
                            .crazyNotesFont(16)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 31)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityLabel("Sort notes")
                .accessibilityValue(library.sort.name)
                .accessibilityIdentifier("sort-notes")
                .popover(isPresented: $showsSort, arrowEdge: .bottom) {
                    VStack(spacing: 2) {
                        ForEach(NoteSort.allCases) { sort in
                            PopoverRow(title: sort.name, selected: library.sort == sort) {
                                library.setSort(sort)
                                showsSort = false
                            }
                        }
                    }
                    .padding(8)
                    .frame(width: 138)
                    .crazyNotesFont(16)
                }

                if let folder = library.folder(folderID) {
                    HStack(spacing: 4) {
                        FolderGlyph(color: folder.color)
                        Text(folder.name).lineLimit(1)
                    }
                    .crazyNotesFont(14)
                    .foregroundStyle(ink.opacity(0.72))
                }
                Spacer(minLength: 1)
                Button(action: newNote) {
                    Label("New Note", systemImage: "plus")
                        .crazyNotesFont(16)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .foregroundStyle(.white)
                        .background(
                            LinearGradient(colors: [Color(red: 0.16, green: 0.36, blue: 0.68),
                                                    Color(red: 0.12, green: 0.27, blue: 0.55)],
                                           startPoint: .top, endPoint: .bottom),
                            in: .capsule
                        )
                        .overlay { Capsule().strokeBorder(.white.opacity(0.25)).allowsHitTesting(false) }
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .shadow(color: Color(red: 0.12, green: 0.29, blue: 0.55).opacity(0.24), radius: 4, y: 2)
                .accessibilityIdentifier("new-note")
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(notes) { note in
                            noteRow(note)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.automatic)
                .accessibilityIdentifier("notes-list")
                .onChange(of: selection) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            if let error = library.storageError {
                Text(error).crazyNotesFont(15).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GlassIcon(symbol: "gearshape", label: "Settings", action: showSettings)
                .accessibilityIdentifier("library-settings")
        }
        .padding(.horizontal, 15)
        .padding(.bottom, 12)
    }

    private func noteRow(_ note: CrazyNote) -> some View {
        let rowSelected = note.id == selection
        let folder = library.folder(note.folderID)
        let timestamp = timestampLabel(for: library.sort.date(for: note))
        return Button {
            selection = note.id
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if note.isPinnedToTop {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ink.opacity(0.75))
                            .accessibilityHidden(true)
                    }
                    if library.isLocked(note) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(ink.opacity(0.65))
                            .accessibilityHidden(true)
                    }
                    Text(note.displayTitle)
                        .crazyNotesFont(19)
                        .lineLimit(1)
                }
                HStack(spacing: 5) {
                    Text(timestamp).lineLimit(1).layoutPriority(1)
                    if library.isLocked(note) {
                        Text("·").accessibilityHidden(true)
                        Text("Locked note").lineLimit(1)
                    } else if !note.excerpt.isEmpty {
                        Text("·").accessibilityHidden(true)
                        Text(note.excerpt).lineLimit(1)
                    }
                }
                .crazyNotesFont(13)
                .foregroundStyle(ink.opacity(0.68))
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, minHeight: 53, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(note.displayTitle)
        .accessibilityValue(note.isPinnedToTop ? "Pinned, \(timestamp)" : timestamp)
        .accessibilityHint(folder.map { "In \($0.name)" } ?? "")
        .accessibilityAddTraits(rowSelected ? .isSelected : [])
        .background(.white.opacity(rowSelected ? (colorScheme == .dark ? 0.14 : 0.72) : 0), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.white.opacity(rowSelected ? (colorScheme == .dark ? 0.25 : 0.88) : 0))
                .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) {
            if let folder {
                Capsule()
                    .fill(folder.color.color)
                    .frame(width: 3)
                    .padding(.leading, 3)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .shadow(color: .black.opacity(rowSelected ? 0.10 : 0), radius: 8, y: 4)
        .contextMenu {
            Button(note.isPinnedToTop ? "Unpin from Top" : "Pin to Top",
                   systemImage: note.isPinnedToTop ? "pin.slash" : "pin") {
                library.toggleListPin(note.id)
            }
            Button("Rename Note…", systemImage: "pencil") { renameNote(note.id) }
            Menu("Move to Folder", systemImage: "folder") {
                Section {
                    Picker("Folder", selection: Binding(
                        get: { library.note(note.id)?.folderID },
                        set: { id in library.edit(note.id) { $0.folderID = id } }
                    )) {
                        Text("No Folder").tag(nil as UUID?)
                        ForEach(library.folders) { destination in
                            Text(destination.name).tag(Optional(destination.id))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    Button("New Folder", systemImage: "folder.badge.plus") { createFolderForNote(note.id) }
                }
            }
            Divider()
            Button("Delete Note…", systemImage: "trash", role: .destructive) { deleteNote(note.id) }
        }
    }

    private func timestampLabel(for date: Date) -> String {
        let time = date.formatted(.dateTime.hour().minute())
        if Calendar.autoupdatingCurrent.isDate(date, inSameDayAs: referenceDay) { return time }
        return date.formatted(.dateTime.month(.abbreviated).day().year().hour().minute())
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            tools
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 15)
                .padding(.top, 25)
                .zIndex(1)

            if let note = selected {
                if showsFormatting, !selectedIsOutside, !selectedIsLocked {
                    NoteFormatBar(style: Binding(
                        get: { library.note(note.id)?.effectiveStyle ?? note.effectiveStyle },
                        set: { style in
                            guard selection == note.id, !selectedIsOutside, !selectedIsLocked else { return }
                            library.edit(note.id) { $0.bodyStyle = style }
                        }
                    ))
                    .id(note.id)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                }
                GeometryReader { area in
                    let size = cardSize(for: note.id, in: area.size)
                    ZStack {
                        if selectedIsOutside { pinnedNotePlaceholder }
                        noteCard(note, size: size, in: area.size)
                    }
                    .id(note.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onChange(of: area.size) { _, _ in resetCardPosition() }
                }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "note.text")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(paperInk.opacity(0.63))
                        .frame(width: 63, height: 63)
                        .background(Paper.lemon.color.gradient, in: .rect(cornerRadius: 15))
                        .rotationEffect(.degrees(-7))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 5)
                        .accessibilityHidden(true)
                    Text(folderID == nil ? "No notes yet" : "This folder is empty")
                        .crazyNotesFont(28)
                    Text("Press ⌘⌃S for a floating note anywhere on your Mac.")
                        .crazyNotesFont(15)
                        .foregroundStyle(ink.opacity(0.67))
                }
                .multilineTextAlignment(.center)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cardSize(for id: UUID, in area: CGSize) -> CGSize {
        let maximum = CGSize(width: max(0, area.width - 20), height: max(0, area.height - 20))
        if expanded { return maximum }
        if let size = cardSizes[id] {
            return CGSize(width: min(size.width, maximum.width), height: min(size.height, maximum.height))
        }
        return CGSize(width: max(0, min(area.width - 40, 410)), height: max(0, min(area.height - 42, 352)))
    }

    private func cardResizeTarget(for id: UUID, size: CGSize, in area: CGSize) -> NoteResizeTarget {
        let frame = CGRect(x: (area.width - size.width) / 2 + cardOffset.width,
                           y: (area.height - size.height) / 2 - cardOffset.height,
                           width: size.width, height: size.height)
        let limits = CGRect(origin: .zero, size: area).insetBy(dx: 10, dy: 10).union(frame)
        let minimum = CGSize(width: min(285, size.width), height: min(230, size.height))
        return NoteResizeTarget(frame: frame, limits: limits, minimum: minimum) { rect in
            guard selection == id, !selectedIsOutside else { return }
            guard rect.size != cardSize(for: id, in: area) else { return }
            expanded = false
            cardSizes[id] = rect.size
            cardOffset = CGSize(width: rect.midX - area.width / 2, height: area.height / 2 - rect.midY)
            restOffset = cardOffset
        }
    }

    private func noteCard(_ note: CrazyNote, size: CGSize, in workspaceSize: CGSize) -> some View {
        ZStack(alignment: .top) {
            if !selectedIsOutside {
                NoteEditor(library: library, note: note, turnOffLockRequest: turnOffLockRequest)
                    .environment(\.colorScheme, .light)
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 24)
                    .frame(width: size.width, height: size.height)
                    .background(note.paper.color.gradient, in: .rect(cornerRadius: 18))
                    .background { NoteCardCapture(source: cardSource, noteID: note.id) }
                    .overlay {
                        RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.44))
                            .allowsHitTesting(false)
                    }
                    .shadow(color: Color(red: 0.33, green: 0.22, blue: 0.13).opacity(0.25), radius: 15, y: 11)
                    .modifier(NotePickupEffect(pickup: pickup))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background {
            // Keep the recognizer attached until the pointer is released outside the library.
            NotePickupArea(available: !selectedIsOutside, hapticsEnabled: settings.hapticsEnabled,
                           immediateDragHeight: 24,
                           resizeTarget: { _ in cardResizeTarget(for: note.id, size: size, in: workspaceSize) }) { update in
                if update.pickedUp { pickup += 1 }
                if update.isOutside {
                    resetCardPosition()
                    dragNote(note.id, update)
                } else {
                    let position = CGSize(width: restOffset.width + update.translation.width,
                                          height: restOffset.height + update.translation.height)
                    if update.ended {
                        let x = max(0, (workspaceSize.width - size.width) / 2)
                        let y = max(0, (workspaceSize.height - size.height) / 2)
                        restOffset = CGSize(width: min(max(position.width, -x), x),
                                            height: min(max(position.height, -y), workspaceSize.height - y - size.height / 2))
                        cardOffset = restOffset
                    } else {
                        cardOffset = position
                    }
                }
            }
        }
        .offset(cardOffset)
    }

    private var pinnedNotePlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "pin")
                .font(.system(size: 25, weight: .medium))
                .accessibilityHidden(true)
            Text("Note Pinned Outside")
                .crazyNotesFont(25)
                .accessibilityIdentifier("note-pinned-outside")
        }
        .foregroundStyle(ink.opacity(0.51))
        .padding(18)
        .allowsHitTesting(false)
    }

    private func dismissNoteOptions() {
        guard showsFormatting else { return }
        showsFormatting = false
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible {
            NSColorPanel.shared.orderOut(nil)
        }
    }

    private func resetCardPosition() {
        cardOffset = .zero
        restOffset = .zero
    }

    private var tools: some View {
        HStack(spacing: 3) {
            ForEach(Paper.allCases) { paper in
                let isSelected = selected?.paper == paper
                Swatch(color: paper.color, label: "\(paper.name) paper", selected: isSelected) {
                    if let selection { library.edit(selection) { $0.paper = paper } }
                }
                .accessibilityIdentifier("paper-\(paper.rawValue)")
                .disabled(selection == nil || selectedIsOutside || selectedIsLocked)
            }

            Rectangle().fill(ink.opacity(0.18)).frame(width: 1, height: 20)
                .padding(.horizontal, 2)

            toolButton("textformat", "Format Text", color: showsFormatting ? .accentColor : ink.opacity(0.70)) {
                if showsFormatting { dismissNoteOptions() } else { showsFormatting = true }
            }
            .accessibilityIdentifier("format-note")
            .accessibilityAddTraits(showsFormatting ? .isSelected : [])
            .disabled(selection == nil || selectedIsOutside || selectedIsLocked)

            let protected = selected?.isProtected == true
            toolButton(NoteProtectionIcon.symbol(protected), NoteProtectionIcon.label(protected),
                       color: protected && colorScheme == .light ? Color(white: 0.46)
                           : NoteProtectionIcon.color(protected, onDarkSurface: colorScheme == .dark)) {
                guard let note = selected else { return }
                if note.isProtected {
                    turnOffLockRequest += 1
                } else {
                    library.setProtection(note.id, enabled: true)
                }
            }
            .accessibilityIdentifier("library-lock-note")
            .accessibilityValue(NoteProtectionIcon.value(protected))
            .disabled(selection == nil || selectedIsOutside)

            let floatLabel = selectedIsOutside ? "Show floating note" : "Pin note outside"
            Button {
                if let selection { openNote(selection, cardSource.frame(for: selection)) }
            } label: {
                FloatNoteGlyph()
                    .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 23, height: 19)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(ink.opacity(0.70))
            .accessibilityLabel(floatLabel)
            .accessibilityIdentifier("float-note")
            .help(floatLabel)
            .disabled(selection == nil)
            toolButton(expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                       expanded ? "Restore note size" : "Expand note") {
                resetCardPosition()
                expanded.toggle()
            }
                .accessibilityIdentifier("expand-note")
                .disabled(selection == nil || selectedIsOutside)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func toolButton(_ icon: String, _ title: String, color: Color = ink.opacity(0.70),
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 26, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(color)
        .accessibilityLabel(title)
        .help(title)
    }

    private func newNote() { selection = library.createNote(folder: folderID) }
}

private struct WorkspaceBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(colors: colorScheme == .dark ? [
                Color(red: 0.23, green: 0.19, blue: 0.22),
                Color(red: 0.15, green: 0.23, blue: 0.29),
                Color(red: 0.25, green: 0.20, blue: 0.20)
            ] : [
                Color(red: 0.96, green: 0.87, blue: 0.81),
                Color(red: 0.86, green: 0.94, blue: 0.96),
                Color(red: 0.99, green: 0.91, blue: 0.84)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { area in
                Ellipse()
                    .fill(Color(red: 0.99, green: 0.70, blue: 0.57).opacity(colorScheme == .dark ? 0.13 : 0.41))
                    .frame(width: area.size.width * 0.85, height: area.size.height * 0.72)
                    .rotationEffect(.degrees(26))
                    .blur(radius: 34)
                    .offset(x: -area.size.width * 0.34, y: -area.size.height * 0.23)
                Ellipse()
                    .fill(Color(red: 0.52, green: 0.79, blue: 0.93).opacity(colorScheme == .dark ? 0.13 : 0.39))
                    .frame(width: area.size.width * 0.95, height: area.size.height * 0.51)
                    .rotationEffect(.degrees(18))
                    .blur(radius: 38)
                    .offset(x: area.size.width * 0.28, y: -area.size.height * 0.22)
                Ellipse()
                    .fill(Color(red: 1, green: 0.74, blue: 0.61).opacity(colorScheme == .dark ? 0.11 : 0.31))
                    .frame(width: area.size.width * 0.82, height: area.size.height * 0.50)
                    .blur(radius: 46)
                    .offset(x: area.size.width * 0.41, y: area.size.height * 0.70)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct Swatch: View {
    let color: Color
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay { Circle().strokeBorder(ink.opacity(0.16)) }
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay {
                    if selected { Circle().strokeBorder(ink.opacity(0.44), lineWidth: 2) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(label)
    }
}

private struct PopoverRow: View {
    let title: String
    var folderColor: FolderColor? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Text(title).lineLimit(1)
                Spacer(minLength: 5)
                if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)) }
                if let folderColor { FolderGlyph(color: folderColor) }
            }
            .crazyNotesFont(16)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(ink.opacity(selected ? 0.08 : 0), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct FolderGlyph: View {
    let color: FolderColor?

    var body: some View {
        Image(systemName: color == nil ? "folder" : "folder.fill")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(color?.color ?? .gray)
            .accessibilityHidden(true)
    }
}

struct FolderPopover: View {
    let library: CrazyNotesLibrary
    let selected: UUID?
    let choose: (UUID?) -> Void
    @State private var creating = false
    @State private var renamingID: UUID?
    @State private var confirmingDeleteID: UUID?
    @State private var name = ""
    @State private var renameText = ""
    @State private var color = FolderColor.blue
    @FocusState private var editingName: Bool
    @FocusState private var editingRename: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if creating {
                TextField("Folder name", text: $name)
                    .focused($editingName)
                    .accessibilityIdentifier("folder-name")
                    .onSubmit(createFolder)
                colorPicker
                HStack {
                    Button("Cancel") { creating = false }
                    Spacer()
                    Button("Create", action: createFolder).buttonStyle(.borderedProminent)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("create-folder")
                }
                .padding(.bottom, 5)
            } else {
                Button {
                    name = ""
                    color = FolderColor.allCases.randomElement() ?? .blue
                    renamingID = nil
                    confirmingDeleteID = nil
                    creating = true
                    editingName = true
                } label: {
                    Label("Create New Folder", systemImage: "folder")
                        .crazyNotesFont(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(7)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider()
            PopoverRow(title: "All Notes", selected: selected == nil) {
                renamingID = nil
                confirmingDeleteID = nil
                choose(nil)
            }
            FolderRows(folders: library.folders, selected: selected,
                       choose: { id in
                           renamingID = nil
                           confirmingDeleteID = nil
                           choose(id)
                       },
                       onRename: { folder in
                           creating = false
                           confirmingDeleteID = nil
                           choose(folder.id)
                           renameText = folder.name
                           renamingID = folder.id
                           editingRename = true
                       },
                       onDelete: { folder in
                           creating = false
                           renamingID = nil
                           choose(folder.id)
                           confirmingDeleteID = folder.id
                       })
            if !creating, let folder = library.folder(selected) {
                Divider()
                if renamingID == folder.id {
                    TextField("Rename folder", text: $renameText)
                        .focused($editingRename)
                        .accessibilityIdentifier("rename-folder-name")
                        .onSubmit { saveRename(folder.id) }
                    HStack {
                        Button("Cancel") { renamingID = nil }
                        Spacer()
                        Button("Save") { saveRename(folder.id) }
                            .buttonStyle(.borderedProminent)
                            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("save-folder-name")
                    }
                } else if confirmingDeleteID == folder.id {
                    Text("Delete “\(folder.name)”? Notes stay in All Notes.")
                        .crazyNotesFont(13)
                        .foregroundStyle(ink.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Cancel") { confirmingDeleteID = nil }
                        Spacer()
                        Button("Delete Folder", role: .destructive) {
                            confirmingDeleteID = nil
                            library.deleteFolder(folder.id)
                            choose(nil)
                        }
                        .accessibilityIdentifier("confirm-delete-folder")
                    }
                } else {
                    HStack(spacing: 5) {
                        ForEach(FolderColor.allCases) { color in
                            folderColorButton(color, selected: folder.color == color) {
                                library.changeFolderColor(folder.id, to: color)
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Button {
                            renameText = folder.name
                            renamingID = folder.id
                            editingRename = true
                        } label: {
                            Label("Rename", systemImage: "pencil")
                                .crazyNotesFont(14)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("rename-folder-button")
                        Spacer()
                        Button(role: .destructive) {
                            confirmingDeleteID = folder.id
                        } label: {
                            Label("Delete", systemImage: "trash")
                                .crazyNotesFont(14)
                                .foregroundStyle(Color(red: 0.72, green: 0.16, blue: 0.18))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("delete-folder-button")
                    }
                    .padding(.top, 3)
                    .padding(.horizontal, 4)
                }
            }
        }
        .crazyNotesFont(16)
        .foregroundStyle(ink)
        .padding(10)
        .frame(width: 244)
    }

    private var colorPicker: some View {
        HStack(spacing: 5) {
            ForEach(FolderColor.allCases) { option in
                folderColorButton(option, selected: option == color) { color = option }
            }
        }
    }

    private func folderColorButton(_ color: FolderColor, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FolderGlyph(color: color)
                .frame(width: 29, height: 29)
                .background(ink.opacity(selected ? 0.13 : 0), in: .rect(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(color.name) folder color")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(color.name) folder color")
    }

    private func createFolder() {
        if let id = library.createFolder(named: name, color: color) {
            creating = false
            choose(id)
        }
    }

    private func saveRename(_ id: UUID) {
        if library.renameFolder(id, to: renameText) {
            renamingID = nil
        }
    }
}

private struct FolderRows: View {
    let folders: [NoteFolder]
    let selected: UUID?
    let choose: (UUID) -> Void
    var onRename: ((NoteFolder) -> Void)? = nil
    var onDelete: ((NoteFolder) -> Void)? = nil

    var body: some View {
        if !folders.isEmpty {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(folders) { folder in
                        PopoverRow(title: folder.name, folderColor: folder.color, selected: folder.id == selected) {
                            choose(folder.id)
                        }
                        .contextMenu {
                            if let onRename {
                                Button("Rename Folder…", systemImage: "pencil") { onRename(folder) }
                            }
                            if let onDelete {
                                Button("Delete Folder", systemImage: "trash", role: .destructive) { onDelete(folder) }
                            }
                        }
                    }
                }
            }
            .frame(height: min(190, CGFloat(folders.count) * 32))
        }
    }
}
