//
//  DockerModels.swift
//  Tamio (macOS)
//
//  The plain values the Docker page reads from `docker ps`, `docker images`,
//  `docker inspect` and `docker stats`.
//

import Foundation

struct DockerContainer: Identifiable, Equatable {
    let id: String
    let name: String
    let image: String
    let command: String
    let state: String
    let status: String
    let ports: String
    let createdAt: String
    let labels: [String: String]

    var running: Bool { state.caseInsensitiveCompare("running") == .orderedSame }
    var composeProject: String? { labels["com.docker.compose.project"].flatMap { $0.isEmpty ? nil : $0 } }
    var composeService: String? { labels["com.docker.compose.service"].flatMap { $0.isEmpty ? nil : $0 } }
    var health: String? { labels["com.docker.compose.healthcheck"] }

    init(json: [String: Any]) {
        id = Self.string(json["ID"])
        let rawName = Self.string(json["Names"])
        name = rawName.hasPrefix("/") ? String(rawName.dropFirst()) : rawName
        image = Self.string(json["Image"])
        command = Self.string(json["Command"])
        state = Self.string(json["State"])
        status = Self.string(json["Status"])
        ports = Self.string(json["Ports"])
        createdAt = Self.string(json["CreatedAt"])
        labels = Self.labels(Self.string(json["Labels"]))
    }

    private static func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value { return "\(value)" }
        return ""
    }

    private static func labels(_ value: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in value.split(separator: ",") {
            guard let equals = pair.firstIndex(of: "=") else { continue }
            let key = String(pair[..<equals])
            let value = String(pair[pair.index(after: equals)...])
            if !key.isEmpty { result[key] = value }
        }
        return result
    }
}

struct DockerImage: Identifiable, Equatable {
    /// The Docker image ID; several repository/tag pairs can share it.
    let imageID: String
    let repository: String
    let tag: String
    let size: String
    let createdAt: String

    /// One row is a repository/tag pair, not an image: the same image can be
    /// tagged several ways, and using its ID for `ForEach` made SwiftUI reuse
    /// the wrong rows and lose the selected tag.
    var id: String { "\(imageID)|\(repository)|\(tag)" }

    var reference: String {
        if repository == "<none>" { return tag == "<none>" ? imageID : tag }
        return tag == "<none>" ? repository : "\(repository):\(tag)"
    }

    init(json: [String: Any]) {
        imageID = (json["ID"] as? String) ?? ""
        repository = (json["Repository"] as? String) ?? ""
        tag = (json["Tag"] as? String) ?? ""
        size = (json["Size"] as? String) ?? ""
        createdAt = (json["CreatedAt"] as? String) ?? (json["CreatedSince"] as? String) ?? ""
    }
}

struct DockerStats: Equatable {
    var cpu: String
    var memory: String
    var network: String
    var blockIO: String
    var pids: String

    init(json: [String: Any]) {
        cpu = (json["CPUPerc"] as? String) ?? ""
        memory = (json["MemUsage"] as? String) ?? ""
        network = (json["NetIO"] as? String) ?? ""
        blockIO = (json["BlockIO"] as? String) ?? ""
        pids = (json["PIDs"] as? String) ?? ""
    }
}

struct DockerInspect {
    let raw: [String: Any]
    let text: String

    init?(output: String) {
        guard let data = output.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = array.first
        else { return nil }
        raw = first
        if let pretty = try? JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .sortedKeys]) {
            text = String(decoding: pretty, as: UTF8.self)
        } else {
            text = output
        }
    }

    var environment: [String] {
        guard let config = raw["Config"] as? [String: Any],
              let env = config["Env"] as? [String]
        else { return [] }
        return env
    }

    var entrypoint: [String] {
        ((raw["Config"] as? [String: Any])?["Entrypoint"] as? [String]) ?? []
    }

    var command: [String] {
        ((raw["Config"] as? [String: Any])?["Cmd"] as? [String]) ?? []
    }

    var mounts: [(source: String, destination: String, mode: String)] {
        guard let mounts = raw["Mounts"] as? [[String: Any]] else { return [] }
        return mounts.map {
            (
                source: ($0["Source"] as? String) ?? "",
                destination: ($0["Destination"] as? String) ?? "",
                mode: ($0["Mode"] as? String) ?? (($0["RW"] as? Bool) == true ? "rw" : "ro")
            )
        }
    }

    var networks: [String] {
        guard let settings = raw["NetworkSettings"] as? [String: Any],
              let networks = settings["Networks"] as? [String: Any]
        else { return [] }
        return networks.keys.sorted()
    }

    var restartPolicy: String {
        guard let host = raw["HostConfig"] as? [String: Any],
              let policy = host["RestartPolicy"] as? [String: Any]
        else { return "" }
        return (policy["Name"] as? String) ?? ""
    }

    var health: String? {
        guard let state = raw["State"] as? [String: Any],
              let health = state["Health"] as? [String: Any]
        else { return nil }
        return health["Status"] as? String
    }
}

struct DockerContainerGroup: Identifiable {
    let project: String
    let containers: [DockerContainer]
    var id: String { project }
}

extension Array where Element == DockerContainer {
    /// Compose projects first, then containers with no project, which have no
    /// group heading of their own.
    func dockerGroups() -> ([DockerContainerGroup], [DockerContainer]) {
        let grouped = Dictionary(grouping: filter { $0.composeProject != nil }) { $0.composeProject! }
        let groups = grouped.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { project in
            DockerContainerGroup(
                project: project,
                containers: grouped[project, default: []].sorted(by: DockerContainer.order)
            )
        }
        let standalone = filter { $0.composeProject == nil }.sorted(by: DockerContainer.order)
        return (groups, standalone)
    }
}

extension DockerContainer {
    static func order(_ lhs: DockerContainer, _ rhs: DockerContainer) -> Bool {
        if lhs.running != rhs.running { return lhs.running }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}

struct DockerImageInspect {
    let raw: [String: Any]
    let text: String

    init?(output: String) {
        guard let data = output.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = array.first
        else { return nil }
        raw = first
        if let pretty = try? JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .sortedKeys]) {
            text = String(decoding: pretty, as: UTF8.self)
        } else {
            text = output
        }
    }

    var architecture: String { (raw["Architecture"] as? String) ?? "" }
    var os: String { (raw["Os"] as? String) ?? "" }
    var author: String { (raw["Author"] as? String) ?? "" }
    var created: String { (raw["Created"] as? String) ?? "" }
    var size: Int64 { (raw["Size"] as? NSNumber)?.int64Value ?? 0 }
    var digests: [String] { (raw["RepoDigests"] as? [String]) ?? [] }
    var layers: [String] { ((raw["RootFS"] as? [String: Any])?["Layers"] as? [String]) ?? [] }

    var environment: [String] {
        ((raw["Config"] as? [String: Any])?["Env"] as? [String]) ?? []
    }
    var entrypoint: [String] {
        ((raw["Config"] as? [String: Any])?["Entrypoint"] as? [String]) ?? []
    }
    var command: [String] {
        ((raw["Config"] as? [String: Any])?["Cmd"] as? [String]) ?? []
    }
    var labels: [String: String] {
        ((raw["Config"] as? [String: Any])?["Labels"] as? [String: String]) ?? [:]
    }
}

struct DockerImportStage: Identifiable {
    let id = UUID()
    let remotePath: String
    let tags: [String]
    let existingTags: [String]
    let removeAfter: Bool
}

enum DockerImportError: LocalizedError {
    case upload(String)
    case backup(String, String)
    case load(String, keptAt: String?)

    var errorDescription: String? {
        switch self {
        case let .upload(message):
            return message
        case let .backup(tag, message):
            return String(localized: "The old image for \(tag) could not be backed up. \(message)")
        case let .load(message, keptAt):
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = detail.isEmpty
                ? String(localized: "Docker couldn't load this image.")
                : String(localized: "Docker couldn't load this image. \(detail)")
            guard let keptAt else { return base }
            return base + "\n" + String(localized: "The archive is still on the server at \(keptAt). Delete it when you are done checking it.")
        }
    }
}
