//
//  PasswordPromptBar.swift
//  Tamio (macOS)
//
//  A compact bar beside the terminal's input line when a program is waiting
//  for a password. Return opens the picker; the arrow keys choose, and
//  Return fills.
//

@preconcurrency import AppKit
import SwiftUI
import TamioDesign
import TamioModule

/// Places the bar just above the cursor cell, so it is where the person is
/// about to type, and keeps it inside the terminal's bounds.
struct PasswordPromptPositioner: View {
    let prompt: PasswordPrompt
    let context: TerminalManager.Context

    @State private var barSize: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let cursor = context.termInterface.cursorRect()
            let available = max(1, proxy.size.width - 16)
            // A fixed width gives the prompt a column to wrap in; a bar that
            // sizes to its text lets a long prompt push the buttons out and
            // then gets clipped.
            let width = min(460, available)
            let x = min(
                max(cursor?.midX ?? proxy.size.width / 2, width / 2 + 8),
                proxy.size.width - width / 2 - 8
            )
            let preferredY = Self.positionY(cursor: cursor, barHeight: barSize.height)
            let y = min(
                max(preferredY, barSize.height / 2 + 8),
                proxy.size.height - barSize.height / 2 - 8
            )

            PasswordPromptBar(prompt: prompt, context: context)
                .frame(width: width)
                .background(
                    GeometryReader { bar in
                        Color.clear.preference(key: PasswordPromptBarSizeKey.self, value: bar.size)
                    }
                )
                .position(x: x, y: y)
        }
        .onPreferenceChange(PasswordPromptBarSizeKey.self) { barSize = $0 }
    }

    /// Above the cursor cell when there is room, else below it. The bar
    /// should sit where the person is about to type, not over the prompt.
    private static func positionY(cursor: CGRect?, barHeight: CGFloat) -> CGFloat {
        let gap: CGFloat = 8
        if let cursor, cursor.minY - barHeight - gap >= 8 {
            return cursor.minY - gap - barHeight / 2
        } else if let cursor {
            return cursor.maxY + gap + barHeight / 2
        }
        return barHeight / 2 + 8
    }
}

private struct PasswordPromptBarSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

struct PasswordPromptBar: View {
    let prompt: PasswordPrompt
    let context: TerminalManager.Context

    @State private var showsPicker = false
    @State private var keyMonitor: Any?

    var body: some View {
        HStack(alignment: .top, spacing: RX.Space.s2) {
            Image(rx: "lock.fill")
                .foregroundStyle(.rxInkSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("A password was requested")
                    .font(.rxBodyStrong)
                    .foregroundStyle(.rxInk)
                Text(verbatim: prompt.text)
                    .font(.rxCode)
                    .foregroundStyle(.rxInk)
                    .lineLimit(nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Fill…") { showsPicker = true }
                .buttonStyle(.rx(size: .small))
                .help(String(localized: "Choose a saved password (Return)"))
            RXIconButton("Dismiss", systemImage: "xmark", kind: .plain, size: .small) {
                context.dismissPasswordPrompt()
            }
        }
        .padding(.leading, RX.Space.s3)
        .padding(.trailing, RX.Space.s2)
        .padding(.vertical, RX.Space.s2)
        .background {
            RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                .fill(.regularMaterial)
                .opacity(0.7)
        }
        .overlay {
            RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                .strokeBorder(Color.rxHairline, lineWidth: 0.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .popover(isPresented: $showsPicker, arrowEdge: .top) {
            PasswordPickerPopover(context: context)
        }
        .onAppear(perform: installKeyMonitor)
        .onDisappear(perform: removeKeyMonitor)
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Arrow keys carry `.function` (and keypad Enter `.numericPad`);
            // those are not chords. Only Command, Control, Option and Shift
            // change what the key means.
            let isPlain = modifiers.intersection([.command, .control, .option, .shift]).isEmpty
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard !showsPicker,
                      isPlain,
                      keyCode == 36 || keyCode == 76,
                      context.termInterface.isTerminalFirstResponder()
                else { return false }
                showsPicker = true
                return true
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
}

private struct PasswordPickerPopover: View {
    let context: TerminalManager.Context

    @ObservedObject private var store = TamioStore.shared
    @State private var search = ""
    @State private var selectedID: RDPassword.ID?
    @State private var keyMonitor: Any?
    @FocusState private var searchFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var filtered: [RDPassword] {
        let all = store.passwordGroup.passwords
        let result = search.isEmpty ? all : all.filter { $0.isQualifiedForSearch(text: search) }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RX.Space.s2) {
            TextField("Search passwords", text: $search)
                .textFieldStyle(.rx)
                .focused($searchFocused)

            if store.passwordGroup.passwords.isEmpty {
                Text("No passwords yet")
                    .font(.rxBody)
                    .foregroundStyle(.rxInkSecondary)
                    .padding(.vertical, RX.Space.s2)
                Button("New Password…") {
                    AppRouter.shared.route = .passwords
                    dismiss()
                }
                .buttonStyle(.rx(size: .small))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if filtered.isEmpty {
                                // Keep the scroll/list in place while the
                                // search has no matches: replacing it with a
                                // different branch loses the search field's
                                // focus, and clearing the text then leaves the
                                // saved passwords gone.
                                Text("No matches")
                                    .font(.rxBody)
                                    .foregroundStyle(.rxInkSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, RX.Space.s2)
                                    .padding(.horizontal, RX.Space.s2)
                            } else {
                                ForEach(filtered) { password in
                                    Button {
                                        fill(password)
                                    } label: {
                                        HStack(spacing: RX.Space.s2) {
                                            Image(rx: "lock.fill")
                                                .foregroundStyle(.rxInkSecondary)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(verbatim: password.name)
                                                    .font(.rxBody)
                                                    .foregroundStyle(.rxInk)
                                                if !password.username.isEmpty {
                                                    Text(verbatim: password.username)
                                                        .font(.rxCaption)
                                                        .foregroundStyle(.rxInkSecondary)
                                                }
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.vertical, 6)
                                        .padding(.horizontal, RX.Space.s2)
                                        .contentShape(Rectangle())
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(selectedID == password.id ? Color.rxAccent.opacity(0.18) : .clear)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(
                                                    selectedID == password.id ? Color.rxAccent.opacity(0.45) : .clear,
                                                    lineWidth: 1
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .id(password.id)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                    .onChange(of: selectedID) { id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id, anchor: .center) }
                    }
                }
                Divider()
                Button("New Password…") {
                    AppRouter.shared.route = .passwords
                    dismiss()
                }
                .buttonStyle(.rx(size: .small))
            }
        }
        .padding(RX.Space.s3)
        .frame(width: 340)
        .onAppear {
            searchFocused = true
            selectedID = filtered.first?.id
            installKeyMonitor()
        }
        .onDisappear(perform: removeKeyMonitor)
        .onChange(of: search) { _ in
            selectedID = filtered.first?.id
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !filtered.isEmpty else { return }
        let index = filtered.firstIndex { $0.id == selectedID } ?? 0
        let next = min(max(index + delta, 0), filtered.count - 1)
        selectedID = filtered[next].id
    }

    private func fillSelected() {
        guard let password = filtered.first(where: { $0.id == selectedID }) ?? filtered.first else { return }
        fill(password)
    }

    private func fill(_ password: RDPassword) {
        context.fillPassword(password.password)
        dismiss()
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isPlain = modifiers.intersection([.command, .control, .option, .shift]).isEmpty
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard isPlain else { return false }
                switch keyCode {
                case 125:
                    moveSelection(1)
                    return true
                case 126:
                    moveSelection(-1)
                    return true
                case 36, 76:
                    fillSelected()
                    return true
                case 53:
                    dismiss()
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
}
