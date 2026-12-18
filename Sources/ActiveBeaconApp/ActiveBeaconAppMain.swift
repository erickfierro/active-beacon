import AppKit
import BeaconCore
import QuartzCore
import SwiftUI

private struct StatusRenderKey: Equatable {
    let symbolName: String
    let title: String
    let isActive: Bool
    let isPaused: Bool
}

@MainActor
private final class FloatingPopoverPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    convenience init() {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: 336, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

@MainActor
private let clearLayerBackgroundColor = NSColor.clear.cgColor

@MainActor
private final class ClearHostingController<Content: View>: NSHostingController<Content> {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.wantsLayer = true
        view.layer?.backgroundColor = clearLayerBackgroundColor
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if !view.wantsLayer {
            view.wantsLayer = true
        }
        if view.layer?.backgroundColor != clearLayerBackgroundColor {
            view.layer?.backgroundColor = clearLayerBackgroundColor
        }
    }
}

@main
@MainActor
final class ActiveBeaconAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var panel: FloatingPopoverPanel?
    private var settingsWindow: NSWindow?
    private var lastSettingsWindowOrigin: NSPoint?
    private var globalClickMonitor: Any?
    private var anchorTopY: CGFloat = 0
    private var anchorCenterX: CGFloat = 0
    private var anchorScreen: NSScreen?
    private var engine: BeaconEngine?
    private var socketServer: ControlSocketServer?
    private var uiRefreshTimer: Timer?
    private var lastRenderedStatusKey: StatusRenderKey?
    private var isPopoverOpen = false
    private var lastOutsideCloseUptime: TimeInterval?
    private var panelTransitionID: UInt64 = 0
    private var isInitialLayout = false
    private var latestContentHeight: CGFloat = 0
    private var pendingShrinkTask: Task<Void, Never>?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = ActiveBeaconAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let engine = BeaconEngine()
        self.engine = engine

        engine.onStateChanged = { [weak self] in
            self?.updateStatusItem()
            self?.syncRefreshTimer()
        }
        engine.onTick = { [weak self] in
            self?.updateStatusItem()
        }
        engine.onQuitRequested = {
            NSApp.terminate(nil)
        }

        let server = ControlSocketServer { request in
            await MainActor.run {
                engine.handleControlRequest(request)
            }
        }

        do {
            try server.start()
            self.socketServer = server
        } catch ControlSocketError.alreadyRunning {
            // Another instance is already running; exit quietly so we don't duplicate the menu bar item.
            NSApp.terminate(nil)
            return
        } catch {
            NSLog("ActiveBeacon: failed to start control socket server: %@", error.localizedDescription)
        }

        setupMainMenu()
        setupStatusItem()
        setupPanel()
        updateStatusItem()
        syncRefreshTimer()
    }

    func applicationWillTerminate(_ notification: Notification) {
        uiRefreshTimer?.invalidate()
        uiRefreshTimer = nil
        closePanel(fromOutside: false, animated: false)
        settingsWindow?.close()
        engine?.deactivate()
        socketServer?.stop()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === panel else { return }
        if let buttonFrame = statusItem?.button?.window?.frame,
           buttonFrame.contains(NSEvent.mouseLocation) {
            return
        }
        Task { @MainActor [weak self] in
            guard let self, self.isPopoverOpen else { return }
            if NSApp.isActive,
               let keyWindow = NSApp.keyWindow,
               keyWindow === self.panel || keyWindow === self.settingsWindow {
                return
            }
            if let settingsWindow = self.settingsWindow,
               settingsWindow.isVisible,
               settingsWindow.frame.contains(NSEvent.mouseLocation) {
                return
            }
            self.closePanel(fromOutside: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow,
              closedWindow === settingsWindow else { return }
        lastSettingsWindowOrigin = closedWindow.frame.origin
        closedWindow.delegate = nil
        closedWindow.contentViewController = nil
        settingsWindow = nil
        if isPopoverOpen, NSApp.isActive {
            panel?.makeKey()
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Active Beacon")
        let settingsItem = NSMenuItem(
            title: "Ajustes…",
            action: #selector(openSettingsWindow),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            NSMenuItem(
                title: "Salir de Active Beacon",
                action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q"
            )
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Ventana")
        windowMenu.addItem(
            NSMenuItem(
                title: "Cerrar ventana",
                action: #selector(NSWindow.performClose(_:)),
                keyEquivalent: "w"
            )
        )
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettingsWindow() {
        guard let engine else { return }

        engine.refreshStatus()

        if let settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
            clearInitialFocus(in: settingsWindow)
            return
        }

        let controller = NSHostingController(rootView: SettingsWindowView(engine: engine))
        controller.sizingOptions = [.preferredContentSize]

        let window = NSWindow(contentViewController: controller)
        window.title = "Ajustes"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        window.delegate = self
        if let origin = lastSettingsWindowOrigin {
            window.setFrameOrigin(origin)
        } else {
            window.center()
        }

        settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        clearInitialFocus(in: window)
    }

    private func clearInitialFocus(in window: NSWindow) {
        window.makeFirstResponder(nil)
        Task { @MainActor [weak window] in
            window?.makeFirstResponder(nil)
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }
        self.statusItem = item
    }

    private func setupPanel() {
        let panel = FloatingPopoverPanel()
        panel.delegate = self
        panel.onEscape = { [weak self] in
            self?.closePanel()
        }
        self.panel = panel
    }

    private func openPanel(relativeTo button: NSStatusBarButton) {
        guard let engine, let panel, let buttonWindow = button.window else { return }

        panelTransitionID &+= 1
        pendingShrinkTask?.cancel()
        pendingShrinkTask = nil
        panel.ignoresMouseEvents = false

        engine.setForegroundUIActive(true)
        engine.refreshStatus()

        isInitialLayout = true
        latestContentHeight = 0

        let controller = ClearHostingController(
            rootView: PopoverView(
                engine: engine,
                onOpenSettings: { [weak self] in
                    self?.openSettingsWindow()
                },
                onQuit: {
                    NSApp.terminate(nil)
                },
                onContentHeightChange: { [weak self] height in
                    self?.handlePanelHeightChange(height)
                }
            )
        )
        controller.sizingOptions = []
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRect = buttonWindow.convertToScreen(buttonRectInWindow)
        anchorTopY = buttonRect.minY
        anchorCenterX = buttonRect.midX
        anchorScreen = buttonWindow.screen ?? NSScreen.main

        panel.contentViewController = controller
        panel.setFrame(
            NSRect(x: 0, y: 0, width: ceil(PopoverView.hostingWidth), height: 700),
            display: false
        )
        controller.view.layoutSubtreeIfNeeded()
        isInitialLayout = false
        applyPanelFrame(height: max(latestContentHeight, 120))

        isPopoverOpen = true
        syncRefreshTimer()

        if let existingMonitor = globalClickMonitor {
            NSEvent.removeMonitor(existingMonitor)
            globalClickMonitor = nil
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let buttonFrame = self.statusItem?.button?.window?.frame,
                   buttonFrame.contains(NSEvent.mouseLocation) {
                    return
                }
                if let settingsWindow = self.settingsWindow,
                   settingsWindow.isVisible,
                   settingsWindow.frame.contains(NSEvent.mouseLocation) {
                    return
                }
                self.closePanel(fromOutside: true)
            }
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func handlePanelHeightChange(_ newHeight: CGFloat) {
        latestContentHeight = newHeight
        guard !isInitialLayout, isPopoverOpen, let panel else { return }

        let targetHeight = ceil(newHeight)
        let currentHeight = panel.frame.height
        guard abs(targetHeight - currentHeight) > 0.5 else {
            pendingShrinkTask?.cancel()
            pendingShrinkTask = nil
            return
        }

        if targetHeight > currentHeight {
            pendingShrinkTask?.cancel()
            pendingShrinkTask = nil
            applyPanelFrame(height: targetHeight)
            return
        }

        pendingShrinkTask?.cancel()
        pendingShrinkTask = nil

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            applyPanelFrame(height: targetHeight)
            return
        }

        let transitionID = panelTransitionID
        pendingShrinkTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled,
                  let self,
                  self.isPopoverOpen,
                  self.panelTransitionID == transitionID else {
                return
            }
            self.applyPanelFrame(height: ceil(self.latestContentHeight))
            self.pendingShrinkTask = nil
        }
    }

    private func applyPanelFrame(height: CGFloat) {
        guard let panel, height > 0 else { return }

        let panelWidth = ceil(PopoverView.hostingWidth)
        var targetHeight = ceil(height)
        var originX = round(anchorCenterX - panelWidth / 2)

        if let visibleFrame = (anchorScreen ?? NSScreen.main)?.visibleFrame {
            let minX = visibleFrame.minX + 8 - PopoverView.shadowInsets.leading
            let maxX = visibleFrame.maxX - panelWidth - 8 + PopoverView.shadowInsets.trailing
            originX = min(max(originX, minX), max(minX, maxX))
            let maxHeight = max(120, anchorTopY - visibleFrame.minY)
            targetHeight = min(targetHeight, maxHeight)
        }

        let originY = round(anchorTopY - targetHeight)
        let targetFrame = NSRect(
            x: originX,
            y: originY,
            width: panelWidth,
            height: targetHeight
        )

        if abs(panel.frame.origin.x - targetFrame.origin.x) > 0.5 ||
            abs(panel.frame.origin.y - targetFrame.origin.y) > 0.5 ||
            abs(panel.frame.width - targetFrame.width) > 0.5 ||
            abs(panel.frame.height - targetFrame.height) > 0.5 {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func closePanel(fromOutside: Bool = false, animated: Bool = true) {
        guard isPopoverOpen || (!animated && panel?.isVisible == true) else { return }

        panelTransitionID &+= 1
        pendingShrinkTask?.cancel()
        pendingShrinkTask = nil
        let transitionID = panelTransitionID

        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }

        isPopoverOpen = false
        lastOutsideCloseUptime = fromOutside ? ProcessInfo.processInfo.systemUptime : nil
        engine?.setForegroundUIActive(false)
        syncRefreshTimer()

        guard let panel else { return }

        if !animated || !panel.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.ignoresMouseEvents = false
            panel.orderOut(nil)
            panel.contentViewController = nil
            panel.alphaValue = 1
            return
        }

        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.panelTransitionID == transitionID else { return }
                self.panel?.orderOut(nil)
                self.panel?.contentViewController = nil
                self.panel?.alphaValue = 1
                self.panel?.ignoresMouseEvents = false
            }
        })
    }

    private func syncRefreshTimer() {
        let needsAccessibilityPoll = isPopoverOpen
            && (engine?.isActive == false)
            && (engine?.accessibilityGranted == false)
        if needsAccessibilityPoll {
            guard uiRefreshTimer == nil else { return }
            let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.engine?.refreshAccessibilityStatus()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            uiRefreshTimer = timer
        } else {
            uiRefreshTimer?.invalidate()
            uiRefreshTimer = nil
        }
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button, let engine else { return }

        let symbolName: String
        let tooltip: String
        let paletteColors: [NSColor]?
        let isTemplate: Bool
        var title = ""

        if engine.isPausedForScreenLock {
            symbolName = "pause.circle.fill"
            tooltip = "Active Beacon: Pausado (pantalla bloqueada)"
            paletteColors = [.white, .systemOrange]
            isTemplate = false
        } else if engine.isPausedForTeamsNotRunning {
            symbolName = "pause.circle.fill"
            tooltip = "Active Beacon: Pausado (Microsoft Teams no está abierto)"
            paletteColors = [.white, .systemOrange]
            isTemplate = false
        } else if engine.isActive {
            symbolName = "cup.and.saucer.fill"
            tooltip = "Active Beacon: Activo (manteniendo Teams disponible)"
            paletteColors = [BeaconPalette.activeGreenNS, BeaconPalette.activeGreenNS]
            isTemplate = false
            if let remaining = engine.remainingSeconds(), remaining > 0 {
                title = " " + DurationParser.formatCompactRemaining(remaining)
            }
        } else {
            symbolName = "cup.and.saucer"
            tooltip = "Active Beacon: Inactivo (clic para abrir, clic derecho para activar)"
            paletteColors = nil
            isTemplate = true
        }

        let renderKey = StatusRenderKey(
            symbolName: symbolName,
            title: title,
            isActive: engine.isActive,
            isPaused: engine.isEffectivelyPaused
        )
        guard renderKey != lastRenderedStatusKey else {
            return
        }
        lastRenderedStatusKey = renderKey

        var image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)
        if let paletteColors {
            image = image?.withSymbolConfiguration(.init(paletteColors: paletteColors))
        }
        image?.isTemplate = isTemplate

        button.contentTintColor = nil
        button.image = image
        button.title = title
        button.toolTip = tooltip
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let engine else { return }
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseDown || event?.type == .rightMouseUp
        let isOptionClick = event?.modifierFlags.contains(.option) == true

        if isRightClick || isOptionClick {
            closePanel()
            engine.toggle()
            return
        }

        if isPopoverOpen {
            closePanel(fromOutside: false)
        } else if let closedAt = lastOutsideCloseUptime,
                  ProcessInfo.processInfo.systemUptime - closedAt < 0.25 {
            lastOutsideCloseUptime = nil
        } else {
            lastOutsideCloseUptime = nil
            openPanel(relativeTo: sender)
        }
    }
}
