//
//  RDPassword.swift
//  TamioModule
//
//  A password saved by name for a program in a terminal: su, mysql, sudo and
//  the like. A server's sign-in credential is an RDIdentity; this is a
//  separate vault, kept encrypted with the rest of the store.
//

import Foundation

public struct RDPassword: Codable, Identifiable, Equatable, Sendable {
    public init(
        id: UUID = UUID(),
        name: String = "",
        username: String = "",
        password: String = "",
        group: String = "",
        comment: String = ""
    ) {
        self.id = id
        self.name = name
        self.username = username
        self.password = password
        self.group = group
        self.comment = comment
    }

    public var id: UUID

    /// What the password is for ("MySQL root", "Server root").
    public var name: String
    /// The user the program asks for, when it names one. Free text: a
    /// password is not tied to a server.
    public var username: String
    public var password: String
    /// A group tag, like a snippet's, for filtering.
    public var group: String
    public var comment: String

    /// The password itself is deliberately not searched: the list and its
    /// search field never reveal it.
    public func isQualifiedForSearch(text: String) -> Bool {
        let searchText = text.lowercased()
        return name.lowercased().contains(searchText)
            || username.lowercased().contains(searchText)
            || group.lowercased().contains(searchText)
            || comment.lowercased().contains(searchText)
    }
}

extension RDPassword: RDGroupItem, RDGroupSectionedItem {
    public init() {
        self.init(id: UUID())
    }
}
