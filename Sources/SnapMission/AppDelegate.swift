import AppKit
import SwiftUI

/// メニューバーアイコン、設定ポップオーバー／ウィンドウ、ホットコーナー監視、オーバーレイを統括する AppDelegate
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var settingsWindow: NSWindow?

    private let dockManager = DockHotCornerManager()
    private lazy var appState = AppState(dockManager: dockManager)
    private let windowScanner = WindowScanner()
    private var overlayController: OverlayController!
    private var hotCornerMonitor: HotCornerMonitor!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        overlayController = OverlayController(
            appState: appState,
            windowScanner: windowScanner,
            onOpenSettings: { [weak self] in
                self?.openSettingsWindowOrPopover()
            }
        )

        hotCornerMonitor = HotCornerMonitor(appState: appState) { [weak self] screen in
            self?.closePopoverIfShown()
            self?.overlayController.toggleOverlay(on: screen)
        }

        setupStatusItem()
        setupPopover()

        hotCornerMonitor.start()
        windowScanner.startBackgroundWarming { [weak self] in
            self?.appState.isOverlayVisible ?? false
        }
        appState.promptScreenCaptureOnFirstLaunchIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotCornerMonitor.stop()
        windowScanner.stopBackgroundWarming()
    }

    // MARK: - メニューバーアイテム＆設定UI

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "rectangle.3.group.fill", accessibilityDescription: "SnapMission")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "SnapMission — 爆速カスタムミッションコントロール"
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func setupPopover() {
        let popover = NSPopover()
        popover.contentSize = NSSize(width: 440, height: 660)
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: makeSettingsView()
        )
        self.popover = popover
    }

    private func makeSettingsView() -> SettingsView {
        SettingsView(
            appState: appState,
            dockManager: dockManager,
            onPreviewOverlay: { [weak self] in
                self?.triggerOverlayFromSettings()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
    }

    @objc private func handleStatusBarClick(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextMenu()
            return
        }
        togglePopover()
    }

    private func showContextMenu() {
        let menu = NSMenu()

        let previewItem = NSMenuItem(
            title: "オーバーレイを開く (⌃⌥M)",
            action: #selector(menuTriggerOverlay),
            keyEquivalent: ""
        )
        previewItem.target = self
        menu.addItem(previewItem)

        let settingsItem = NSMenuItem(
            title: "設定を開く...",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "SnapMission を終了",
            action: #selector(menuQuitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuTriggerOverlay() {
        closePopoverIfShown()
        overlayController.toggleOverlay()
    }

    @objc private func menuOpenSettings() {
        openSettingsWindowOrPopover()
    }

    @objc private func menuQuitApp() {
        NSApp.terminate(nil)
    }

    private func togglePopover() {
        appState.refreshPermissions()
        dockManager.reloadNativeCorners()

        if popover.isShown {
            popover.performClose(nil)
            return
        }

        if let button = statusItem.button, isStatusButtonVisible(button) {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        } else {
            openSettingsWindow()
        }
    }

    private func openSettingsWindowOrPopover() {
        appState.refreshPermissions()
        dockManager.reloadNativeCorners()

        if let button = statusItem.button, isStatusButtonVisible(button) {
            if !popover.isShown {
                NSApp.activate(ignoringOtherApps: true)
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            }
        } else {
            openSettingsWindow()
        }
    }

    private func closePopoverIfShown() {
        if popover.isShown {
            popover.performClose(nil)
        }
        if let settingsWindow, settingsWindow.isVisible {
            settingsWindow.orderOut(nil)
        }
    }

    private func triggerOverlayFromSettings() {
        closePopoverIfShown()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.overlayController.toggleOverlay()
        }
    }

    private func isStatusButtonVisible(_ button: NSStatusBarButton) -> Bool {
        guard let window = button.window else { return false }
        let frame = window.frame
        guard frame.width > 0 else { return false }
        // ノッチやメニューバー溢れで画面左側に押し出されていないか簡易チェック
        if let screen = window.screen {
            if let auxLeft = screen.auxiliaryTopLeftArea,
               frame.maxX <= auxLeft.maxX + 2 {
                return false
            }
        }
        return frame.minX >= 0
    }

    private func openSettingsWindow() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 440, height: 660),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "SnapMission 設定"
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.contentViewController = NSHostingController(rootView: makeSettingsView())
            self.settingsWindow = window
        }

        guard let window = settingsWindow else { return }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
