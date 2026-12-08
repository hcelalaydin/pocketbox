import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var confirmReset = false

    var body: some View {
        @Bindable var appearance = model.appearance
        @Bindable var keepAlive = model.keepAlive
        let notifier = model.notifier
        NavigationStack {
            Form {
                Section("Terminal") {
                    NavigationLink { ThemePicker() } label: {
                        LabeledContent("Theme", value: appearance.theme.name)
                    }
                    Picker("Font", selection: $appearance.font) {
                        ForEach(TerminalFont.allCases) { Text($0.displayName).tag($0) }
                    }
                    Stepper(value: $appearance.fontSize, in: 8...28, step: 1) {
                        LabeledContent("Text size", value: "\(Int(appearance.fontSize)) pt")
                    }
                    Toggle("Keep screen awake", isOn: $appearance.keepScreenAwake)
                    Toggle("Option key sends Meta", isOn: $appearance.optionAsMeta)
                    NavigationLink("Snippets") { SnippetsEditor() }
                }
                .onChange(of: appearance.themeID) { _, _ in model.sessions.applyAppearance() }
                .onChange(of: appearance.font) { _, _ in model.sessions.applyAppearance() }
                .onChange(of: appearance.fontSize) { _, _ in model.sessions.applyAppearance() }
                .onChange(of: appearance.optionAsMeta) { _, _ in model.sessions.applyAppearance() }

                Section("Key Bar") {
                    Toggle("Coding agent keys", isOn: $appearance.codingAgentKeys)
                    Toggle("Key bar haptics", isOn: $appearance.hapticKeys)
                    Toggle("Hide key bar with a hardware keyboard", isOn: $appearance.hideKeyBarWithKeyboard)
                }

                Section {
                    Toggle("Open links inside Pocketbox", isOn: $appearance.openLinksInApp)
                } header: {
                    Text("Links")
                } footer: {
                    Text(Distribution.previewsLocalServersInApp
                         ? "Links and sign-in pages open in a Safari sheet inside the app. On iPad, local dev servers open in a live preview next to the terminal. Turn off to always use the Safari app."
                         : "Links and sign-in pages open in a Safari sheet inside the app. Your own dev servers always open in the Safari app; on iPad, put Safari next to Pocketbox to see changes live. Turn off to use the Safari app for every link.")
                }

                Section {
                    NavigationLink { NetworkDevicesView() } label: { Label("Devices on this network", systemImage: "dot.radiowaves.left.and.right") }
                    Button { model.open(URL(string: UIApplication.openSettingsURLString)!, forceSafari: true) } label: {
                        Label("Local Network permission", systemImage: "lock.open")
                    }
                    if Distribution.allowsSkippingScanConsent {
                        Toggle("Ask before Linux scans the network", isOn: $appearance.askBeforeNetworkScan)
                    }
                } header: {
                    Text("Network")
                } footer: {
                    Text("Linux uses this device's network directly: SSH, ping, nmap -sT, and servers other devices can reach. iOS asks once for Local Network access; if scans find nothing, check it in Settings. Pocketbox asks you before its scan commands (pocketbox-lan-scan, pocketbox-discover) list your devices. Other Linux tools, such as nmap or ssh, use the network directly, like any app.")
                }

                Section {
                    NavigationLink { EnvironmentVariablesView() } label: {
                        LabeledContent("Environment and secrets", value: "\(model.settings.variables.count)")
                    }
                } footer: {
                    Text("Variables like ANTHROPIC_API_KEY or GITHUB_TOKEN, added to every new tab. Secrets are kept in the iOS Keychain.")
                }

                Section {
                    Toggle(isOn: Binding(get: { keepAlive.journalEnabled },
                                         set: { $0 ? keepAlive.enableJournal() : (keepAlive.journalEnabled = false) })) {
                        Text("Session Journal")
                    }
                    Picker("Stop background running", selection: $keepAlive.autoStop) {
                        ForEach(KeepAliveManager.AutoStop.allCases) { Text($0.label).tag($0) }
                    }
                    .disabled(!keepAlive.journalEnabled)
                    NavigationLink("Open Journal") { JournalView() }
                    Toggle("Notifications", isOn: Binding(get: { notifier.enabled && notifier.systemPermissionGranted }, set: {
                        notifier.enabled = $0
                        if $0 { notifier.requestAuthorizationIfNeeded() }
                    }))
                    .disabled(notifier.systemPermissionDenied)
                    if notifier.systemPermissionDenied {
                        Button {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text("Open Settings")
                                Text("Notifications are off in iOS.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Background")
                } footer: {
                    Text("With the journal on, Linux keeps running when you switch apps. Notifications tell you when a long command or recipe finishes while you are away.")
                }

                Section("Linux") {
                    LabeledContent("Machine name", value: model.environment.hostname)
                    LabeledContent("Alpine", value: model.environment.alpineVersion.isEmpty ? "-" : model.environment.alpineVersion)
                    LabeledContent("Runtime", value: "ios-linuxkit, AArch64 interpreter")
                    NavigationLink("System Console") { ConsoleLogView() }
                    NavigationLink("Snapshots and Backups") { SnapshotsView() }
                    Button("Reset Linux System…", role: .destructive) { confirmReset = true }
                }

                Section("Help") {
                    NavigationLink { GuidesView() } label: { Label("Guides", systemImage: "book") }
                    Button { model.hasCompletedOnboarding = false } label: { Label("Show Welcome Again", systemImage: "hand.wave") }
                }

                Section("About") {
                    LabeledContent("Version", value: "\(Bundle.main.shortVersion) (\(Bundle.main.buildNumber))")
                    NavigationLink("Licenses and Source Code") { LicensesView() }
                    NavigationLink("Privacy") { PrivacyView() }
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Reset the Linux system?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset on Next Launch", role: .destructive) {
                    model.environment.scheduleReset()
                    model.showToast("Close Pocketbox from the app switcher and open it again to finish.", symbol: "arrow.counterclockwise")
                }
            } message: {
                Text(model.environment.projectsMountWarning == nil
                     ? "Installed packages and settings inside Linux are deleted. Your ~/projects folder and snapshots are kept."
                     : "Installed packages, settings, and files saved to ~/projects inside Linux are deleted. Your Projects folder in Files and snapshots are kept.")
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await notifier.refreshSystemPermission() }
        }
    }
}

extension AppearanceSettings {
    private static let codingAgentKeysKey = "terminal.codingAgentKeys"

    var codingAgentKeys: Bool {
        get {
            access(keyPath: \.codingAgentKeys)
            return UserDefaults.standard.object(forKey: Self.codingAgentKeysKey) as? Bool ?? true
        }
        set {
            withMutation(keyPath: \.codingAgentKeys) {
                UserDefaults.standard.set(newValue, forKey: Self.codingAgentKeysKey)
            }
        }
    }
}

struct ThemePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        List(Self.themes(for: colorScheme)) { theme in
            Button {
                model.appearance.themeID = theme.id
            } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(model.environment.hostname):~# ls")
                            .font(.caption.monospaced())
                            .foregroundStyle(theme.foregroundColor)
                        HStack(spacing: 3) {
                            ForEach(0..<8) { i in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(theme.ansiColor(at: min(i + 1, 7)))
                                    .frame(width: 12, height: 8)
                            }
                        }
                    }
                    .padding(10)
                    .background(theme.backgroundColor, in: .rect(cornerRadius: 8))
                    Text(theme.name).foregroundStyle(.primary)
                    Spacer()
                    if model.appearance.themeID == theme.id {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }
        }
        .navigationTitle("Theme")
    }

    static func themes(for colorScheme: ColorScheme) -> [TerminalTheme] {
        TerminalTheme.all(systemIsDark: colorScheme == .dark)
    }
}

struct EnvironmentVariablesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: EnvironmentSettings.Variable?
    @State private var removalError: String?

    var body: some View {
        List {
            Section {
                if model.settings.variables.isEmpty {
                    ContentUnavailableView("No Environment Variables", systemImage: "key",
                                           description: Text("Tap Add to set a variable for new tabs."))
                }
                ForEach(model.settings.variables) { variable in
                    Button { editing = variable } label: {
                        HStack {
                            Text(variable.name).font(.body.monospaced()).foregroundStyle(.primary)
                            Spacer()
                            Text(variable.isSecret ? "••••••" : variable.value)
                                .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                            if variable.isSecret { Image(systemName: "key.fill").foregroundStyle(.secondary) }
                        }
                    }
                }
                .onDelete { offsets in
                    let variables = offsets.map { model.settings.variables[$0] }
                    do {
                        for variable in variables { try model.settings.remove(variable) }
                    } catch {
                        removalError = error.localizedDescription
                    }
                }
            } footer: {
                Text("Applies to tabs opened after you save. Secret values are stored in the Keychain on this device and never written to the Linux disk.")
            }
        }
        .navigationTitle("Environment")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Add", systemImage: "plus") {
                    editing = EnvironmentSettings.Variable(name: "", value: "", isSecret: true)
                }
                Button("Done") { dismiss() }
            }
        }
        .sheet(item: $editing) { variable in
            VariableForm(variable: variable)
        }
        .alert("Couldn’t Delete Variable", isPresented: Binding(get: { removalError != nil }, set: {
            if !$0 { removalError = nil }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(removalError ?? "")
        }
    }
}

private struct VariableForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var variable: EnvironmentSettings.Variable
    @State private var hasStoredSecret = false
    @State private var saveError: String?

    var body: some View {
        let validationError = EnvironmentSettings.validationError(for: variable, in: model.settings.variables,
                                                                  hasStoredSecret: hasStoredSecret)
        NavigationStack {
            Form {
                TextField("NAME", text: $variable.name)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Toggle("Secret (Keychain)", isOn: $variable.isSecret)
                if variable.isSecret {
                    SecureField("Value", text: $variable.value)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    TextField("Value", text: $variable.value)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if hasStoredSecret && variable.value.isEmpty {
                    Text(variable.isSecret ? "Leave blank to keep the saved value." : "Leave blank to move the saved value here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let validationError, !variable.name.isEmpty {
                    Text(validationError.localizedDescription).font(.footnote).foregroundStyle(.red)
                }
            }
            .navigationTitle(variable.name.isEmpty ? "New Variable" : variable.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try model.settings.upsert(variable)
                            dismiss()
                        } catch {
                            if error as? EnvironmentSettings.EditError == .recoveryFailed, !variable.isSecret,
                               let saved = model.settings.variables.first(where: { $0.id == variable.id && !$0.isSecret }) {
                                // A failed rollback can leave the plain value committed. Keep it on retry.
                                variable.value = saved.value
                                hasStoredSecret = false
                            }
                            saveError = error.localizedDescription
                        }
                    }
                    .disabled(validationError != nil)
                }
            }
            .onAppear {
                guard model.settings.variables.contains(where: { $0.id == variable.id && $0.isSecret }) else { return }
                do {
                    hasStoredSecret = try Keychain.read(variable.keychainKey)?.isEmpty == false
                } catch {
                    hasStoredSecret = false
                    saveError = error.localizedDescription
                }
            }
            .alert("Couldn’t Save Variable", isPresented: Binding(get: { saveError != nil }, set: {
                if !$0 { saveError = nil }
            })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }
    }
}

struct LicensesView: View {
    var body: some View {
        List {
            Section {
                Text("Pocketbox is free software under the GNU General Public License, version 3. You can get, change and share its complete source code.")
                if let source = Bundle.main.object(forInfoDictionaryKey: "PBSourceCodeURL") as? String,
                   !source.isEmpty, let url = URL(string: source) {
                    Link("Source code", destination: url)
                }
            }
            Section("Included software") {
                credit("ios-linuxkit and iSH", "GPLv3 with the iSH App Store exception (LICENSE.IOS). AArch64 Linux runtime, Asbestos interpreter, fakefs.")
                credit("SwiftTerm", "MIT License. Terminal emulator by Miguel de Icaza.")
                credit("Alpine Linux", "The bundled minirootfs (3.24). Packages keep their own licenses; their source is at gitlab.alpinelinux.org/alpine/aports.")
                credit("JetBrains Mono, Nerd Fonts", "SIL Open Font License 1.1.")
                credit("libarchive", "BSD 2-Clause License.")
                credit("SQLite", "Public domain.")
            }
            Section("Trademarks") {
                Text("Claude and Claude Code are trademarks of Anthropic. Codex is a trademark of OpenAI. Pocketbox is not affiliated with either; recipes install their official packages at your request.")
                    .font(.footnote)
            }
        }
        .navigationTitle("Licenses")
    }

    private func credit(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.body.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct PrivacyView: View {
    var body: some View {
        List {
            Section {
                Text("Pocketbox collects no data. There is no analytics, no tracking and no account.")
                Text("Your terminal input and output, files and projects never leave the device unless a program you run sends them (for example git push, or an AI coding tool talking to its own service).")
                Text("The optional Session Journal stores coarse locations (about 100 m) on this device. Its storage is marked for exclusion from device backups. You can turn it off and clear it at any time.")
                Text("AI coding tools you install from Recipes are made by other companies. They send what you ask them, and the files they read, to their own service under your account and their terms. Pocketbox shows this before you install one.")
                Text("Network scans run only when you ask. When a Linux program asks for one, Pocketbox asks you first. Results stay on the device.")
                Text("Secrets you add in Environment are kept in the iOS Keychain on this device.")
                Text("Crash diagnostics, if you share them, come from Apple's own reporting.")
            }
            if let policy = Bundle.main.object(forInfoDictionaryKey: "PBPrivacyPolicyURL") as? String,
               !policy.isEmpty, let url = URL(string: policy) {
                Section { Link("Privacy Policy", destination: url) }
            }
        }
        .navigationTitle("Privacy")
    }
}
