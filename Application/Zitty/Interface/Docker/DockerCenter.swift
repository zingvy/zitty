//
//  DockerCenter.swift
//  Tamio (macOS)
//
//  The Docker pages currently open, one per server.
//

import Foundation
import SwiftUI
import TamioModule

@MainActor
final class DockerCenter: ObservableObject {
    static let shared = DockerCenter()

    @Published private(set) var sessions: [DockerSession] = []
    private var opening: Set<RDMachine.ID> = []

    private init() {}

    func session(for machine: RDMachine.ID) -> DockerSession? {
        sessions.first { $0.machine.id == machine }
    }

    func close(for machine: RDMachine.ID) {
        guard let index = sessions.firstIndex(where: { $0.machine.id == machine }) else { return }
        let session = sessions.remove(at: index)
        session.shutdown()
    }

    func closeAll() {
        let open = sessions
        sessions = []
        for session in open { session.shutdown() }
    }

    /// Connects and checks Docker access before a page is created.
    func open(machineID: RDMachine.ID) async throws -> DockerSession {
        if let existing = session(for: machineID) { return existing }
        guard !opening.contains(machineID) else {
            throw DockerError.alreadyOpening
        }
        let machine = TamioStore.shared.machineGroup[machineID]
        guard machine.isNotPlaceholder() else { throw DockerError.malformedMachine }
        opening.insert(machineID)
        defer { opening.remove(machineID) }

        let session = DockerSession(machine: machine)
        if let problem = await session.prepare() {
            session.shutdown()
            throw DockerError.unavailable(problem)
        }
        sessions.append(session)
        TamioStore.shared.storeRecentIfNeeded(from: machineID)
        return session
    }
}

enum DockerError: LocalizedError {
    case malformedMachine
    case alreadyOpening
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .malformedMachine:
            return String(localized: "This server's details could not be read.")
        case .alreadyOpening:
            return String(localized: "Docker is already being opened for this server.")
        case let .unavailable(message):
            return message
        }
    }
}
