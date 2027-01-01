import SwiftUI

@main
struct ShorttyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var iconRemoved = false

    var body: some Scene {
        // Guided has a panel instead of the menu. One scene can't be both, so the icon is whichever is inserted.
        MenuBarExtra(isInserted: icon(shown: !showsPanel)) {
            CaptureMenu()
        } label: {
            MenuBarLabel()
        }
        MenuBarExtra(isInserted: icon(shown: showsPanel)) {
            CapturePanel { action in
                Task {
                    try? await Task.sleep(for: .milliseconds(200)) // let the panel leave the screen
                    CaptureController.shared.perform(action)
                }
            }
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
        Settings { SettingsView() }
    }

    private var showsPanel: Bool { AppSettings.shared.editorLayout == .guided }

    /// An icon with `isInserted` can be ⌘-dragged off the menu bar. It's the only way into Shortty, so it comes right back.
    private func icon(shown: Bool) -> Binding<Bool> {
        Binding(get: { shown && !iconRemoved }, set: { inserted in
            guard shown, !inserted else { return }
            iconRemoved = true
            Task {
                try? await Task.sleep(for: .milliseconds(100)) // two updates: SwiftUI only acts on a change
                iconRemoved = false
            }
        })
    }
}

private struct MenuBarLabel: View {
    private let capture = CaptureController.shared

    var body: some View {
        Image(nsImage: Icon.menuBar(countdown: capture.countdown))
    }
}

private struct CaptureMenu: View {
    @Environment(\.openSettings) private var openSettings
    private let settings = AppSettings.shared
    private let capture = CaptureController.shared

    var body: some View {
        if capture.countdown != nil { // a recording stopped early keeps what it has
            Button(capture.isRecording ? "Stop Recording" : "Cancel Countdown") { capture.cancel() }
            Divider()
        }
        item(.region)
        item(.repeatRegion)
        item(.screen)
        item(.window)
        item(.activeWindow)
        item(.scrolling)
        Divider()
        item(.captureText)
        Divider()
        item(.lazyRegion)
        item(.lazyScreen)
        Divider()
        item(.gifRegion)
        item(.gifScreen)
        item(.gifWindow)
        Divider()
        item(.reopen)
            .disabled(!EditorWindowController.shared.canReopen)
        Divider()
        Link("Shortty Website", destination: AboutRow.website)
        Button("Settings…") {
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        Button("Quit Shortty") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func item(_ action: CaptureAction) -> some View {
        var title = action.title
        if action.isLazy { title += " (\(settings.lazyDelay)s)" }
        if action.isGIF { title += " (\(settings.gifDuration)s)" }
        if let hotkey = settings.hotkeys[action], !hotkey.isNone { title += "    \(hotkey.display)" }
        return Button(title) { capture.perform(action) }
    }
}
