import SwiftUI
import UIKit

/// Dashboard card: this device's network and quick actions.
struct NetworkCard: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene

    var body: some View {
        let network = model.bridge.network
        Card(title: "Network", symbol: "wifi") {
            if let primary = network.primary {
                LabeledContent(primary.label) {
                    Text("\(primary.address)/\(primary.prefixLength)").font(.body.monospaced()).textSelection(.enabled)
                }
                LabeledContent("Gateway") { Text(network.gateway ?? "unknown").font(.body.monospaced()) }
                if let vpn = network.interfaces.first(where: { $0.kind == .vpn }) {
                    LabeledContent("VPN") { Text(vpn.address).font(.body.monospaced()) }
                }
            } else if let cellular = network.interfaces.first(where: { $0.kind == .cellular }) {
                LabeledContent("Cellular") { Text(cellular.address).font(.body.monospaced()) }
                Text("Connect to Wi-Fi to see and scan devices around you.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("No network connection.").font(.footnote).foregroundStyle(.secondary)
            }
            NavigationLink { NetworkDevicesView() } label: {
                Label("Devices on this network", systemImage: "dot.radiowaves.left.and.right")
            }
            .disabled(network.primary == nil)
            Text("Linux has full network access: `ssh`, `curl`, `ping`, `nmap -sT` and servers on 0.0.0.0 work. Claude Code can run `pocketbox-lan-scan` to map the network.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Native scan of the local network (ping sweep, TCP probes, Bonjour), with
/// actions for each device.
struct NetworkDevicesView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @State private var hosts: [LANScanner.Host] = []
    @State private var subnet = ""
    @State private var scanning = false
    @State private var scannedPorts = false
    @State private var lastScan: Date?

    var body: some View {
        List {
            Section {
                HStack {
                    Button {
                        Task { await scan(ports: false) }
                    } label: {
                        Label(scanning ? "Scanning…" : "Scan Network", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .disabled(scanning)
                    Spacer()
                    if scanning { ProgressView() }
                }
                Button { Task { await scan(ports: true) } } label: {
                    Label("Scan with Common Ports", systemImage: "door.left.hand.open")
                }
                .disabled(scanning)
                Button {
                    model.runInNewTab("pocketbox-lan-scan -p", title: "Network scan", directory: nil, in: scene)
                } label: {
                    Label("Scan in Terminal", systemImage: "apple.terminal")
                }
            } footer: {
                Text("Finds devices with ping, TCP probes, reverse DNS and Bonjour. The first scan asks for Local Network permission. iOS does not allow ARP, so MAC addresses are not available.")
            }
            if !hosts.isEmpty {
                Section("\(hosts.count) devices on \(subnet)") {
                    ForEach(hosts) { host in
                        HostRow(host: host)
                    }
                }
            } else if lastScan != nil && !scanning {
                Section {
                    Text("Only this device answered. If you expected more, allow Pocketbox in Settings > Privacy & Security > Local Network.")
                        .foregroundStyle(.secondary)
                    Button("Open Settings") { model.open(URL(string: UIApplication.openSettingsURLString)!, forceSafari: true) }
                }
            }
            if !model.discovery.devices.isEmpty {
                Section("Bonjour services") {
                    ForEach(model.discovery.devices) { device in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name).lineLimit(1)
                            Text("\(device.friendlyType) · \(device.primaryAddress ?? "-"):\(device.port)")
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Network")
        .refreshable { await scan(ports: scannedPorts) }
        .task { if lastScan == nil { await scan(ports: false) } }
    }

    private func scan(ports: Bool) async {
        scanning = true
        scannedPorts = ports
        if let result = await model.bridge.scanLAN(probePorts: ports) {
            hosts = result.hosts
            subnet = result.subnet
        }
        lastScan = Date()
        scanning = false
    }
}

private struct HostRow: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    let host: LANScanner.Host

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(host.name ?? host.address).lineLimit(1)
                HStack(spacing: 6) {
                    Text(host.address).font(.caption.monospaced())
                    if let latency = host.latencyMS, host.foundBy == "ping" { Text(String(format: "%.0f ms", latency)) }
                    if !host.openPorts.isEmpty { Text("ports " + host.openPorts.map(String.init).joined(separator: ",")) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Button { UIPasteboard.general.string = host.address } label: { Label("Copy IP Address", systemImage: "doc.on.doc") }
            if host.openPorts.contains(80) || host.openPorts.contains(8080) || host.openPorts.contains(443) || host.openPorts.isEmpty {
                let scheme = host.openPorts.contains(443) && !host.openPorts.contains(80) ? "https" : "http"
                let port = host.openPorts.contains(8080) && !host.openPorts.contains(80) ? ":8080" : ""
                Button { if let url = URL(string: "\(scheme)://\(host.address)\(port)") { model.open(url, in: scene) } } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
            }
            Button { model.runInNewTab("ssh root@\(host.address)", title: "ssh \(host.address)", directory: nil, in: scene) } label: {
                Label("SSH (root)", systemImage: "terminal")
            }
            Button { model.runInNewTab("ping -c 5 \(host.address)", title: "ping \(host.address)", directory: nil, in: scene) } label: {
                Label("Ping", systemImage: "waveform.path")
            }
            Button { model.runInNewTab("command -v nmap >/dev/null || apk add nmap; nmap -sT -Pn --top-ports 200 \(host.address)", title: "nmap \(host.address)", directory: nil, in: scene) } label: {
                Label("Detailed Port Scan (nmap)", systemImage: "magnifyingglass")
            }
        }
    }

    private var symbol: String {
        if host.name == "this device" { return "iphone" }
        let ports = Set(host.openPorts)
        if ports.contains(62078) { return "iphone" }
        if ports.contains(631) || ports.contains(9100) { return "printer" }
        if ports.contains(554) { return "video" }
        if ports.contains(445) || ports.contains(548) { return "externaldrive.connected.to.line.below" }
        if ports.contains(22) || ports.contains(3389) || ports.contains(5900) { return "desktopcomputer" }
        if ports.contains(8123) || ports.contains(1883) { return "house" }
        if ports.contains(80) || ports.contains(443) { return "server.rack" }
        return "network"
    }
}
