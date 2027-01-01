import SwiftUI

/// How a capture starts, in the capture panel.
enum CaptureMode: CaseIterable {
    case photo, timer, gif

    var title: String {
        switch self {
        case .photo: "Photo"
        case .timer: "Timer"
        case .gif: "GIF"
        }
    }

    var icon: IconKind {
        switch self {
        case .photo: .photo
        case .timer: .timer
        case .gif: .gif
        }
    }

    var summary: String {
        switch self {
        case .photo: "Taken the moment you choose"
        case .timer: "Counts down first, so a menu can stay open"
        case .gif: "Counts down, then records with the pointer"
        }
    }

    /// What it can capture. Capture Text and the recent captures have their own places in the panel.
    var targets: [(action: CaptureAction, title: String, icon: IconKind)] {
        switch self {
        case .photo: [(.region, "Area", .area), (.window, "Window", .window), (.screen, "Screen", .screen),
                      (.activeWindow, "Front window", .bringToFront), (.scrolling, "Scrolling page", .scrollingPage), (.repeatRegion, "Same area", .sameArea)]
        case .timer: [(.lazyRegion, "Area", .area), (.lazyScreen, "Screen", .screen)]
        case .gif: [(.gifRegion, "Area", .area), (.gifWindow, "Front window", .bringToFront), (.gifScreen, "Screen", .screen)]
        }
    }
}

/// Guided's one place to capture, from the menu bar icon or New Capture in the editor: how it starts, then what to take.
struct CapturePanel: View {
    let capture: (CaptureAction) -> Void
    var history = CaptureHistory.shared
    @State var mode = CaptureMode.photo
    @Bindable private var settings = AppSettings.shared
    private let controller = CaptureController.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if controller.countdown != nil {
                PanelButton(title: controller.isRecording ? "Stop Recording" : "Cancel Countdown", prominent: true) { // a recording stopped early keeps what it has
                    dismiss()
                    controller.cancel()
                }
                .frame(maxWidth: .infinity)
            } else {
                modes
            }
            if !history.items.isEmpty {
                line
                Text("Reopen").font(.system(size: 12, weight: .semibold))
                HStack(spacing: 0) {
                    ForEach(history.items.prefix(4), id: \.self) { url in
                        HistoryThumb(url: url, current: false, picked: false, revision: 0) { _ in
                            dismiss()
                            EditorWindowController.shared.open(url)
                        } dragged: {
                            EditorWindowController.shared.model.saveEdits() // the open capture's latest edits go along
                            return HistoryStrip.exported([url])
                        } remove: {
                            history.remove(url)
                        }
                    }
                }
                .padding(.horizontal, -HistoryThumb.gap / 2)
            }
            line
            HStack {
                footer("Settings…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
                Spacer()
                footer("Website") { NSWorkspace.shared.open(AboutRow.website) }
                Spacer()
                footer("Quit Shortty") { NSApp.terminate(nil) }
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: 394)
        .background(Theme.chrome)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var modes: some View {
        Segments(items: CaptureMode.allCases, selected: mode, height: 30) { mode in
            HStack(spacing: 7) {
                Icon(kind: mode.icon, size: 16)
                Text(mode.title).font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
        } action: { mode = $0 }
        Text(mode.summary).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        if mode != .photo { seconds("Wait", $settings.lazyDelay, in: AppSettings.lazyDelayRange) }
        if mode == .gif { seconds("Record for", $settings.gifDuration, in: AppSettings.gifDurationRange) }
        LazyVGrid(columns: Array(repeating: GridItem(spacing: 6), count: 3), spacing: 6) {
            ForEach(mode.targets, id: \.action) { target in
                tile(target.action) {
                    VStack(spacing: 5) {
                        Icon(kind: target.icon, size: 22)
                        Text(target.title).font(.system(size: 12, weight: .medium))
                        shortcut(target.action)
                    }
                    .frame(maxWidth: .infinity, minHeight: 74)
                }
            }
        }
        if mode == .photo {
            tile(.captureText) {
                HStack(spacing: 11) {
                    Icon(kind: .copyText, size: 21)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Copy text from an area").font(.system(size: 12, weight: .semibold))
                        Text("Words or a QR code, straight to the clipboard").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer(minLength: 0)
                    shortcut(.captureText)
                }
                .padding(.horizontal, 12)
                .frame(height: 46)
            }
        }
    }

    private func tile(_ action: CaptureAction, @ViewBuilder label: @escaping () -> some View) -> some View {
        HoverButton {
            dismiss()
            capture(action)
        } label: { hovering in
            label()
                .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(hovering ? 0.15 : 0.07)))
                .contentShape(Rectangle())
        }
        .help(action.summary)
    }

    /// The global shortcut, when one is recorded.
    @ViewBuilder private func shortcut(_ action: CaptureAction) -> some View {
        if let hotkey = settings.hotkeys[action], !hotkey.isNone {
            Text(hotkey.display).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
        }
    }

    private func seconds(_ title: String, _ value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 12))
            Spacer()
            ToolButton(icon: .minus, tooltip: nil) { value.wrappedValue = (value.wrappedValue - 1).clamped(to: range) }.help("Less")
            Text("\(value.wrappedValue) s").font(.system(size: 12, weight: .semibold).monospacedDigit()).frame(width: 34)
            ToolButton(icon: .plus, tooltip: nil) { value.wrappedValue = (value.wrappedValue + 1).clamped(to: range) }.help("More")
        }
    }

    private func footer(_ title: String, action: @escaping () -> Void) -> some View {
        HoverButton {
            dismiss()
            action()
        } label: { hovering in
            Text(title).font(.system(size: 12)).foregroundStyle(hovering ? Color.white : Theme.chromeText).frame(height: 22).contentShape(Rectangle())
        }
    }

    private var line: some View { Rectangle().fill(.white.opacity(0.1)).frame(height: 1) }
}
