import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

/// アプリ全体の設定値・権限状態・オーバーレイ表示状態を管理するメインステート
@MainActor
final class AppState: ObservableObject {
    private enum Keys {
        static let animationMode = "SnapMission.animationMode"
        static let customDurationMs = "SnapMission.customDurationMs"
        static let hotCorner = "SnapMission.hotCorner"
        static let cornerZoneSize = "SnapMission.cornerZoneSize"
        static let dwellDelayMs = "SnapMission.dwellDelayMs"
        static let bypassWhenOptionPressed = "SnapMission.bypassWhenOptionPressed"
        static let shortcutEnabled = "SnapMission.shortcutEnabled"
        static let showQuickNumberBadges = "SnapMission.showQuickNumberBadges"
        static let backgroundStyle = "SnapMission.backgroundStyle"
        static let backdropTintOpacity = "SnapMission.backdropTintOpacity"
        static let didPromptScreenCaptureOnce = "SnapMission.didPromptScreenCaptureOnce"
    }

    private let defaults = UserDefaults.standard
    private var wallpaperCache: [String: NSImage] = [:]

    // MARK: - 永続化設定

    @Published var animationMode: AnimationMode {
        didSet { defaults.set(animationMode.rawValue, forKey: Keys.animationMode) }
    }

    @Published var customDurationMs: Double {
        didSet { defaults.set(customDurationMs, forKey: Keys.customDurationMs) }
    }

    @Published var hotCorner: HotCornerPosition {
        didSet { defaults.set(hotCorner.rawValue, forKey: Keys.hotCorner) }
    }

    @Published var cornerZoneSize: Double {
        didSet { defaults.set(cornerZoneSize, forKey: Keys.cornerZoneSize) }
    }

    @Published var dwellDelayMs: Double {
        didSet { defaults.set(dwellDelayMs, forKey: Keys.dwellDelayMs) }
    }

    @Published var bypassWhenOptionPressed: Bool {
        didSet { defaults.set(bypassWhenOptionPressed, forKey: Keys.bypassWhenOptionPressed) }
    }

    @Published var shortcutEnabled: Bool {
        didSet { defaults.set(shortcutEnabled, forKey: Keys.shortcutEnabled) }
    }

    @Published var showQuickNumberBadges: Bool {
        didSet { defaults.set(showQuickNumberBadges, forKey: Keys.showQuickNumberBadges) }
    }

    @Published var backgroundStyle: BackgroundStyle {
        didSet { defaults.set(backgroundStyle.rawValue, forKey: Keys.backgroundStyle) }
    }

    @Published var backdropTintOpacity: Double {
        didSet { defaults.set(backdropTintOpacity, forKey: Keys.backdropTintOpacity) }
    }

    // MARK: - オーバーレイ用ライブ状態

    @Published var isOverlayVisible: Bool = false
    @Published var isLayoutExpanded: Bool = false
    @Published var backdropVisible: Bool = false
    @Published var windows: [WindowItem] = []
    @Published var searchQuery: String = ""
    @Published var selectedIndex: Int? = nil
    @Published var overlayScreenSize: CGSize = NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900)
    @Published var currentWallpaper: NSImage? = nil

    // MARK: - 権限ステータス

    @Published var hasScreenRecordingPermission: Bool = false
    @Published var hasAccessibilityPermission: Bool = false

    /// 現在の設定に基づく実効アニメーション時間（秒）
    var effectiveDurationSeconds: Double {
        switch animationMode {
        case .instant: return 0.0
        case .ultraFast: return 0.085
        case .fastSmooth: return 0.14
        case .custom: return max(0.03, min(0.25, customDurationMs / 1000.0))
        }
    }

    /// 実効アニメーション時間（ミリ秒）
    var effectiveDurationMs: Int {
        Int(round(effectiveDurationSeconds * 1000.0))
    }

    /// 現在のアニメーションモードのバッジ表示テキスト
    var activeModeBadgeText: String {
        switch animationMode {
        case .instant: return "⚡ 即時 0ms"
        case .ultraFast: return "🚀 超速 85ms"
        case .fastSmooth: return "✨ 高速 140ms"
        case .custom: return "🎛 カスタム \(effectiveDurationMs)ms"
        }
    }

    /// 検索フィルタ適用後のウィンドウ一覧
    var filteredWindows: [WindowItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return windows }
        return windows.filter {
            $0.appName.localizedCaseInsensitiveContains(trimmed) ||
            $0.windowTitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    init(dockManager: DockHotCornerManager) {
        if let rawMode = defaults.string(forKey: Keys.animationMode),
           let mode = AnimationMode(rawValue: rawMode) {
            self.animationMode = mode
        } else {
            self.animationMode = .ultraFast
        }

        if defaults.object(forKey: Keys.customDurationMs) != nil {
            self.customDurationMs = defaults.double(forKey: Keys.customDurationMs)
        } else {
            self.customDurationMs = 80.0
        }

        if let rawCorner = defaults.string(forKey: Keys.hotCorner),
           let corner = HotCornerPosition(rawValue: rawCorner) {
            self.hotCorner = corner
        } else {
            // 初回起動時は純正Mission Controlが割り当てられている角（なければ右上）を自動検出
            self.hotCorner = dockManager.detectNativeMissionControlCorner() ?? .topRight
        }

        if defaults.object(forKey: Keys.cornerZoneSize) != nil {
            self.cornerZoneSize = defaults.double(forKey: Keys.cornerZoneSize)
        } else {
            self.cornerZoneSize = 6.0
        }

        if defaults.object(forKey: Keys.dwellDelayMs) != nil {
            self.dwellDelayMs = defaults.double(forKey: Keys.dwellDelayMs)
        } else {
            self.dwellDelayMs = 0.0
        }

        if defaults.object(forKey: Keys.bypassWhenOptionPressed) != nil {
            self.bypassWhenOptionPressed = defaults.bool(forKey: Keys.bypassWhenOptionPressed)
        } else {
            self.bypassWhenOptionPressed = true
        }

        if defaults.object(forKey: Keys.shortcutEnabled) != nil {
            self.shortcutEnabled = defaults.bool(forKey: Keys.shortcutEnabled)
        } else {
            self.shortcutEnabled = true
        }

        if defaults.object(forKey: Keys.showQuickNumberBadges) != nil {
            self.showQuickNumberBadges = defaults.bool(forKey: Keys.showQuickNumberBadges)
        } else {
            self.showQuickNumberBadges = true
        }

        if let rawBg = defaults.string(forKey: Keys.backgroundStyle),
           let bgStyle = BackgroundStyle(rawValue: rawBg) {
            self.backgroundStyle = bgStyle
        } else {
            self.backgroundStyle = .clearGlass
        }

        if defaults.object(forKey: Keys.backdropTintOpacity) != nil {
            self.backdropTintOpacity = max(0.0, min(0.70, defaults.double(forKey: Keys.backdropTintOpacity)))
        } else {
            self.backdropTintOpacity = 0.12
        }

        refreshPermissions()
    }

    func refreshPermissions() {
        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
        hasAccessibilityPermission = AXIsProcessTrusted()
    }

    /// 初回起動時のみ画面収録権限プロンプトを1度案内し、システム設定に SnapMission を登録させる
    func promptScreenCaptureOnFirstLaunchIfNeeded() {
        let alreadyPrompted = defaults.bool(forKey: Keys.didPromptScreenCaptureOnce)
        guard !alreadyPrompted else { return }
        defaults.set(true, forKey: Keys.didPromptScreenCaptureOnce)
        if !CGPreflightScreenCaptureAccess() {
            let granted = CGRequestScreenCaptureAccess()
            hasScreenRecordingPermission = granted
        }
    }

    func requestScreenRecordingPermission() {
        let granted = CGRequestScreenCaptureAccess()
        hasScreenRecordingPermission = granted
        if !granted,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        hasAccessibilityPermission = trusted
        if !trusted,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 画面収録許可後に即反映させるための自己再起動
    func relaunchApp() {
        let bundlePath = Bundle.main.bundleURL.path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.35; open \"$1\"", "--", bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }

    /// 現在のデスクトップ壁紙を読み込んでキャッシュする（純正壁紙スタイル用）
    func updateWallpaperIfNeeded(for screen: NSScreen) {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else {
            currentWallpaper = nil
            return
        }

        let cacheKey = url.path
        if let cached = wallpaperCache[cacheKey] {
            currentWallpaper = cached
            return
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            let loadedImage = Self.loadDesktopImage(from: url)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let loadedImage {
                    self.wallpaperCache[cacheKey] = loadedImage
                    self.currentWallpaper = loadedImage
                }
            }
        }
    }

    private nonisolated static func loadDesktopImage(from url: URL) -> NSImage? {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue {
                let allowedExts: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "webp"]
                if let entries = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                    if let firstImageURL = entries.first(where: { allowedExts.contains($0.pathExtension.lowercased()) }) {
                        return NSImage(contentsOf: firstImageURL)
                    }
                }
                return nil
            } else {
                return NSImage(contentsOf: url)
            }
        }
        return nil
    }
}
