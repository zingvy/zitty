//
//  PasswordEditorSheet.swift
//  Tamio (macOS)
//
//  Name, username, password and comment for one saved password.
//

import SwiftUI
import TamioDesign
import TamioModule

struct PasswordEditorSheet: View {
    let password: RDPassword.ID?
    let onClose: () -> Void

    @EnvironmentObject var store: TamioStore

    @State private var name = ""
    @State private var username = ""
    @State private var secret = ""
    @State private var group = ""
    @State private var comment = ""
    @State private var showsPassword = false

    var isNew: Bool {
        password == nil
    }

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !secret.isEmpty
    }

    var body: some View {
        SheetScaffold(
            isNew ? "New Password" : "Edit Password",
            lead: "Saved encrypted with the rest of Zitty's data. Fill it from a terminal when a program asks for it."
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: RX.Space.s4) {
                    RXField("Name") {
                        TextField("MySQL root", text: $name)
                            .textFieldStyle(.rx)
                    }
                    RXField("Group") {
                        TextField("Default", text: $group)
                            .textFieldStyle(.rx)
                    }
                }
                RXField("Username", help: "What the program asks for, when it names a user. Optional.") {
                    TextField("root", text: $username)
                        .textFieldStyle(.rx)
                }
                RXField("Password") {
                    HStack(spacing: RX.Space.s1) {
                        Group {
                            if showsPassword {
                                TextField("Required", text: $secret)
                            } else {
                                SecureField("Required", text: $secret)
                            }
                        }
                        .textFieldStyle(.rxMono)
                        Button {
                            showsPassword.toggle()
                        } label: {
                            Label(showsPassword ? "Hide" : "Show", rx: showsPassword ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.rx(.plain, iconOnly: true))
                        .help(showsPassword ? String(localized: "Hide") : String(localized: "Show"))
                        if !isNew, !secret.isEmpty {
                            Button("Copy") { Dialogs.sendPasteboard(str: secret) }
                                .buttonStyle(.rx(size: .small))
                                .help(String(localized: "Copy the password; clear the clipboard when you are done."))
                        }
                    }
                }
                RXField("Comment") {
                    TextField("Optional", text: $comment)
                        .textFieldStyle(.rx)
                }
            }
        } footer: {
            if let password {
                Button("Delete…") { delete(password) }
                    .buttonStyle(.rx)
            }
            Spacer()
            Button("Cancel", action: onClose)
                .buttonStyle(.rx)
                .keyboardShortcut(.cancelAction)
            Button(isNew ? "Create" : "Save", action: save)
                .buttonStyle(.rxPrimary)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!canSave)
        }
        .frame(width: 540)
        .onAppear(perform: load)
    }

    func load() {
        guard let password else { return }
        let read = store.passwordGroup[password]
        name = read.name
        username = read.username
        secret = read.password
        group = read.group
        comment = read.comment
    }

    func save() {
        var target = password.map { store.passwordGroup[$0] } ?? RDPassword()
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.username = username.trimmingCharacters(in: .whitespaces)
        target.password = secret
        target.group = group.trimmingCharacters(in: .whitespaces)
        target.comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        store.passwordGroup.insert(target)
        onClose()
    }

    func delete(_ id: RDPassword.ID) {
        let item = store.passwordGroup[id]
        Dialogs.requiresConfirmation(
            message: item.name.isEmpty ? String(localized: "Delete this password?") : String(localized: "Delete \(item.name)?"),
            confirmTitle: String(localized: "Delete"),
            destructive: true
        ) { confirmed in
            if confirmed {
                store.passwordGroup.delete(id)
                onClose()
            }
        }
    }
}
