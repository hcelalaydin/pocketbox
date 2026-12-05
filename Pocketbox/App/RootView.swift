import SwiftUI
import UIKit

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene

    var body: some View {
        @Bindable var scene = scene
        Group {
            if model.hasCompletedOnboarding {
                MainTabs()
            } else {
                OnboardingView()
            }
        }
        .overlay(alignment: .top) { ToastView() }
        .sheet(item: Binding(get: { scene.browserURL.map(IdentifiedURL.init) }, set: { scene.browserURL = $0?.url })) { item in
            SafariSheet(url: item.url)
                .ignoresSafeArea()
                .presentationSizing(.page)
        }
        .alert(model.consentRequest?.title ?? "",
               isPresented: Binding(get: { model.consentRequest != nil && model.isActive(scene) },
                                    set: { _ in }),
               presenting: model.consentRequest) { request in
            Button(request.allowTitle) { request.reply(true) }
            Button(request.denyTitle, role: .cancel) { request.reply(false) }
        } message: { request in
            Text(request.message)
        }
        .alert("Linux stopped unexpectedly last time",
               isPresented: Binding(get: { model.environment.lastCrashMessage != nil },
                                    set: { if !$0 { model.environment.lastCrashMessage = nil } })) {
            Button("Copy Details") { UIPasteboard.general.string = model.environment.lastCrashMessage }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your files are safe. If this keeps happening, run the Doctor recipe.\n\n\(model.environment.lastCrashMessage ?? "")")
        }
    }
}

/// Tab bar on iPhone, sidebar on iPad (sidebarAdaptable).
struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene

    var body: some View {
        @Bindable var scene = scene
        TabView(selection: $scene.tab) {
            Tab("Terminal", systemImage: "apple.terminal", value: AppModel.Tab.terminal) {
                TerminalScreen()
            }
            .badge(model.sessions.busyCount)
            Tab("Dashboard", systemImage: "gauge.with.dots.needle.33percent", value: AppModel.Tab.dashboard) {
                DashboardView()
            }
            .badge(model.ports.ports.count)
            Tab("Files", systemImage: "folder", value: AppModel.Tab.files) {
                FilesView()
            }
            Tab("Recipes", systemImage: "wand.and.stars", value: AppModel.Tab.recipes) {
                RecipesView()
            }
            Tab("Settings", systemImage: "gearshape", value: AppModel.Tab.settings) {
                SettingsView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sheet(isPresented: $scene.showPalette) { CommandPalette() }
        .onChange(of: scene.tab) { _, tab in
            // The terminal keeps keyboard focus otherwise, and its key bar would float over other tabs.
            if tab != .terminal {
                for id in [scene.selectedID, scene.splitID].compactMap({ $0 }) {
                    if let view = model.sessions.session(id)?.terminalView, view.isFirstResponder {
                        _ = view.resignFirstResponder()
                    }
                }
            }
            model.updateVisibility()
        }
    }
}

/// Small transient banner, optionally with one action ("Open").
struct ToastView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let toast = model.toast {
            HStack(spacing: 10) {
                Image(systemName: toast.symbol)
                    .foregroundStyle(.tint)
                Text(toast.message)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Spacer(minLength: 4)
                if let title = toast.actionTitle, let action = toast.action {
                    Button(title) {
                        action()
                        model.toast = nil
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: .capsule)
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
            .onTapGesture { model.toast = nil }
            .accessibilityElement(children: .combine)
        }
    }
}
