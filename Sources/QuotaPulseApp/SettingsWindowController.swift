import AppKit
import QuotaPulseCore
import SwiftUI

/// Single reusable macOS Settings window controller with minimal idle memory footprint:
/// tears down its SwiftUI NSHostingController on close and recreates it cleanly on reopen.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private weak var store: MonitorStore?
    private let onQuit: () -> Void
    private var window: SettingsWindow?
    private var hasCenteredOnce = false

    init(store: MonitorStore, onQuit: @escaping () -> Void) {
        self.store = store
        self.onQuit = onQuit
        super.init()
    }

    func show() {
        guard let store else { return }
        store.syncLaunchAtLoginState()

        let win: SettingsWindow
        if let existing = window {
            win = existing
        } else {
            let created = SettingsWindow(
                contentRect: NSRect(x: 0, y: 0, width: SettingsView.preferredWidth, height: 520),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            created.isReleasedWhenClosed = false
            created.tabbingMode = .disallowed
            created.isMovableByWindowBackground = true
            created.titlebarAppearsTransparent = false
            created.delegate = self
            self.window = created
            win = created
        }

        win.title = L10n.settingsWindowTitle(store.resolvedLanguage)

        if win.contentViewController == nil {
            let hosting = NSHostingController(
                rootView: SettingsView(store: store, onQuit: onQuit)
            )
            hosting.sizingOptions = [.preferredContentSize]
            win.contentViewController = hosting

            let targetSize = hosting.sizeThatFits(
                in: NSSize(width: SettingsView.preferredWidth, height: 1200)
            )
            win.setContentSize(
                NSSize(width: SettingsView.preferredWidth, height: ceil(max(360, targetSize.height)))
            )
        }

        if !hasCenteredOnce {
            win.center()
            hasCenteredOnce = true
        }

        NSApp.activate()
        win.makeKeyAndOrderFront(nil)
    }

    func updateTitle() {
        guard let store, let window else { return }
        window.title = L10n.settingsWindowTitle(store.resolvedLanguage)
    }

    func close() {
        window?.close()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        store?.syncLaunchAtLoginState()
    }

    func windowWillClose(_ notification: Notification) {
        // Release SwiftUI hosting hierarchy and CoreAnimation backing buffers while closed.
        window?.contentViewController = nil
    }
}

/// Custom NSWindow ensuring standard macOS ⌘W closing (and silent ⌘, consumption) works reliably
/// even in LSUIElement accessory apps without a full application menu bar, regardless of Caps Lock.
private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "w":
                performClose(nil)
                return true
            case ",":
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
