//
//  TerminalSnippetPanel.swift
//  Tamio (macOS)
//
//  The panel beside a terminal that lists the saved snippets, to run one in
//  that terminal with a click: the command is typed at the prompt as if by
//  hand and sent with Return. Insert types it without Return, to finish by
//  hand. The toolbar's Snippets button folds the panel away and back.
//

import AppKit
import TamioDesign
import TamioModule
import SwiftUI

enum SnippetDefaultAction: String, CaseIterable, Identifiable {
    case run
    case insert
    case copy

    static let key = "sb.moe.zitty.snippetDefaultAction"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .run: "Run"
        case .insert: "Insert Without Running"
        case .copy: "Copy to Clipboard"
        }
    }
}

struct TerminalSnippetPanel: View {
    @ObservedObject var context: TerminalManager.Context
    let close: () -> Void

    @EnvironmentObject var store: TamioStore
    @State private var search = ""
    @State private var creating = false
    @State private var editing: RDSnippet.ID?
    @State private var selectedID: RDSnippet.ID?
    @State private var keyMonitor: Any?
    @AppStorage(SnippetDefaultAction.key) private var defaultAction = SnippetDefaultAction.run.rawValue

    static let width: CGFloat = 280
    /// Whether the panel is shown, kept across sessions and launches.
    static let shownKey = "sb.moe.zitty.terminal.snippetsShown"

    var snippets: [RDSnippet] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        let all = store.snippetGroup.snippets
        let shown = needle.isEmpty ? all : all.filter { $0.isQualifiedForSearch(text: needle) }
        return shown.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The snippets by group: the ungrouped first, then the groups by name.
    var sections: [(group: String, snippets: [RDSnippet])] {
        let grouped = Dictionary(grouping: snippets, by: \.group)
        let names = grouped.keys.sorted { lhs, rhs in
            if lhs.isEmpty != rhs.isEmpty { return lhs.isEmpty }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        return names.map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if store.snippetGroup.snippets.isEmpty {
                EmptyStateView(
                    "No snippets yet",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    message: "Save a command you run often; it runs in this terminal with one click.",
                    actionTitle: "New Snippet"
                ) {
                    creating = true
                }
                .frame(maxHeight: .infinity)
            } else if snippets.isEmpty {
                EmptyStateView("No matches", systemImage: "magnifyingglass")
                    .frame(maxHeight: .infinity)
            } else {
                list
            }
            footer
        }
        .background {
            RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                .fill(.regularMaterial)
                .opacity(0.7)
        }
        .overlay {
            RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                .strokeBorder(Color.rxHairline, lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
        .sheet(isPresented: $creating) {
            SnippetEditorSheet(snippet: nil) { creating = false }
                .environmentObject(store)
        }
        .sheet(item: Binding(get: { editing.map(EditingID.init) }, set: { editing = $0?.id })) { item in
            SnippetEditorSheet(snippet: item.id) { editing = nil }
                .environmentObject(store)
        }
        .onAppear {
            selectedID = snippets.first?.id
            installKeyMonitor()
        }
        .onDisappear(perform: removeKeyMonitor)
        .onChange(of: search) { _ in
            selectedID = snippets.first?.id
        }
        .onChange(of: snippets.map(\.id)) { ids in
            if let selectedID, ids.contains(selectedID) { return }
            selectedID = ids.first
        }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: RX.Space.s2) {
            HStack(alignment: .firstTextBaseline, spacing: RX.Space.s2) {
                Text("Snippets")
                    .textCase(.uppercase)
                    .font(.system(size: 13, weight: .bold))
                Spacer(minLength: RX.Space.s2)
                Button(action: close) {
                    Label("Close", rx: "xmark")
                }
                .buttonStyle(.rx(.plain, size: .small, iconOnly: true))
                .help(String(localized: "Hide Snippets (⌥⌘S)"))
            }
            if !store.snippetGroup.snippets.isEmpty {
                TextField("Search snippets", text: $search)
                    .textFieldStyle(.rx)
            }
        }
        .padding(.horizontal, RX.Space.s4)
        .padding(.top, RX.Space.s3)
        .padding(.bottom, RX.Space.s2)
    }

    var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(sections, id: \.group) { section in
                        if !section.group.isEmpty {
                            Text(section.group.uppercased())
                                .font(.system(size: 10, weight: .medium))
                                .tracking(0.4)
                                .foregroundStyle(.rxInkSecondary)
                                .padding(.horizontal, RX.Space.s2)
                                .padding(.top, RX.Space.s2)
                                .padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(section.snippets) { snippet in
                            SnippetRow(
                                snippet: snippet,
                                selected: selectedID == snippet.id,
                                enabled: !context.closed,
                                activate: {
                                    selectedID = snippet.id
                                    performDefault(snippet)
                                },
                                run: {
                                    send(snippet, run: true)
                                },
                                insert: {
                                    send(snippet, run: false)
                                },
                                edit: {
                                    editing = snippet.id
                                }
                            )
                            .id(snippet.id)
                        }
                    }
                }
                .padding(.horizontal, RX.Space.s2)
                .padding(.bottom, RX.Space.s2)
                .animation(.rxMove, value: snippets.map(\.id))
            }
            .onChange(of: selectedID) { id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    var footer: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(alignment: .center, spacing: RX.Space.s2) {
                // Whole, on two lines if need be: never cut short.
                Text(context.closed ? String(localized: "Reconnect to run snippets.") : String(localized: "\(store.snippetGroup.snippets.count) saved"))
                    .font(.rxHelp)
                    .foregroundStyle(.rxInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: RX.Space.s2)
                Button("New Snippet…") { creating = true }
                    .buttonStyle(.rx(size: .small))
            }
            .padding(.horizontal, RX.Space.s4)
            .padding(.vertical, RX.Space.s2)
        }
    }

    private var action: SnippetDefaultAction {
        SnippetDefaultAction(rawValue: defaultAction) ?? .run
    }

    /// The panel's click and Return action, set in Settings.
    private func performDefault(_ snippet: RDSnippet) {
        switch action {
        case .run:
            send(snippet, run: true)
        case .insert:
            send(snippet, run: false)
        case .copy:
            Dialogs.sendPasteboard(str: snippet.code)
            close()
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !snippets.isEmpty else { return }
        let index = snippets.firstIndex { $0.id == selectedID } ?? 0
        selectedID = snippets[min(max(index + delta, 0), snippets.count - 1)].id
    }

    private func activateSelected() {
        guard let snippet = snippets.first(where: { $0.id == selectedID }) ?? snippets.first else { return }
        selectedID = snippet.id
        performDefault(snippet)
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isPlain = modifiers.intersection([.command, .control, .option, .shift]).isEmpty
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard isPlain, !creating, editing == nil else { return false }
                switch keyCode {
                case 125:
                    moveSelection(1)
                    return true
                case 126:
                    moveSelection(-1)
                    return true
                case 36, 76:
                    activateSelected()
                    return true
                case 53:
                    close()
                    return true
                default:
                    return false
                }
            }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    /// Types the snippet at the prompt; with `run`, sends it with Return.
    func send(_ snippet: RDSnippet, run: Bool) {
        guard !context.closed else { return }
        var typed = snippet.code.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\r\n", with: "\r")
            .replacingOccurrences(of: "\n", with: "\r")
        guard !typed.isEmpty else { return }
        if context.remoteType == .local {
            // A local shell is run by Ghostty itself and has no shell buffer;
            // type through the surface. Return is a key, not pasted text.
            context.termInterface.paste(typed)
            if run { context.termInterface.sendEnter() }
        } else {
            if run { typed += "\r" }
            context.insertBuffer(typed)
        }
        // The keyboard goes back to the terminal, where the output appears.
        context.termInterface.setActive(true)
        // A popover is a one-shot picker: sending a snippet closes it so the
        // output is not hidden behind the panel.
        close()
    }

    private struct EditingID: Identifiable {
        let id: RDSnippet.ID
    }
}

/// Symbol, name and the command's first line; a play symbol on hover. A click
/// runs the snippet; the menu also inserts, copies and edits it.
private struct SnippetRow: View {
    let snippet: RDSnippet
    let selected: Bool
    let enabled: Bool
    let activate: () -> Void
    let run: () -> Void
    let insert: () -> Void
    let edit: () -> Void
    @State private var hovered = false

    var command: String {
        snippet.code.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var firstLine: String {
        command.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    var body: some View {
        HStack(spacing: RX.Space.s2) {
            SymbolTile(snippet.getSFAvatar(), size: 24, tinted: false)
            VStack(alignment: .leading, spacing: 1) {
                Text(snippet.name.isEmpty ? String(localized: "Untitled") : snippet.name)
                    .font(.rxBody)
                    .foregroundStyle(.rxInk)
                    .lineLimit(1)
                Text(firstLine)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.rxInkSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(rx: "play.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.rxAccent)
                .opacity(hovered && enabled ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, RX.Space.s2)
        .frame(height: 40)
        .rxRowBackground(selected: selected, hovered: hovered && enabled)
        .contentShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
        .opacity(enabled ? 1 : 0.6)
        .onHover { hovered = $0 }
        .onTapGesture { if enabled { activate() } }
        .help(enabled ? command : String(localized: "Reconnect to run \(snippet.name)"))
        .contextMenu {
            Button("Run", action: run)
                .disabled(!enabled)
            Button("Insert Without Running", action: insert)
                .disabled(!enabled)
            Button("Copy Command") { Dialogs.sendPasteboard(str: snippet.code) }
            Divider()
            Button("Edit…", action: edit)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snippet.name.isEmpty ? String(localized: "Untitled") : snippet.name)
        .accessibilityValue(firstLine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { activate() } }
    }
}
