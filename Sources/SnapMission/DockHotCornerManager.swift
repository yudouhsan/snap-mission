import Foundation

/// Mac純正の Dock ホットコーナー設定 (com.apple.dock) を読み取り・バックアップ・共存設定・復元するマネージャー
@MainActor
final class DockHotCornerManager: ObservableObject {
    @Published private(set) var nativeCorners: [HotCornerPosition: NativeHotCornerInfo] = [:]
    @Published private(set) var lastOperationMessage: String?

    private let defaults = UserDefaults.standard
    private let backupKeyPrefix = "SnapMission.DockBackup."

    /// Option修飾キーのマスク値 (NSEvent.ModifierFlags.option の Dock plist 表現 = 524288)
    static let optionModifierMask = 524_288

    init() {
        reloadNativeCorners()
    }

    /// 現在の com.apple.dock 設定を4隅分すべて読み込む（変更は一切行わない）
    func reloadNativeCorners() {
        var result: [HotCornerPosition: NativeHotCornerInfo] = [:]
        for corner in HotCornerPosition.activeCorners {
            guard let prefix = corner.dockPrefix else { continue }
            let code = readDockInt(key: "\(prefix)-corner") ?? 1
            let modifier = readDockInt(key: "\(prefix)-modifier") ?? 0
            result[corner] = NativeHotCornerInfo(
                corner: corner,
                actionCode: code,
                modifierMask: modifier
            )
        }
        nativeCorners = result
    }

    /// 純正設定で Mission Control (code == 2) が割り当てられている最初のコーナーを返す
    func detectNativeMissionControlCorner() -> HotCornerPosition? {
        for corner in HotCornerPosition.activeCorners {
            if nativeCorners[corner]?.isMissionControl == true {
                return corner
            }
        }
        return nil
    }

    /// 指定コーナーについて保存済みのバックアップが存在するか
    func hasBackup(for corner: HotCornerPosition) -> Bool {
        guard let prefix = corner.dockPrefix else { return false }
        return defaults.object(forKey: "\(backupKeyPrefix)\(prefix)-corner") != nil
    }

    /// ハイブリッド共存モードを適用：
    /// 元の値をバックアップした上で、純正側に Option (524288) 修飾キーを付与し、
    /// 無修飾での発火を SnapMission に譲りつつ ⌥+角 で純正機能も使えるようにする。他の角は一切変更しない。
    func applyHybridCoexistence(for corner: HotCornerPosition, appState: AppState) {
        guard let prefix = corner.dockPrefix else { return }
        reloadNativeCorners()
        let current = nativeCorners[corner] ?? NativeHotCornerInfo(corner: corner, actionCode: 1, modifierMask: 0)

        saveBackupIfNeeded(for: corner, info: current)

        // もし純正側が無効(0/1)だった場合は Mission Control(2) に設定したうえで Option 修飾キーを付与
        let targetActionCode = current.isDisabled ? 2 : current.actionCode
        writeDockInt(key: "\(prefix)-corner", value: targetActionCode)
        writeDockInt(key: "\(prefix)-modifier", value: Self.optionModifierMask)
        restartDock()

        appState.bypassWhenOptionPressed = true
        reloadNativeCorners()
        lastOperationMessage = "\(corner.displayName)を「通常＝SnapMission / ⌥＋角＝純正\(nativeCorners[corner]?.actionDisplayName ?? "")」で共存設定しました。"
    }

    /// 完全置換モードを適用：
    /// 元の値をバックアップした上で、指定コーナーの純正設定のみ無効 (1) にする。他の角は変更しない。
    func disableNativeCornerOnly(for corner: HotCornerPosition) {
        guard let prefix = corner.dockPrefix else { return }
        reloadNativeCorners()
        let current = nativeCorners[corner] ?? NativeHotCornerInfo(corner: corner, actionCode: 1, modifierMask: 0)

        saveBackupIfNeeded(for: corner, info: current)

        writeDockInt(key: "\(prefix)-corner", value: 1)
        writeDockInt(key: "\(prefix)-modifier", value: 0)
        restartDock()

        reloadNativeCorners()
        lastOperationMessage = "\(corner.displayName)の純正ホットコーナーのみオフにしました（他の角は維持されています）。"
    }

    /// バックアップから元の純正設定を復元する
    func restoreOriginalNativeCorner(for corner: HotCornerPosition) {
        guard let prefix = corner.dockPrefix else { return }
        let cornerKey = "\(backupKeyPrefix)\(prefix)-corner"
        let modKey = "\(backupKeyPrefix)\(prefix)-modifier"

        guard defaults.object(forKey: cornerKey) != nil else {
            lastOperationMessage = "\(corner.displayName)のバックアップが見つかりませんでした。"
            return
        }

        let originalCode = defaults.integer(forKey: cornerKey)
        let originalMod = defaults.integer(forKey: modKey)

        writeDockInt(key: "\(prefix)-corner", value: originalCode)
        writeDockInt(key: "\(prefix)-modifier", value: originalMod)
        restartDock()

        defaults.removeObject(forKey: cornerKey)
        defaults.removeObject(forKey: modKey)

        reloadNativeCorners()
        lastOperationMessage = "\(corner.displayName)の純正ホットコーナー設定を元に戻しました。"
    }

    // MARK: - Private Helpers

    private func saveBackupIfNeeded(for corner: HotCornerPosition, info: NativeHotCornerInfo) {
        guard let prefix = corner.dockPrefix else { return }
        let cornerKey = "\(backupKeyPrefix)\(prefix)-corner"
        let modKey = "\(backupKeyPrefix)\(prefix)-modifier"

        // すでにバックアップ済みの場合は、オリジナルの純正設定を上書きしない
        if defaults.object(forKey: cornerKey) == nil {
            defaults.set(info.actionCode, forKey: cornerKey)
            defaults.set(info.modifierMask, forKey: modKey)
        }
    }

    private func readDockInt(key: String) -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["read", "com.apple.dock", key]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Int(output)
        } catch {
            return nil
        }
    }

    private func writeDockInt(key: String, value: Int) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["write", "com.apple.dock", key, "-int", "\(value)"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            // 書き込み失敗時はメッセージに反映
            lastOperationMessage = "Dock設定の書き込みに失敗しました: \(error.localizedDescription)"
        }
    }

    private func restartDock() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            lastOperationMessage = "Dockの再起動に失敗しました: \(error.localizedDescription)"
        }
    }
}
