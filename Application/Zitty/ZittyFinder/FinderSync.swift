//
//  FinderSync.swift
//  ZittyFinder
//
//  Adds "New Zitty Tab at Folder" to Finder's folder context menu. The
//  extension only passes the folder to the app through its URL scheme; the
//  terminal itself stays in the app.
//

import Cocoa
import FinderSync

final class FinderSync: FIFinderSync {
    override init() {
        super.init()
        // Finder asks an extension which folders it wants to observe. A folder
        // menu item can only appear where the extension is observing. Root is
        // the broad case; home and volumes are explicit for sandboxed hosts.
        let home = FileManager.default.homeDirectoryForCurrentUser
        FIFinderSyncController.default().directoryURLs = [
            URL(fileURLWithPath: "/"),
            home,
            URL(fileURLWithPath: "/Volumes"),
        ]
        NSLog("ZittyFinder: initialized directories=\(FIFinderSyncController.default().directoryURLs.map(\.path))")
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let context = FIFinderSyncController.default()
        NSLog(
            "ZittyFinder: menu kind=\(menuKind.rawValue) selected=\(context.selectedItemURLs()?.map(\.path) ?? []) targeted=\(context.targetedURL()?.path ?? "nil")"
        )
        switch menuKind {
        case .contextualMenuForItems:
            guard let folder = selectedFolder() ?? targetFolder() else { return nil }
            return terminalMenu(for: folder)
        case .contextualMenuForContainer:
            guard let folder = targetFolder() else { return nil }
            return terminalMenu(for: folder)
        default:
            return nil
        }
    }

    private func selectedFolder() -> URL? {
        let selected = FIFinderSyncController.default().selectedItemURLs() ?? []
        return selected.first(where: isDirectory)
    }

    private func targetFolder() -> URL? {
        guard let targeted = FIFinderSyncController.default().targetedURL(), isDirectory(targeted) else { return nil }
        return targeted
    }

    private func isDirectory(_ url: URL) -> Bool {
        if url.hasDirectoryPath { return true }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func terminalMenu(for folder: URL) -> NSMenu {
        let menu = NSMenu(title: "")
        let item = NSMenuItem(
            title: "New Zitty Tab at Folder",
            action: #selector(openTerminal(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = folder
        menu.addItem(item)
        return menu
    }

    @objc private func openTerminal(_ sender: NSMenuItem) {
        guard let folder = sender.representedObject as? URL else { return }
        NSLog("ZittyFinder: open \(folder.path)")
        var components = URLComponents()
        components.scheme = "zitty"
        components.host = "new-tab"
        components.queryItems = [URLQueryItem(name: "path", value: folder.path)]
        guard let url = components.url else { return }
        NSWorkspace.shared.open(url)
    }
}
