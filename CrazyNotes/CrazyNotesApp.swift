import AppKit
import Carbon
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@main
struct CrazyNotesApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        let controller = AppController()
        application.delegate = controller
        application.run()
        withExtendedLifetime(controller) {}
    }
}

@MainActor
@Observable
final class LibraryPresentation {
    var returnedNote: (id: UUID, request: UUID)?
    var floatingNotes: Set<UUID> = []
}

private struct NotePlacement: Codable {
    let frame: CGRect
    let pinned: Bool
    // Missing in older saves, which contained only explicitly docked notes.
    var reopenOnLaunch: Bool?
    var attachedBundleID: String?
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate {
    private let library: CrazyNotesLibrary
    private let presentation = LibraryPresentation()
    private let settingsModel: SettingsModel
    private let isTest: Bool
    private let preferences: UserDefaults
    private var statusItem: NSStatusItem?
    private var outsideMonitors: [Any] = []
    private var libraryWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var notes: [UUID: FloatingNoteController] = [:]
    // Keep window positions local to this Mac, even when the library is shared.
    private var docked: [UUID: NotePlacement] = [:] {
        didSet {
            if docked.isEmpty { preferences.removeObject(forKey: "dockedNotes") }
            else if let data = try? JSONEncoder().encode(docked) { preferences.set(data, forKey: "dockedNotes") }
        }
    }
    private var shortcut: GlobalShortcut?
    private var launchedAtLogin = false
    private var lastExternalApp: NSRunningApplication?

    override init() {
        #if DEBUG
        let testStoreName = ProcessInfo.processInfo.environment["CRAZYNOTES_TEST_STORE_NAME"]
        let testSeedJSON = ProcessInfo.processInfo.environment["CRAZYNOTES_TEST_SEED_JSON"]
        #else
        let testStoreName: String? = nil
        let testSeedJSON: String? = nil
        #endif
        isTest = testStoreName != nil
        let defaultURL = URL.applicationSupportDirectory.appending(path: "CrazyNotes/library.json")
        let storageURL: URL
        if let testStoreName {
            let folder = URL.applicationSupportDirectory.appending(path: "CrazyNotesTests").appending(path: testStoreName)
            let fileURL = folder.appending(path: "library.json")
            if let testSeedJSON, !FileManager.default.fileExists(atPath: fileURL.path) {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? Data(testSeedJSON.utf8).write(to: fileURL, options: .atomic)
            }
            storageURL = fileURL
            preferences = UserDefaults(suiteName: "com.aadikaul.crazynotes.tests.\(testStoreName)") ?? .standard
        } else {
            storageURL = defaultURL
            preferences = .standard
        }
        settingsModel = SettingsModel(preferences: preferences)
        if let bookmark = preferences.data(forKey: "libraryFolderBookmark") {
            do {
                library = try CrazyNotesLibrary(bookmark: bookmark)
            } catch {
                library = CrazyNotesLibrary(url: storageURL)
                settingsModel.storageMessage = "The saved folder is unavailable. Crazy Notes opened its default local library."
            }
        } else {
            library = CrazyNotesLibrary(url: storageURL)
        }
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        CrazyNotesType.register()
        if let data = preferences.data(forKey: "dockedNotes"),
           let saved = try? JSONDecoder().decode([UUID: NotePlacement].self, from: data) {
            docked = saved.filter { library.note($0.key) != nil }
        }
        configureMenus()
        registerShortcut(settingsModel.shortcut, restoring: true)
        applyTheme()
        monitorOutsideClicks()
        rememberExternalApp(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeAppChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        library.onExternalReload = { [weak self] in
            guard let self else { return }
            docked = docked.filter { self.library.note($0.key) != nil }
            for (id, note) in Array(notes) where library.note(id) == nil {
                note.closeDeletedNote()
            }
        }
        library.watchLocation()

        // Open the library on every manual launch; only stay quiet when auto-launched at login.
        if isTest || !launchedAtLogin {
            showLibrary()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showLibrary()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for monitor in outsideMonitors { NSEvent.removeMonitor(monitor) }
        library.stopWatchingLocation()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let untitled = library.notes.filter { $0.trimmedTitle.isEmpty }
        if !untitled.isEmpty && !library.skipsUntitledWarning {
            let alert = NSAlert()
            alert.messageText = "Delete untitled notes and quit?"
            alert.informativeText = "Quitting Crazy Notes will delete any notes that still have no title."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Delete and Quit").hasDestructiveAction = true
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don’t show this warning again"
            sender.activate()
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            for note in untitled {
                guard library.deleteUntitled(note.id, skipFutureWarnings: alert.suppressionButton?.state == .on) else {
                    return .terminateCancel
                }
            }
        } else {
            for note in untitled where !library.deleteUntitled(note.id) { return .terminateCancel }
        }

        if !library.flush(), library.storageError != nil, !library.notes.isEmpty {
            let alert = NSAlert()
            alert.messageText = library.storageError ?? "Could not save Crazy Notes."
            alert.addButton(withTitle: "Keep Editing")
            sender.activate()
            alert.runModal()
            return .terminateCancel
        }
        // Only save the layout after the user has confirmed quitting and the notes are on disk.
        var placements = docked
        for (id, controller) in notes where library.note(id) != nil {
            placements[id] = controller.placementForQuit
        }
        docked = placements
        return .terminateNow
    }

    private func registerShortcut(_ option: NoteShortcut, restoring: Bool = false) {
        if shortcut != nil, option == settingsModel.shortcut { return }
        let previous = settingsModel.shortcut
        shortcut = nil
        func install(_ option: NoteShortcut) -> GlobalShortcut? {
            GlobalShortcut(option: option) { [weak self] in self?.newFloatingNote() }
        }
        shortcut = install(option)
        if shortcut != nil {
            settingsModel.chooseShortcut(option)
            settingsModel.shortcutMessage = nil
        } else if !restoring {
            shortcut = install(previous)
            settingsModel.shortcutMessage = "\(option.label) couldn’t be registered. Choose a different shortcut."
        }
        settingsModel.shortcutAvailable = shortcut != nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        menu.removeAllItems()
        // Carbon owns the global shortcut. Display its label without registering it again.
        let newNote = actionItem("New Sticky Note", #selector(newFloatingNote))
        if settingsModel.shortcutAvailable {
            let style = NSMutableParagraphStyle()
            style.tabStops = [NSTextTab(textAlignment: .right, location: 206)]
            let title = NSMutableAttributedString(string: "New Sticky Note\t\(settingsModel.shortcut.label)",
                                                   attributes: [.paragraphStyle: style])
            let hint = (title.string as NSString).range(of: settingsModel.shortcut.label, options: .backwards)
            title.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: hint)
            newNote.attributedTitle = title
        }
        newNote.identifier = NSUserInterfaceItemIdentifier("status-new-note")
        menu.addItem(newNote)
        menu.addItem(actionItem("Open Crazy Notes", #selector(showLibrary)))
        if !settingsModel.shortcutAvailable {
            menu.addItem(actionItem("\(settingsModel.shortcut.label) is unavailable — Change in Settings…", #selector(showSettings)))
        }

        let recent = NSMenu(title: "Recent Notes")
        for note in library.recentNotes(limit: 5) {
            let item = actionItem(note.displayTitle, #selector(openRecent(_:)))
            item.representedObject = note.id
            recent.addItem(item)
        }
        let recentItem = NSMenuItem(title: "Recent Notes", action: nil, keyEquivalent: "")
        if recent.items.isEmpty {
            let empty = NSMenuItem(title: "No saved notes", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recent.addItem(empty)
        }
        recentItem.submenu = recent
        menu.addItem(recentItem)
        let importItem = actionItem("Import Text File…", #selector(importTextFile))
        importItem.identifier = NSUserInterfaceItemIdentifier("status-import-text")
        menu.addItem(importItem)
        let toggle = actionItem(canShowNotes ? "Show All Floating Notes" : "Hide All Floating Notes",
                                #selector(toggleFloatingNotes))
        menu.addItem(toggle)
        menu.addItem(.separator())
        let settingsItem = actionItem("Settings…", #selector(showSettings), key: ",")
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        menu.addItem(settingsItem)
        menu.addItem(menuItem("Quit Crazy Notes", action: #selector(NSApplication.terminate(_:)), key: "q"))
    }

    @objc private func openRecent(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID, library.note(id) != nil else { return }
        showFloatingNote(id)
    }

    // The library or a panel may acquire focus before the pin's action runs.
    // Only external app activations can change the destination of a new pin.
    private func rememberExternalApp(_ app: NSRunningApplication?) {
        guard let app, app.activationPolicy == .regular, !app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let id = app.bundleIdentifier, !id.isEmpty, id != Bundle.main.bundleIdentifier else { return }
        lastExternalApp = app
    }

    private func pinTarget() -> NSRunningApplication? {
        rememberExternalApp(NSWorkspace.shared.frontmostApplication)
        guard let app = lastExternalApp, !app.isTerminated else { return nil }
        return app
    }

    @objc private func activeAppChanged(_ notification: Notification) {
        guard let active = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
            ?? NSWorkspace.shared.frontmostApplication,
            active.activationPolicy == .regular else { return }
        rememberExternalApp(active)
        syncAttachedNotes(activeBundleID: active.bundleIdentifier)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        syncAttachedNotes(activeBundleID: Bundle.main.bundleIdentifier)
    }

    private func syncAttachedNotes(activeBundleID: String?) {
        for note in notes.values { note.syncWithActiveApp(activeBundleID: activeBundleID) }
    }

    private var canShowNotes: Bool {
        !docked.isEmpty || notes.isEmpty || notes.values.contains { $0.isHidden }
    }

    @objc private func toggleFloatingNotes() {
        guard canShowNotes else { hideFloatingNotes(); return }
        for id in Array(docked.keys) {
            guard library.note(id) != nil else { docked.removeValue(forKey: id); continue }
            _ = floatingNote(id)
        }
        for note in notes.values { note.reveal(respectingAttachment: true) }
    }

    private func dockAllNotes(from source: UUID) {
        guard library.flush() else { return }
        // Closing a returned panel removes it from notes. Work from a snapshot.
        var saved = docked
        for (id, controller) in Array(notes) {
            if let placement = controller.dock(textSize: settingsModel.textSize) { saved[id] = placement }
        }
        docked = saved
        presentation.returnedNote = (source, UUID())
    }

    private func hideFloatingNotes() {
        for note in notes.values { note.hide() }
    }

    private func monitorOutsideClicks() {
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.checkOutsideClick()
            return event
        }) {
            outsideMonitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            self?.checkOutsideClick()
        }) {
            outsideMonitors.append(global)
        }
    }

    private func checkOutsideClick() {
        guard settingsModel.outsideClick == .hide,
              !notes.values.contains(where: { $0.containsPointer }) else { return }
        hideFloatingNotes()
    }

    private func applyTheme() {
        NSApp.appearance = settingsModel.theme.appearance
    }

    private func configureMenus() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Crazy Notes")
        status.button?.imagePosition = .imageOnly
        status.button?.toolTip = "Crazy Notes"
        status.button?.setAccessibilityIdentifier("crazy-notes-status-menu")
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        statusItem = status
        menuNeedsUpdate(menu)

        let bar = NSMenu()

        // Application menu
        let applicationItem = NSMenuItem()
        let application = NSMenu()
        application.addItem(menuItem("About Crazy Notes", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        application.addItem(.separator())
        application.addItem(actionItem("Settings…", #selector(showSettings), key: ","))
        application.addItem(.separator())
        application.addItem(menuItem("Hide Crazy Notes", action: #selector(NSApplication.hide(_:)), key: "h"))
        let hideOthers = menuItem("Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), key: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        application.addItem(hideOthers)
        application.addItem(menuItem("Show All", action: #selector(NSApplication.unhideAllApplications(_:))))
        application.addItem(.separator())
        application.addItem(menuItem("Quit Crazy Notes", action: #selector(NSApplication.terminate(_:)), key: "q"))
        applicationItem.submenu = application
        bar.addItem(applicationItem)

        // File menu
        let fileItem = NSMenuItem()
        let file = NSMenu(title: "File")
        file.addItem(actionItem("New Note", #selector(newFloatingNote), key: "n"))
        file.addItem(actionItem("Import Text File…", #selector(importTextFile)))
        file.addItem(.separator())
        file.addItem(menuItem("Close", action: #selector(NSWindow.performClose(_:)), key: "w"))
        fileItem.submenu = file
        bar.addItem(fileItem)

        // Edit menu
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(menuItem("Undo", action: Selector(("undo:")), key: "z"))
        let redo = menuItem("Redo", action: Selector(("redo:")), key: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        for (title, action, key) in [
            ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")
        ] {
            edit.addItem(menuItem(title, action: Selector(action), key: key))
        }
        editItem.submenu = edit
        bar.addItem(editItem)

        // Window menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(menuItem("Minimize", action: #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        windowMenu.addItem(menuItem("Zoom", action: #selector(NSWindow.performZoom(_:))))
        windowMenu.addItem(.separator())
        windowMenu.addItem(menuItem("Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:))))
        windowItem.submenu = windowMenu
        bar.addItem(windowItem)

        // Help menu
        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(actionItem("Crazy Notes Help", #selector(showHelp)))
        helpItem.submenu = helpMenu
        bar.addItem(helpItem)

        NSApp.mainMenu = bar
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }

    @objc private func showSettings() {
        settingsModel.refreshLoginStatus()
        if settingsWindow == nil {
            let window = ShortcutSettingsWindow(contentRect: CGRect(origin: .zero, size: SettingsView.size),
                                  styleMask: [.titled, .closable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Crazy Notes Settings"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isMovable = false
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.appearance = NSAppearance(named: .darkAqua)
            window.delegate = self
            let content = NSHostingView(rootView: SettingsView(
                model: settingsModel,
                library: library,
                onSelectShortcut: { [weak self] option in self?.registerShortcut(option) },
                onRecordShortcut: { [weak self] recording in
                    guard let self else { return }
                    if recording { shortcut = nil }
                    else if shortcut == nil { registerShortcut(settingsModel.shortcut, restoring: true) }
                },
                onToggleLogin: { [weak self] in self?.toggleLaunchAtLogin() },
                onThemeChange: { [weak self] in self?.applyTheme() },
                onChooseStorage: { [weak self] in self?.chooseStorageFolder() },
                onRevealStorage: { [weak self] in self?.revealStorageFolder() }
            ))
            content.safeAreaRegions = []
            window.contentView = content
            window.center()
            settingsWindow = window
        }
        guard let settingsWindow else { return }
        let libraryVisible = libraryWindow?.isVisible == true && libraryWindow?.isMiniaturized == false
        let libraryFullScreen = libraryWindow?.styleMask.contains(.fullScreen) == true
        settingsWindow.level = libraryFullScreen ? .floating : .normal
        if !settingsWindow.isVisible, let libraryWindow, libraryVisible {
            let frame = libraryWindow.frame
            let size = settingsWindow.frame.size
            let origin = CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
            settingsWindow.setFrameOrigin(origin)
        }
        NSApp.activate()
        if libraryVisible {
            libraryWindow?.orderFront(nil)
        }
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    private func chooseStorageFolder() {
        guard let settingsWindow else { return }
        let picker = NSOpenPanel()
        picker.title = "Choose Where to Save Crazy Notes"
        picker.prompt = "Choose Folder"
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.directoryURL = library.location.deletingLastPathComponent()
        picker.beginSheetModal(for: settingsWindow) { [weak self] response in
            guard response == .OK, let self, let folder = picker.url else { return }
            selectStorageFolder(folder)
        }
    }

    private func selectStorageFolder(_ folder: URL) {
        guard folder.standardizedFileURL != library.location.deletingLastPathComponent().standardizedFileURL else { return }
        do {
            let bookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            let target = try LibraryLocation(bookmark: bookmark)
            if target.fileExists {
                guard !library.notes.contains(where: { $0.trimmedTitle.isEmpty }), library.flush() else {
                    settingsModel.storageMessage = "Save or discard your open drafts before opening another library."
                    return
                }
                let alert = NSAlert()
                alert.messageText = "Open the library in this folder?"
                alert.informativeText = "Crazy Notes will open the notes in this folder. Your previous library stays in its original folder."
                alert.addButton(withTitle: "Open Library")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                try library.switchLocation(to: target, openingExisting: true)
                docked.removeAll()
                for note in Array(notes.values) { note.closeDeletedNote() }
            } else {
                try library.switchLocation(to: target, openingExisting: false)
            }
            preferences.set(bookmark, forKey: "libraryFolderBookmark")
            settingsModel.storageMessage = nil
        } catch {
            settingsModel.storageMessage = "The library folder could not be changed. \(error.localizedDescription)"
        }
    }

    private func revealStorageFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([library.location.deletingLastPathComponent()])
    }

    @objc private func showHelp() {
        let alert = NSAlert()
        alert.messageText = "Crazy Notes Help"
        alert.informativeText = """
        • Press \(settingsModel.shortcut.label) from any app to open a floating sticky note.
        • Use Touch ID or your Mac password to open a locked note temporarily or turn its lock off.
        • Drag above the title to move a note immediately, or hold the paper for one second before dragging.
        • Move the pointer over any corner of a note. When the diagonal arrow appears, drag to resize it.
        • Right-click a note in the list and choose Pin to Top to keep it first in its folder and All Notes.
        • Click Format Text in the library to change the font, size, color and bold style of the note body.
        • Type an asterisk and a space on an empty line to make a bullet.
        • Unpin a floating note to follow the last other app you used. Pin it again to show it above all apps.
        • Click Hide All (three small rockets) to return all floating notes. Choose Show All Floating Notes to restore their positions.
        • Use Folders in the library sidebar to create, rename, recolor, or delete folders.
        • Open Settings from the gear in the lower-left corner or with ⌘,.
        """
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.runModal()
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        let wasRegistered = service.status == .enabled || service.status == .requiresApproval
        settingsModel.statusMessage = nil
        do {
            if wasRegistered { try service.unregister() }
            else { try service.register() }
            settingsModel.refreshLoginStatus()
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            settingsModel.refreshLoginStatus()
            if !wasRegistered && service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                settingsModel.statusMessage = "The login setting could not be changed: \(error.localizedDescription)"
            }
        }
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(toggleFloatingNotes) || !notes.isEmpty || !docked.isEmpty
    }

    private func menuItem(_ title: String, action: Selector?, key: String = "") -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: key)
    }

    private func actionItem(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = menuItem(title, action: selector, key: key)
        item.target = self
        return item
    }

    @objc private func showLibrary() {
        if libraryWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Crazy Notes"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovable = false
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 680, height: 440)
            let content = NSHostingView(rootView: LibraryView(
                library: library,
                presentation: presentation,
                settings: settingsModel,
                showSettings: { [weak self] in self?.showSettings() },
                openNote: { [weak self] id, source in self?.pinFromLibrary(id, source: source) },
                dragNote: { [weak self] id, update in self?.floatingNote(id).followDrag(update) },
                renameNote: { [weak self] id in self?.promptToRenameNote(id) },
                deleteNote: { [weak self] id in self?.confirmNoteDeletion(id) },
                createFolderForNote: { [weak self] id in self?.promptToCreateFolder(assigningNote: id) }
            ))
            content.safeAreaRegions = []
            window.contentView = content
            window.delegate = self
            window.center()
            libraryWindow = window
        }
        NSApp.activate()
        libraryWindow?.deminiaturize(nil)
        libraryWindow?.makeKeyAndOrderFront(nil)
        // Login launches stay in the background until the library is opened.
        // floatingNote consumes each saved placement, so later Dock clicks do not reopen it.
        let pending = docked.compactMap { id, saved in saved.reopenOnLaunch == true ? id : nil }
        for id in pending where library.note(id) != nil {
            floatingNote(id).reveal(respectingAttachment: true)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === libraryWindow {
            library.relockAll()
        }
    }

    func windowWillClose(_ notification: Notification) {
        let closed = notification.object as? NSWindow
        if closed === libraryWindow {
            library.relockAll()
            library.flush()
        } else if closed === settingsWindow,
                  let libraryWindow, libraryWindow.isVisible, !libraryWindow.isMiniaturized {
            libraryWindow.makeKeyAndOrderFront(nil)
        }
    }

    private func promptToRenameNote(_ id: UUID) {
        guard let window = libraryWindow, let note = library.note(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Note"
        let field = NSTextField(string: "")
        let font = CrazyNotesType.native(settingsModel.textSize.scaled(14))
        field.font = font
        field.attributedStringValue = NSAttributedString(string: note.title, attributes: [
            .font: font, .tracking: NSNumber(value: Double(CrazyNotesType.letterSpacing))
        ])
        field.frame.size = NSSize(width: 250, height: 25)
        field.placeholderString = "Note title"
        field.setAccessibilityLabel("Note title")
        field.setAccessibilityIdentifier("rename-note-title")
        alert.accessoryView = field

        let rename = alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        rename.isEnabled = !note.trimmedTitle.isEmpty
        let observer = NotificationCenter.default.addObserver(forName: NSControl.textDidChangeNotification,
                                                               object: field, queue: .main) { _ in
            MainActor.assumeIsolated {
                let contents = field.currentEditor()?.string ?? field.stringValue
                rename.isEnabled = !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            NotificationCenter.default.removeObserver(observer)
            guard response == .alertFirstButtonReturn else { return }
            let contents = field.currentEditor()?.string ?? field.stringValue
            let title = contents.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            self?.library.edit(id) { $0.title = title }
        }
    }

    private func promptToCreateFolder(assigningNote noteID: UUID) {
        guard let window = libraryWindow, library.note(noteID) != nil else { return }
        let alert = NSAlert()
        alert.messageText = "New Folder"
        alert.informativeText = "Create a folder and add this note to it."

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 260, height: 60)

        let field = NSTextField(string: "")
        let font = CrazyNotesType.native(settingsModel.textSize.scaled(14))
        field.font = font
        field.placeholderString = "Folder name"
        field.setAccessibilityLabel("Folder name")
        field.setAccessibilityIdentifier("new-folder-name")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 260).isActive = true

        let colorPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        colorPopup.setAccessibilityLabel("Folder color")
        colorPopup.setAccessibilityIdentifier("new-folder-color")
        for color in FolderColor.allCases {
            colorPopup.addItem(withTitle: color.name)
        }
        let defaultColor = FolderColor.allCases.randomElement() ?? .blue
        colorPopup.selectItem(withTitle: defaultColor.name)
        colorPopup.translatesAutoresizingMaskIntoConstraints = false
        colorPopup.widthAnchor.constraint(equalToConstant: 260).isActive = true

        stack.addArrangedSubview(field)
        stack.addArrangedSubview(colorPopup)
        alert.accessoryView = stack

        let create = alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        create.isEnabled = false
        let observer = NotificationCenter.default.addObserver(forName: NSControl.textDidChangeNotification,
                                                               object: field, queue: .main) { _ in
            MainActor.assumeIsolated {
                let contents = field.currentEditor()?.string ?? field.stringValue
                create.isEnabled = !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            NotificationCenter.default.removeObserver(observer)
            guard response == .alertFirstButtonReturn, let self else { return }
            let contents = field.currentEditor()?.string ?? field.stringValue
            let name = contents.trimmingCharacters(in: .whitespacesAndNewlines)
            let chosenColor = FolderColor.allCases.indices.contains(colorPopup.indexOfSelectedItem)
                ? FolderColor.allCases[colorPopup.indexOfSelectedItem]
                : defaultColor
            guard let folderID = library.createFolder(named: name, color: chosenColor) else { return }
            library.edit(noteID) { $0.folderID = folderID }
        }
    }

    private func confirmNoteDeletion(_ id: UUID) {
        guard let window = libraryWindow, let note = library.note(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete this note?"
        alert.informativeText = "“\(note.displayTitle)” will be permanently deleted."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        let delete = alert.addButton(withTitle: "Delete Note")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self, library.deleteNote(id) else { return }
            docked.removeValue(forKey: id)
            notes[id]?.closeDeletedNote()
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        for window in NSApp.windows where !window.isMovable {
            guard let screen = window.screen ?? NSScreen.main else { continue }
            let frame = window.constrainFrameRect(window.frame, to: screen)
            if frame != window.frame { window.setFrame(frame, display: true) }
        }
    }

    @objc private func newFloatingNote() {
        showFloatingNote(library.createNote(paper: settingsModel.floatingPaper()))
    }

    @objc private func importTextFile() {
        let picker = NSOpenPanel()
        picker.title = "Import a Text File"
        picker.prompt = "Import"
        picker.allowedContentTypes = [.plainText]
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        NSApp.activate()
        picker.begin { [weak self] response in
            guard response == .OK, let self, let url = picker.url else { return }
            var encoding = String.Encoding.utf8
            guard url.pathExtension.caseInsensitiveCompare("txt") == .orderedSame,
                  let body = try? String(contentsOf: url, usedEncoding: &encoding) else {
                let alert = NSAlert()
                alert.messageText = "Couldn’t import this file."
                alert.informativeText = "Choose a readable .txt file and try again."
                alert.addButton(withTitle: "OK")
                alert.runModal()
                return
            }
            let id = library.createNote(paper: settingsModel.floatingPaper())
            library.edit(id) { $0.text = body }
            showFloatingNote(id)
        }
    }

    private func showFloatingNote(_ id: UUID) {
        floatingNote(id).show()
    }

    private func pinFromLibrary(_ id: UUID, source: NoteFlight.Source?) {
        if notes[id] != nil || docked[id] != nil {
            showFloatingNote(id)
            return
        }
        guard let note = library.note(id) else { return }
        library.relock(id)
        let snapshot = source.flatMap {
            NoteFlight.snapshot(from: $0, library: library, note: note, textSize: settingsModel.textSize)
        }
        let controller = floatingNote(id)
        controller.arriveAtTop(of: libraryWindow?.screen, offset: notes.count - 1, snapshot: snapshot)
    }

    private func floatingNote(_ id: UUID) -> FloatingNoteController {
        if let existing = notes[id] { return existing }
        let controller = FloatingNoteController(library: library, settings: settingsModel, noteID: id, offset: notes.count,
                                                currentApp: { [weak self] in self?.pinTarget() },
                                                onReturn: { [weak self] panel in
            self?.returnToLibrary(id, from: panel)
        }, onReturnAll: { [weak self] in
            self?.dockAllNotes(from: id)
        }, onClose: { [weak self] in
            self?.notes.removeValue(forKey: id)
            self?.presentation.floatingNotes.remove(id)
        })
        notes[id] = controller
        if let saved = docked.removeValue(forKey: id) {
            library.relock(id)
            controller.restore(saved)
        }
        presentation.floatingNotes.insert(id)
        return controller
    }

    private func returnToLibrary(_ id: UUID, from panel: NotePanel) {
        let screen = panel.screen ?? NSScreen.main
        let statusButton = statusItem?.isVisible == true ? statusItem?.button : nil
        let target = statusButton.flatMap { button -> CGPoint? in
            guard let window = button.window, window.isVisible else { return nil }
            let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
            guard let statusScreen = window.screen, statusScreen.frame.intersects(frame) else { return nil }
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        let corner = screen.map { CGPoint(x: $0.visibleFrame.maxX - 12, y: $0.frame.maxY - 12) }
        let snapshot = panel.contentView.flatMap { area in
            NoteFlight.source(of: area).flatMap { source in
                library.note(id).flatMap {
                    NoteFlight.snapshot(from: source, library: library, note: $0,
                                        textSize: settingsModel.textSize, floating: true)
                }
            }
        }
        panel.orderOut(nil)
        let finish = { [weak self] in
            panel.close()
            self?.presentation.returnedNote = (id, UUID())
        }
        guard let snapshot, let destination = target ?? corner else { finish(); return }
        NoteFlight.play(snapshot, to: CGRect(x: destination.x - 8, y: destination.y - 8, width: 16, height: 16),
                        fadesOut: true, completion: finish)
    }
}

private let shortcutSignature: OSType = 0x43525A4E

@MainActor
final class GlobalShortcut {
    private var registration: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private let action: @MainActor () -> Void
    private var isPressed = false

    init?(option: NoteShortcut, action: @escaping @MainActor () -> Void) {
        self.action = action
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let target = GetApplicationEventTarget()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let read = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                         nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard read == noErr, key.signature == shortcutSignature, key.id == 1 else {
                return OSStatus(eventNotHandledErr)
            }
            let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
            let kind = GetEventKind(event)
            MainActor.assumeIsolated { shortcut.handle(kind) }
            return noErr
        }, events.count, events, context, &eventHandler)
        guard installed == noErr else { return nil }
        let key = EventHotKeyID(signature: shortcutSignature, id: 1)
        let registered = RegisterEventHotKey(option.keyCode, option.modifiers, key, target,
                                            OptionBits(kEventHotKeyExclusive), &registration)
        guard registered == noErr else { return nil }
    }

    private func handle(_ kind: UInt32) {
        if kind == UInt32(kEventHotKeyReleased) {
            isPressed = false
        } else if !isPressed {
            isPressed = true
            action()
        }
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}

final class NotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func becomeKey() {
        super.becomeKey()
        if NSApp.currentEvent?.type == .leftMouseDown { return }
        if (firstResponder == nil || firstResponder === self),
           let initialFirstResponder, initialFirstResponder.window === self {
            makeFirstResponder(initialFirstResponder)
        }
    }
}

@MainActor
final class FloatingNoteController: NSObject, NSWindowDelegate {
    private let library: CrazyNotesLibrary
    private let noteID: UUID
    private let panel: NotePanel
    private let windowState = FloatingNoteState()
    private let currentApp: () -> NSRunningApplication?
    private let onClose: () -> Void
    private let onReturn: (NotePanel) -> Void
    private(set) var isHidden = false
    private var attachedBundleID: String?
    private var isFollowingDrag = false
    private var pickupOrigin: CGPoint?
    private var isTransitioning = false
    private var isReturning = false

    init(library: CrazyNotesLibrary, settings: SettingsModel, noteID: UUID, offset: Int,
         currentApp: @escaping () -> NSRunningApplication?,
         onReturn: @escaping (NotePanel) -> Void, onReturnAll: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.library = library
        self.noteID = noteID
        self.currentApp = currentApp
        self.onClose = onClose
        self.onReturn = onReturn
        panel = NotePanel(contentRect: CGRect(origin: .zero, size: settings.noteSize.dimensions),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .utilityWindow, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        super.init()
        panel.title = "Sticky Note"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.contentMinSize = NSSize(width: 305, height: 290)
        panel.delegate = self
        let content = NSHostingView(rootView: FloatingNoteView(
            library: library, noteID: noteID, settings: settings, state: windowState,
            close: { [weak self] in self?.closeNote() },
            updatePin: { [weak self] in self?.changePin() },
            returnToLibrary: { [weak self] in self?.returnNote() },
            returnAllToLibrary: onReturnAll,
            discard: { [weak self] in self?.discardNote() },
            move: { [weak self] update in self?.movePanel(update) }
        ))
        content.safeAreaRegions = []
        panel.contentView = content
        windowState.pinned = settings.alwaysOnTop
        applyPin()
        place(near: NSEvent.mouseLocation, offset: offset)
    }

    var isVisible: Bool { panel.isVisible && !isHidden }
    var containsPointer: Bool { isVisible && panel.frame.contains(NSEvent.mouseLocation) }

    func show() {
        isHidden = false
        guard !isTransitioning else { return }
        panel.makeKeyAndOrderFront(nil)
        windowState.focusRequest += 1
    }

    func reveal(respectingAttachment: Bool = false) {
        isHidden = false
        if respectingAttachment, attachedBundleID != nil { syncWithActiveApp(); return }
        if !isReturning { panel.orderFrontRegardless() }
    }

    fileprivate var placementForQuit: NotePlacement? {
        guard !isReturning else { return nil }
        return NotePlacement(frame: panel.frame, pinned: windowState.pinned, reopenOnLaunch: !isHidden, attachedBundleID: attachedBundleID)
    }

    fileprivate func dock(textSize: NoteTextSize) -> NotePlacement? {
        guard !isReturning else { return nil }
        isReturning = true
        let placement = NotePlacement(frame: panel.frame, pinned: windowState.pinned, attachedBundleID: attachedBundleID)
        library.relock(noteID)
        if isVisible, !isTransitioning, let screen = panel.screen, let content = panel.contentView,
           let source = NoteFlight.source(of: content), let note = library.note(noteID),
           let snapshot = NoteFlight.snapshot(from: source, library: library, note: note,
                                              textSize: textSize, floating: true) {
            let area = screen.visibleFrame
            let target: CGPoint
            if area.minX > screen.frame.minX {
                target = CGPoint(x: area.minX, y: area.midY)
            } else if area.maxX < screen.frame.maxX {
                target = CGPoint(x: area.maxX, y: area.midY)
            } else {
                target = CGPoint(x: area.midX, y: area.minY)
            }
            NoteFlight.play(snapshot, to: CGRect(x: target.x - 8, y: target.y - 8, width: 16, height: 16),
                            fadesOut: true) {}
        }
        // Bypass the discard action. Untitled drafts stay in the library.
        panel.orderOut(nil)
        panel.close()
        return placement
    }

    fileprivate func restore(_ placement: NotePlacement) {
        // Repair self-pins saved by older versions without losing the note.
        let selfPin = placement.attachedBundleID != nil && placement.attachedBundleID == Bundle.main.bundleIdentifier
        attachedBundleID = selfPin ? nil : placement.attachedBundleID
        if let id = attachedBundleID {
            windowState.attachedName = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
                .deletingPathExtension().lastPathComponent ?? id
        }
        windowState.pinned = selfPin || placement.pinned
        applyPin()
        var frame = placement.frame
        let midpoint = CGPoint(x: frame.midX, y: frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(midpoint) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        frame.size.width = min(area.width, max(panel.contentMinSize.width, frame.width))
        frame.size.height = min(area.height, max(panel.contentMinSize.height, frame.height))
        frame.origin.x = min(max(frame.minX, area.minX), area.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, area.minY), area.maxY - frame.height)
        panel.setFrame(frame, display: false)
    }

    func hide() {
        guard !isReturning else { return }
        isHidden = true
        library.relock(noteID)
        panel.orderOut(nil)
    }

    func arriveAtTop(of screen: NSScreen?, offset: Int, snapshot: NoteFlight.Snapshot?) {
        if let area = (screen ?? NSScreen.main)?.visibleFrame {
            let shift = CGFloat(offset % 6) * 23
            let size = panel.frame.size
            let origin = CGPoint(x: max(area.minX, area.maxX - size.width - 16 - shift),
                                 y: max(area.minY, area.maxY - size.height - 14 - shift))
            panel.setFrameOrigin(origin)
        }
        guard let snapshot else { show(); return }
        isTransitioning = true
        windowState.concealed = true
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        // Let macOS place the panel in the current window group before choosing the landing frame.
        DispatchQueue.main.async { [weak self] in
            guard let self, !isReturning else { return }
            NoteFlight.play(snapshot, to: panel.frame) { [weak self] in
                guard let self, !isReturning else { return }
                if !isHidden { panel.makeKey() }
                panel.alphaValue = 1
                panel.ignoresMouseEvents = false
                windowState.concealed = false
                windowState.focusRequest += 1
                isTransitioning = false
            }
        }
    }

    func followDrag(_ update: NoteDragUpdate) {
        guard !isTransitioning else { return }
        if !isFollowingDrag {
            isFollowingDrag = true
        }
        let size = panel.frame.size
        let point = update.point
        let origin = CGPoint(x: point.x - size.width * update.anchor.x,
                             y: point.y - size.height * (1 - update.anchor.y))
        movePanel(to: origin, during: update)
        if !panel.isVisible, !isHidden { panel.orderFrontRegardless() }
        if update.ended {
            isFollowingDrag = false
            show()
        }
    }

    private func movePanel(_ update: NoteDragUpdate) {
        if update.pickedUp { pickupOrigin = panel.frame.origin }
        guard let origin = pickupOrigin else { return }
        movePanel(to: CGPoint(x: origin.x + update.translation.width,
                              y: origin.y - update.translation.height), during: update)
        if update.ended { pickupOrigin = nil }
    }

    private func movePanel(to origin: CGPoint, during update: NoteDragUpdate) {
        var origin = origin
        if update.ended, let area = NSScreen.screens.first(where: { $0.frame.contains(update.point) })?.visibleFrame {
            let size = panel.frame.size
            origin.x = min(max(origin.x, area.minX), max(area.minX, area.maxX - size.width))
            origin.y = min(max(origin.y, area.minY), max(area.minY, area.maxY - size.height))
        }
        panel.setFrameOrigin(origin)
    }

    private func returnNote() {
        guard !isTransitioning, let note = library.note(noteID),
              note.trimmedTitle.isEmpty || library.flush() else { return }
        library.relock(noteID)
        isReturning = true
        isTransitioning = true
        onReturn(panel)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeNote()
        return false
    }

    func windowDidResignKey(_ notification: Notification) { library.relock(noteID) }

    func windowWillClose(_ notification: Notification) {
        library.relock(noteID)
        onClose()
    }

    func closeDeletedNote() { panel.close() }

    private func changePin() {
        let target = windowState.pinned ? nil : currentApp()
        attachedBundleID = target?.bundleIdentifier
        windowState.awaitingExternalApp = !windowState.pinned && attachedBundleID == nil
        windowState.attachedName = target?.localizedName ?? attachedBundleID
        applyPin()
    }

    // A nonactivating panel can follow its host without taking keyboard focus.
    // Ordering it out here must not change the user's explicit Hide All state.
    func syncWithActiveApp(activeBundleID: String? = nil) {
        guard !isHidden, !isReturning, !isTransitioning else { return }
        let current = activeBundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if windowState.awaitingExternalApp, let current, current != Bundle.main.bundleIdentifier,
           let target = currentApp(), target.bundleIdentifier == current {
            attachedBundleID = current
            windowState.attachedName = target.localizedName ?? current
            windowState.awaitingExternalApp = false
            applyPin()
        }
        guard let attachedBundleID else { return }
        if current == attachedBundleID {
            panel.orderFrontRegardless()
        } else if panel.isVisible {
            library.relock(noteID)
            panel.orderOut(nil)
        }
    }

    private func applyPin() {
        let floating = windowState.pinned || windowState.awaitingExternalApp || attachedBundleID != nil
        panel.level = floating ? .floating : .normal
        panel.collectionBehavior = floating ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
    }

    private func closeNote() {
        guard let note = library.note(noteID) else { panel.close(); return }
        if !note.trimmedTitle.isEmpty {
            if library.flush() { panel.close() }
        } else if library.skipsUntitledWarning {
            discardNote()
        } else {
            windowState.showsWarning = true
        }
    }

    private func discardNote() {
        if library.deleteUntitled(noteID, skipFutureWarnings: windowState.skipFutureWarnings) {
            panel.close()
        }
    }

    private func place(near point: CGPoint, offset: Int) {
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { panel.center(); return }
        let shift = CGFloat(offset % 6) * 26
        let size = panel.frame.size
        let x = min(max(point.x - size.width / 2 + shift, area.minX + 12), area.maxX - size.width - 12)
        let y = min(max(point.y - size.height + 46 - shift, area.minY + 12), area.maxY - size.height - 12)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

@MainActor
enum NoteFlight {
    struct Source {
        let frame: CGRect
        let scale: CGFloat
    }

    struct Snapshot {
        let image: NSImage
        let frame: CGRect
    }

    static func source(of area: NSView) -> Source? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let window = area.window, window.isVisible, !area.bounds.isEmpty else { return nil }
        return Source(frame: window.convertToScreen(area.convert(area.bounds, to: nil)), scale: window.backingScaleFactor)
    }

    static func snapshot(from source: Source, library: CrazyNotesLibrary, note: CrazyNote,
                         textSize: NoteTextSize, floating: Bool = false) -> Snapshot? {
        let artwork = VStack(spacing: 0) {
            if floating {
                HStack(spacing: 8) {
                    flightSymbol { Image(systemName: "xmark") }
                    Spacer()
                    flightSymbol(color: NoteProtectionIcon.color(note.isProtected),
                                 tint: NoteProtectionIcon.glassTint(note.isProtected)) {
                        Image(systemName: NoteProtectionIcon.symbol(note.isProtected))
                    }
                    flightSymbol { ThreeRockets() }
                    flightSymbol { RocketGlyph().fill(style: FillStyle(eoFill: true)).frame(width: 16, height: 16) }
                    flightSymbol { Image(systemName: "pin.fill") }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
            NoteEditor(library: library, note: note, titleSize: floating ? 26 : 29, drawingCopy: true)
                .padding(floating ? 21 : 24)
        }
        .frame(width: source.frame.width, height: source.frame.height)
        .background(note.paper.color.gradient, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.44)) }
        .clipShape(.rect(cornerRadius: 18))
        .environment(\.crazyNotesTextSize, textSize)
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = source.scale
        guard let image = renderer.nsImage else { return nil }
        return Snapshot(image: image, frame: source.frame)
    }

    private static func flightSymbol(color: Color = paperInk.opacity(0.68), tint: Color? = nil,
                                     @ViewBuilder _ symbol: () -> some View) -> some View {
        symbol()
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 34, height: 34)
            .background(tint ?? .white.opacity(0.38), in: .circle)
    }

    static func play(_ snapshot: Snapshot, to destination: CGRect, fadesOut: Bool = false,
                     completion: @escaping @MainActor () -> Void) {
        let image = NSImageView(image: snapshot.image)
        image.imageScaling = .scaleAxesIndependently
        image.autoresizingMask = [.width, .height]
        image.wantsLayer = true
        image.layer?.cornerRadius = 18
        image.layer?.masksToBounds = true
        let flight = NSPanel(contentRect: snapshot.frame,
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        flight.contentView = image
        flight.backgroundColor = .clear
        flight.isOpaque = false
        flight.ignoresMouseEvents = true
        flight.hasShadow = false
        flight.level = .statusBar
        flight.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        flight.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.5
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            flight.animator().setFrame(destination, display: true)
            if fadesOut { flight.animator().alphaValue = 0 }
        } completionHandler: {
            MainActor.assumeIsolated {
                flight.orderOut(nil)
                completion()
            }
        }
    }
}
