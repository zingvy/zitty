//
//  DockerSession.swift
//  Tamio (macOS)
//
//  Reads one server's Docker state. It borrows a MonitorSession's SSH
//  connection for commands, so Docker does not need a second SSH transport.
//

import Foundation
import MachineStatusView
import NSRemoteShell
import SwiftUI
import TamioModule

@MainActor
final class DockerSession: ObservableObject, Identifiable {
    let machine: RDMachine
    nonisolated let id = UUID()

    @Published private(set) var containers: [DockerContainer] = []
    @Published private(set) var images: [DockerImage] = []
    @Published private(set) var loading = true
    @Published private(set) var problem: String?
    @Published var selectedContainerID: String?
    @Published private(set) var inspect: DockerInspect?
    @Published private(set) var logs = ""
    @Published private(set) var logsLoading = false
    @Published private(set) var stats: DockerStats?
    @Published private(set) var selectedImageID: String?
    @Published private(set) var imageInspect: DockerImageInspect?
    @Published private(set) var importing = false

    private let monitor: MonitorSession
    private var refreshTask: Task<Void, Never>?
    private var imageTask: Task<Void, Never>?
    private var inspectTask: Task<Void, Never>?
    private var imageInspectTask: Task<Void, Never>?
    private var closed = false

    init(machine: RDMachine) {
        self.machine = machine
        monitor = MonitorSession(
            machine: machine,
            identity: TamioStore.shared.associatedIdentity(for: machine),
            recordsConnection: false,
            detailed: false
        )
    }

    var selectedContainer: DockerContainer? {
        guard let id = selectedContainerID else { return nil }
        return containers.first { $0.id == id }
    }

    var selectedImage: DockerImage? {
        guard let id = selectedImageID else { return nil }
        return images.first { $0.id == id }
    }

    /// Connects and checks that the user can reach Docker. Returns an error
    /// message instead of opening the page when it cannot.
    func prepare() async -> String? {
        let connected = await waitForConnection()
        guard connected else {
            return String(localized: "Zitty couldn't connect to this server.")
        }
        let check = """
        if ! command -v docker >/dev/null 2>&1; then echo ZITTY_NODOCKER; \
        elif docker info >/dev/null 2>&1; then echo ZITTY_OK; \
        else echo ZITTY_DOCKER_DENIED; docker info 2>&1 | head -3; fi
        """
        guard let output = await run(check, timeout: 20) else {
            return String(localized: "Zitty couldn't reach Docker on this server.")
        }
        if output.contains("ZITTY_NODOCKER") {
            return String(localized: "Docker isn't installed on this server.")
        }
        if output.contains("ZITTY_DOCKER_DENIED") {
            let user = machine.loginUsername(with: TamioStore.shared.associatedIdentity(for: machine))
            return String(localized: "\(user) can't reach the Docker socket. Add the user to the docker group.")
        }
        guard output.contains("ZITTY_OK") else {
            return String(localized: "Zitty couldn't reach Docker on this server.")
        }
        loading = false
        await refreshContainers()
        await refreshImages()
        startRefresh()
        return nil
    }

    func shutdown() {
        guard !closed else { return }
        closed = true
        refreshTask?.cancel()
        imageTask?.cancel()
        inspectTask?.cancel()
        imageInspectTask?.cancel()
        monitor.shutdown()
    }

    func select(_ container: DockerContainer) {
        guard selectedContainerID != container.id else { return }
        selectedContainerID = container.id
        selectedImageID = nil
        imageInspect = nil
        inspect = nil
        logs = ""
        logsLoading = true
        stats = nil
        loadInspect()
        // Fetch immediately; the logs tab then has something to show instead of
        // waiting for its first timer tick.
        Task { [weak self] in
            await self?.refreshLogs()
            await self?.refreshStats()
        }
    }

    func select(image: DockerImage) {
        guard selectedImageID != image.id else { return }
        selectedImageID = image.id
        selectedContainerID = nil
        inspect = nil
        imageInspect = nil
        logs = ""
        stats = nil
        loadImageInspect()
    }

    func refresh() async {
        await refreshContainers()
        await refreshImages()
        if let container = selectedContainer { loadInspect(container) }
    }

    func refreshLogs() async {
        guard let container = selectedContainer else { return }
        guard let output = await run("docker logs --tail 200 --timestamps \(Self.quote(container.name)) 2>&1", timeout: 20) else {
            logsLoading = false
            return
        }
        logs = output
        logsLoading = false
    }

    func refreshStats() async {
        guard let container = selectedContainer else { return }
        let format = "docker stats --no-stream --format '{{json .}}' \(Self.quote(container.name)) 2>/dev/null"
        guard let output = await run(format, timeout: 20),
              let line = output.split(separator: "\n").last,
              let data = String(line).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        stats = DockerStats(json: json)
    }

    func stop(_ container: DockerContainer) async {
        _ = await run("docker stop \(Self.quote(container.name)) 2>&1", timeout: 60)
        await refresh()
    }

    func restart(_ container: DockerContainer) async {
        _ = await run("docker restart \(Self.quote(container.name)) 2>&1", timeout: 60)
        await refresh()
    }

    func start(_ container: DockerContainer) async {
        _ = await run("docker start \(Self.quote(container.name)) 2>&1", timeout: 60)
        await refresh()
    }

    func stageLocalImage(_ url: URL) async throws -> DockerImportStage {
        importing = true
        defer { importing = false }
        guard let byteCount = Self.byteCount(of: url), byteCount > 0 else {
            throw DockerImportError.upload(String(localized: "The image archive is empty or cannot be read."))
        }
        guard let staging = await stagingDirectory(for: byteCount) else {
            throw DockerImportError.upload(String(localized: "No writable temporary directory on the server."))
        }
        if let free = staging.freeBytes, free < byteCount + Self.stagingHeadroom {
            throw DockerImportError.upload(String(localized: "The server does not have enough free space in \(staging.path) for this image."))
        }
        let remotePath = "\(staging.path)/zitty-image-\(UUID().uuidString).tar"
        if let error = await upload(url, to: remotePath) {
            _ = await run("rm -f \(Self.quote(remotePath))", timeout: 10)
            throw DockerImportError.upload(error)
        }
        // SFTP acknowledges each write, but read the size back anyway: it is
        // the only proof the bytes on disk are the bytes in the archive, and
        // it catches a server that took the file and then lost the tail.
        let uploaded = await remoteByteCount(remotePath) ?? 0
        guard uploaded == byteCount else {
            var message = String(localized: "The image did not upload completely: \(Self.readableBytes(uploaded)) of \(Self.readableBytes(byteCount)) arrived. Check the server's free space and try again.")
            message += "\n" + String(localized: "The unfinished upload is still on the server at \(remotePath). Delete it when you are done checking it.")
            throw DockerImportError.upload(message)
        }
        do {
            return try await stageRemoteImage(path: remotePath, removeAfter: true)
        } catch {
            _ = await run("rm -f \(Self.quote(remotePath))", timeout: 10)
            throw error
        }
    }

    func stageRemoteImage(path: String) async throws -> DockerImportStage {
        importing = true
        defer { importing = false }
        return try await stageRemoteImage(path: path, removeAfter: false)
    }

    /// Tags already present on the server, so the page can ask about keeping
    /// the old images before `docker load` replaces their tags.
    func finishImport(_ stage: DockerImportStage) async throws {
        importing = true
        defer { importing = false }
        // A load that fails keeps the archive so it can be looked at on the
        // server; the alert names the path.
        var keepArchive = false
        defer {
            if stage.removeAfter, !keepArchive {
                Task { _ = await self.run("rm -f \(Self.quote(stage.remotePath))", timeout: 10) }
            }
        }

        for tag in stage.existingTags {
            guard let oldID = await run("docker image inspect \(Self.quote(tag)) --format '{{.Id}}' 2>/dev/null", timeout: 15)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !oldID.isEmpty
            else { continue }
            let backup = Self.backupReference(for: tag)
            let output = await run("docker tag \(Self.quote(oldID)) \(Self.quote(backup)) 2>&1; printf '\nZITTY_EXIT:%s' \"$?\"", timeout: 20) ?? ""
            let status = Self.exitStatus(of: output)
            guard status.code == 0 else {
                throw DockerImportError.backup(tag, status.body)
            }
        }

        let command = "docker load -i \(Self.quote(stage.remotePath)) 2>&1; printf '\nZITTY_EXIT:%s' \"$?\""
        let loadOutput = await run(command, timeout: 180) ?? ""
        let status = Self.exitStatus(of: loadOutput)
        guard status.code == 0 else {
            keepArchive = stage.removeAfter
            throw DockerImportError.load(status.body, keptAt: keepArchive ? stage.remotePath : nil)
        }
        await refreshImages()
    }

    func discardImport(_ stage: DockerImportStage) async {
        guard stage.removeAfter else { return }
        _ = await run("rm -f \(Self.quote(stage.remotePath))", timeout: 10)
    }

    func remove(_ container: DockerContainer) async {
        guard !container.running else { return }
        _ = await run("docker rm \(Self.quote(container.name)) 2>&1", timeout: 60)
        if selectedContainerID == container.id {
            selectedContainerID = nil
            inspect = nil
            logs = ""
            stats = nil
        }
        await refresh()
    }

    // MARK: - Reading

    private func startRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                await self.refreshContainers()
            }
        }
        imageTask?.cancel()
        imageTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled else { return }
                await self.refreshImages()
            }
        }
    }

    private func refreshContainers() async {
        guard let output = await run("docker ps -a --format '{{json .}}' 2>&1", timeout: 20) else { return }
        if output.contains("permission denied") || output.contains("Got permission denied") {
            problem = String(localized: "The Docker socket is not accessible to this user.")
            return
        }
        var parsed: [DockerContainer] = []
        for line in output.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            parsed.append(DockerContainer(json: json))
        }
        containers = parsed
        problem = nil
        if let selectedContainerID, !parsed.contains(where: { $0.id == selectedContainerID }) {
            self.selectedContainerID = nil
            inspect = nil
            logs = ""
            stats = nil
        }
        if selectedContainerID == nil, selectedImageID == nil,
           let first = parsed.first(where: \.running) ?? parsed.first
        {
            select(first)
        }
    }

    private func refreshImages() async {
        guard let output = await run("docker images --format '{{json .}}' 2>&1", timeout: 20) else { return }
        var parsed: [DockerImage] = []
        for line in output.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            parsed.append(DockerImage(json: json))
        }
        images = parsed.sorted { $0.reference.localizedStandardCompare($1.reference) == .orderedAscending }
        if let selectedImageID, !images.contains(where: { $0.id == selectedImageID }) {
            self.selectedImageID = nil
            imageInspect = nil
        }
    }

    private func loadImageInspect() {
        guard let image = selectedImage else { return }
        imageInspectTask?.cancel()
        imageInspectTask = Task { [weak self] in
            guard let self else { return }
            guard let output = await self.run("docker image inspect \(Self.quote(image.imageID)) 2>&1", timeout: 20) else { return }
            guard !Task.isCancelled else { return }
            self.imageInspect = DockerImageInspect(output: output)
        }
    }

    private func loadInspect(_ container: DockerContainer? = nil) {
        guard let container = container ?? selectedContainer else { return }
        inspectTask?.cancel()
        inspectTask = Task { [weak self] in
            guard let self else { return }
            guard let output = await self.run("docker inspect \(Self.quote(container.name)) 2>&1", timeout: 20) else { return }
            guard !Task.isCancelled else { return }
            self.inspect = DockerInspect(output: output)
        }
    }

    private func stageRemoteImage(path: String, removeAfter: Bool) async throws -> DockerImportStage {
        let tags = await readImageTags(at: path)
        var existing: [String] = []
        for tag in tags {
            guard let output = await run("docker image inspect \(Self.quote(tag)) --format '{{.Id}}' 2>/dev/null", timeout: 15)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !output.isEmpty
            else { continue }
            existing.append(tag)
        }
        return DockerImportStage(remotePath: path, tags: tags, existingTags: existing, removeAfter: removeAfter)
    }

    private func readImageTags(at path: String) async -> [String] {
        var output = await run("tar -xOf \(Self.quote(path)) manifest.json 2>/dev/null", timeout: 30)
        if output?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            output = await run("gzip -dc \(Self.quote(path)) 2>/dev/null | tar -xOf - manifest.json 2>/dev/null", timeout: 30)
        }
        guard let output,
              let data = output.data(using: .utf8),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return manifest
            .compactMap { $0["RepoTags"] as? [String] }
            .flatMap { $0 }
            .filter { !$0.isEmpty && $0 != "<none>:<none>" }
    }

    /// Where a local archive is staged before `docker load` reads it. `/tmp`
    /// is a tmpfs on many servers and can be too small for an image even when
    /// it has more free space than the root filesystem, so the first directory
    /// with room for the archive wins, `/var/tmp` first. A missing free-space
    /// reading is left for the upload's own size check to catch.
    private func stagingDirectory(for byteCount: Int64) async -> (path: String, freeBytes: Int64?)? {
        let command = """
        for dir in /var/tmp /tmp; do
            [ -d "$dir" ] && [ -w "$dir" ] || continue
            free=$(df -Pk "$dir" 2>/dev/null | awk 'NR == 2 { print $4 }')
            echo "$dir $free"
        done
        """
        guard let output = await run(command, timeout: 15), !output.isEmpty else { return nil }
        var candidates: [(path: String, freeBytes: Int64?)] = []
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ")
            guard let path = fields.first else { continue }
            let freeBytes = fields.count > 1 ? Int64(fields[1]).map { $0 * 1024 } : nil
            candidates.append((String(path), freeBytes))
        }
        let required = byteCount + Self.stagingHeadroom
        if let fitting = candidates.first(where: { ($0.freeBytes ?? 0) >= required }) {
            return fitting
        }
        return candidates.max { ($0.freeBytes ?? -1) < ($1.freeBytes ?? -1) }
    }

    private func remoteByteCount(_ path: String) async -> Int64? {
        guard let output = await run("wc -c < \(Self.quote(path)) 2>/dev/null", timeout: 20) else { return nil }
        return Int64(output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func byteCount(of url: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return (attributes[.size] as? NSNumber)?.int64Value
    }

    /// Sizes in the alert read like `ls -lh` on the server, which counts in
    /// 1024-byte units, so the two can be compared without arithmetic.
    private static func readableBytes(_ byteCount: Int64) -> String {
        let units = ["B", "KiB", "MiB", "GiB", "TiB"]
        var value = Double(byteCount)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        guard unit > 0 else { return "\(byteCount) B" }
        return String(format: "%.1f %@", value, units[unit])
    }

    /// The wrapped command ends by printing `ZITTY_EXIT:<code>`; everything
    /// before it is the command's own output.
    private static func exitStatus(of output: String) -> (code: Int?, body: String) {
        guard let range = output.range(of: "ZITTY_EXIT:", options: .backwards) else {
            return (nil, output)
        }
        let code = Int(output[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines))
        var body = String(output[..<range.lowerBound])
        while body.hasSuffix("\n") || body.hasSuffix("\r") {
            body.removeLast()
        }
        return (code, body)
    }

    private func upload(_ url: URL, to remotePath: String) async -> String? {
        let machine = self.machine
        let shell = NSRemoteShell.configured(for: machine, timeout: TamioStore.shared.timeoutNumber)
        let identity = TamioStore.shared.associatedIdentity(for: machine)
        nonisolated(unsafe) let connection = shell
        return await withCheckedContinuation { continuation in
            Self.uploadQueue.async {
                let outcome = connection.connectAndAuthenticate(
                    identity: identity,
                    autoIdentities: TamioStore.shared.workerIdentitiesForAutoAuth,
                    for: machine
                )
                guard outcome == .success else {
                    let message = connection.getLastError() ?? String(localized: "Could not sign in to the server.")
                    connection.destroyPermanently()
                    continuation.resume(returning: message)
                    return
                }
                connection.requestConnectFileTransferAndWait()
                guard connection.isConnectedFileTransfer else {
                    let message = connection.getLastFileTransferError() ?? String(localized: "This server does not offer SFTP.")
                    connection.destroyPermanently()
                    continuation.resume(returning: message)
                    return
                }
                let directory = (remotePath as NSString).deletingLastPathComponent
                let name = (remotePath as NSString).lastPathComponent
                let done = connection.requestUploadUsingSFTP(
                    forFileAndWait: url.path,
                    toDirectory: directory,
                    named: name,
                    onProgress: { _, _, _ in },
                    withContinuationHandler: { true }
                )
                let error = done ? nil : (connection.getLastFileTransferError() ?? String(localized: "The image could not be uploaded."))
                connection.requestDisconnectAndWait()
                connection.destroyPermanently()
                continuation.resume(returning: error)
            }
        }
    }

    static func backupReference(for tag: String) -> String {
        let stamp = Self.backupDateFormatter.string(from: Date())
        if let colon = tag.lastIndex(of: ":") {
            let repo = String(tag[..<colon])
            let name = String(tag[tag.index(after: colon)...])
            return "\(repo):\(name)-backup-\(stamp)"
        }
        return "\(tag):latest-backup-\(stamp)"
    }

    nonisolated private static let uploadQueue = DispatchQueue(label: "sb.moe.zitty.docker.upload", attributes: .concurrent)
    /// A margin over the archive so the upload does not fill the filesystem
    /// to its last byte and leave `docker load` with nowhere to work.
    private static let stagingHeadroom: Int64 = 64 * 1024 * 1024
    nonisolated private static let backupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private func waitForConnection() async -> Bool {
        for _ in 0 ..< 150 {
            switch monitor.phase {
            case .connected: return true
            case let .failed(message):
                problem = message
                return false
            case .closed:
                return false
            case .connecting:
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        problem = String(localized: "Timed out connecting to this server.")
        return false
    }

    private func run(_ command: String, timeout: Double = 20) async -> String? {
        guard !closed else { return nil }
        return await monitor.run(command, timeout: timeout)
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
