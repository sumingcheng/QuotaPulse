import AppKit
import QuotaPulseCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var store: MonitorStore?
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent duplicate menu bar icons if launched more than once
        if let bundleId = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            if running.count > 1 {
                NSApp.terminate(nil)
                return
            }
        }

        // Pure menu bar accessory app (no Dock icon, no app menu takeover)
        NSApp.setActivationPolicy(.accessory)

        let store = MonitorStore()
        self.store = store

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "QuotaPulse — CPU · 内存 · agy · codex"
        }

        store.onStatusBarNeedsUpdate = { [weak self] in
            self?.updateStatusBarTitle()
        }

        updateStatusBarTitle()
        store.start()

        if CommandLine.arguments.contains("--show-popover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, let button = self.statusItem?.button else { return }
                self.togglePopover(anchor: button)
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.store?.handleSystemWake()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.stop()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    private func updateStatusBarTitle() {
        guard let store, let button = statusItem?.button else { return }
        StatusBarRenderer.apply(
            to: button,
            system: store.system,
            agy: store.agy,
            codex: store.codex,
            style: store.menuBarStyle,
            memoryUnit: store.memoryUnit
        )
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(anchor: sender)
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu(anchor: sender)
        } else {
            togglePopover(anchor: sender)
        }
    }

    private func togglePopover(anchor button: NSStatusBarButton) {
        if let existing = popover, existing.isShown {
            existing.performClose(nil)
            return
        }

        guard let store else { return }
        let pop: NSPopover
        if let existing = popover {
            pop = existing
        } else {
            let created = NSPopover()
            created.behavior = .transient
            created.animates = true
            let hosting = NSHostingController(
                rootView: PopoverView(store: store, onQuit: {
                    NSApp.terminate(nil)
                })
            )
            hosting.sizingOptions = [.preferredContentSize]
            created.contentViewController = hosting
            self.popover = created
            pop = created
        }

        store.refreshQuotasIfStale(maxAge: 45)
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        pop.contentViewController?.view.window?.makeKey()
    }

    private func showContextMenu(anchor button: NSStatusBarButton) {
        popover?.performClose(nil)
        guard let store else { return }

        let menu = NSMenu()

        let refreshItem = NSMenuItem(title: "立即刷新额度", action: #selector(menuRefreshQuotas), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        let styleSubmenu = NSMenu()
        for style in MenuBarStyle.allCases {
            let item = NSMenuItem(title: style.displayName, action: #selector(menuSelectStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = (store.menuBarStyle == style) ? .on : .off
            styleSubmenu.addItem(item)
        }
        let styleParent = NSMenuItem(title: "菜单栏样式", action: nil, keyEquivalent: "")
        styleParent.submenu = styleSubmenu
        menu.addItem(styleParent)

        let toggleUnitTitle = store.memoryUnit == .percent ? "内存改为显示 GB" : "内存改为显示百分比"
        let unitItem = NSMenuItem(title: toggleUnitTitle, action: #selector(menuToggleMemoryUnit), keyEquivalent: "")
        unitItem.target = self
        menu.addItem(unitItem)

        let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(menuToggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = store.launchAtLogin ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 QuotaPulse", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuRefreshQuotas() {
        store?.refreshQuotasNow()
    }

    @objc private func menuSelectStyle(_ sender: NSMenuItem) {
        guard let store, let raw = sender.representedObject as? String, let style = MenuBarStyle(rawValue: raw) else { return }
        store.menuBarStyle = style
    }

    @objc private func menuToggleMemoryUnit() {
        guard let store else { return }
        store.memoryUnit = (store.memoryUnit == .percent) ? .gigabytes : .percent
    }

    @objc private func menuToggleLaunchAtLogin() {
        guard let store else { return }
        store.setLaunchAtLogin(!store.launchAtLogin)
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
