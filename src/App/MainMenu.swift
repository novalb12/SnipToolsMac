import AppKit

/// The app's main menu. SnipToolsMac is a menu-bar app, but the editor still needs real menus so that
/// ⌘C, ⌘Z, ⌘S, ⌘W, ⌘+ … work, and they show in the menu bar while the editor is in front.
@MainActor
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()

        // App
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About SnipToolsMac", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(item("Settings…", #selector(MenuActions.openSettings(_:)), ",", target: MenuActions.shared))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide SnipToolsMac", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SnipToolsMac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        // File
        let fileItem = NSMenuItem()
        let file = NSMenu(title: "File")
        file.addItem(item("New Snip", #selector(MenuActions.newSnip(_:)), "n", target: MenuActions.shared))
        file.addItem(item("Open…", #selector(MenuActions.openImage(_:)), "o", target: MenuActions.shared))
        file.addItem(.separator())
        file.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        file.addItem(item("Save…", #selector(EditorWindowController.saveImage(_:)), "s"))
        file.addItem(item("Share…", #selector(EditorWindowController.shareImage(_:)), ""))
        file.addItem(item("Open in Preview", #selector(EditorWindowController.openInPreview(_:)), ""))
        file.addItem(.separator())
        file.addItem(item("Print…", #selector(EditorWindowController.printImage(_:)), "p"))
        fileItem.submenu = file
        main.addItem(fileItem)

        // Edit
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z"))
        let redo = item("Redo", Selector(("redo:")), "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Delete", #selector(NSText.delete(_:)), ""))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        // View
        let viewItem = NSMenuItem()
        let view = NSMenu(title: "View")
        view.addItem(item("Zoom In", #selector(EditorWindowController.zoomIn(_:)), "+"))
        view.addItem(item("Zoom Out", #selector(EditorWindowController.zoomOut(_:)), "-"))
        view.addItem(item("Actual Size", #selector(EditorWindowController.zoomActual(_:)), "0"))
        view.addItem(item("Zoom to Fit", #selector(EditorWindowController.zoomFit(_:)), "9"))
        viewItem.submenu = view
        main.addItem(viewItem)

        // Window
        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("Zoom", #selector(NSWindow.performZoom(_:)), ""))
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.windowsMenu = window

        return main
    }

    private static func item(_ title: String, _ action: Selector, _ key: String, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = target
        return i
    }
}

@MainActor
final class MenuActions: NSObject {
    static let shared = MenuActions()
    @objc func newSnip(_ sender: Any?) { SnipController.shared.start() }
    @objc func openImage(_ sender: Any?) { EditorController.shared.openFromPanel() }
    @objc func openSettings(_ sender: Any?) { SettingsWindowController.shared.show() }
}
