import AppKit
import BeaconCore
import SwiftUI

private struct StatusRenderKey: Equatable {
    let symbolName: String
    let title: String
    let isActive: Bool
    let isPaused: Bool
}

@main
@MainActor
final class ActiveBeaconAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var engine: BeaconEngine?
    private var socketServer: ControlSocketServer?
    private var uiRefreshTimer: Timer?
    private var lastRenderedStatusKey: StatusRenderKey?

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

        setupStatusItem()
        setupPopover()
        updateStatusItem()
        syncRefreshTimer()
    }

    func applicationWillTerminate(_ notification: Notification) {
        uiRefreshTimer?.invalidate()
        uiRefreshTimer = nil
        popover?.contentViewController = nil
        engine?.deactivate()
        socketServer?.stop()
    }

    func popoverWillShow(_ notification: Notification) {
        engine?.setForegroundUIActive(true)
        engine?.refreshStatus()
        syncRefreshTimer()
    }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        engine?.setForegroundUIActive(false)
        syncRefreshTimer()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }
        self.statusItem = item
    }

    private func setupPopover() {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        self.popover = popover
    }

    private func syncRefreshTimer() {
        let needsIdlePopoverTimer = (popover?.isShown == true) && (engine?.isActive == false)
        if needsIdlePopoverTimer {
            guard uiRefreshTimer == nil else { return }
            uiRefreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.engine?.refreshStatus()
                }
            }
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
            symbolName = "bolt.circle.fill"
            tooltip = "Active Beacon: Activo (manteniendo Teams disponible)"
            paletteColors = [.white, .systemGreen]
            isTemplate = false
            if let remaining = engine.remainingSeconds(), remaining > 0 {
                title = " " + DurationParser.formatCompactRemaining(remaining)
            }
        } else {
            symbolName = "dot.radiowaves.left.and.right"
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
        let isRightClick = event?.type == .rightMouseUp
        let isOptionClick = event?.modifierFlags.contains(.option) == true

        if isRightClick || isOptionClick {
            popover?.performClose(sender)
            engine.toggle()
            return
        }

        guard let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            engine.refreshStatus()
            popover.contentViewController = NSHostingController(
                rootView: PopoverView(engine: engine) {
                    NSApp.terminate(nil)
                }
            )
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }
}
