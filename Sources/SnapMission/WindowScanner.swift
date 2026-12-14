import AppKit
import ApplicationServices
import CoreGraphics
import ScreenCaptureKit

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// ウィンドウ一覧の超高速取得、ScreenCaptureKit サムネイルキャッシュ、AXによるウィンドウフォーカス/クローズ制御を担うスキャナー
@MainActor
final class WindowScanner {
    private var thumbnailCache: [CGWindowID: CGImage] = [:]
    private var titleCache: [CGWindowID: String] = [:]
    private var cacheTimestamp: [CGWindowID: Date] = [:]
    private var warmTask: Task<Void, Never>?
    private var backgroundTimer: Timer?
    private var workspaceObserver: NSObjectProtocol?
    private var backgroundCaptureBlockedByPermission: Bool = false

    private let selfPID = ProcessInfo.processInfo.processIdentifier
    private let excludedOwnerNames: Set<String> = [
        "Window Server",
        "Dock",
        "Control Center",
        "Notification Center",
        "Spotlight",
        "SystemUIServer",
        "loginwindow",
        "ScreenSaverEngine"
    ]

    init() {}

    /// バックグラウンドでのサムネイル事前キャッシュ（プリウォーム）を開始する
    func startBackgroundWarming(isOverlayVisible: @escaping @MainActor () -> Bool) {
        stopBackgroundWarming()

        // 起動直後に1回だけ軽量プリウォーム
        scheduleWarming(isOverlayVisible: isOverlayVisible)

        // アプリ切り替え時にキャッシュを更新
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if CGPreflightScreenCaptureAccess() {
                    self.backgroundCaptureBlockedByPermission = false
                }
                self.scheduleWarming(isOverlayVisible: isOverlayVisible)
            }
        }

        // 定期的にサムネイルキャッシュをリフレッシュ（オーバーレイ表示中は走らせない）
        backgroundTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.scheduleWarming(isOverlayVisible: isOverlayVisible)
            }
        }
    }

    func stopBackgroundWarming() {
        backgroundTimer?.invalidate()
        backgroundTimer = nil
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        warmTask?.cancel()
        warmTask = nil
    }

    private func scheduleWarming(isOverlayVisible: @escaping @MainActor () -> Bool) {
        guard !isOverlayVisible() else { return }
        guard !backgroundCaptureBlockedByPermission else { return }

        warmTask?.cancel()
        warmTask = Task { [weak self] in
            guard let self else { return }
            let targetScreen = NSScreen.main ?? NSScreen.screens.first
            guard let screen = targetScreen else { return }
            let items = self.fetchWindowsSync(targetScreen: screen)
            let ids = items.prefix(16).map(\.windowID)
            guard !ids.isEmpty else { return }

            let result = await Self.captureThumbnailsParallel(for: ids, maxDimension: 1080)
            guard !Task.isCancelled else { return }

            if result.permissionGranted {
                self.backgroundCaptureBlockedByPermission = false
                let now = Date()
                for (wid, img) in result.images {
                    self.thumbnailCache[wid] = img
                    self.cacheTimestamp[wid] = now
                }
                for (wid, title) in result.titles where !title.isEmpty {
                    self.titleCache[wid] = title
                }
                self.pruneStaleCache(activeIDs: Set(items.map(\.windowID)))
            } else {
                self.backgroundCaptureBlockedByPermission = true
            }
        }
    }

    private func pruneStaleCache(activeIDs: Set<CGWindowID>) {
        let staleKeys = thumbnailCache.keys.filter { !activeIDs.contains($0) }
        for key in staleKeys {
            thumbnailCache.removeValue(forKey: key)
            titleCache.removeValue(forKey: key)
            cacheTimestamp.removeValue(forKey: key)
        }
    }

    /// CGWindowListCopyWindowInfo を使って 1〜2ms 以内に全通常ウィンドウを同期取得する（キャッシュ済みサムネイルも即付与）
    func fetchWindowsSync(targetScreen: NSScreen) -> [WindowItem] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? targetScreen.frame.height
        let screenCGX = targetScreen.frame.origin.x
        let screenCGY = primaryHeight - (targetScreen.frame.origin.y + targetScreen.frame.height)
        let screenCGRect = CGRect(
            x: screenCGX,
            y: screenCGY,
            width: targetScreen.frame.width,
            height: targetScreen.frame.height
        )

        let axTrusted = AXIsProcessTrusted()
        var axTitleCacheByPID: [pid_t: [CGWindowID: String]] = [:]
        var iconCacheByPID: [pid_t: NSImage] = [:]
        var appNameCacheByPID: [pid_t: String] = [:]

        var onTargetScreenItems: [WindowItem] = []
        var allItems: [WindowItem] = []
        var zIndex = 0

        for dict in rawList {
            guard let layer = dict[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let alpha = dict[kCGWindowAlpha as String] as? Double, alpha > 0.05 else { continue }
            guard let pidNum = dict[kCGWindowOwnerPID as String] as? Int32 else { continue }
            guard pidNum != selfPID else { continue }

            let ownerName = (dict[kCGWindowOwnerName as String] as? String) ?? ""
            if excludedOwnerNames.contains(ownerName) { continue }

            guard let windowNumber = dict[kCGWindowNumber as String] as? UInt32 else { continue }
            guard let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let cgBounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }

            // 小さすぎるヘルパーウィンドウやツールチップ等を除外
            guard cgBounds.width >= 90, cgBounds.height >= 70 else { continue }

            let wid = CGWindowID(windowNumber)

            // アプリ名とアイコンを解決
            let appName: String
            let appIcon: NSImage?
            if let cachedName = appNameCacheByPID[pidNum] {
                appName = cachedName
                appIcon = iconCacheByPID[pidNum]
            } else {
                let runningApp = NSRunningApplication(processIdentifier: pidNum)
                // Dock 非表示のバックグラウンド常駐エージェント（かつUIを持たないもの）を除外
                if runningApp?.activationPolicy == .prohibited {
                    continue
                }
                let resolvedName = runningApp?.localizedName ?? (ownerName.isEmpty ? "App" : ownerName)
                let resolvedIcon = runningApp?.icon
                appNameCacheByPID[pidNum] = resolvedName
                if let resolvedIcon {
                    iconCacheByPID[pidNum] = resolvedIcon
                }
                appName = resolvedName
                appIcon = resolvedIcon
            }

            // ウィンドウタイトルを解決（CGWindowName -> AX -> SCWindowキャッシュ -> アプリ名）
            var windowTitle = (dict[kCGWindowName as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if windowTitle.isEmpty && axTrusted {
                if axTitleCacheByPID[pidNum] == nil {
                    axTitleCacheByPID[pidNum] = Self.fetchAXWindowTitles(pid: pidNum)
                }
                if let axTitle = axTitleCacheByPID[pidNum]?[wid], !axTitle.isEmpty {
                    windowTitle = axTitle
                }
            }
            if windowTitle.isEmpty, let cachedTitle = titleCache[wid], !cachedTitle.isEmpty {
                windowTitle = cachedTitle
            }
            if windowTitle.isEmpty {
                windowTitle = appName
            }

            let localRect = CGRect(
                x: cgBounds.origin.x - screenCGX,
                y: cgBounds.origin.y - screenCGY,
                width: cgBounds.width,
                height: cgBounds.height
            )

            let item = WindowItem(
                windowID: wid,
                pid: pidNum,
                appName: appName,
                windowTitle: windowTitle,
                appIcon: appIcon,
                originalLocalRect: localRect,
                targetGridRect: localRect,
                thumbnail: thumbnailCache[wid],
                zOrderIndex: zIndex
            )
            zIndex += 1

            allItems.append(item)
            if cgBounds.intersects(screenCGRect) {
                onTargetScreenItems.append(item)
            }
        }

        // 対象スクリーンにウィンドウがあればそれを返し、空なら全ウィンドウを画面中央起点として返す
        if !onTargetScreenItems.isEmpty {
            return onTargetScreenItems
        }
        return allItems.map { item in
            let clamped = CGRect(
                x: (targetScreen.frame.width - min(item.originalLocalRect.width, targetScreen.frame.width * 0.6)) / 2,
                y: (targetScreen.frame.height - min(item.originalLocalRect.height, targetScreen.frame.height * 0.6)) / 2,
                width: min(item.originalLocalRect.width, targetScreen.frame.width * 0.6),
                height: min(item.originalLocalRect.height, targetScreen.frame.height * 0.6)
            )
            return WindowItem(
                windowID: item.windowID,
                pid: item.pid,
                appName: item.appName,
                windowTitle: item.windowTitle,
                appIcon: item.appIcon,
                originalLocalRect: clamped,
                targetGridRect: clamped,
                thumbnail: item.thumbnail,
                zOrderIndex: item.zOrderIndex
            )
        }
    }

    /// 表示中のウィンドウ一覧に対して ScreenCaptureKit で最新サムネイルを並列取得し、コールバックで反映する
    /// CGPreflightScreenCaptureAccess() に関わらず実際に試行し、取得可否も同時に返す
    func refreshThumbnailsAsync(
        for windowIDs: [CGWindowID],
        onUpdate: @escaping @MainActor ([CGWindowID: CGImage], Bool, [CGWindowID: String]) -> Void
    ) {
        guard !windowIDs.isEmpty else { return }

        Task { [weak self] in
            let result = await Self.captureThumbnailsParallel(for: windowIDs, maxDimension: 1280)
            let now = Date()
            if let self {
                if result.permissionGranted {
                    self.backgroundCaptureBlockedByPermission = false
                    for (wid, img) in result.images {
                        self.thumbnailCache[wid] = img
                        self.cacheTimestamp[wid] = now
                    }
                    for (wid, title) in result.titles where !title.isEmpty {
                        self.titleCache[wid] = title
                    }
                } else {
                    self.backgroundCaptureBlockedByPermission = true
                }
            }
            onUpdate(result.images, result.permissionGranted, result.titles)
        }
    }

    /// 選択されたウィンドウを確実に最前面へアクティブ化する
    func activateWindow(_ item: WindowItem) {
        if AXIsProcessTrusted() {
            let appElement = AXUIElementCreateApplication(item.pid)
            if let targetWindow = Self.findAXWindow(in: appElement, windowID: item.windowID, fallbackRect: item.originalLocalRect) {
                AXUIElementSetAttributeValue(targetWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(targetWindow, kAXRaiseAction as CFString)
            }
        }

        if let app = NSRunningApplication(processIdentifier: item.pid) {
            app.unhide()
            app.activate()
        }
    }

    /// オーバーレイ上からウィンドウを直接閉じる
    @discardableResult
    func closeWindow(_ item: WindowItem) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let appElement = AXUIElementCreateApplication(item.pid)
        guard let targetWindow = Self.findAXWindow(in: appElement, windowID: item.windowID, fallbackRect: item.originalLocalRect) else {
            return false
        }

        var closeButtonRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(targetWindow, kAXCloseButtonAttribute as CFString, &closeButtonRef)
        guard err == .success, let closeButtonRef else { return false }
        let closeButton = closeButtonRef as! AXUIElement
        let pressErr = AXUIElementPerformAction(closeButton, kAXPressAction as CFString)
        if pressErr == .success {
            thumbnailCache.removeValue(forKey: item.windowID)
            titleCache.removeValue(forKey: item.windowID)
            cacheTimestamp.removeValue(forKey: item.windowID)
            return true
        }
        return false
    }

    // MARK: - Private Static Helpers

    private struct CaptureBatchResult: Sendable {
        let images: [CGWindowID: CGImage]
        let permissionGranted: Bool
        let titles: [CGWindowID: String]
    }

    private nonisolated static func captureThumbnailsParallel(
        for windowIDs: [CGWindowID],
        maxDimension: CGFloat
    ) async -> CaptureBatchResult {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else {
            return CaptureBatchResult(images: [:], permissionGranted: false, titles: [:])
        }

        let targetSet = Set(windowIDs)
        let targetWindows = content.windows.filter { targetSet.contains($0.windowID) }
        var titles: [CGWindowID: String] = [:]
        for scWin in targetWindows {
            if let rawTitle = scWin.title?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty {
                titles[scWin.windowID] = rawTitle
            }
        }

        guard !targetWindows.isEmpty else {
            return CaptureBatchResult(images: [:], permissionGranted: CGPreflightScreenCaptureAccess(), titles: titles)
        }

        let images = await withTaskGroup(of: (CGWindowID, CGImage)?.self) { group in
            for scWindow in targetWindows {
                group.addTask {
                    let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                    let rect = filter.contentRect
                    let pixelScale = CGFloat(max(1.0, filter.pointPixelScale))
                    let rawW = max(rect.width, scWindow.frame.width) * pixelScale
                    let rawH = max(rect.height, scWindow.frame.height) * pixelScale
                    guard rawW > 10, rawH > 10 else { return nil }

                    let downscale = min(1.0, maxDimension / max(rawW, rawH))

                    let config = SCStreamConfiguration()
                    config.width = max(160, Int(round(rawW * downscale)))
                    config.height = max(120, Int(round(rawH * downscale)))
                    config.showsCursor = false
                    config.scalesToFit = true
                    config.ignoreShadowsSingleWindow = true

                    guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else {
                        return nil
                    }
                    return (scWindow.windowID, image)
                }
            }

            var results: [CGWindowID: CGImage] = [:]
            for await pair in group {
                if let (wid, img) = pair {
                    results[wid] = img
                }
            }
            return results
        }

        let granted = !images.isEmpty || CGPreflightScreenCaptureAccess()
        return CaptureBatchResult(images: images, permissionGranted: granted, titles: titles)
    }

    private static func fetchAXWindowTitles(pid: pid_t) -> [CGWindowID: String] {
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard err == .success, let axWindows = windowsRef as? [AXUIElement] else {
            return [:]
        }

        var map: [CGWindowID: String] = [:]
        for axWin in axWindows {
            var wid: CGWindowID = 0
            if _AXUIElementGetWindow(axWin, &wid) == .success, wid != 0 {
                var titleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(axWin, kAXTitleAttribute as CFString, &titleRef) == .success,
                   let title = titleRef as? String {
                    map[wid] = title
                }
            }
        }
        return map
    }

    private static func findAXWindow(in appElement: AXUIElement, windowID: CGWindowID, fallbackRect: CGRect) -> AXUIElement? {
        var windowsRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard err == .success, let axWindows = windowsRef as? [AXUIElement] else {
            return nil
        }

        for axWin in axWindows {
            var wid: CGWindowID = 0
            if _AXUIElementGetWindow(axWin, &wid) == .success, wid == windowID {
                return axWin
            }
        }

        // フォールバック：サイズが最も近いウィンドウを探す
        var bestMatch: AXUIElement?
        var bestDiff = CGFloat.greatestFiniteMagnitude
        for axWin in axWindows {
            var sizeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axWin, kAXSizeAttribute as CFString, &sizeRef) == .success,
               let axValue = sizeRef {
                var size = CGSize.zero
                if AXValueGetValue(axValue as! AXValue, .cgSize, &size) {
                    let diff = abs(size.width - fallbackRect.width) + abs(size.height - fallbackRect.height)
                    if diff < bestDiff {
                        bestDiff = diff
                        bestMatch = axWin
                    }
                }
            }
        }
        return bestMatch
    }
}
