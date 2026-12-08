//
//  MonitorPage.swift
//  Tamio (macOS)
//
//  A server's monitor (a session in the sidebar): the Terminal · Files · Monitor
//  switcher, Show in Menu Bar, Close; the page header, then the card grid.
//

import MachineStatusView
import TamioModule
import SwiftUI

struct MonitorPage: View {
    @ObservedObject var session: MonitorSession
    @EnvironmentObject var store: TamioStore

    var body: some View {
        PageScaffold(showsToolbar: false) {
        } trailing: {
            EmptyView()
        } header: {
            VStack(alignment: .leading, spacing: RX.Space.s5) {
                HStack(alignment: .center, spacing: RX.Space.s2) {
                    PageTitle(store.machineRedacted == .all ? String(localized: "Server") : session.machine.name)
                    Spacer(minLength: RX.Space.s2)
                    Button {
                        AppRouter.shared.showInMenuBar(machine: session.machine.id)
                    } label: {
                        Image(systemName: "menubar.rectangle")
                    }
                    .buttonStyle(.borderless)
                    .help("Show in Menu Bar")
                    .accessibilityLabel(Text("Show in Menu Bar"))
                    Button {
                        MonitorCenter.shared.end(session.id)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Close Monitor")
                    .accessibilityLabel(Text("Close Monitor"))
                }
                MonitorFacts(session: session, redactAddress: store.machineRedacted != .none)
            }
        } content: {
            if session.phase == .connected, session.status.hasData {
                MonitorDashboard(session: session)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            } else {
                MonitorPlaceholder(session: session)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: session.phase == .connected && session.status.hasData)
    }
}
