import SwiftUI
import UIKit

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.hasCompletedOnboarding {
                MainTabs()
            } else {
                OnboardingView()
            }
        }
        .overlay(alignment: .top) { ToastView() }
        .alert("Open in Safari?",
               isPresented: Binding(get: { model.linkRequest != nil }, set: { if !$0 { model.linkRequest = nil } }),
               presenting: model.linkRequest) { request in
            Button("Open in Safari") { model.open(request.url) }
            Button("Copy Link") { UIPasteboard.general.url = request.url }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text("A program in \(request.sessionTitle) wants to open a page on \(request.url.host() ?? "the web").")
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

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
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
        .sheet(isPresented: $model.showPalette) { CommandPalette() }
        .onChange(of: model.tab) { _, tab in
            // The terminal keeps keyboard focus otherwise, and its key bar would float over other tabs.
            if tab != .terminal {
                for session in model.sessions.sessions where session.terminalView.isFirstResponder {
                    _ = session.terminalView.resignFirstResponder()
                }
            }
        }
    }
}

/// Small transient banner, optionally with one action ("Open in Safari").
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
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
            .onTapGesture { model.toast = nil }
            .accessibilityElement(children: .combine)
        }
    }
}
