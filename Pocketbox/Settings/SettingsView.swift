import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReset = false

    var body: some View {
        @Bindable var appearance = model.appearance
        @Bindable var keepAlive = model.keepAlive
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
                    Toggle("Key bar haptics", isOn: $appearance.hapticKeys)
                    Toggle("Option key sends Meta", isOn: $appearance.optionAsMeta)
                    Toggle("Hide key bar with a hardware keyboard", isOn: $appearance.hideKeyBarWithKeyboard)
                    NavigationLink("Snippets") { SnippetsEditor() }
                }
                .onChange(of: appearance.themeID) { _, _ in model.sessions.applyAppearance() }
                .onChange(of: appearance.font) { _, _ in model.sessions.applyAppearance() }
                .onChange(of: appearance.fontSize) { _, _ in model.sessions.applyAppearance() }
                .onChange(of: appearance.optionAsMeta) { _, _ in model.sessions.applyAppearance() }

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
                    Toggle("Notifications", isOn: Binding(get: { model.notifier.enabled }, set: {
                        model.notifier.enabled = $0
                        if $0 { model.notifier.requestAuthorizationIfNeeded() }
                    }))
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
                Text("Installed packages and settings inside Linux are deleted. Your ~/projects folder and snapshots are kept.")
            }
        }
    }
}

struct ThemePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(TerminalTheme.all) { theme in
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
                                    .fill(Color(uiColor: TerminalTheme.uiColor(theme.ansi[i + 1 < 8 ? i + 1 : 7])))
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
}

struct EnvironmentVariablesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: EnvironmentSettings.Variable?

    var body: some View {
        List {
            Section {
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
                    for index in offsets { model.settings.remove(model.settings.variables[index]) }
                }
            } footer: {
                Text("Applies to tabs opened after you save. Secret values are stored in the Keychain on this device and never written to the Linux disk.")
            }
        }
        .navigationTitle("Environment")
        .toolbar {
            Button { editing = EnvironmentSettings.Variable(name: "", value: "", isSecret: true) } label: { Label("Add", systemImage: "plus") }
        }
        .sheet(item: $editing) { variable in
            VariableForm(variable: variable) { updated, secret in model.settings.upsert(updated, secretValue: secret) }
        }
    }
}

struct VariableForm: View {
    @State var variable: EnvironmentSettings.Variable
    let onSave: (EnvironmentSettings.Variable, String?) -> Void
    @State private var secret = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("NAME", text: $variable.name)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Toggle("Secret (Keychain)", isOn: $variable.isSecret)
                if variable.isSecret {
                    SecureField(Keychain.get(variable.keychainKey) == nil ? "Value" : "Leave empty to keep the current value", text: $secret)
                } else {
                    TextField("Value", text: $variable.value)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if !variable.name.isEmpty && !Formatting.isValidEnvName(variable.name) {
                    Text("Use letters, digits and _ only, not starting with a digit.").font(.footnote).foregroundStyle(.red)
                }
            }
            .navigationTitle(variable.name.isEmpty ? "New Variable" : variable.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(variable, variable.isSecret && !secret.isEmpty ? secret : nil)
                        dismiss()
                    }
                    .disabled(!Formatting.isValidEnvName(variable.name))
                }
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
                Text("The optional Session Journal stores coarse locations (about 100 m) on this device only. Turn it off and clear it at any time.")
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
