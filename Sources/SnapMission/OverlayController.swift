import AppKit
import SwiftUI

/// キー入力を受け取れるボーダーレスフルスクリーン用 NSPanel
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// プリウォーム済み NSPanel を制御し、即時(0ms)および超速イージング開閉を統括するコントローラー
@MainActor
final class OverlayController {
    private let appState: AppState
    private let windowScanner: WindowScanner
    private let onOpenSettings: () -> Void

    private var panel: OverlayPanel!
    private var keyMonitor: Any?
    private var previousFrontmostApp: NSRunningApplication?
    private var transitionGeneration: UInt64 = 0
    private var isClosing: Bool = false

    private let selfPID = ProcessInfo.processInfo.processIdentifier

    init(appState: AppState, windowScanner: WindowScanner, onOpenSettings: @escaping () -> Void) {
        self.appState = appState
        self.windowScanner = windowScanner
        self.onOpenSettings = onOpenSettings
        setupPrewarmedPanel()
    }

    private func setupPrewarmedPanel() {
        let initialFrame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = OverlayPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none

        let rootView = OverlayView(
            appState: appState,
            onSelectWindow: { [weak self] item in
                self?.selectWindow(item)
            },
            onCloseWindow: { [weak self] item in
                self?.closeWindowFromOverlay(item)
            },
            onDismiss: { [weak self] in
                self?.dismissOverlay(restorePreviousApp: true)
            },
            onOpenSettings: { [weak self] in
                self?.onOpenSettings()
            }
        )
        panel.contentViewController = NSHostingController(rootView: rootView)
        self.panel = panel
    }

    /// オーバーレイの表示/非表示をトグルする
    func toggleOverlay(on screen: NSScreen? = nil) {
        if appState.isOverlayVisible && !isClosing {
            dismissOverlay(restorePreviousApp: true)
        } else {
            let targetScreen = screen
                ?? NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
                ?? NSScreen.main
                ?? NSScreen.screens.first
            if let targetScreen {
                showOverlay(on: targetScreen)
            }
        }
    }

    /// オーバーレイを指定スクリーンに展開する
    func showOverlay(on screen: NSScreen) {
        transitionGeneration &+= 1
        let gen = transitionGeneration
        isClosing = false

        if let frontApp = NSWorkspace.shared.frontmostApplication,
           frontApp.processIdentifier != selfPID {
            previousFrontmostApp = frontApp
        }

        appState.refreshPermissions()
        appState.updateWallpaperIfNeeded(for: screen)

        let rawItems = windowScanner.fetchWindowsSync(targetScreen: screen)
        let laidOutItems = LayoutEngine.computeLayout(for: rawItems, in: screen.frame.size)

        appState.overlayScreenSize = screen.frame.size
        appState.searchQuery = ""
        appState.selectedIndex = laidOutItems.isEmpty ? nil : 0
        appState.windows = laidOutItems

        panel.ignoresMouseEvents = false
        panel.setFrame(screen.frame, display: true)

        let duration = appState.effectiveDurationSeconds
        if duration <= 0.001 {
            // 即時モード (0ms・完全ノーアニメーション)
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                appState.isLayoutExpanded = true
                appState.backdropVisible = true
            }
            appState.isOverlayVisible = true
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            // 超速イージングモード：まず各カードの初期矩形＝元のデスクトップ位置にノーアニメ配置
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                appState.isLayoutExpanded = false
                appState.backdropVisible = false
            }
            appState.isOverlayVisible = true
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)

            // 次フレームで Expo-Out 高速イージングによりグリッド位置へスパッと展開
            DispatchQueue.main.async { [weak self] in
                guard let self, self.transitionGeneration == gen else { return }
                withAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: duration)) {
                    self.appState.isLayoutExpanded = true
                    self.appState.backdropVisible = true
                }
            }
        }

        installKeyMonitor()

        // 最新サムネイルをバックグラウンド並列で取得し順次差し替え
        let windowIDs = laidOutItems.map(\.windowID)
        windowScanner.refreshThumbnailsAsync(for: windowIDs) { [weak self] captured, granted, titles in
            guard let self else { return }
            if granted {
                self.appState.hasScreenRecordingPermission = true
            }
            guard self.appState.isOverlayVisible else { return }
            var current = self.appState.windows
            var updated = false
            for idx in current.indices {
                let wid = current[idx].windowID
                if let newImg = captured[wid] {
                    current[idx].thumbnail = newImg
                    updated = true
                }
                if let betterTitle = titles[wid],
                   !betterTitle.isEmpty,
                   (current[idx].windowTitle.isEmpty || current[idx].windowTitle == current[idx].appName) {
                    current[idx].windowTitle = betterTitle
                    updated = true
                }
            }
            if updated {
                self.appState.windows = current
            }
        }
    }

    /// 選択したウィンドウを最前面へ切り替えてオーバーレイを閉じる
    func selectWindow(_ item: WindowItem) {
        guard !isClosing else { return }
        transitionGeneration &+= 1
        let gen = transitionGeneration
        isClosing = true

        removeKeyMonitor()
        appState.isOverlayVisible = false
        panel.ignoresMouseEvents = true

        // 先に選択対象ウィンドウをアクティブ化することで体感の切替ラグをゼロにする
        windowScanner.activateWindow(item)

        let duration = appState.effectiveDurationSeconds
        if duration <= 0.001 {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                appState.isLayoutExpanded = false
                appState.backdropVisible = false
            }
            panel.orderOut(nil)
            isClosing = false
        } else {
            let closeDuration = max(0.03, duration * 0.65)
            withAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: closeDuration)) {
                appState.isLayoutExpanded = false
                appState.backdropVisible = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + closeDuration + 0.02) { [weak self] in
                guard let self, self.transitionGeneration == gen else { return }
                self.panel.orderOut(nil)
                self.isClosing = false
            }
        }
    }

    /// ウィンドウ選択せずにオーバーレイを閉じる
    func dismissOverlay(restorePreviousApp: Bool) {
        guard appState.isOverlayVisible || panel.isVisible else { return }
        transitionGeneration &+= 1
        let gen = transitionGeneration
        isClosing = true

        removeKeyMonitor()
        appState.isOverlayVisible = false
        panel.ignoresMouseEvents = true

        if restorePreviousApp, let prev = previousFrontmostApp, !prev.isTerminated {
            prev.activate()
        }

        let duration = appState.effectiveDurationSeconds
        if duration <= 0.001 {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                appState.isLayoutExpanded = false
                appState.backdropVisible = false
            }
            panel.orderOut(nil)
            isClosing = false
        } else {
            let closeDuration = max(0.03, duration * 0.65)
            withAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: closeDuration)) {
                appState.isLayoutExpanded = false
                appState.backdropVisible = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + closeDuration + 0.02) { [weak self] in
                guard let self, self.transitionGeneration == gen else { return }
                self.panel.orderOut(nil)
                self.isClosing = false
            }
        }
    }

    private func closeWindowFromOverlay(_ item: WindowItem) {
        guard windowScanner.closeWindow(item) else { return }
        let remaining = appState.windows.filter { $0.windowID != item.windowID }
        let laidOut = LayoutEngine.computeLayout(for: remaining, in: appState.overlayScreenSize)
        withAnimation(.timingCurve(0.16, 1.0, 0.3, 1.0, duration: max(0.08, appState.effectiveDurationSeconds))) {
            appState.windows = laidOut
        }
        if laidOut.isEmpty {
            appState.selectedIndex = nil
        } else if let idx = appState.selectedIndex {
            appState.selectedIndex = min(idx, laidOut.count - 1)
        }
    }

    // MARK: - キーボードナビゲーション

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.appState.isOverlayVisible else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        let items = currentDisplayedItems()

        switch event.keyCode {
        case 53: // Esc
            dismissOverlay(restorePreviousApp: true)
            return nil

        case 36, 76: // Return / Enter
            if let idx = appState.selectedIndex, items.indices.contains(idx) {
                selectWindow(items[idx])
            } else if let first = items.first {
                selectWindow(first)
            } else {
                dismissOverlay(restorePreviousApp: true)
            }
            return nil

        case 123: // Left Arrow
            moveSelection(delta: -1, total: items.count)
            return nil

        case 124: // Right Arrow
            moveSelection(delta: 1, total: items.count)
            return nil

        case 126: // Up Arrow
            moveSelection(delta: -1, total: items.count)
            return nil

        case 125: // Down Arrow
            moveSelection(delta: 1, total: items.count)
            return nil

        default:
            break
        }

        // 数字キー 1〜9 で即時選択（検索欄が空、または修飾キーなし）
        let chars = event.charactersIgnoringModifiers ?? ""
        if appState.searchQuery.isEmpty,
           let firstChar = chars.first,
           let number = Int(String(firstChar)),
           (1...9).contains(number) {
            let targetIdx = number - 1
            if items.indices.contains(targetIdx) {
                selectWindow(items[targetIdx])
                return nil
            }
        }

        return event
    }

    private func moveSelection(delta: Int, total: Int) {
        guard total > 0 else {
            appState.selectedIndex = nil
            return
        }
        let current = appState.selectedIndex ?? 0
        let next = (current + delta + total) % total
        appState.selectedIndex = next
    }

    private func currentDisplayedItems() -> [WindowItem] {
        let filtered = appState.filteredWindows
        if appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return filtered
        }
        return LayoutEngine.computeLayout(for: filtered, in: appState.overlayScreenSize)
    }
}
