//
//  PasswordsView.swift
//  Tamio (macOS)
//
//  The passwords saved for programs in a terminal: su, mysql, sudo and the
//  like. Not a server's sign-in credential, which lives in Identities and
//  the server editor.
//

import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule

struct PasswordsView: View {
    @EnvironmentObject var store: TamioStore

    @State private var searchText = ""
    @State private var creating = false
    @State private var editing: RDPassword.ID?

    var filtered: [RDPassword] {
        let all = store.passwordGroup.passwords
        let result = searchText.isEmpty ? all : all.filter { $0.isQualifiedForSearch(text: searchText) }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        PageScaffold(
            search: $searchText,
            searchPrompt: "Search passwords",
            primary: ToolbarAction("New Password", systemImage: "plus", primary: true) { creating = true }
        ) {} trailing: {} header: {
            PageTitle("Passwords", subtitle: "For su, mysql, and other prompts in a terminal.")
        } content: {
            if store.passwordGroup.passwords.isEmpty {
                EmptyStateView(
                    "No passwords yet",
                    systemImage: "lock.fill",
                    message: "Save a password by name, then fill it from the terminal when a program asks for it.",
                    actionTitle: "New Password"
                ) {
                    creating = true
                }
                .rxCard()
            } else if filtered.isEmpty {
                EmptyStateView("No matches", systemImage: "magnifyingglass")
                    .rxCard()
            } else {
                LazyVStack(spacing: RX.Space.s2) {
                    ForEach(filtered) { password in
                        PasswordRow(password: password) { editing = password.id }
                    }
                }
            }
        }
        .sheet(isPresented: $creating) {
            PasswordEditorSheet(password: nil) { creating = false }
                .environmentObject(TamioStore.shared)
        }
        .sheet(item: Binding(get: { editing.map(EditingID.init) }, set: { editing = $0?.id })) { item in
            PasswordEditorSheet(password: item.id) { editing = nil }
                .environmentObject(TamioStore.shared)
        }
    }

    private struct EditingID: Identifiable {
        let id: RDPassword.ID
    }
}

private struct PasswordRow: View {
    let password: RDPassword
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: RX.Space.s3) {
                Image(rx: "lock.fill")
                    .foregroundStyle(.rxInkSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: password.name)
                        .font(.rxBody)
                        .foregroundStyle(.rxInk)
                    if !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.rxCaption)
                            .foregroundStyle(.rxInkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(rx: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.rxInkSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .rxCard(padding: RX.Space.s3)
    }

    private var subtitle: String {
        [password.username, password.group].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
