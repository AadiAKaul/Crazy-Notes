import XCTest

final class CrazyNotesUITests: XCTestCase {
    private let app = XCUIApplication()
    private var storeName = ""
    private var containerStoreDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Containers/com.aadikaul.crazynotes/Data/Library/Application Support/CrazyNotesTests")
            .appending(path: storeName)
    }
    private var libraryFile: URL { containerStoreDirectory.appending(path: "library.json") }

    override func setUpWithError() throws {
        continueAfterFailure = false
        storeName = "CrazyNotesTests-\(UUID().uuidString)"
        app.launchEnvironment["CRAZYNOTES_TEST_STORE_NAME"] = storeName
        app.launchEnvironment.removeValue(forKey: "CRAZYNOTES_TEST_SEED_JSON")
        app.launchEnvironment.removeValue(forKey: "CRAZYNOTES_TEST_AUTH")
    }

    override func tearDownWithError() throws {
        app.terminate()
        UserDefaults.standard.removePersistentDomain(forName: "com.aadikaul.crazynotes.tests.\(storeName)")
        try? FileManager.default.removeItem(at: containerStoreDirectory)
    }

    func testDockIconMenusSettingsAndOneNotePerShortcutPress() {
        app.launch()
        XCTAssertTrue(app.windows["Crazy Notes"].waitForExistence(timeout: 8))
        let dock = XCUIApplication(bundleIdentifier: "com.apple.dock")
        XCTAssertTrue(dock.descendants(matching: .dockItem)["CrazyNotes"].waitForExistence(timeout: 5))

        let menu = app.menuBars.firstMatch
        let fileMenu = menu.menuBarItems["File"]
        XCTAssertTrue(fileMenu.exists)
        XCTAssertTrue(fileMenu.menuItems["Import Text File…"].exists)
        XCTAssertFalse(fileMenu.menuItems["Open Crazy Notes"].exists)
        XCTAssertTrue(menu.menuBarItems["Edit"].exists)
        XCTAssertTrue(menu.menuBarItems["Window"].exists)
        XCTAssertTrue(menu.menuBarItems["Help"].exists)

        // Open Settings… via standard ⌘, shortcut and verify login & global shortcut controls
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["Crazy Notes Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.checkBoxes["launch-at-login-toggle"].exists || settings.switches["launch-at-login-toggle"].exists)
        XCTAssertTrue(settings.buttons["shortcut-recorder"].exists)
        settings.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 4))

        let notes = app.windows.matching(identifier: "Sticky Note")
        for count in 1...2 {
            app.typeKey("s", modifierFlags: [.command, .control])
            let appeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in notes.count >= count }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [appeared], timeout: 5), .completed)
            XCTAssertEqual(notes.count, count, "One physical shortcut press should create one note.")
        }
    }

    func testAppSpecificPin() throws {
        _ = try seedLibrary()
        app.launch()
        let library = app.windows["Crazy Notes"]
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        library.buttons["float-note"].click()
        let note = app.windows["Sticky Note"]
        let pin = note.buttons["pin-note"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertEqual(note.buttons["return-all-notes"].label, "Hide All")
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        // Returning to the library must not replace Finder as the pin target.
        finder.activate()
        app.activate()
        pin.click()
        XCTAssertTrue(pin.wait(for: \.label, toEqual: "Pin note", timeout: 4))
        finder.activate()
        XCTAssertTrue(pin.waitForExistence(timeout: 4))
        app.activate()
        XCTAssertTrue(note.waitForNonExistence(timeout: 4))
        finder.activate()
        XCTAssertTrue(pin.waitForExistence(timeout: 4))
        // XCUIElement.click activates Crazy Notes, hiding the attached panel.
        // Click the visible pin while Finder remains the active application.
        let frame = pin.frame
        let origin = finder.frame.origin
        finder.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y)).click()
        XCTAssertTrue(pin.wait(for: \.label, toEqual: "Unpin note", timeout: 4))
        app.activate()
        XCTAssertTrue(pin.waitForExistence(timeout: 4))
    }

    func testGlobalShortcutFocusPinAndTitledSave() {
        app.launch()
        XCTAssertTrue(app.windows["Crazy Notes"].waitForExistence(timeout: 8))

        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        finder.typeKey("s", modifierFlags: [.command, .control])
        let note = app.windows["Sticky Note"]
        XCTAssertTrue(note.waitForExistence(timeout: 7), "The shortcut should work while Finder is active.")
        XCTAssertEqual(app.windows.matching(identifier: "Sticky Note").count, 1)

        let body = note.textViews["note-body"]
        let origin = note.frame.origin
        let movement = CGVector(dx: origin.x > 100 ? -45 : 45, dy: origin.y > 100 ? -35 : 35)
        drag(body, by: movement)
        assertOrigin(note, is: origin)
        drag(body, by: movement, hold: 1.2)
        assertOrigin(note, is: CGPoint(x: origin.x + movement.dx, y: origin.y + movement.dy))

        note.typeText("Finalize the project plan.")
        XCTAssertEqual(body.value as? String, "Finalize the project plan.")
        let pin = note.buttons["pin-note"]
        XCTAssertEqual(pin.label, "Unpin note")
        pin.click()
        XCTAssertTrue(pin.wait(for: \.label, toEqual: "Pin note", timeout: 4))
        pin.click()

        let title = note.textFields["note-title"]
        title.click()
        title.typeText("Sprint Notes")
        note.buttons["close-note"].click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        app.terminate()
        app.launch()
        let workspace = app.windows["Crazy Notes"]
        XCTAssertTrue(workspace.buttons["Sprint Notes"].waitForExistence(timeout: 6))
        workspace.buttons["Sprint Notes"].click()
        XCTAssertEqual(workspace.textViews["note-body"].value as? String, "Finalize the project plan.")
    }

    func testUntitledWarningCancelAndSkipPersists() {
        app.launch()
        XCTAssertTrue(app.windows["Crazy Notes"].waitForExistence(timeout: 8))
        app.typeKey("s", modifierFlags: [.command, .control])
        let note = app.windows["Sticky Note"]
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        app.typeText("Call Alex at 3pm.")
        note.buttons["close-note"].click()
        let warning = note.staticTexts["Delete untitled note?"]
        XCTAssertTrue(warning.waitForExistence(timeout: 3))
        attach(note, name: "Untitled Warning")
        note.buttons["Cancel"].click()
        XCTAssertEqual(note.textViews["note-body"].value as? String, "Call Alex at 3pm.")
        note.buttons["close-note"].click()
        note.checkBoxes["skip-untitled-warning"].click()
        note.buttons["delete-untitled"].click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))

        app.terminate()
        app.launch()
        XCTAssertTrue(app.windows["Crazy Notes"].waitForExistence(timeout: 8))
        app.typeKey("s", modifierFlags: [.command, .control])
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        note.buttons["close-note"].click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Untitled note"].exists)
    }

    func testSortButtonRespondsAcrossItsPill() {
        app.launch()
        let window = app.windows["Crazy Notes"]
        let sort = window.buttons["sort-notes"]
        XCTAssertTrue(sort.waitForExistence(timeout: 5))

        sort.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).click()
        XCTAssertTrue(app.buttons["Newest"].waitForExistence(timeout: 4))
        app.buttons["Newest"].click()
        XCTAssertEqual(sort.value as? String, "Newest")

        sort.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.12)).click()
        XCTAssertTrue(app.buttons["Recent"].waitForExistence(timeout: 4))
        app.buttons["Recent"].click()
        XCTAssertEqual(sort.value as? String, "Recent")
    }

    func testLibraryFoldersColorsSortRenameAndDelete() throws {
        let dates = try seedLibrary()
        app.launch()
        let window = app.windows["Crazy Notes"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertEqual(window.buttons["sort-notes"].value as? String, "Recent")
        XCTAssertEqual(window.buttons["Sprint Notes"].value as? String, dates.today.formatted(.dateTime.hour().minute()))
        XCTAssertEqual(window.buttons["Movie Night Ideas"].value as? String,
                       dates.earlier.formatted(.dateTime.month(.abbreviated).day().year().hour().minute()))
        XCTAssertLessThan(window.buttons["Sprint Notes"].frame.minY, window.buttons["Grocery Run"].frame.minY)
        XCTAssertEqual(window.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "paper-")).count, 10)

        window.buttons["sort-notes"].click()
        app.buttons["Newest"].click()
        XCTAssertEqual(window.buttons["sort-notes"].value as? String, "Newest")
        XCTAssertLessThan(window.buttons["Grocery Run"].frame.minY, window.buttons["Sprint Notes"].frame.minY)

        window.buttons["folders"].click()
        XCTAssertTrue(app.buttons["Create New Folder"].waitForExistence(timeout: 3))
        app.buttons["Create New Folder"].click()
        let name = app.textFields["folder-name"]
        name.click()
        name.typeText("Weekend")
        app.buttons["create-folder"].click()
        XCTAssertTrue(window.staticTexts["This folder is empty"].waitForExistence(timeout: 4))

        // Rename Weekend -> Trips
        app.buttons["rename-folder-button"].click()
        let renameField = app.textFields["rename-folder-name"]
        XCTAssertTrue(renameField.waitForExistence(timeout: 3))
        renameField.click()
        renameField.typeKey("a", modifierFlags: .command)
        renameField.typeText("Trips")
        app.buttons["save-folder-name"].click()
        XCTAssertTrue(app.buttons["Trips"].waitForExistence(timeout: 3))

        app.buttons["All Notes"].click()
        XCTAssertTrue(app.buttons["Create New Folder"].exists, "Selecting a folder should leave the picker open.")
        dismissFolderPicker(in: window)
        let sprint = window.buttons["Sprint Notes"]
        XCTAssertTrue(sprint.waitForExistence(timeout: 6), window.debugDescription)
        XCTAssertFalse(window.buttons["note-folder-Sprint Notes"].exists)
        moveNote(sprint, to: "Trips")
        window.buttons["folders"].click()
        app.buttons["Trips"].click()
        XCTAssertTrue(window.buttons["Sprint Notes"].exists)
        XCTAssertFalse(window.buttons["Grocery Run"].exists)

        // Delete Trips folder and verify Sprint Notes stays in All Notes
        app.buttons["delete-folder-button"].click()
        app.buttons["confirm-delete-folder"].click()
        XCTAssertFalse(app.buttons["Trips"].exists)
        dismissFolderPicker(in: window)
        XCTAssertTrue(sprint.exists)
        moveNote(sprint, to: "Work")
        moveNote(sprint, to: "No Folder")
        window.buttons["folders"].click()
        app.buttons["Work"].click()
        XCTAssertFalse(sprint.exists)
        app.buttons["All Notes"].click()
        dismissFolderPicker(in: window)

        sprint.click()
        window.buttons["paper-mint"].click()
        XCTAssertTrue(window.buttons["paper-mint"].isSelected)
        // Wait past the 350ms debounced flush before terminating to verify sandboxed disk persistence.
        Thread.sleep(forTimeInterval: 0.7)

        app.terminate()
        app.launch()
        XCTAssertTrue(window.buttons["Sprint Notes"].waitForExistence(timeout: 6))
        window.buttons["Sprint Notes"].click()
        XCTAssertTrue(window.buttons["paper-mint"].isSelected)
        XCTAssertEqual(window.buttons["sort-notes"].value as? String, "Newest")
    }

    func testExpandDetachAndReturnNote() throws {
        _ = try seedLibrary()
        app.launch()
        let window = app.windows["Crazy Notes"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let body = window.textViews["note-body"]
        let compact = body.frame
        let expand = window.buttons["expand-note"]
        expand.click()
        XCTAssertEqual(expand.label, "Restore note size")
        XCTAssertGreaterThan(body.frame.width, compact.width + 50)
        XCTAssertGreaterThan(body.frame.height, compact.height + 50)
        expand.click()
        XCTAssertEqual(body.frame.width, compact.width, accuracy: 2)

        XCTAssertFalse(window.descendants(matching: .any)["note-drag-handle"].exists)
        let shortMove = CGVector(dx: 45, dy: 35)
        drag(body, by: shortMove)
        XCTAssertEqual(body.frame.minX, compact.minX, accuracy: 2, "A short drag selects text without moving the note.")
        XCTAssertEqual(body.frame.minY, compact.minY, accuracy: 2)

        drag(body, by: shortMove, hold: 1.2)
        XCTAssertFalse(app.windows["Sticky Note"].exists)
        XCTAssertGreaterThan(body.frame.minX, compact.minX + 20)
        XCTAssertGreaterThan(body.frame.minY, compact.minY + 20)

        let title = window.textFields["note-title"]
        let outside = CGVector(dx: 0, dy: window.frame.maxY - title.frame.midY + 24)
        drag(title, by: outside, hold: 1.2)
        let floating = app.windows["Sticky Note"]
        XCTAssertTrue(floating.waitForExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["note-pinned-outside"].exists)
        XCTAssertFalse(body.exists)
        XCTAssertEqual(floating.buttons["pin-note"].label, "Unpin note")
        XCTAssertEqual(floating.textFields["note-title"].value as? String, "Sprint Notes")
        floating.buttons["return-note"].click()
        XCTAssertTrue(floating.waitForNonExistence(timeout: 5))
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(window.textFields["note-title"].value as? String, "Sprint Notes")
    }

    func testDeleteNoteContextMenuWithoutColorTagOrSwipeDelete() throws {
        _ = try seedLibrary()
        app.launch()
        let window = app.windows["Crazy Notes"]
        let groceries = window.buttons["Grocery Run"]
        let sprint = window.buttons["Sprint Notes"]
        XCTAssertTrue(groceries.waitForExistence(timeout: 8))
        XCTAssertEqual(window.textFields["note-title"].value as? String, "Sprint Notes")

        // Swiping left on a note row must not reveal a sliding delete button.
        drag(groceries, by: CGVector(dx: -110, dy: 0))
        XCTAssertFalse(window.buttons["Delete Grocery Run"].exists)

        // Right-clicking should show Delete Note… without Color Tag.
        groceries.rightClick()
        XCTAssertFalse(app.menuItems["Color Tag"].exists)
        XCTAssertFalse(app.menuItems["Show in Finder"].exists)
        XCTAssertTrue(app.menuItems["Delete Note…"].waitForExistence(timeout: 3))
        app.menuItems["Delete Note…"].click()
        let confirmation = window.sheets.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmation.staticTexts["“Grocery Run” will be permanently deleted."].exists)
        attach(window, name: "Delete Note")
        confirmation.buttons["Cancel"].click()
        XCTAssertTrue(groceries.exists)

        sprint.click()
        window.buttons["float-note"].click()
        let floating = app.windows["Sticky Note"]
        XCTAssertTrue(floating.buttons["pin-note"].waitForExistence(timeout: 5))
        sprint.rightClick()
        app.menuItems["Delete Note…"].click()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete Note"].click()
        XCTAssertTrue(floating.waitForNonExistence(timeout: 5))
        XCTAssertTrue(sprint.waitForNonExistence(timeout: 5))
        XCTAssertTrue(groceries.exists)
        XCTAssertEqual(window.textFields["note-title"].value as? String, "Grocery Run")

        app.terminate()
        app.launch()
        XCTAssertTrue(groceries.waitForExistence(timeout: 8))
        XCTAssertFalse(sprint.exists)
    }

    func testRenameNoteFromContextMenu() throws {
        _ = try seedLibrary()
        app.launch()
        let window = app.windows["Crazy Notes"]
        let sprint = window.buttons["Sprint Notes"]
        XCTAssertTrue(sprint.waitForExistence(timeout: 6))

        sprint.rightClick()
        app.menuItems["Rename Note…"].click()
        let dialog = window.sheets.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        let title = dialog.textFields.firstMatch
        XCTAssertEqual(title.value as? String, "Sprint Notes")
        attach(window, name: "Rename Note")
        title.click()
        title.typeKey("a", modifierFlags: .command)
        title.typeText("Canceled title")
        dialog.buttons["Cancel"].click()
        XCTAssertTrue(sprint.exists)

        sprint.rightClick()
        app.menuItems["Rename Note…"].click()
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        title.click()
        title.typeKey("a", modifierFlags: .command)
        title.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        XCTAssertEqual(title.value as? String, "")
        XCTAssertFalse(dialog.buttons["Rename"].isEnabled)
        title.typeText(" Release Plan ")
        XCTAssertEqual(title.value as? String, " Release Plan ")
        dialog.buttons["Rename"].click()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(window.buttons["Release Plan"].waitForExistence(timeout: 5),
                      window.buttons.allElementsBoundByIndex.map(\.label).joined(separator: ", "))
        XCTAssertEqual(window.textFields["note-title"].value as? String, "Release Plan")
        XCTAssertTrue((window.textViews["note-body"].value as? String)?.contains("Check the Liquid Glass contrast") == true)
        Thread.sleep(forTimeInterval: 0.4)

        app.terminate()
        app.launch()
        XCTAssertTrue(window.buttons["Release Plan"].waitForExistence(timeout: 6))
        XCTAssertFalse(sprint.exists)
    }

    func testPersistentNoteProtectionAndTemporaryUnlock() throws {
        _ = try seedLibrary()
        app.launchEnvironment["CRAZYNOTES_TEST_AUTH"] = "fail-then-pass"
        app.launch()
        let window = app.windows["Crazy Notes"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))

        window.buttons["float-note"].click()
        let floating = app.windows["Sticky Note"]
        let lockButton = floating.buttons["lock-note"]
        let rocketButton = floating.buttons["return-note"]
        XCTAssertTrue(lockButton.waitForExistence(timeout: 5))
        let panel = floating.frame
        drag(floating.textViews["note-body"], by: CGVector(dx: -265, dy: 150), hold: 1.2)
        XCTAssertLessThan(floating.frame.minX, panel.minX - 150)
        XCTAssertTrue(rocketButton.exists)
        XCTAssertLessThan(lockButton.frame.maxX, rocketButton.frame.minX, "Lock icon should sit to the left of the rocket.")

        XCTAssertEqual(lockButton.value as? String, "Off")
        lockButton.click()
        XCTAssertEqual(lockButton.value as? String, "On")
        XCTAssertTrue(floating.staticTexts["This note is locked"].waitForExistence(timeout: 4))
        XCTAssertTrue(floating.staticTexts["Unlock with Touch ID or your Mac password."].exists)
        XCTAssertFalse(floating.textViews["note-body"].exists)
        attach(floating, name: "Locked Note")

        // Return to library and confirm locked state persists across relaunch.
        rocketButton.click()
        XCTAssertTrue(floating.waitForNonExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["This note is locked"].waitForExistence(timeout: 5))
        XCTAssertFalse(window.textViews["note-body"].exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(window.staticTexts["This note is locked"].waitForExistence(timeout: 8))

        // First unlock attempt simulates auth failure; second succeeds via Touch ID / Mac login.
        window.buttons["unlock-note"].click()
        XCTAssertTrue(window.staticTexts["Authentication failed. Try again."].waitForExistence(timeout: 4))
        window.buttons["unlock-note"].click()
        XCTAssertTrue(window.textViews["note-body"].waitForExistence(timeout: 5))

        let toggle = window.buttons["library-lock-note"]
        XCTAssertEqual(toggle.label, "Turn off note lock")
        XCTAssertEqual(window.textViews["note-body"].value as? String,
                       "• Polish the sidebar folder buttons\n• Check the Liquid Glass contrast\n• Try the pastel note colors\n• Share the demo on Friday")

        window.buttons["Grocery Run"].click()
        window.buttons["Sprint Notes"].click()
        XCTAssertTrue(window.staticTexts["This note is locked"].waitForExistence(timeout: 4))

        window.buttons["unlock-note"].click()
        XCTAssertTrue(window.textViews["note-body"].waitForExistence(timeout: 5))
        window.buttons["library-settings"].click()
        let settings = app.windows["Crazy Notes Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(window.staticTexts["This note is locked"].waitForExistence(timeout: 4))

        window.buttons["unlock-note"].click()
        XCTAssertTrue(window.textViews["note-body"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(window.staticTexts["This note is locked"].waitForExistence(timeout: 5),
                      "Temporary access does not change the saved protection setting.")
        window.buttons["unlock-note"].click()
        XCTAssertTrue(window.staticTexts["Authentication failed. Try again."].waitForExistence(timeout: 4))
        window.buttons["unlock-note"].click()
        XCTAssertTrue(window.textViews["note-body"].waitForExistence(timeout: 5))
        toggle.click()
        XCTAssertEqual(toggle.label, "Lock note")
        window.buttons["Grocery Run"].click()
        window.buttons["Sprint Notes"].click()
        XCTAssertTrue(window.textViews["note-body"].exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(window.textViews["note-body"].waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Lock note")
    }

    func testTurningOffLockRequiresAuthenticationAfterTemporaryUnlock() throws {
        _ = try seedLibrary()
        app.launchEnvironment["CRAZYNOTES_TEST_AUTH"] = "disable-fail-then-pass"
        app.launch()
        let window = app.windows["Crazy Notes"]
        let toggle = window.buttons["library-lock-note"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.click()
        XCTAssertTrue(window.buttons["unlock-note"].waitForExistence(timeout: 4))
        window.buttons["unlock-note"].click()
        XCTAssertTrue(window.textViews["note-body"].waitForExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "On")

        toggle.click()
        XCTAssertTrue(window.staticTexts["unlock-error"].waitForExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "On")
        window.buttons["Grocery Run"].click()
        window.buttons["Sprint Notes"].click()
        XCTAssertTrue(window.staticTexts["This note is locked"].waitForExistence(timeout: 4))

        toggle.click()
        XCTAssertTrue(window.textViews["note-body"].waitForExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "Off")
        window.buttons["Grocery Run"].click()
        window.buttons["Sprint Notes"].click()
        XCTAssertTrue(window.textViews["note-body"].exists)
    }

    func testLibrarySettingsAndHapticsPreference() throws {
        _ = try seedLibrary()
        app.launch()
        let window = app.windows["Crazy Notes"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        attach(window, name: "Note Library")
        window.buttons["expand-note"].click()
        attach(window, name: "Expanded Note")
        window.buttons["expand-note"].click()
        let gear = window.buttons["library-settings"]
        XCTAssertLessThan(gear.frame.minX, window.frame.midX)
        XCTAssertGreaterThan(gear.frame.midY, window.frame.maxY - 65)
        gear.click()

        let settings = app.windows["Crazy Notes Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let haptics = settings.descendants(matching: .any)["trackpad-haptics-toggle"]
        XCTAssertTrue(haptics.exists, settings.debugDescription)
        XCTAssertEqual(haptics.value as? Int, 1)
        attach(settings, name: "Settings")
        haptics.click()
        XCTAssertEqual(haptics.value as? Int, 0)

        app.typeKey(",", modifierFlags: .command)
        XCTAssertEqual(app.windows.matching(identifier: "Crazy Notes Settings").count, 1)
        app.terminate()
        app.launch()
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertEqual(haptics.value as? Int, 0)
    }

    func testSettingsApplyCustomShortcutAndNoteDefaults() throws {
        _ = try seedLibrary()
        app.launch()
        let library = app.windows["Crazy Notes"]
        let settings = app.windows["Crazy Notes Settings"]
        library.buttons["library-settings"].click()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))

        let shortcut = settings.buttons["shortcut-recorder"]
        shortcut.click()
        app.typeKey("k", modifierFlags: [.control, .option, .shift])
        settings.descendants(matching: .any)["confirm-untitled-setting"].click()
        selectSetting("default-sort-setting", choice: "Newest", in: settings)

        openSettingsTab("Floating Notes", in: settings)
        attach(settings, name: "Floating Settings")
        settings.descendants(matching: .any)["top-by-default-setting"].click()
        settings.buttons["default-paper-mint"].click()
        selectSetting("floating-size-setting", choice: "Large", in: settings)

        openSettingsTab("Appearance", in: settings)
        selectSetting("theme-setting", choice: "Light", in: settings)
        selectSetting("default-font-size-setting", choice: "Large", in: settings)
        attach(settings, name: "Appearance Settings")
        openSettingsTab("Folders & Storage", in: settings)
        attach(settings, name: "Folder Settings")
        settings.buttons["manage-folders-setting"].click()
        XCTAssertTrue(app.buttons["Create New Folder"].waitForExistence(timeout: 4))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        settings.typeKey("w", modifierFlags: .command)
        XCTAssertEqual(library.buttons["sort-notes"].value as? String, "Newest")

        app.typeKey("k", modifierFlags: [.control, .option, .shift])
        let note = app.windows["Sticky Note"]
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        XCTAssertEqual(note.frame.width, 510, accuracy: 2)
        XCTAssertEqual(note.frame.height, 480, accuracy: 2)
        XCTAssertEqual(note.buttons["pin-note"].label, "Pin note")
        note.buttons["close-note"].click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 4))

        app.terminate()
        app.launch()
        app.typeKey("k", modifierFlags: [.control, .option, .shift])
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.frame.width, 510, accuracy: 2)
        note.buttons["close-note"].click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 4))

        app.typeKey(",", modifierFlags: .command)
        settings.buttons["shortcut-reset"].click()
        settings.typeKey("w", modifierFlags: .command)
        app.typeKey("s", modifierFlags: [.command, .control])
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.textFields["note-title"].click()
        note.textFields["note-title"].typeText("Custom Defaults")
        note.buttons["return-note"].click()
        XCTAssertTrue(library.buttons["Custom Defaults"].waitForExistence(timeout: 5))
        XCTAssertTrue(library.buttons["paper-mint"].isSelected)

        library.buttons["library-settings"].click()
        openSettingsTab("Floating Notes", in: settings)
        selectSetting("outside-click-setting", choice: "Hide Floating Notes", in: settings)
        settings.typeKey("w", modifierFlags: .command)
        app.typeKey("s", modifierFlags: [.command, .control])
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        library.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.82)).click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
    }

    func testStatusMenuImportsPlainTextIntoUntitledNote() throws {
        app.launch()
        let content = "Café menu 🌵\nSecond line.\n"
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try content.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        app.descendants(matching: .any)["crazy-notes-status-menu"].click()
        app.menuItems["status-import-text"].click()
        let picker = app.windows.containing(.button, identifier: "OKButton").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5), app.debugDescription)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(file.path(percentEncoded: false))
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        picker.buttons["Import"].click()

        let note = app.windows["Sticky Note"]
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        XCTAssertEqual(note.textFields["note-title"].value as? String, "")
        XCTAssertEqual(note.textViews["note-body"].value as? String, content)
    }

    func testAppearanceTextSizeUpdatesExistingNotesAndKeepsWordmarkSize() throws {
        _ = try seedLibrary()
        app.launch()
        let library = app.windows["Crazy Notes"]
        let title = library.textFields["note-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let mediumTitleHeight = title.frame.height
        let wordmark = library.descendants(matching: .any)["crazynotes-wordmark"]
        let wordmarkSize = wordmark.frame.size

        library.buttons["float-note"].click()
        let floating = app.windows["Sticky Note"]
        let floatingTitle = floating.textFields["note-title"]
        XCTAssertTrue(floatingTitle.waitForExistence(timeout: 5))
        let mediumFloatingTitleHeight = floatingTitle.frame.height

        library.buttons["library-settings"].click()
        let settings = app.windows["Crazy Notes Settings"]
        openSettingsTab("Appearance", in: settings)
        selectSetting("default-font-size-setting", choice: "Large", in: settings)
        XCTAssertGreaterThan(floatingTitle.frame.height, mediumFloatingTitleHeight)
        XCTAssertEqual(wordmark.frame.size, wordmarkSize)

        settings.typeKey("w", modifierFlags: .command)
        floating.buttons["return-note"].click()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(title.frame.height, mediumTitleHeight)

        app.terminate()
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(title.frame.height, mediumTitleHeight)
        XCTAssertEqual(wordmark.frame.size, wordmarkSize)
    }

    func testStorageFolderCopiesLibraryAndReopensIt() throws {
        _ = try seedLibrary()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        app.launch()
        let library = app.windows["Crazy Notes"]
        library.buttons["library-settings"].click()
        let settings = app.windows["Crazy Notes Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        openSettingsTab("Folders & Storage", in: settings)
        settings.buttons["choose-library-folder"].click()
        let picker = settings.sheets.firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5), settings.debugDescription)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(folder.path(percentEncoded: false))
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        picker.buttons["Choose Folder"].click()

        let newLibrary = folder.appending(path: "library.json")
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate {
            _, _ in FileManager.default.fileExists(atPath: newLibrary.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 5), .completed, settings.debugDescription)
        let snapshot = try Data(contentsOf: newLibrary)
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: snapshot) as? [String: Any])
        var notes = try XCTUnwrap(file["notes"] as? [[String: Any]])
        let index = try XCTUnwrap(notes.firstIndex { $0["title"] as? String == "Sprint Notes" })
        app.terminate()
        app.launch()
        app.typeKey(",", modifierFlags: .command)
        openSettingsTab("Folders & Storage", in: settings)
        XCTAssertTrue(settings.staticTexts.containing(NSPredicate(format: "value CONTAINS %@", folder.lastPathComponent)).firstMatch.exists,
                      settings.debugDescription)
        settings.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(library.buttons["Sprint Notes"].exists)

        notes[index]["title"] = "Shared Update"
        file["notes"] = notes
        let remoteSnapshot = try JSONSerialization.data(withJSONObject: file)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: newLibrary, options: .forReplacing, error: &coordinationError) { url in
            do { try remoteSnapshot.write(to: url, options: .atomic) }
            catch { writeError = error }
        }
        XCTAssertNil(coordinationError)
        XCTAssertNil(writeError)
        XCTAssertTrue(library.buttons["Shared Update"].waitForExistence(timeout: 6))
        app.terminate()
    }

    func testStatusMenuOpensRecentWithoutLibraryAndTogglesFloatingNotes() throws {
        _ = try seedLibrary()
        app.launch()
        let library = app.windows["Crazy Notes"]
        XCTAssertTrue(library.waitForExistence(timeout: 6))
        library.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(library.waitForNonExistence(timeout: 4))
        let status = app.descendants(matching: .any)["crazy-notes-status-menu"]
        XCTAssertTrue(status.waitForExistence(timeout: 4), app.debugDescription)
        status.click()
        XCTAssertTrue(app.menuItems["status-new-note"].exists)
        app.menuItems["Recent Notes"].click()
        app.menuItems["Sprint Notes"].click()
        let floating = app.windows["Sticky Note"]
        XCTAssertTrue(floating.waitForExistence(timeout: 5))
        XCTAssertEqual(floating.textFields["note-title"].value as? String, "Sprint Notes")
        XCTAssertFalse(library.exists)

        status.click()
        app.menuItems["Hide All Floating Notes"].click()
        XCTAssertTrue(floating.waitForNonExistence(timeout: 5))
        status.click()
        app.menuItems["Show All Floating Notes"].click()
        XCTAssertTrue(floating.waitForExistence(timeout: 5))
        XCTAssertFalse(library.exists)
    }

    private func openSettingsTab(_ title: String, in settings: XCUIElement) {
        let tab = settings.buttons[title]
        XCTAssertTrue(tab.waitForExistence(timeout: 4), settings.debugDescription)
        tab.click()
    }

    private func selectSetting(_ identifier: String, choice: String, in settings: XCUIElement) {
        settings.popUpButtons[identifier].click()
        app.menuItems[choice].click()
    }

    func testPinButtonOpensOneNoteAtDefaultSizeAndReturnsToLibrary() throws {
        _ = try seedLibrary()
        app.launch()
        let window = app.windows["Crazy Notes"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let pin = window.buttons["float-note"]
        let panels = app.windows.matching(identifier: "Sticky Note")
        let floating = panels.firstMatch
        let placeholder = window.staticTexts["note-pinned-outside"]

        for expanded in [false, true] {
            if expanded { window.buttons["expand-note"].click() }
            XCTAssertEqual(pin.label, "Pin note outside")
            pin.click()
            XCTAssertTrue(floating.buttons["pin-note"].waitForExistence(timeout: 5))
            XCTAssertTrue(placeholder.exists)
            XCTAssertFalse(window.textViews["note-body"].exists)
            XCTAssertEqual(floating.frame.width, 410, accuracy: 2)
            XCTAssertEqual(floating.frame.height, 400, accuracy: 2)
            XCTAssertLessThan(floating.frame.minY, window.frame.midY)
            XCTAssertEqual(floating.textFields["note-title"].value as? String, "Sprint Notes")
            XCTAssertEqual(panels.count, 1)
            if !expanded {
                attach(floating, name: "Floating Note")
                attach(window, name: "Pinned Outside")
            }
            floating.buttons["return-note"].click()
            XCTAssertTrue(window.textViews["note-body"].waitForExistence(timeout: 5))
            XCTAssertTrue(floating.waitForNonExistence(timeout: 3))
            XCTAssertFalse(placeholder.exists)
        }
    }

    func testInteractiveControlsDoNotDragWindows() throws {
        _ = try seedLibrary()
        app.launch()
        let window = app.windows["Crazy Notes"]
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let initial = window.frame.origin
        drag(window.buttons["folders"], by: CGVector(dx: -45, dy: 38))
        assertOrigin(window, is: initial)
        drag(window.textFields["note-title"], by: CGVector(dx: 65, dy: 28))
        assertOrigin(window, is: initial)

        let wordmark = window.descendants(matching: .any)["crazynotes-wordmark"]
        XCTAssertTrue(wordmark.exists)
        drag(wordmark, by: CGVector(dx: 35, dy: 30))
        XCTAssertGreaterThan(abs(window.frame.minX - initial.x), 10, "The non-interactive header still moves the window.")

        let titleBar = window.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.022))
        let normalWidth = window.frame.width
        titleBar.doubleClick()
        XCTAssertGreaterThan(window.frame.width, normalWidth)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.015)).doubleClick()
        XCTAssertEqual(window.frame.width, normalWidth, accuracy: 2)

        app.typeKey("s", modifierFlags: [.command, .control])
        let note = app.windows["Sticky Note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        let noteOrigin = note.frame.origin
        drag(note.buttons["pin-note"], by: CGVector(dx: -70, dy: 28))
        assertOrigin(note, is: noteOrigin)
        let body = note.textViews["note-body"]
        drag(body, by: CGVector(dx: 36, dy: 28))
        assertOrigin(note, is: noteOrigin)
        drag(body, by: CGVector(dx: 36, dy: 28), hold: 1.2)
        XCTAssertEqual(note.frame.minX, noteOrigin.x + 36, accuracy: 2)
        XCTAssertEqual(note.frame.minY, noteOrigin.y + 28, accuracy: 2)
    }

    private func moveNote(_ row: XCUIElement, to folder: String) {
        row.rightClick()
        let submenu = app.menuItems["Move to Folder"]
        XCTAssertTrue(submenu.waitForExistence(timeout: 4))
        submenu.click()
        submenu.menuItems[folder].click()
    }

    private func drag(_ element: XCUIElement, by offset: CGVector, hold: TimeInterval = 0.1) {
        let center = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: hold, thenDragTo: center.withOffset(offset))
    }

    private func dismissFolderPicker(in window: XCUIElement) {
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.84)).click()
    }

    private func assertOrigin(_ window: XCUIElement, is expected: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(window.frame.minX, expected.x, accuracy: 1, file: file, line: line)
        XCTAssertEqual(window.frame.minY, expected.y, accuracy: 1, file: file, line: line)
    }

    private func attach(_ element: XCUIElement, name: String) {
        Thread.sleep(forTimeInterval: 0.7) // Let the floating panel finish its arrival animation.
        let screenshot = XCTAttachment(screenshot: element.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func seedLibrary() throws -> (today: Date, earlier: Date) {
        let today = Date()
        let now = today.timeIntervalSinceReferenceDate
        let earlier = Calendar.current.date(byAdding: .day, value: -1, to: today) ?? today.addingTimeInterval(-86_400)
        let work = UUID().uuidString
        let personal = UUID().uuidString
        let ideas = UUID().uuidString
        let notes: [[String: Any]] = [
            ["title": "Sprint Notes", "text": "• Polish the sidebar folder buttons\n• Check the Liquid Glass contrast\n• Try the pastel note colors\n• Share the demo on Friday",
             "paper": "lemon", "createdAt": now - 8_000, "modifiedAt": now, "folderID": work],
            ["title": "Grocery Run", "text": "Oat milk, avocados and lemons", "paper": "mint",
             "createdAt": now - 3_600, "modifiedAt": now - 3_600, "folderID": personal],
            ["title": "Movie Night Ideas", "text": "Everything Everywhere All at Once", "paper": "coral",
             "createdAt": earlier.timeIntervalSinceReferenceDate, "modifiedAt": earlier.timeIntervalSinceReferenceDate],
            ["title": "Weekend Trip", "text": "Pack a camera and charger", "paper": "lavender",
             "createdAt": now - 175_000, "modifiedAt": now - 175_000, "folderID": ideas],
            ["title": "Design Tweaks", "text": "Rounded corners and more spacing", "paper": "sky",
             "createdAt": now - 250_000, "modifiedAt": now - 250_000]
        ]
        let folders = [
            ["id": work, "name": "Work", "color": "blue"],
            ["id": personal, "name": "Personal", "color": "green"],
            ["id": ideas, "name": "Ideas", "color": "purple"]
        ]
        let file: [String: Any] = [
            "notes": notes.map { $0.merging(["id": UUID().uuidString, "textSize": "regular"]) { first, _ in first } },
            "folders": folders, "sort": "recent", "skipsUntitledWarning": false
        ]
        let data = try JSONSerialization.data(withJSONObject: file)
        app.launchEnvironment["CRAZYNOTES_TEST_SEED_JSON"] = String(decoding: data, as: UTF8.self)
        return (today, earlier)
    }
}
