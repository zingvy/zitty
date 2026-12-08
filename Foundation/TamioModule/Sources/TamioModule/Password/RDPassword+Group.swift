//
//  RDPassword+Group.swift
//  TamioModule
//
//  The stored list of saved passwords, with the insert/delete/lookup every
//  store group shares.
//

import Foundation

public struct RDPasswordGroup: Codable, Identifiable, Equatable, RDGroup {
    public typealias AssociatedType = RDPassword

    public var id = UUID()

    public private(set) var passwords: [AssociatedType] = []

    public var items: [RDPassword] {
        get { passwords }
        set { passwords = newValue }
    }

    public static func accepts(_ item: RDPassword) -> Bool {
        !item.name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.passwords == rhs.passwords
    }
}
