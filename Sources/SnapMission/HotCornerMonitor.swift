import AppKit
import Carbon

/// ホットコーナー（マウス座標グローバル＋ローカル監視）とグローバルホットキー（⌃⌥M）を監視するクラス
@MainActor
final class HotCornerMonitor {
    private let appState: AppState
    private let onTrigger: (NSScreen) -> Void

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var dwellTimer: Timer?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    /// 連続誤発火防止用ヒステリシスフラグ（角から一定距離離れるまで再発火させない）
    private var isArmed: Bool = true
    private var pendingCornerScreen: NSScreen?

    private static weak var sharedInstance: HotCornerMonitor?

    init(appState: AppState, onTrigger: @escaping (NSScreen) -> Void) {
        self.appState = appState
        self.onTrigger = onTrigger
        Self.sharedInstance = self
    }

    func start() {
        stop()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateCurrentPointer()
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.evaluateCurrentPointer()
            }
            return event
        }

        registerGlobalHotKey()
    }

    func stop() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        cancelDwellTimer()
        unregisterGlobalHotKey()
    }

    private func evaluateCurrentPointer() {
        let targetCorner = appState.hotCorner
        guard targetCorner != .disabled else {
            cancelDwellTimer()
            return
        }

        let point = NSEvent.mouseLocation
        let zone = max(2.0, appState.cornerZoneSize)
        let hysteresisExitDistance = zone + 28.0

        // 現在カーソルがいずれかの画面の対象コーナー領域内にあるか判定
        if let matchedScreen = findMatchingCornerScreen(point: point, corner: targetCorner, zone: zone) {
            // Option押下による純正パススルー条件が有効かつOptionキー押下中なら発火しない
            if appState.bypassWhenOptionPressed && NSEvent.modifierFlags.contains(.option) {
                cancelDwellTimer()
                return
            }

            guard isArmed else { return }

            let dwellMs = appState.dwellDelayMs
            if dwellMs <= 1.0 {
                fireTrigger(on: matchedScreen)
            } else {
                // まだタイマーが動いていなければセットする
                if dwellTimer == nil {
                    pendingCornerScreen = matchedScreen
                    dwellTimer = Timer.scheduledTimer(withTimeInterval: dwellMs / 1000.0, repeats: false) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            let currentPoint = NSEvent.mouseLocation
                            if let screen = self.findMatchingCornerScreen(
                                point: currentPoint,
                                corner: self.appState.hotCorner,
                                zone: max(2.0, self.appState.cornerZoneSize)
                            ), self.isArmed {
                                if !(self.appState.bypassWhenOptionPressed && NSEvent.modifierFlags.contains(.option)) {
                                    self.fireTrigger(on: screen)
                                }
                            }
                            self.cancelDwellTimer()
                        }
                    }
                }
            }
        } else {
            cancelDwellTimer()
            if !isArmed {
                // すべてのスクリーンの対象角から十分離れたら再アームする
                let farFromAllCorners = NSScreen.screens.allSatisfy { screen in
                    chebyshevDistanceToCorner(point: point, corner: targetCorner, in: screen.frame) > hysteresisExitDistance
                }
                if farFromAllCorners {
                    isArmed = true
                }
            }
        }
    }

    private func fireTrigger(on screen: NSScreen) {
        isArmed = false
        cancelDwellTimer()
        onTrigger(screen)
    }

    private func cancelDwellTimer() {
        dwellTimer?.invalidate()
        dwellTimer = nil
        pendingCornerScreen = nil
    }

    private func findMatchingCornerScreen(point: NSPoint, corner: HotCornerPosition, zone: CGFloat) -> NSScreen? {
        for screen in NSScreen.screens {
            let frame = screen.frame
            // スクリーン境界ちょうど（maxX / maxY）の丸め誤差を考慮した所属チェック
            guard point.x >= frame.minX - 2.0,
                  point.x <= frame.maxX + 2.0,
                  point.y >= frame.minY - 2.0,
                  point.y <= frame.maxY + 2.0 else {
                continue
            }

            let dist = chebyshevDistanceToCorner(point: point, corner: corner, in: frame)
            if dist <= zone {
                return screen
            }
        }
        return nil
    }

    private func chebyshevDistanceToCorner(point: NSPoint, corner: HotCornerPosition, in frame: NSRect) -> CGFloat {
        let cornerPoint: NSPoint
        switch corner {
        case .topLeft:
            cornerPoint = NSPoint(x: frame.minX, y: frame.maxY)
        case .topRight:
            cornerPoint = NSPoint(x: frame.maxX, y: frame.maxY)
        case .bottomLeft:
            cornerPoint = NSPoint(x: frame.minX, y: frame.minY)
        case .bottomRight:
            cornerPoint = NSPoint(x: frame.maxX, y: frame.minY)
        case .disabled:
            return .greatestFiniteMagnitude
        }
        return max(abs(point.x - cornerPoint.x), abs(point.y - cornerPoint.y))
    }

    // MARK: - グローバルホットキー (⌃⌥M)

    private func registerGlobalHotKey() {
        unregisterGlobalHotKey()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, _, _ in
            Task { @MainActor in
                HotCornerMonitor.handleHotKeyTriggered()
            }
            return noErr
        }

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
        guard installStatus == noErr else { return }

        // 'SNPM' = 0x534E504D
        let hotKeyID = EventHotKeyID(signature: 0x534E_504D, id: 1)
        // kVK_ANSI_M = 46, controlKey | optionKey
        let modifiers = UInt32(controlKey | optionKey)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_M),
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    private func unregisterGlobalHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private static func handleHotKeyTriggered() {
        guard let instance = sharedInstance else { return }
        guard instance.appState.shortcutEnabled else { return }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let screen {
            instance.onTrigger(screen)
        }
    }
}
