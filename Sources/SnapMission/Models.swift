import AppKit
import SwiftUI

/// オーバーレイの開閉アニメーション速度モード
enum AnimationMode: String, CaseIterable, Identifiable {
    case instant
    case ultraFast
    case fastSmooth
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .instant: return "⚡ 即時（0ms・ノーアニメーション）"
        case .ultraFast: return "🚀 超速スナップ（85ms・高速イージング）"
        case .fastSmooth: return "✨ 高速スムーズ（140ms・高速イージング）"
        case .custom: return "🎛 カスタム速度（ミリ秒指定）"
        }
    }

    var shortBadgeTitle: String {
        switch self {
        case .instant: return "⚡ 即時 0ms"
        case .ultraFast: return "🚀 超速 85ms"
        case .fastSmooth: return "✨ 高速 140ms"
        case .custom: return "🎛 カスタム"
        }
    }

    var defaultDurationMs: Double {
        switch self {
        case .instant: return 0
        case .ultraFast: return 85
        case .fastSmooth: return 140
        case .custom: return 80
        }
    }
}

/// ホットコーナーの発動位置
enum HotCornerPosition: String, CaseIterable, Identifiable {
    case topRight
    case topLeft
    case bottomRight
    case bottomLeft
    case disabled

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topRight: return "右上"
        case .topLeft: return "左上"
        case .bottomRight: return "右下"
        case .bottomLeft: return "左下"
        case .disabled: return "オフ"
        }
    }

    /// com.apple.dock のキー接頭辞（disabled は nil）
    var dockPrefix: String? {
        switch self {
        case .topRight: return "wvous-tr"
        case .topLeft: return "wvous-tl"
        case .bottomRight: return "wvous-br"
        case .bottomLeft: return "wvous-bl"
        case .disabled: return nil
        }
    }

    static var activeCorners: [HotCornerPosition] {
        [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }
}

/// オーバーレイ背景の透過スタイル
enum BackgroundStyle: String, CaseIterable, Identifiable {
    case clearGlass
    case seeThrough
    case wallpaper

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .clearGlass: return "クリア透過（薄すりガラス）"
        case .seeThrough: return "シースルー（ブラーなし透明）"
        case .wallpaper: return "純正壁紙スタイル（壁紙上に表示）"
        }
    }

    var shortTitle: String {
        switch self {
        case .clearGlass: return "透過ガラス"
        case .seeThrough: return "シースルー"
        case .wallpaper: return "壁紙"
        }
    }
}

/// Mac純正ホットコーナーの設定状態（1隅分）
struct NativeHotCornerInfo: Identifiable, Equatable {
    let corner: HotCornerPosition
    let actionCode: Int
    let modifierMask: Int

    var id: String { corner.rawValue }

    var isDisabled: Bool {
        actionCode == 0 || actionCode == 1
    }

    var isMissionControl: Bool {
        actionCode == 2
    }

    var actionDisplayName: String {
        switch actionCode {
        case 0, 1: return "－（なし）"
        case 2: return "Mission Control"
        case 3: return "アプリケーションウインドウ"
        case 4: return "デスクトップ"
        case 5: return "スクリーンセーバを開始"
        case 6: return "スクリーンセーバを無効にする"
        case 7: return "Dashboard"
        case 10: return "ディスプレイをスリープさせる"
        case 11: return "Launchpad / アプリ"
        case 12: return "通知センター"
        case 13: return "画面をロック"
        case 14: return "クイックメモ"
        default: return "その他 (ID: \(actionCode))"
        }
    }

    var modifierDisplayName: String {
        if modifierMask == 0 { return "" }
        var parts: [String] = []
        if (modifierMask & 131_072) != 0 { parts.append("⇧") }
        if (modifierMask & 262_144) != 0 { parts.append("⌃") }
        if (modifierMask & 524_288) != 0 { parts.append("⌥") }
        if (modifierMask & 1_048_576) != 0 { parts.append("⌘") }
        if parts.isEmpty {
            return "修飾キー(\(modifierMask))"
        }
        return parts.joined()
    }

    var summaryText: String {
        if isDisabled {
            return actionDisplayName
        }
        let mod = modifierDisplayName
        return mod.isEmpty ? actionDisplayName : "\(mod) + \(actionDisplayName)"
    }
}

/// オーバーレイ上に表示する1つのウィンドウ情報
struct WindowItem: Identifiable, Equatable {
    let windowID: CGWindowID
    let pid: pid_t
    let appName: String
    var windowTitle: String
    let appIcon: NSImage?
    /// オーバーレイパネルローカル座標（左上原点: SwiftUI座標系に準拠した値として扱い、レイアウト時は中心座標に変換）
    let originalLocalRect: CGRect
    /// 整列後のグリッド座標（オーバーレイパネルローカル左上原点）
    var targetGridRect: CGRect
    var thumbnail: CGImage?
    let zOrderIndex: Int

    var id: CGWindowID { windowID }

    static func == (lhs: WindowItem, rhs: WindowItem) -> Bool {
        lhs.windowID == rhs.windowID &&
        lhs.pid == rhs.pid &&
        lhs.appName == rhs.appName &&
        lhs.windowTitle == rhs.windowTitle &&
        lhs.originalLocalRect == rhs.originalLocalRect &&
        lhs.targetGridRect == rhs.targetGridRect &&
        lhs.zOrderIndex == rhs.zOrderIndex &&
        (lhs.thumbnail === rhs.thumbnail)
    }
}
