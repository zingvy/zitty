//
//  DockerPage.swift
//  Tamio (macOS)
//
//  A server's Docker containers and images: Settings' two-column shape, with
//  the container detail on the right.
//

import MachineStatusView
import SwiftUI
import TamioDesign
import TamioModule
import TamioTerminal

struct DockerPage: View {
    @ObservedObject var session: DockerSession
    @State private var tab: DockerTab = .overview
    @State private var showRemotePicker = false

    var body: some View {
        HStack(spacing: 0) {
            DockerSidebar(
                session: session,
                onImportLocal: chooseLocalImage,
                onImportRemote: { showRemotePicker = true }
            )
            .frame(width: 344)
            Divider()
            DockerDetail(session: session, tab: $tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.rxSurface.opacity(0.35))
        .pageChrome()
        .overlay {
            if session.importing {
                ProgressHUD("Importing image…")
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: session.importing)
        .sheet(isPresented: $showRemotePicker) {
            RemoteImageFilePicker(machine: session.machine) { path in
                showRemotePicker = false
                Task { await stageRemoteImage(path) }
            }
        }
        .onChange(of: session.selectedContainerID) { _ in
            if session.selectedContainer.map({ !$0.running }) == true, tab == .terminal {
                tab = .overview
            }
        }
    }

    private func chooseLocalImage() {
        Mac.openPanel(
            message: String(localized: "Choose a Docker image archive to import."),
            prompt: String(localized: "Import"),
            directory: nil,
            canChooseFiles: true,
            canChooseDirectories: false,
            allowsMultipleSelection: false,
            canCreateDirectories: false,
            showsHiddenFiles: false
        ) { urls in
            guard let url = urls.first else { return }
            guard Self.isImageArchive(url.lastPathComponent) else {
                Dialogs.presentError(with: String(localized: "Choose a .tar, .tar.gz or .tgz image archive."))
                return
            }
            Task { await stageLocalImage(url) }
        }
    }

    private func stageLocalImage(_ url: URL) async {
        do {
            let stage = try await session.stageLocalImage(url)
            await requestImport(stage)
        } catch {
            Dialogs.presentError(with: error.localizedDescription)
        }
    }

    private func stageRemoteImage(_ path: String) async {
        do {
            let stage = try await session.stageRemoteImage(path: path)
            await requestImport(stage)
        } catch {
            Dialogs.presentError(with: error.localizedDescription)
        }
    }

    private func requestImport(_ stage: DockerImportStage) async {
        guard !stage.existingTags.isEmpty else {
            await commitImport(stage)
            return
        }
        let tags = stage.existingTags.joined(separator: ", ")
        Dialogs.requiresConfirmation(
            message: String(localized: "An image with the same tag already exists."),
            informative: String(localized: "\(tags)\n\nThe old image will be kept with a -backup-<timestamp> tag before importing."),
            confirmTitle: String(localized: "Back Up & Import"),
            destructive: false
        ) { confirmed in
            Task {
                if confirmed {
                    await commitImport(stage)
                } else {
                    await session.discardImport(stage)
                }
            }
        }
    }

    private func commitImport(_ stage: DockerImportStage) async {
        do {
            try await session.finishImport(stage)
        } catch {
            Dialogs.presentError(with: error.localizedDescription)
        }
    }

    private static func isImageArchive(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".tar") || lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz")
    }
}

private enum DockerTab: String, CaseIterable, Identifiable {
    case overview, logs, stats, inspect, terminal
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"
        case .logs: "Logs"
        case .stats: "Stats"
        case .inspect: "Inspect"
        case .terminal: "Terminal"
        }
    }
}

// MARK: - Left column

private struct DockerSidebar: View {
    @ObservedObject var session: DockerSession
    let onImportLocal: () -> Void
    let onImportRemote: () -> Void
    @State private var refreshHovered = false

    private var groups: ([DockerContainerGroup], [DockerContainer]) {
        session.containers.dockerGroups()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: RX.Space.s2) {
                Image(systemName: "shippingbox")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.rxAccent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Docker")
                        .font(.system(size: 16, weight: .semibold))
                    Text(verbatim: session.machine.name)
                        .font(.system(size: 13))
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: RX.Space.s2)
                Button {
                    Task { await session.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .foregroundStyle(refreshHovered ? Color.rxAccent : Color.rxInkSecondary)
                .onHover { refreshHovered = $0 }
                .help("Refresh")
            }
            .padding(.horizontal, RX.Space.s4)
            .padding(.top, RX.Space.s4)
            .padding(.bottom, RX.Space.s3)

            if session.loading {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let problem = session.problem {
                EmptyStateView("Docker unavailable", systemImage: "shippingbox", message: problem)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        DockerSectionHeader("Containers")
                        if session.containers.isEmpty {
                            Text("No containers")
                                .font(.system(size: 13))
                                .foregroundStyle(.rxInkTertiary)
                                .padding(.horizontal, RX.Space.s4)
                                .padding(.vertical, RX.Space.s2)
                        } else {
                            ForEach(groups.0) { group in
                                Text(group.project.uppercased())
                                    .font(.system(size: 13, weight: .medium))
                                    .tracking(0.4)
                                    .foregroundStyle(.rxInkSecondary)
                                    .padding(.horizontal, RX.Space.s4)
                                    .padding(.top, RX.Space.s2)
                                    .padding(.bottom, 3)
                                ForEach(group.containers) { container in
                                    DockerContainerRow(session: session, container: container)
                                }
                            }
                            // Containers without Compose have no group heading:
                            // they sit at the same level as a Compose project.
                            ForEach(groups.1) { container in
                                DockerContainerRow(session: session, container: container)
                            }
                        }

                        DockerImagesHeader(onImportLocal: onImportLocal, onImportRemote: onImportRemote)
                            .padding(.top, RX.Space.s4)
                        if session.images.isEmpty {
                            Text("No images")
                                .font(.system(size: 13))
                                .foregroundStyle(.rxInkTertiary)
                                .padding(.horizontal, RX.Space.s4)
                                .padding(.vertical, RX.Space.s2)
                        } else {
                            ForEach(session.images) { image in
                                DockerImageRow(session: session, image: image)
                            }
                        }
                    }
                    .padding(.bottom, RX.Space.s4)
                }
            }
        }
    }
}

private struct DockerImagesHeader: View {
    let onImportLocal: () -> Void
    let onImportRemote: () -> Void
    @State private var showMenu = false
    @State private var hovering = false
    @State private var closeWorkItem: DispatchWorkItem?

    var body: some View {
        HStack(spacing: RX.Space.s2) {
            Text("Images")
                .textCase(.uppercase)
                .font(.system(size: 13, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.rxInkTertiary)
            Spacer()
            Button {
                showMenu.toggle()
            } label: {
                Image(rx: "square.and.arrow.down")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .foregroundStyle(showMenu ? Color.rxAccent : Color.rxInkSecondary)
            .help("Import Image")
            .accessibilityLabel(Text("Import Image"))
            .onHover { inside in
                if inside {
                    closeWorkItem?.cancel()
                    hovering = true
                    showMenu = true
                } else {
                    hovering = false
                    scheduleClose()
                }
            }
        }
        .padding(.horizontal, RX.Space.s4)
        .padding(.top, RX.Space.s2)
        .padding(.bottom, 3)
        .overlay(alignment: .topTrailing) {
            if showMenu {
                VStack(alignment: .leading, spacing: 0) {
                    DockerImportMenuButton("From This Mac") {
                        closeWorkItem?.cancel()
                        showMenu = false
                        onImportLocal()
                    }
                    Divider()
                    DockerImportMenuButton("From Server") {
                        closeWorkItem?.cancel()
                        showMenu = false
                        onImportRemote()
                    }
                }
                .padding(4)
                .frame(width: 190)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.rxSurface)
                        .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
                }
                .offset(y: 31)
                .onHover { inside in
                    if inside {
                        closeWorkItem?.cancel()
                        hovering = true
                        showMenu = true
                    } else {
                        hovering = false
                        scheduleClose()
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .topTrailing)))
            }
        }
        .zIndex(showMenu ? 10 : 0)
        .animation(.easeOut(duration: 0.12), value: showMenu)
    }

    /// Lets the pointer cross the gap between the import button and the menu
    /// before closing, while still closing once it leaves both.
    private func scheduleClose() {
        closeWorkItem?.cancel()
        let item = DispatchWorkItem {
            if !hovering { showMenu = false }
        }
        closeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
    }
}

private struct DockerImportMenuButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @State private var hovered = false

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(hovered ? Color.rxInk : Color.rxInkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovered ? Color.rxAccent.opacity(0.12) : .clear)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovered = $0 }
    }
}

private struct DockerSectionHeader: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .textCase(.uppercase)
            .font(.system(size: 13, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(.rxInkTertiary)
            .padding(.horizontal, RX.Space.s4)
            .padding(.top, RX.Space.s2)
            .padding(.bottom, 3)
    }
}

private struct DockerContainerRow: View {
    @ObservedObject var session: DockerSession
    let container: DockerContainer
    @State private var hovered = false

    private var selected: Bool { session.selectedContainerID == container.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: RX.Space.s2) {
                Circle()
                    .fill(container.running ? Color.rxSuccess : Color.rxInkTertiary)
                    .frame(width: 7, height: 7)
                Text(verbatim: container.name)
                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.rxAccent : (container.running ? Color.rxInk : Color.rxInkSecondary))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if hovered {
                    actions
                }
            }
            HStack(spacing: RX.Space.s2) {
                Text(verbatim: container.image)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(verbatim: container.status)
                    .lineLimit(1)
            }
            .font(.system(size: 13))
            .foregroundStyle(.rxInkSecondary)
            .padding(.leading, 15)
        }
        .padding(.horizontal, RX.Space.s3)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color.rxAccent.opacity(0.12) : (hovered ? Color.primary.opacity(0.04) : .clear))
        }
        .opacity(container.running ? 1 : 0.55)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { session.select(container) }
        .padding(.horizontal, RX.Space.s2)
    }

    @ViewBuilder private var actions: some View {
        if container.running {
            iconButton("stop.fill", help: "Stop") {
                Task { await session.stop(container) }
            }
            iconButton("arrow.clockwise", help: "Restart") {
                Task { await session.restart(container) }
            }
        } else {
            iconButton("play.fill", help: "Start") {
                Task { await session.start(container) }
            }
            iconButton("trash", help: "Delete") {
                Dialogs.requiresConfirmation(
                    message: String(localized: "Remove \(container.name)?"),
                    confirmTitle: String(localized: "Remove"),
                    destructive: true
                ) { confirmed in
                    guard confirmed else { return }
                    Task { await session.remove(container) }
                }
            }
        }
    }

    private func iconButton(_ systemName: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.rxInkSecondary)
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

private struct DockerImageRow: View {
    @ObservedObject var session: DockerSession
    let image: DockerImage
    @State private var hovered = false

    private var selected: Bool { session.selectedImageID == image.id }

    var body: some View {
        HStack(spacing: RX.Space.s2) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 14))
                .foregroundStyle(selected ? Color.rxAccent : Color.rxInkSecondary)
                .frame(width: 17)
            Text(verbatim: image.reference)
                .font(.system(size: 14, design: .monospaced))
                .foregroundStyle(selected ? Color.rxAccent : Color.rxInkSecondary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: RX.Space.s2)
            Text(verbatim: image.size)
                .font(.system(size: 13))
                .foregroundStyle(.rxInkTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, RX.Space.s3)
        .padding(.vertical, 7)
        .padding(.horizontal, RX.Space.s2)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color.rxAccent.opacity(0.12) : (hovered ? Color.primary.opacity(0.04) : .clear))
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { session.select(image: image) }
    }
}

// MARK: - Right column

private struct DockerDetail: View {
    @ObservedObject var session: DockerSession
    @Binding var tab: DockerTab

    var body: some View {
        if let container = session.selectedContainer {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: RX.Space.s2) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: container.name)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.rxInk)
                        Text(verbatim: container.image)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.rxInkSecondary)
                    }
                    Spacer(minLength: RX.Space.s2)
                    Text(verbatim: container.status)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(container.running ? Color.rxSuccess : Color.rxInkSecondary)
                }
                .padding(.horizontal, RX.Space.s5)
                .padding(.top, RX.Space.s5)
                .padding(.bottom, RX.Space.s3)

                tabBar
                    .padding(.horizontal, RX.Space.s5)
                Divider()
                content(for: container)
            }
        } else if let image = session.selectedImage {
            DockerImageDetail(session: session, image: image)
        } else {
            EmptyStateView(
                "Select a container or image",
                systemImage: "shippingbox",
                message: "Choose a container or image on the left to see its details."
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var tabBar: some View {
        HStack(spacing: RX.Space.s4) {
            ForEach(DockerTab.allCases) { item in
                Button {
                    tab = item
                } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: tab == item ? .semibold : .regular))
                        .foregroundStyle(tab == item ? Color.rxInk : Color.rxInkSecondary)
                        .padding(.vertical, 5)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(tab == item ? Color.rxAccent : .clear)
                                .frame(height: 2)
                        }
                }
                .buttonStyle(.plain)
                .disabled(item == .terminal && session.selectedContainer?.running != true)
            }
            Spacer()
        }
    }

    @ViewBuilder private func content(for container: DockerContainer) -> some View {
        switch tab {
        case .overview:
            DockerOverview(session: session, container: container)
        case .logs:
            DockerLogs(session: session, container: container)
        case .stats:
            DockerStatsView(session: session, container: container)
        case .inspect:
            DockerInspectView(session: session)
        case .terminal:
            if container.running {
                DockerContainerTerminal(machine: session.machine, container: container)
                    .id(container.id)
                    .padding(RX.Space.s4)
            } else {
                EmptyStateView("Container is stopped", systemImage: "shippingbox", message: "Start it to open a terminal.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct DockerOverview: View {
    @ObservedObject var session: DockerSession
    let container: DockerContainer

    private var inspect: DockerInspect? { session.inspect }

    var body: some View {
        ScrollView {
            VStack(spacing: RX.Space.s3) {
                DockerInfoCard("Container") {
                    DockerInfoGrid {
                        DockerInfoItem("State", container.status)
                        DockerInfoItem("Created", container.createdAt)
                        if let health = inspect?.health {
                            DockerInfoItem("Health", health)
                        }
                        if let project = container.composeProject {
                            DockerInfoItem("Compose project", project)
                        }
                        if let service = container.composeService {
                            DockerInfoItem("Compose service", service)
                        }
                        if let policy = inspect?.restartPolicy, !policy.isEmpty {
                            DockerInfoItem("Restart policy", policy)
                        }
                    }
                    DockerInfoItem("Container ID", container.id)
                }

                DockerInfoCard("Image & command") {
                    DockerInfoGrid {
                        DockerInfoItem("Image", container.image)
                        if let entrypoint = inspect?.entrypoint, !entrypoint.isEmpty {
                            DockerInfoItem("Entrypoint", entrypoint.joined(separator: " "))
                        }
                    }
                    if !container.command.isEmpty {
                        DockerInfoItem("Command", container.command)
                    }
                }

                DockerInfoCard("Ports") {
                    if container.ports.isEmpty {
                        DockerInfoItem("Ports", "—")
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(container.ports.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }, id: \.self) { port in
                                Text(verbatim: port)
                                    .font(.system(size: 13, design: .monospaced))
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Color.rxAccent.opacity(0.08)))
                            }
                        }
                    }
                }

                DockerInfoCard("Mounts") {
                    if let mounts = inspect?.mounts, !mounts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(mounts.enumerated()), id: \.offset) { _, mount in
                                HStack(alignment: .top, spacing: RX.Space.s2) {
                                    Image(systemName: "externaldrive")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.rxInkSecondary)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: mount.source)
                                            .font(.system(size: 13, design: .monospaced))
                                            .foregroundStyle(.rxInk)
                                            .textSelection(.enabled)
                                        Text(verbatim: "→ \(mount.destination)")
                                            .font(.system(size: 13, design: .monospaced))
                                            .foregroundStyle(.rxInkSecondary)
                                            .textSelection(.enabled)
                                    }
                                    Spacer(minLength: RX.Space.s2)
                                    Text(verbatim: mount.mode)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.rxInkSecondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                                }
                            }
                        }
                    } else {
                        Text(inspect == nil ? "Loading…" : "No mounts")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                    }
                }

                DockerInfoCard("Networks") {
                    if let networks = inspect?.networks, !networks.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(networks, id: \.self) { network in
                                Text(verbatim: network)
                                    .font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Color.rxAccent.opacity(0.1)))
                            }
                        }
                    } else {
                        Text("No networks")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                    }
                }

                DockerInfoCard("Environment") {
                    let environment = inspect?.environment ?? []
                    if environment.isEmpty {
                        Text("No environment variables")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                    } else {
                        DisclosureGroup("\(environment.count) variables") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(environment.enumerated()), id: \.offset) { _, entry in
                                    DockerKeyValueRow(entry)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, RX.Space.s2)
                        }
                        .font(.rxBody)
                    }
                }

                DockerInfoCard("Labels") {
                    if container.labels.isEmpty {
                        Text("No labels")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                    } else {
                        DisclosureGroup("\(container.labels.count) labels") {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(container.labels.keys.sorted(), id: \.self) { key in
                                    DockerKeyValueRow("\(key)=\(container.labels[key] ?? "")")
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, RX.Space.s2)
                        }
                        .font(.rxBody)
                    }
                }
            }
            .padding(RX.Space.s5)
        }
    }
}

private struct DockerInfoCard<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RX.Space.s2) {
            Text(title)
                .textCase(.uppercase)
                .font(.system(size: 12, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.rxInkSecondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RX.Space.s4)
        .background(RoundedRectangle(cornerRadius: RX.Radius.lg).fill(Color.rxSurfaceSunken))
    }
}

private struct DockerInfoGrid<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
            alignment: .leading,
            spacing: RX.Space.s3
        ) {
            content
        }
    }
}

private struct DockerInfoItem: View {
    let label: LocalizedStringKey
    let value: String
    var monospaced = true
    init(_ label: LocalizedStringKey, _ value: String, monospaced: Bool = true) {
        self.label = label
        self.value = value
        self.monospaced = monospaced
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .textCase(.uppercase)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.35)
                .foregroundStyle(.rxInkSecondary)
            Text(verbatim: value.isEmpty ? "—" : value)
                .font(.system(size: 15, weight: .medium, design: monospaced ? .monospaced : .default))
                .foregroundStyle(.rxInk)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DockerKeyValueRow: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        let parts = text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: String(parts.first ?? ""))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.rxInkSecondary)
            Text(verbatim: "=")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.rxInkTertiary)
            Text(verbatim: parts.count > 1 ? String(parts[1]) : "")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.rxInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

private struct DockerLogs: View {
    @ObservedObject var session: DockerSession
    let container: DockerContainer
    @State private var follow = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("Follow", isOn: $follow)
                    .toggleStyle(.checkbox)
                    .font(.rxCaption)
                Spacer()
                Button("Refresh") { Task { await session.refreshLogs() } }
                    .buttonStyle(.rx(size: .small))
            }
            .padding(.horizontal, RX.Space.s4)
            .padding(.vertical, RX.Space.s2)
            ScrollViewReader { proxy in
                ScrollView {
                    if session.logs.isEmpty, session.logsLoading {
                        ProgressView().controlSize(.small).padding(RX.Space.s4)
                    } else {
                        Text(verbatim: session.logs.isEmpty ? "No logs" : session.logs)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(session.logs.isEmpty ? Color.rxInkSecondary : Color.rxInk)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(RX.Space.s4)
                    }
                    Color.clear.frame(height: 1).id("logs-end")
                }
                .onChange(of: session.logs) { _ in
                    guard follow else { return }
                    withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo("logs-end", anchor: .bottom) }
                }
            }
        }
        .task(id: container.id) {
            while !Task.isCancelled {
                await session.refreshLogs()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct DockerStatsView: View {
    @ObservedObject var session: DockerSession
    let container: DockerContainer

    var body: some View {
        ScrollView {
            if let stats = session.stats {
                VStack(alignment: .leading, spacing: RX.Space.s4) {
                    DockerStatCard("CPU", stats.cpu)
                    DockerStatCard("Memory", stats.memory)
                    DockerStatCard("Network", stats.network)
                    DockerStatCard("Block I/O", stats.blockIO)
                    DockerStatCard("PIDs", stats.pids)
                }
                .padding(RX.Space.s5)
            } else {
                ProgressView().controlSize(.small).padding(RX.Space.s5)
            }
        }
        .task(id: container.id) {
            while !Task.isCancelled {
                await session.refreshStats()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct DockerStatCard: View {
    let title: LocalizedStringKey
    let value: String
    init(_ title: LocalizedStringKey, _ value: String) { self.title = title; self.value = value }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .textCase(.uppercase)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.rxInkSecondary)
            Text(verbatim: value.isEmpty ? "—" : value)
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RX.Space.s4)
        .background(RoundedRectangle(cornerRadius: RX.Radius.lg).fill(Color.rxSurfaceSunken))
    }
}

private struct DockerInspectView: View {
    @ObservedObject var session: DockerSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Inspect")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Copy JSON") {
                    Dialogs.sendPasteboard(str: session.inspect?.text ?? "")
                }
                .buttonStyle(.rx(size: .small))
                .disabled(session.inspect == nil)
            }
            .padding(.horizontal, RX.Space.s4)
            .padding(.vertical, RX.Space.s2)
            Divider()
            if let inspect = session.inspect {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: RX.Space.s3) {
                        let scalars = inspect.raw.filter { !isContainer($0.value) }
                        if !scalars.isEmpty {
                            DockerInfoCard("Summary") {
                                VStack(alignment: .leading, spacing: 7) {
                                    ForEach(scalars.keys.sorted(), id: \.self) { key in
                                        DockerInspectScalarRow(name: key, value: scalars[key]!)
                                    }
                                }
                            }
                        }
                        ForEach(inspect.raw.filter { isContainer($0.value) }.keys.sorted(), id: \.self) { key in
                            DockerInspectCard(name: key, value: inspect.raw[key]!)
                        }
                    }
                    .padding(RX.Space.s5)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func isContainer(_ value: Any) -> Bool {
        value is [String: Any] || value is [Any]
    }
}

private struct DockerInspectCard: View {
    let name: String
    let value: Any

    var body: some View {
        VStack(alignment: .leading, spacing: RX.Space.s2) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.rxInk)
                Spacer()
                Text(verbatim: typeLabel)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.rxInkTertiary)
            }
            if let dictionary = value as? [String: Any] {
                if dictionary.isEmpty {
                    Text("Empty").font(.rxHelp).foregroundStyle(.rxInkSecondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(dictionary.keys.sorted(), id: \.self) { key in
                            DockerJSONNode(name: key, value: dictionary[key]!, depth: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let array = value as? [Any] {
                if array.isEmpty {
                    Text("Empty").font(.rxHelp).foregroundStyle(.rxInkSecondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(array.enumerated()), id: \.offset) { index, item in
                            DockerJSONNode(name: "[\(index)]", value: item, depth: 1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text(verbatim: dockerJSONScalarText(value))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(dockerJSONScalarColor(value))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RX.Space.s4)
        .background(RoundedRectangle(cornerRadius: RX.Radius.lg).fill(Color.rxSurfaceSunken))
    }

    private var typeLabel: String {
        if let dictionary = value as? [String: Any] { return "Object · \(dictionary.count)" }
        if let array = value as? [Any] { return "Array · \(array.count)" }
        return "Value"
    }
}

private struct DockerInspectScalarRow: View {
    let name: String
    let value: Any

    var body: some View {
        HStack(alignment: .top, spacing: RX.Space.s2) {
            Text(verbatim: name)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.rxInkSecondary)
                .frame(width: 140, alignment: .leading)
            Text(verbatim: dockerJSONScalarText(value))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(dockerJSONScalarColor(value))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private func dockerJSONScalarText(_ value: Any) -> String {
    if let string = value as? String { return "\"\(string)\"" }
    if value is NSNull { return "null" }
    if let number = value as? NSNumber { return number.stringValue }
    return String(describing: value)
}

private func dockerJSONScalarColor(_ value: Any) -> Color {
    if value is String { return .rxSuccess }
    if value is NSNumber { return .rxAccent }
    return .rxInkSecondary
}

private struct DockerJSONNode: View {
    let name: String
    let value: Any
    let depth: Int
    @State private var expanded: Bool

    init(name: String, value: Any, depth: Int) {
        self.name = name
        self.value = value
        self.depth = depth
        _expanded = State(initialValue: depth == 0)
    }

    var body: some View {
        if let dictionary = value as? [String: Any] {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(dictionary.keys.sorted(), id: \.self) { key in
                    DockerJSONNode(name: key, value: dictionary[key]!, depth: depth + 1)
                }
            } label: {
                nodeLabel("Object", count: dictionary.count)
            }
            .font(.system(size: 13, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let array = value as? [Any] {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(Array(array.enumerated()), id: \.offset) { index, item in
                    DockerJSONNode(name: "[\(index)]", value: item, depth: depth + 1)
                }
            } label: {
                nodeLabel("Array", count: array.count)
            }
            .font(.system(size: 13, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: 4) {
                Text(verbatim: name)
                    .foregroundStyle(.rxAccent)
                Text(verbatim: ":")
                    .foregroundStyle(.rxInkSecondary)
                Text(verbatim: dockerJSONScalarText(value))
                    .foregroundStyle(dockerJSONScalarColor(value))
                    .textSelection(.enabled)
            }
            .font(.system(size: 13, design: .monospaced))
            .padding(.leading, CGFloat(depth) * 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func nodeLabel(_ type: LocalizedStringKey, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: name)
                .foregroundStyle(.rxAccent)
            Text(type)
                .foregroundStyle(.rxInkSecondary)
            Text(verbatim: "(\(count))")
                .foregroundStyle(.rxInkTertiary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}

private struct DockerImageDetail: View {
    @ObservedObject var session: DockerSession
    let image: DockerImage

    var body: some View {
        ScrollView {
            VStack(spacing: RX.Space.s3) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: image.reference)
                        .font(.system(size: 20, weight: .semibold))
                        .textSelection(.enabled)
                    Text(verbatim: image.imageID)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.rxInkTertiary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                DockerInfoCard("Image") {
                    DockerInfoGrid {
                        DockerInfoItem("Repository", image.repository)
                        DockerInfoItem("Tag", image.tag)
                        DockerInfoItem("Size", image.size)
                        DockerInfoItem("Created", image.createdAt)
                        if let inspect = session.imageInspect {
                            DockerInfoItem("Architecture", inspect.architecture)
                            DockerInfoItem("Operating system", inspect.os)
                            if !inspect.author.isEmpty {
                                DockerInfoItem("Author", inspect.author)
                            }
                        }
                    }
                    DockerInfoItem("Image ID", image.imageID)
                }

                if let inspect = session.imageInspect {
                    if !inspect.digests.isEmpty {
                        DockerInfoCard("Digests") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(inspect.digests, id: \.self) { digest in
                                    Text(verbatim: digest)
                                        .font(.system(size: 12, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                    if !inspect.entrypoint.isEmpty || !inspect.command.isEmpty {
                        DockerInfoCard("Entrypoint & command") {
                            DockerInfoGrid {
                                if !inspect.entrypoint.isEmpty {
                                    DockerInfoItem("Entrypoint", inspect.entrypoint.joined(separator: " "))
                                }
                                if !inspect.command.isEmpty {
                                    DockerInfoItem("Command", inspect.command.joined(separator: " "))
                                }
                            }
                        }
                    }
                    if !inspect.environment.isEmpty {
                        DockerInfoCard("Environment") {
                            DisclosureGroup("\(inspect.environment.count) variables") {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(Array(inspect.environment.enumerated()), id: \.offset) { _, entry in
                                        DockerKeyValueRow(entry)
                                    }
                                }
                                .padding(.top, RX.Space.s2)
                            }
                            .font(.rxBody)
                        }
                    }
                    if !inspect.labels.isEmpty {
                        DockerInfoCard("Labels") {
                            DisclosureGroup("\(inspect.labels.count) labels") {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(inspect.labels.keys.sorted(), id: \.self) { key in
                                        DockerKeyValueRow("\(key)=\(inspect.labels[key] ?? "")")
                                    }
                                }
                                .padding(.top, RX.Space.s2)
                            }
                            .font(.rxBody)
                        }
                    }
                } else {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(RX.Space.s5)
        }
    }
}

private struct DockerContainerTerminal: View {
    let machine: RDMachine
    let container: DockerContainer
    @State private var context: TerminalManager.Context?

    var body: some View {
        Group {
            if let context {
                context.termInterface
                    .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                            .strokeBorder(Color.rxHairline, lineWidth: 0.5)
                    }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            start()
            context?.termInterface.setActive(true)
        }
        .onDisappear {
            context?.termInterface.setActive(false)
            stop()
        }
    }

    private func start() {
        guard context == nil, container.running else { return }
        let terminal = TerminalManager.Context(machine: machine)
        terminal.initialCommand = """
        docker exec -it \(DockerSession.quote(container.name)) sh -c 'command -v bash >/dev/null 2>&1 && exec bash || exec sh'
        """
        context = terminal
    }

    private func stop() {
        guard let context else { return }
        context.processShutdown()
        context.shell.destroyPermanently()
        self.context = nil
    }
}

// MARK: - Remote image picker

private struct RemoteImageFilePicker: View {
    let machine: RDMachine
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser: RemoteBrowser
    @State private var selection: FileEntry?

    init(machine: RDMachine, onPick: @escaping (String) -> Void) {
        self.machine = machine
        self.onPick = onPick
        _browser = StateObject(wrappedValue: RemoteBrowser(machine: machine))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: RX.Space.s2) {
                Button {
                    browser.goUp()
                } label: {
                    Image(rx: "arrow.up")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Up")
                Text(verbatim: browser.path)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Cancel") { dismiss() }
                    .buttonStyle(.rx(size: .small))
            }
            .padding(RX.Space.s4)
            Divider()
            if browser.isLoading, browser.entries.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = browser.error {
                EmptyStateView("Can't open this folder", systemImage: "folder", message: error)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(browser.entries) { entry in
                            Button {
                                if entry.isDirectory {
                                    browser.open(entry.path)
                                    selection = nil
                                } else {
                                    selection = entry
                                }
                            } label: {
                                HStack(spacing: RX.Space.s2) {
                                    Image(systemName: entry.isDirectory ? "folder" : "doc")
                                        .font(.system(size: 13))
                                        .foregroundStyle(entry.isDirectory ? Color.rxAccent : Color.rxInkSecondary)
                                        .frame(width: 16)
                                    Text(verbatim: entry.name)
                                        .font(.system(size: 14))
                                        .foregroundStyle(entry.isDirectory ? Color.rxInk : (isImageArchive(entry.name) ? Color.rxInk : Color.rxInkSecondary))
                                    Spacer(minLength: RX.Space.s2)
                                    if !entry.isDirectory, let size = entry.size {
                                        Text(verbatim: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.rxInkSecondary)
                                    }
                                }
                                .padding(.horizontal, RX.Space.s4)
                                .padding(.vertical, 6)
                                .background {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(selection?.path == entry.path ? Color.rxAccent.opacity(0.12) : .clear)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, RX.Space.s2)
                }
            }
            Divider()
            HStack(spacing: RX.Space.s2) {
                Text(verbatim: selection?.path ?? String(localized: "Choose a .tar, .tar.gz or .tgz image archive."))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(selection == nil ? Color.rxInkSecondary : Color.rxInk)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Import") {
                    guard let selection else { return }
                    onPick(selection.path)
                    dismiss()
                }
                .buttonStyle(.rx(.primary, size: .small))
                .disabled(selection == nil || !isImageArchive(selection?.name ?? ""))
            }
            .padding(RX.Space.s4)
        }
        .frame(width: 560, height: 460)
        .onAppear { browser.reload() }
    }

    private func isImageArchive(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".tar") || lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz")
    }
}
