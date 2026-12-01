import AppKit
import SwiftUI

extension Notification.Name {
    static let maskNinjaOpenURL = Notification.Name("com.melissasoft.MaskNinja.openURL")
}

@MainActor
final class PendingOpenQueue {
    static let shared = PendingOpenQueue()
    var urls: [URL] = []
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfs.isEmpty else { return }

        for url in pdfs {
            PendingOpenQueue.shared.urls.append(url)
            NotificationCenter.default.post(name: .maskNinjaOpenURL, object: url)
        }
    }
}

struct WindowPayload: Codable, Hashable {
    var url: URL?
}

@main
struct MaskNinjaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var updateChecker = UpdateChecker()
    @StateObject private var presetStore = KeywordPresetStore()

    var body: some Scene {
        WindowGroup(id: "editor", for: WindowPayload.self) { $payload in
            MainEditorWindow(initialURL: payload.url)
                .environmentObject(updateChecker)
                .environmentObject(presetStore)
        } defaultValue: {
            let next = PendingOpenQueue.shared.urls.isEmpty ? nil : PendingOpenQueue.shared.urls.removeFirst()
            return WindowPayload(url: next)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    updateChecker.checkForUpdatesPresentingAlert()
                }
            }
        }
    }
}

private struct MainEditorWindow: View {
    let initialURL: URL?
    @StateObject private var viewModel = DocumentViewModel()
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var updateChecker: UpdateChecker

    var body: some View {
        MainEditorView(viewModel: viewModel)
            .navigationTitle(viewModel.documentTitle)
            .frame(minWidth: 960, minHeight: 680)
            .onAppear {
                if let initialURL, viewModel.session == nil {
                    viewModel.open(url: initialURL)
                } else if !PendingOpenQueue.shared.urls.isEmpty, viewModel.session == nil {
                    let url = PendingOpenQueue.shared.urls.removeFirst()
                    viewModel.open(url: url)
                }
                updateChecker.checkForUpdates()
            }
            .onReceive(NotificationCenter.default.publisher(for: .maskNinjaOpenURL)) { note in
                guard let url = note.object as? URL else { return }
                if viewModel.session == nil {
                    if let idx = PendingOpenQueue.shared.urls.firstIndex(of: url) {
                        PendingOpenQueue.shared.urls.remove(at: idx)
                    }
                    viewModel.open(url: url)
                } else if viewModel.session?.sourceURL != url {
                    openWindow(value: WindowPayload(url: url))
                }
            }
    }
}
