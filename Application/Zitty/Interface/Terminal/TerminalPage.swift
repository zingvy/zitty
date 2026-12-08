//
//  TerminalPage.swift
//  Tamio (macOS)
//
//  A terminal inside the main window. The sidebar lists a server's terminals
//  and carries its Terminal · Files · Monitor tools; its menu duplicates and
//  closes them.
//

import TamioModule
import TamioTerminal
import SwiftUI

struct TerminalPage: View {
    @ObservedObject var context: TerminalManager.Context
    @ObservedObject private var router = AppRouter.shared
    @EnvironmentObject var store: TamioStore

    @State private var interfaceToken = UUID()
    @Environment(\.isActivePage) private var isActive

    var body: some View {
        HStack(alignment: .top, spacing: RX.Space.s3) {
            VStack(spacing: 0) {
                if context.closed {
                    disconnectedBanner
                }
                // No backdrop of our own: Ghostty paints its background with
                // `background-opacity`, so a translucent terminal shows the window
                // material underneath instead of an opaque fill.
                surface
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 0.5)
            }
        }
        // The sidebar sits on an 8-point inset; the terminal card lines up
        // with it instead of taking the page's wider 24-point margin.
        .padding(.leading, router.sidebarOpen ? 0 : MainWindow.sidebarInset)
        .padding(.trailing, MainWindow.sidebarInset)
        .padding(.top, MainWindow.sidebarInset)
        .padding(.bottom, MainWindow.sidebarInset)
        // Session pages hide the system titlebar and draw their own traffic
        // lights over the sidebar, so the panel can start at the window's top
        // edge with its 8pt margin.
        .ignoresSafeArea(.container, edges: .top)
        .pageChrome()
        .overlay(alignment: .topTrailing) {
            if isActive {
                TerminalSnippetsButton(context: context)
                    .padding(RX.Space.s3)
            }
        }
        .onAppear {
            context.interfaceToken = interfaceToken
            context.termInterface.setActive(isActive)
        }
        .onChange(of: isActive) { active in
            context.termInterface.setActive(active)
        }
        .onDisappear {
            context.termInterface.setActive(false)
        }
    }

    @ViewBuilder var surface: some View {
        if context.interfaceToken == interfaceToken {
            context.termInterface
                .overlay {
                    if isActive {
                        ZStack {
                            if let prompt = context.passwordPrompt {
                                PasswordPromptPositioner(prompt: prompt, context: context)
                                    .transition(.opacity)
                            }
                            if router.snippetPopoverTerminal == context.id {
                                SnippetPopoverPositioner(context: context) {
                                    router.snippetPopoverTerminal = nil
                                }
                            }
                        }
                    }
                }
                .animation(.easeOut(duration: 0.18), value: context.passwordPrompt)
                .onChange(of: store.terminalFontSize) { newValue in
                    context.termInterface.setTerminalFontSize(with: newValue)
                }
                .onAppear {
                    context.termInterface.setTerminalFontSize(with: store.terminalFontSize, preferConfigured: true)
                }
        } else {
            EmptyStateView(
                "Terminal moved to another window",
                systemImage: "macwindow",
                actionTitle: "Bring Back Here"
            ) {
                context.interfaceToken = interfaceToken
            }
            .environment(\.colorScheme, .dark)
            .background(Color.rxTerminalBackground)
        }
    }

    var disconnectedBanner: some View {
        HStack(spacing: RX.Space.s2) {
            Text(context.remoteType == .local ? "Shell exited" : "Connection closed")
                .foregroundStyle(.rxInk)
            Spacer()
        }
        .font(.rxBody)
        .padding(.horizontal, RX.Space.s3)
        .frame(height: 36)
        // Over the terminal, which is light in Light mode on glass.
        .background(Color.primary.opacity(0.1))
    }
}

private struct TerminalSnippetsButton: View {
    @ObservedObject var context: TerminalManager.Context
    @ObservedObject private var router = AppRouter.shared
    @State private var hovered = false

    private var open: Bool { router.snippetPopoverTerminal == context.id }

    var body: some View {
        Button {
            router.toggleSnippets(for: context.id)
        } label: {
            Image(rx: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(open ? Color.rxAccent : Color.rxInkSecondary)
                .frame(width: 32, height: 32)
                .background {
                    Circle()
                        .fill(.regularMaterial)
                        .overlay {
                            Circle().fill(Color.rxSurface.opacity(hovered || open ? 0.9 : 0.72))
                        }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovered = $0 }
        .help("Snippets (\(SnippetShortcut.current.display))")
        .accessibilityLabel(Text("Snippets"))
    }
}

/// The snippets list, positioned above the terminal cursor when there is room,
/// like the password bar. It is not a native popover: the anchor is the cursor
/// cell in the terminal view, not the sidebar button that opened it.
private struct SnippetPopoverPositioner: View {
    let context: TerminalManager.Context
    let close: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let cursor = context.termInterface.cursorRect()
            let width = min(320, max(1, proxy.size.width - 16))
            let height = min(360, max(1, proxy.size.height - 16))
            let x = min(
                max(cursor?.midX ?? proxy.size.width / 2, width / 2 + 8),
                max(width / 2 + 8, proxy.size.width - width / 2 - 8)
            )
            let y: CGFloat = {
                guard let cursor else {
                    return min(max(height / 2 + 8, 8), max(height / 2 + 8, proxy.size.height - height / 2 - 8))
                }
                if cursor.minY - height - 8 >= 8 {
                    return cursor.minY - 8 - height / 2
                }
                if cursor.maxY + height + 8 <= proxy.size.height - 8 {
                    return cursor.maxY + 8 + height / 2
                }
                return min(
                    max(cursor.minY - 8 - height / 2, height / 2 + 8),
                    max(height / 2 + 8, proxy.size.height - height / 2 - 8)
                )
            }()

            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                TerminalSnippetPanel(context: context, close: close)
                    .frame(width: width, height: height)
                    .position(x: x, y: y)
            }
        }
    }
}

enum TerminalSessionActions {
    @MainActor
    static func close(_ context: TerminalManager.Context) {
        let manager = TerminalManager.shared
        if manager.sessionAlive(forContext: context.id) {
            Dialogs.requiresConfirmation(
                message: String(localized: "Close the session on \(context.displayName)?"),
                confirmTitle: String(localized: "Close Session"),
                destructive: true
            ) { confirmed in
                if confirmed { manager.closeSession(withContextID: context.id) }
            }
        } else {
            manager.closeSession(withContextID: context.id)
        }
    }
}

extension TerminalManager.Context {
    /// The server's name, or `user@host` for a Quick Connect session.
    var displayName: String {
        if remoteType == .machine { return machine.name }
        if let command { return "\(command.username)@\(command.remoteAddress)" }
        return navigationTitle
    }

    /// A new terminal on the same server, with the same Quick Connect
    /// command, or on this Mac.
    @MainActor
    func duplicate() {
        if remoteType == .machine {
            AppRouter.shared.openTerminal(machine: machine.id, force: true)
        } else if remoteType == .local {
            // Cmd+T on a local shell means another shell in the same folder,
            // not a new one in the home folder.
            AppRouter.shared.openLocalTerminal(at: localPath)
        } else if let command {
            AppRouter.shared.openTerminal(command: command)
        }
    }

    /// "Terminal" and its place among the server's terminals; the shell's
    /// own title (user@host: path) is too long for a row, so it is the
    /// row's tooltip.
    @MainActor
    var sidebarTitle: String {
        if remoteType == .local {
            let siblings = TerminalManager.shared.sessionContexts.filter { $0.remoteType == .local && $0.localPath == localPath }
            if let index = siblings.firstIndex(where: { $0.id == id }), siblings.count > 1 {
                return String(localized: "Terminal \(index + 1)")
            }
            return String(localized: "Terminal")
        }
        let siblings = TerminalManager.shared.sessionContexts.filter { $0.remoteType == .machine && $0.machine.id == machine.id }
        if let index = siblings.firstIndex(where: { $0.id == id }), siblings.count > 1 { return String(localized: "Terminal \(index + 1)") }
        return String(localized: "Terminal")
    }

    /// Reconnects with the details from when this session started. A local
    /// terminal gets a new shell in its place instead.
    @MainActor
    func reconnect() {
        guard closed else { return }
        if remoteType == .local {
            let fresh = TerminalManager.shared.restartLocalSession(self)
            if AppRouter.shared.route == .terminal(id) { AppRouter.shared.route = .terminal(fresh.id) }
            return
        }
        DispatchQueue.global().async {
            self.putInformation(String(localized: "[i] Reconnecting with the details from when this session started."))
            self.putInformation(String(localized: "    If the server was edited, open a new terminal instead."))
            self.processBootstrap()
        }
    }
}
