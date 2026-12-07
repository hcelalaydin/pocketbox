import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

/// The management view: what is running, what it costs, and how to reach it.
struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @State private var memory = MemorySample.now()
    @State private var storage: StorageSample?
    @State private var qrPort: PortMonitor.Port?
    @AppStorage("help.dashboard.dismissed") private var helpDismissed = false

    private let columns = [GridItem(.adaptive(minimum: 320), spacing: 14, alignment: .top)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if !helpDismissed {
                    HelpCard(title: "What is this?",
                             text: "The Dashboard shows what Linux is doing: servers you can open in Safari, memory and storage, running programs, and whether sessions keep running in the background.") {
                        helpDismissed = true
                    }
                    .padding(.horizontal)
                }
                LazyVGrid(columns: columns, spacing: 14) {
                    statusCard
                    portsCard
                    NetworkCard()
                    resourcesCard
                    backgroundCard
                    manageCard
                }
                .padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaInset(edge: .top, spacing: 0) { SystemChangeBanner().padding(.horizontal) }
            .navigationTitle("Dashboard")
            .refreshable { refresh() }
            .task {
                while !Task.isCancelled {
                    memory = MemorySample.now()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            .task { refresh() }
            .sheet(item: $qrPort) { port in QRSheet(port: port, ip: model.ports.wifiAddress) }
        }
    }

    private func refresh() {
        model.ports.refresh()
        Task.detached(priority: .utility) {
            let sample = StorageSample.measure()
            await MainActor.run { storage = sample }
        }
    }

    // MARK: Cards

    private var statusCard: some View {
        Card(title: "Linux", symbol: "shippingbox") {
            HStack {
                Circle().fill(model.environment.phase.isRunning ? Color.green : Color.orange).frame(width: 10, height: 10)
                Text(statusText).font(.headline)
                Spacer()
            }
            if let boot = PBRuntime.shared().bootDate {
                LabeledContent("Uptime") { Text(boot, style: .relative) }
            }
            if !model.environment.alpineVersion.isEmpty {
                LabeledContent("Alpine", value: model.environment.alpineVersion)
            }
            LabeledContent("Shell", value: model.environment.loginShell)
            LabeledContent("Open tabs", value: "\(model.sessions.sessions.count)")
            LabeledContent("Busy now", value: "\(model.sessions.busyCount)")
        }
    }

    private var statusText: String {
        switch model.environment.phase {
        case .running: "Running"
        case .booting, .idle: "Starting"
        case .unpacking: "Setting up"
        case .failed: "Stopped"
        }
    }

    private var portsCard: some View {
        Card(title: "Servers", symbol: "network") {
            if model.ports.ports.isEmpty {
                Text("No servers running. Start one, for example `npm run dev`, and it appears here with an Open button.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(model.ports.ports) { port in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("localhost:\(port.port)").font(.body.monospaced().weight(.semibold))
                        Text([port.hint, port.allInterfaces ? "reachable on Wi-Fi" : "this device only"]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button { UIPasteboard.general.url = port.localURL } label: { Label("Copy URL", systemImage: "doc.on.doc") }
                        Button { qrPort = port } label: { Label("Show QR Code", systemImage: "qrcode") }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                    .accessibilityLabel("More for port \(port.port)")
                    Button("Open") { model.open(port.localURL, in: scene) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var resourcesCard: some View {
        Card(title: "Resources", symbol: "memorychip") {
            Gauge(value: memory.usageFraction(physicalMemory: ProcessInfo.processInfo.physicalMemory)) {
                Text("Memory")
            } currentValueLabel: {
                if let available = memory.available {
                    Text("\(Formatting.bytes(memory.footprint)) used, \(Formatting.bytes(available)) left")
                } else {
                    Text("\(Formatting.bytes(memory.footprint)) used")
                }
            }
            .gaugeStyle(.linearCapacity)
            .tint(memory.isLow ? .orange : .accentColor)
            if let storage {
                LabeledContent("Linux system", value: Formatting.fileSize(storage.root))
                LabeledContent("Your projects", value: Formatting.fileSize(storage.projects))
                LabeledContent("Snapshots", value: Formatting.fileSize(storage.snapshots))
                LabeledContent("Free on device", value: Formatting.fileSize(storage.free))
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if memory.isLow {
                Label("Memory is low. Close tabs you are not using, or stop dev servers.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private var backgroundCard: some View {
        @Bindable var keepAlive = model.keepAlive
        return Card(title: "Background", symbol: "moon.stars") {
            Toggle(isOn: Binding(get: { keepAlive.journalEnabled }, set: { $0 ? keepAlive.enableJournal() : (keepAlive.journalEnabled = false) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Session Journal")
                    Text("Keeps sessions running in the background and records where they ran. Uses a little battery.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if keepAlive.permissionDenied && keepAlive.journalEnabled {
                Button("Allow location in Settings") { model.open(URL(string: UIApplication.openSettingsURLString)!, forceSafari: true) }
                    .font(.footnote)
            }
            if keepAlive.isUpdatingLocation {
                Label("Active: Linux keeps running when you switch apps", systemImage: "checkmark.circle.fill")
                    .font(.footnote).foregroundStyle(.green)
            } else {
                Label("Off: iOS pauses Linux shortly after you leave the app", systemImage: "pause.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let title = keepAlive.continuedTaskTitle {
                Label("Running in background: \(title)", systemImage: "clock.arrow.circlepath").font(.footnote)
            }
            NavigationLink { JournalView() } label: {
                Label("Open Journal (\(model.journal.entries.count))", systemImage: "map")
            }
        }
    }

    private var manageCard: some View {
        Card(title: "Manage", symbol: "slider.horizontal.3") {
            NavigationLink { ProcessListView() } label: { Label("Processes", systemImage: "list.bullet.rectangle") }
            NavigationLink { SnapshotsView() } label: { Label("Snapshots and Backups", systemImage: "externaldrive.badge.timemachine") }
            NavigationLink { ConsoleLogView() } label: { Label("System Console", systemImage: "text.alignleft") }
            Button { if let doctor = model.recipes.recipe("doctor") { model.run(recipe: doctor, in: scene) } } label: {
                Label("Run Doctor", systemImage: "stethoscope")
            }
        }
    }
}

// MARK: - Pieces

struct Card<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
    }
}

struct HelpCard: View {
    let title: String
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "questionmark.circle.fill").font(.title3).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { withAnimation { onDismiss() } } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss help")
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 14))
        .padding(.top, 8)
    }
}

nonisolated struct MemorySample {
    let footprint: UInt64
    let available: UInt64?

    var isLow: Bool { available.map { $0 < 300 * 1024 * 1024 } ?? false }

    func usageFraction(physicalMemory: UInt64) -> Double {
        let used = Double(footprint)
        if let available {
            return available == 0 ? 1 : used / (used + Double(available))
        }
        return physicalMemory > 0 ? min(1, used / Double(physicalMemory)) : 0
    }

    static func now() -> MemorySample {
        let available = PBRuntime.hostMemoryAvailable()
        // Zero headroom is meaningful on physical iOS devices.
        #if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
        let zeroIsSupported = false
        #else
        let zeroIsSupported = !ProcessInfo.processInfo.isiOSAppOnMac
        #endif
        return MemorySample(footprint: PBRuntime.hostMemoryFootprint(),
                            available: available > 0 || zeroIsSupported ? available : nil)
    }
}

nonisolated struct StorageSample: Sendable {
    var root: Int64
    var projects: Int64
    var snapshots: Int64
    var free: Int64

    static func measure() -> StorageSample {
        StorageSample(root: AppPaths.directorySize(AppPaths.defaultRoot),
                      projects: AppPaths.directorySize(AppPaths.projects),
                      snapshots: AppPaths.directorySize(AppPaths.snapshots),
                      free: AppPaths.freeDiskSpace)
    }
}

struct QRSheet: View {
    let port: PortMonitor.Port
    let ip: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let url = port.lanURL(ip: ip), let image = Self.qr(url.absoluteString) {
                    Image(uiImage: image)
                        .interpolation(.none).resizable().scaledToFit()
                        .frame(maxWidth: 260)
                        .accessibilityLabel("QR code for \(url.absoluteString)")
                    Text(url.absoluteString).font(.body.monospaced()).textSelection(.enabled)
                    Text("Scan with another device on the same Wi-Fi.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    ContentUnavailableView {
                        Label("Only reachable on this device", systemImage: "lock")
                    } description: {
                        Text(ip == nil
                             ? "Connect to Wi-Fi to share this server with other devices."
                             : "This server listens on 127.0.0.1. To reach it from other devices, start it on all interfaces, for example `npm run dev -- --host 0.0.0.0`. iOS will ask for Local Network access.")
                    }
                }
            }
            .padding()
            .navigationTitle("Port \(port.port)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    static func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        // The filter's output uses one pixel per module.
        let quietZone = CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -4, dy: -4))
        let output = code.composited(over: quietZone).samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
