//
//  TamioApp.swift
//  Tamio (macOS)
//
//  Created by Lakr Aream on 2022/2/8.
//

import AppKit
import Combine
import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule
import TamioTerminal

@main
struct TamioApp: App {
    @StateObject private var store = TamioStore.shared

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        #if DEBUG
            NSLog(CommandLine.arguments.joined(separator: "\n"))
        #endif
        // Before the store: it reads the master key as it loads.
        Mac.installLegacyKeyStore()
        _ = TamioStore.shared
        CloudSync.shared.preferences = SyncedSettings.all
        CloudSync.shared.start()
        // Every server card shows live status without opening a monitor.
        LiveStatusCenter.shared.start()
        PortForwardBackend.shared.reportProblem = { Dialogs.presentError(with: $0) }
        // Agents reach the servers through the MCP server (Settings › MCP).
        AgentBridge.shared.start()
        // Starts the updater only when Zitty has an update feed (it has none yet).
        UpdateCenter.shared.start()

        // Shared file-transfer core lives in TamioModule; register the
        // platform UI handler it delegates to.
        FileTransferInterface.uiHandler = MacFileTransferUIHandler()

        NSLog("static main completed")
    }

    var body: some Scene {
        // One window: its title bar carries the toolbar, with no title, over
        // the window material the pages draw on.
        Window("Zitty", id: MainWindow.id) {
            MainView()
                .environmentObject(store)
                .frame(minWidth: MainWindow.minimumSize.width, minHeight: MainWindow.minimumSize.height)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            TamioCommands()
        }
    }
}

/// Menu commands: New Server, Settings (Settings is a sidebar destination), navigation.
struct TamioCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Zitty") { Mac.showAbout() }
        }
        CommandGroup(after: .appInfo) {
            if UpdateCenter.shared.isSupported {
                Button("Check for Updates…") { UpdateCenter.shared.checkNow() }
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                MainWindow.show()
                AppRouter.shared.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        // The terminal turns Cmd+Q into Ghostty's `quit` binding, which an
        // embedded surface does not answer; this puts the app's Quit back in
        // the menu, and the monitor below makes the key work from the terminal.
        CommandGroup(replacing: .appTermination) {
            Button("Quit Zitty") { Mac.terminate() }
                .keyboardShortcut("q", modifiers: .command)
        }
        CommandGroup(after: .newItem) {
            Button("New Server…") {
                MainWindow.show()
                AppRouter.shared.presentNewServer = true
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Duplicate Terminal") {
                AppRouter.shared.duplicateCurrentTerminal()
            }
            .keyboardShortcut("t", modifiers: .command)
            Button("Open Terminals…") {
                MainWindow.show()
                AppRouter.shared.openTerminals()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("New Local Terminal") {
                MainWindow.show()
                AppRouter.shared.openLocalTerminal()
            }
            .keyboardShortcut("t", modifiers: [.command, .option])
        }
        // The sidebar is Tamio's own, not a split view's, so AppKit's Show
        // Sidebar would find nothing to act on.
        CommandGroup(replacing: .sidebar) {
            Button("Toggle Sidebar") {
                MainWindow.show()
                AppRouter.shared.toggleSidebar()
            }
            .keyboardShortcut("s", modifiers: [.control, .command])
        }
        CommandGroup(after: .sidebar) {
            Button("Servers") {
                MainWindow.show()
                AppRouter.shared.route = .servers
            }
            .keyboardShortcut("1", modifiers: .command)
            Button("Identities") {
                MainWindow.show()
                AppRouter.shared.route = .identities
            }
            .keyboardShortcut("2", modifiers: .command)
            Button("Snippets") {
                MainWindow.show()
                AppRouter.shared.route = .snippets
            }
            .keyboardShortcut("3", modifiers: .command)
            Button("Port Forward") {
                MainWindow.show()
                AppRouter.shared.route = .portForward
            }
            .keyboardShortcut("4", modifiers: .command)
            Divider()
        }
        CommandGroup(before: .windowList) {
            Button("Main Window") { MainWindow.show() }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
        }
    }
}

/// The main window: its size, and how it is brought back.
enum MainWindow {
    static let id = "main"

    /// The smallest the window may be: Home's cards beside the inspector,
    /// Settings' three columns, and the whole sidebar with Settings clear of
    /// the bottom edge.
    static let minimumSize = CGSize(width: 960, height: 640)

    /// Between the sidebar panel and the window's edges.
    static let sidebarInset: CGFloat = 8
    /// From the window's leading edge to where the content starts while the
    /// sidebar is open.
    @MainActor
    static var sidebarSpan: CGFloat { AppRouter.shared.sidebarWidth + sidebarInset * 2 }

    /// SwiftUI's way of opening the window, kept by the view that lives in
    /// it, for the times it has been closed.
    @MainActor static var openWindow: OpenWindowAction?

    /// Brings the main window forward, reopening it if it was closed.
    @MainActor static func show() {
        if let window = Mac.mainWindow, window.isVisible || window.isMiniaturized {
            Mac.activate(window: window)
            AppDelegate.shared?.windowDidAppear()
            return
        }
        Mac.activate()
        if let openWindow {
            openWindow(id: id)
        } else if let window = Mac.mainWindow {
            window.makeKeyAndOrderFront(nil)
        }
        AppDelegate.shared?.windowDidAppear()
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once at launch on the main thread; read there ever after.
    @MainActor private(set) static var shared: AppDelegate!
    private var cancellables = Set<AnyCancellable>()
    /// Keys the terminal owns: editing and finding text, where Ghostty's
    /// bindings should win over the app's Edit and Find menu items.
    private static let terminalShortcutKeys: Set<String> = ["a", "c", "f", "g", "v", "x", "z"]
    /// Gives a menu item first refusal on Cmd shortcuts Ghostty would consume.
    private var shortcutKeyMonitor: Any?
    private var snippetShortcutMonitor: Any?

    override init() {
        super.init()
        debugPrint("\(self) \(#function)")
        assert(AppDelegate.shared == nil, "duplicated init of AppDelegate")
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_: Notification) {
        AppearancePreference.applyStored()
        Mac.mayTerminate = { AppDelegate.shared.mayTerminate() }
        Mac.openApp = { MainWindow.show() }
        // Ghostty binds Cmd+Q, Cmd+, , Cmd+W, Cmd+T, Cmd+1… and others, and
        // AppTerminalView consumes any key it has a binding for before AppKit
        // sees the menu. Let the main menu take its shortcuts first; the
        // terminal keeps the editing keys it is meant to handle.
        shortcutKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command), !event.isARepeat else { return event }
            let extra = flags.subtracting(.command)
            let character = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if (extra.isEmpty || extra == .shift), Self.terminalShortcutKeys.contains(character) {
                return event
            }
            // Cmd+W closes the terminal page it was pressed on. Every other
            // page keeps the window's normal Close.
            if character == "w", extra.isEmpty {
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard NSApp.keyWindow?.attachedSheet == nil,
                          case let .terminal(id) = AppRouter.shared.route,
                          let context = TerminalManager.shared.sessionContexts.first(where: { $0.id == id })
                    else { return false }
                    TerminalSessionActions.close(context)
                    return true
                }
                if handled { return nil }
            }
            if NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return nil }
            return event
        }
        // The snippets shortcut is app state, not a menu item, so it can use the
        // user's recorded keys. It must only run while a terminal page is in
        // front; every other route leaves the key for the rest of the app.
        snippetShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard SnippetShortcut.current.matches(event) else { return event }
            guard event.window === Mac.mainWindow || NSApp.keyWindow === Mac.mainWindow else { return event }
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard case let .terminal(id) = AppRouter.shared.route,
                      TerminalManager.shared.sessionContexts.contains(where: { $0.id == id })
                else { return false }
                AppRouter.shared.toggleSnippets(for: id)
                return true
            }
            return handled ? nil : event
        }
        observeWindows()
        enableFinderExtension()
        MenubarTool.shared.restore()
        #if DEBUG
            if ProcessInfo.processInfo.environment["TAMIO_PREVIEW_TERMINAL"] != nil,
               let command = SSHCommandReader(command: "ssh demo@203.0.113.10")
            {
                AppRouter.shared.openTerminal(command: command)
                AppRouter.shared.route = .terminal(TerminalManager.shared.sessionContexts.last!.id)
            }
            // "colors" opens Settings there; "general,colors" goes on to the second.
            if let categories = ProcessInfo.processInfo.environment["TAMIO_PREVIEW_SETTINGS"]?.split(separator: ",").map(String.init) {
                for (index, category) in categories.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(index) * 2) {
                        // "@terminal" leaves Settings for the preview terminal.
                        if category == "@terminal", let session = TerminalManager.shared.sessionContexts.last {
                            AppRouter.shared.route = .terminal(session.id)
                        } else {
                            AppRouter.shared.openSettings(category)
                        }
                    }
                }
            }
            // "key=value" makes that edit six seconds in and takes it back ten later.
            if let pair = ProcessInfo.processInfo.environment["TAMIO_PREVIEW_EDIT"]?.split(separator: "=", maxSplits: 1).map(String.init), pair.count == 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    let old = ConfigBenchmark.value(pair[0])
                    ConfigBenchmark.edit(pair[0], pair[1])
                    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { ConfigBenchmark.edit(pair[0], old) }
                }
            }
            if ProcessInfo.processInfo.environment["TAMIO_PREVIEW_MENUBAR"] != nil {
                MenubarTool.shared.showPreview()
            }
            Bench.runIfRequested()
        #endif
    }

    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool { true }

    /// Finder's "New Zitty Tab at Folder" hands over a tamio://new-tab?path=…
    /// URL. Only a real directory is accepted; the path becomes the local
    /// shell's working directory, never part of a shell command.
    func application(_: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme?.lowercased() == "zitty", url.host == "new-tab",
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let path = components.queryItems?.first(where: { $0.name == "path" })?.value
            else { continue }
            let directory = URL(fileURLWithPath: path).standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else { continue }
            MainWindow.show()
            AppRouter.shared.openLocalTerminal(at: directory.path)
        }
    }

    /// Closing the window leaves Tamio running in the background so MCP
    /// clients, port forwards and open terminals stay connected, and reopening
    /// the window is immediate. Only Quit terminates the process.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }

    /// Open Tamio from the menu bar, or a click on the Dock icon, brings the
    /// window back when it was closed.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { MainWindow.show() }
        return false
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        if let mayTerminate = Mac.mayTerminate, !mayTerminate() { return .terminateCancel }
        return .terminateNow
    }

    func applicationWillTerminate(_: Notification) {
        AgentSocket.shared.stop()
    }

    /// Set once the user agreed to quit, so the quit that follows goes through.
    @MainActor private var quitConfirmed = false

    /// Asked when the app is about to quit. With terminals open, the answer
    /// is no for now, and the question goes to the user.
    @MainActor func mayTerminate() -> Bool {
        // The question was answered; this is the quit that follows it.
        if quitConfirmed { return true }
        guard !TerminalManager.shared.sessionContexts.isEmpty else { return true }
        if TamioStore.shared.disableConformation {
            TerminalManager.shared.closeAll()
            return true
        }
        Dialogs.requiresConfirmation(
            message: String(localized: "Quit Zitty?"),
            informative: String(localized: "Open terminal sessions will be closed."),
            confirmTitle: String(localized: "Quit"),
            destructive: true
        ) { confirmed in
            guard confirmed else { return }
            MainActor.assumeIsolated {
                self.quitConfirmed = true
                TerminalManager.shared.closeAll()
                Mac.terminate()
            }
        }
        return false
    }

    // MARK: - Window lifecycle and background residency

    private func observeWindows() {
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] notification in
                guard let window = notification.object as? NSWindow, Mac.isOrdinaryWindow(window) else { return }
                self?.windowDidAppear()
            }
            .store(in: &cancellables)

        center.publisher(for: NSWindow.didDeminiaturizeNotification)
            .sink { [weak self] notification in
                guard let window = notification.object as? NSWindow, Mac.isOrdinaryWindow(window) else { return }
                self?.windowDidAppear()
            }
            .store(in: &cancellables)

        center.publisher(for: NSWindow.willCloseNotification)
            .sink { [weak self] notification in
                guard let self, let window = notification.object as? NSWindow, Mac.isOrdinaryWindow(window) else { return }
                if !Mac.hasVisibleWindow(excluding: window) {
                    self.enterBackgroundResidency(closing: window)
                }
                DispatchQueue.main.async { [weak self] in
                    self?.updateWindowStatus()
                }
            }
            .store(in: &cancellables)

        TransferQueue.shared.$jobs
            .sink { [weak self] _ in
                guard let self, !Mac.hasVisibleWindow, TransferQueue.shared.active.isEmpty else { return }
                FileTransferManager.shared.closeAll()
            }
            .store(in: &cancellables)
    }

    /// PlugInKit only loads an embedded Finder extension after it has been
    /// enabled. Apps normally leave that to System Settings; register and
    /// enable ours once at launch so the folder action works without a detour.
    private func enableFinderExtension() {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return }
        let appex = plugins.appendingPathComponent("ZittyFinder.appex")
        guard FileManager.default.fileExists(atPath: appex.path),
              let extensionBundle = Bundle(url: appex),
              let identifier = extensionBundle.bundleIdentifier
        else { return }
        runPlugInKit(["-a", appex.path])
        runPlugInKit(["-e", "use", "-i", identifier])

        // Finder reads the enabled-extension set when it starts. Enabling in
        // PlugInKit is not enough for an already-running Finder, so reload it
        // once for this app version after the extension has been enabled.
        let activatedKey = "sb.moe.zitty.finderExtensionActivated"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        guard UserDefaults.standard.string(forKey: activatedKey) != version else { return }
        UserDefaults.standard.set(version, forKey: activatedKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            process.arguments = ["Finder"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }

    private func runPlugInKit(_ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                NSLog("pluginkit %@ exited %d", arguments.joined(separator: " "), process.terminationStatus)
            }
        } catch {
            NSLog("pluginkit %@: %@", arguments.joined(separator: " "), error.localizedDescription)
        }
    }

    /// Resumes window-bound background polling when the main window is shown.
    func windowDidAppear() {
        LiveStatusCenter.shared.setWindowVisible(true)
        updateWindowStatus()
    }

    /// Releases window-only resources when the last window closes while keeping
    /// MCP, the store, port forwards and open terminal shells alive.
    private func enterBackgroundResidency(closing: NSWindow?) {
        for context in TerminalManager.shared.sessionContexts {
            context.termInterface.setActive(false)
        }
        LiveStatusCenter.shared.setWindowVisible(false)
        MonitorCenter.shared.closeAll()
        if TransferQueue.shared.active.isEmpty {
            FileTransferManager.shared.closeAll()
        }
        Mac.setAccessory(!Mac.hasVisibleWindow(excluding: closing) && MenubarTool.shared.hasCat)
    }

    /// With every window closed and a server in the menu bar, Tamio leaves the
    /// Dock and stays in the menu bar; otherwise its Dock icon stays for reopen.
    func updateWindowStatus() {
        let visible = Mac.hasVisibleWindow
        LiveStatusCenter.shared.setWindowVisible(visible)
        Mac.setAccessory(!visible && MenubarTool.shared.hasCat)
    }
}
