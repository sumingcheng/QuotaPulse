import AppKit
import QuartzCore
import QuotaPulseCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSViewToolTipOwner {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var settingsController: SettingsWindowController?
    private var store: MonitorStore?
    private var wakeObserver: NSObjectProtocol?
    private var lastToolTipStyle: MenuBarStyle?
    private var lastToolTipUnit: MemoryDisplayUnit?
    private var registeredToolTipWidth: CGFloat = 0
    private var toolTipUpdatePending: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent duplicate menu bar icons if launched more than once (deterministic tie-break avoids mutual exit).
        if let bundleId = Bundle.main.bundleIdentifier {
            let current = NSRunningApplication.current
            let currentPID = current.processIdentifier
            let currentLaunch = current.launchDate ?? .distantFuture
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            let hasOlderInstance = running.contains { other in
                guard other.processIdentifier != currentPID, !other.isTerminated else { return false }
                let otherLaunch = other.launchDate ?? .distantFuture
                if otherLaunch != currentLaunch {
                    return otherLaunch < currentLaunch
                }
                return other.processIdentifier < currentPID
            }
            if hasOlderInstance {
                NSApp.terminate(nil)
                return
            }
        }

        // Pure menu bar accessory app (no Dock icon, no app menu takeover)
        NSApp.setActivationPolicy(.accessory)

        let store = MonitorStore()
        self.store = store
        self.settingsController = SettingsWindowController(store: store) {
            NSApp.terminate(nil)
        }

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "io.github.sumingcheng.QuotaPulse.statusItem"
        self.statusItem = statusItem

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityTitle("QuotaPulse")
        }

        store.onStatusBarNeedsUpdate = { [weak self] in
            self?.updateStatusBarTitle()
        }
        store.onAppearanceNeedsUpdate = { [weak self] appearance in
            self?.applyAppearance(appearance)
        }
        store.onLanguageDidChange = { [weak self] _ in
            self?.settingsController?.updateTitle()
        }

        applyAppearance(store.appAppearance)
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
        statusItem?.button?.removeAllToolTips()
        settingsController?.close()
        store?.stop()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    private func nsAppearance(for appearance: AppAppearance) -> NSAppearance? {
        switch appearance {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }

    private func applyAppearance(_ appearance: AppAppearance) {
        let target = nsAppearance(for: appearance)
        NSApp.appearance = target
        popover?.appearance = target
    }

    private func openSettings() {
        popover?.close()
        settingsController?.show()
    }

    private func updateStatusBarTitle() {
        guard let store, let button = statusItem?.button else { return }
        StatusBarRenderer.apply(
            to: button,
            system: store.system,
            providers: store.visibleQuotaProviders,
            style: store.menuBarStyle,
            memoryUnit: store.memoryUnit
        )
        // Register lazy tooltip tracking only on initial setup or when layout-affecting display settings change.
        // Never mutate `button.toolTip` on background timer ticks, which triggers an AppKit NSToolTipManager bug
        // where NSStatusBarButton tooltips pop up and follow the mouse cursor in the middle of the screen.
        if lastToolTipStyle != store.menuBarStyle
            || lastToolTipUnit != store.memoryUnit
            || (store.menuBarStyle != .icon && button.bounds.width > registeredToolTipWidth) {
            lastToolTipStyle = store.menuBarStyle
            lastToolTipUnit = store.memoryUnit
            scheduleToolTipRectUpdate()
        }
    }

    private func scheduleToolTipRectUpdate() {
        guard !toolTipUpdatePending else { return }
        toolTipUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.toolTipUpdatePending = false
            guard let store = self.store, let button = self.statusItem?.button else { return }
            button.window?.layoutIfNeeded()
            button.removeAllToolTips()
            let bounds = button.bounds
            let width: CGFloat = (store.menuBarStyle == .icon)
                ? max(bounds.width, 28)
                : max(bounds.width + 64, 360)
            let height = max(bounds.height, 24)
            self.registeredToolTipWidth = width
            button.addToolTip(
                NSRect(x: 0, y: 0, width: width, height: height),
                owner: self,
                userData: nil
            )
        }
    }

    func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        guard let store,
              popover?.isShown != true,
              let window = view.window,
              window.isVisible else {
            return ""
        }
        // Only emit a tooltip when the pointer is genuinely over our status item window in the menu bar.
        let buttonScreenRect = window.convertToScreen(view.convert(view.bounds, to: nil))
        let allowedRect = window.frame.union(buttonScreenRect).insetBy(dx: -1, dy: -1)
        guard view.bounds.contains(point),
              allowedRect.contains(NSEvent.mouseLocation) else {
            return ""
        }
        return PulseFormatting.menuBarSummaryText(
            system: store.system,
            providers: store.visibleQuotaProviders,
            style: .icon,
            memoryUnit: store.memoryUnit,
            language: store.resolvedLanguage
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
            created.delegate = self
            created.appearance = nsAppearance(for: store.appAppearance)
            created.contentSize = PopoverView.preferredCollapsedSize(for: store)

            let hosting = NSHostingController(
                rootView: PopoverView(
                    store: store,
                    onPreferredSizeChange: { [weak self] size in
                        self?.updatePopoverSize(size)
                    },
                    onOpenSettings: { [weak self] in
                        self?.openSettings()
                    }
                )
            )
            // Disable automatic NSHostingController sizing so AppKit & SwiftUI never fight during expansion.
            hosting.sizingOptions = []
            created.contentViewController = hosting
            self.popover = created
            pop = created
        }

        store.setPopoverOpen(true)
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()
        pop.contentViewController?.view.window?.makeKey()
    }

    private func updatePopoverSize(_ target: CGSize) {
        let clampedW = max(160, min(620, ceil(target.width)))
        let clampedH = max(92, min(420, ceil(target.height)))
        DispatchQueue.main.async { [weak self] in
            guard let self, let pop = self.popover else { return }
            let cur = pop.contentSize
            guard abs(cur.width - clampedW) > 0.5 || abs(cur.height - clampedH) > 0.5 else { return }

            let targetSize = NSSize(width: clampedW, height: clampedH)
            if pop.isShown {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    ctx.allowsImplicitAnimation = true
                    pop.contentSize = targetSize
                }
            } else {
                pop.contentSize = targetSize
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        store?.setPopoverOpen(false)
        // Release the hidden SwiftUI NSHostingController + CoreAnimation buffers while closed
        // so idle RSS stays minimal and zero SwiftUI body updates fire in the background.
        popover = nil
    }

    private func showContextMenu(anchor button: NSStatusBarButton) {
        popover?.performClose(nil)
        guard let store else { return }
        store.syncLaunchAtLoginState()
        let lang = store.resolvedLanguage

        let menu = NSMenu()

        let settingsItem = NSMenuItem(
            title: L10n.settingsMenuTitle(lang),
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let styleSubmenu = NSMenu()
        for style in MenuBarStyle.allCases {
            let item = NSMenuItem(
                title: L10n.menuBarStyleOption(style, lang),
                action: #selector(menuSelectStyle(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = style.rawValue
            item.state = (store.menuBarStyle == style) ? .on : .off
            styleSubmenu.addItem(item)
        }
        let styleParent = NSMenuItem(title: L10n.menuBarStyleTitle(lang), action: nil, keyEquivalent: "")
        styleParent.submenu = styleSubmenu
        menu.addItem(styleParent)

        let unitItem = NSMenuItem(
            title: L10n.toggleMemoryUnitTitle(current: store.memoryUnit, lang),
            action: #selector(menuToggleMemoryUnit),
            keyEquivalent: ""
        )
        unitItem.target = self
        menu.addItem(unitItem)

        let intervalSubmenu = NSMenu()
        for interval in QuotaRefreshInterval.allCases {
            let item = NSMenuItem(
                title: L10n.refreshIntervalOption(interval, lang),
                action: #selector(menuSelectInterval(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = interval.rawValue
            item.state = (store.quotaInterval == interval) ? .on : .off
            intervalSubmenu.addItem(item)
        }
        let intervalParent = NSMenuItem(title: L10n.refreshIntervalTitle(lang), action: nil, keyEquivalent: "")
        intervalParent.submenu = intervalSubmenu
        menu.addItem(intervalParent)

        let langSubmenu = NSMenu()
        for option in AppLanguage.allCases {
            let item = NSMenuItem(
                title: L10n.languageOption(option, lang),
                action: #selector(menuSelectLanguage(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = option.rawValue
            item.state = (store.appLanguage == option) ? .on : .off
            langSubmenu.addItem(item)
        }
        let langParent = NSMenuItem(title: L10n.languageMenuTitle(lang), action: nil, keyEquivalent: "")
        langParent.submenu = langSubmenu
        menu.addItem(langParent)

        let appearanceSubmenu = NSMenu()
        for option in AppAppearance.allCases {
            let item = NSMenuItem(
                title: L10n.appearanceOption(option, lang),
                action: #selector(menuSelectAppearance(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = option.rawValue
            item.state = (store.appAppearance == option) ? .on : .off
            appearanceSubmenu.addItem(item)
        }
        let appearanceParent = NSMenuItem(title: L10n.appearanceTitle(lang), action: nil, keyEquivalent: "")
        appearanceParent.submenu = appearanceSubmenu
        menu.addItem(appearanceParent)

        let loginTitle: String = (store.launchAtLoginStatus == .requiresApproval)
            ? L10n.launchAtLoginApprovalTitle(lang)
            : L10n.launchAtLoginTitle(lang)
        let loginItem = NSMenuItem(
            title: loginTitle,
            action: #selector(menuToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        switch store.launchAtLoginStatus {
        case .enabled:
            loginItem.state = .on
        case .requiresApproval:
            loginItem.state = .mixed
        default:
            loginItem.state = .off
        }
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.quitTitle(lang), action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuOpenSettings() {
        openSettings()
    }

    @objc private func menuSelectStyle(_ sender: NSMenuItem) {
        guard let store, let raw = sender.representedObject as? String, let style = MenuBarStyle(rawValue: raw) else { return }
        store.menuBarStyle = style
    }

    @objc private func menuToggleMemoryUnit() {
        guard let store else { return }
        store.memoryUnit = (store.memoryUnit == .percent) ? .gigabytes : .percent
    }

    @objc private func menuSelectInterval(_ sender: NSMenuItem) {
        guard let store, let raw = sender.representedObject as? Int, let interval = QuotaRefreshInterval(rawValue: raw) else { return }
        store.quotaInterval = interval
    }

    @objc private func menuSelectLanguage(_ sender: NSMenuItem) {
        guard let store, let raw = sender.representedObject as? String, let lang = AppLanguage(rawValue: raw) else { return }
        store.appLanguage = lang
    }

    @objc private func menuSelectAppearance(_ sender: NSMenuItem) {
        guard let store, let raw = sender.representedObject as? String, let appearance = AppAppearance(rawValue: raw) else { return }
        store.appAppearance = appearance
    }

    @objc private func menuToggleLaunchAtLogin() {
        guard let store else { return }
        let lang = store.resolvedLanguage
        if !store.toggleLaunchAtLogin() {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L10n.launchAtLoginErrorAlertTitle(lang)
            alert.informativeText = L10n.launchAtLoginErrorAlertBody(lang)
            alert.addButton(withTitle: L10n.openLoginItemsTitle(lang))
            alert.addButton(withTitle: L10n.okButtonTitle(lang))
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn {
                SMAppService.openSystemSettingsLoginItems()
            }
        }
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
