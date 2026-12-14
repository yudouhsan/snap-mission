import AppKit
import SwiftUI

/// メニューバーポップオーバー／設定ウィンドウのメインUI
struct SettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var dockManager: DockHotCornerManager
    let onPreviewOverlay: () -> Void
    let onQuit: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerSection
                animationSpeedSection
                hotCornerSection
                coexistenceSection
                displayAndShortcutSection
                permissionsSection
                footerSection
            }
            .padding(16)
        }
        .frame(width: 440)
        .frame(maxHeight: 680)
        .onAppear {
            appState.refreshPermissions()
            dockManager.reloadNativeCorners()
        }
    }

    // MARK: - 1. ヘッダー＆プレビュー起動

    private var headerSection: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.cyan.opacity(0.85), .blue.opacity(0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 38, height: 38)
                Image(systemName: "rectangle.3.group.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("SnapMission")
                        .font(.system(size: 15, weight: .bold))
                    Text(appState.activeModeBadgeText)
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                Text("即時＆超速イージング・カスタムミッションコントロール")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                onPreviewOverlay()
            } label: {
                Label("今すぐ試す", systemImage: "play.fill")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("オーバーレイをプレビュー起動 (⌃⌥M)")
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 2. アニメーション速度設定

    private var animationSpeedSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(AnimationMode.allCases) { mode in
                    Button {
                        appState.animationMode = mode
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: appState.animationMode == mode ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(appState.animationMode == mode ? Color.accentColor : .secondary)
                                .font(.system(size: 13))
                            Text(mode.displayName)
                                .font(.system(size: 12, weight: appState.animationMode == mode ? .semibold : .regular))
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }

                if appState.animationMode == .custom {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("トランジション速度")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(round(appState.customDurationMs))) ms")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                        Slider(value: $appState.customDurationMs, in: 30...250, step: 5)
                    }
                    .padding(.top, 4)
                    .padding(.horizontal, 4)
                }

                Divider()

                Text(
                    appState.animationMode == .instant
                    ? "アニメーションを一切省き、0msでウィンドウ一覧を展開・切替します。"
                    : "各ウィンドウの現在位置から高速Expo-Outイージングで一瞬でグリッド整列します。"
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .padding(4)
        } label: {
            Label("アニメーション速度", systemImage: "hare.fill")
                .font(.system(size: 12, weight: .semibold))
        }
    }

    // MARK: - 3. ホットコーナー発動設定

    private var hotCornerSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("発動する画面の角")
                        .font(.system(size: 12))
                    Spacer()
                    Picker("", selection: $appState.hotCorner) {
                        ForEach(HotCornerPosition.allCases) { pos in
                            Text(pos.displayName).tag(pos)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 245)
                }

                if appState.hotCorner != .disabled {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("誤爆防止ディレイ（角に留まる時間）")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(appState.dwellDelayMs < 1 ? "0 ms（即反応）" : "\(Int(round(appState.dwellDelayMs))) ms")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        }
                        Slider(value: $appState.dwellDelayMs, in: 0...150, step: 10)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("角の判定エリアサイズ")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(round(appState.cornerZoneSize))) pt")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        }
                        Slider(value: $appState.cornerZoneSize, in: 2...16, step: 1)
                    }

                    Toggle(isOn: $appState.bypassWhenOptionPressed) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("⌥ Option キー押下中は反応をスキップ")
                                .font(.system(size: 12))
                            Text("同じ角で Mac 純正ホットコーナーを呼び出したいときに使います")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
            .padding(4)
        } label: {
            Label("ホットコーナー設定", systemImage: "arrow.up.right.square.fill")
                .font(.system(size: 12, weight: .semibold))
        }
    }

    // MARK: - 4. Mac純正ホットコーナーとの共存パネル

    private var coexistenceSection: some View {
        let selectedCorner = appState.hotCorner
        let selectedNative = dockManager.nativeCorners[selectedCorner]

        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("現在の Mac 純正ホットコーナー設定（4隅）")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        dockManager.reloadNativeCorners()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .help("Dock設定を再読み込み")
                }

                // 4隅の2×2ビジュアルグリッド
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        cornerStatusTile(corner: .topLeft)
                        cornerStatusTile(corner: .topRight)
                    }
                    HStack(spacing: 6) {
                        cornerStatusTile(corner: .bottomLeft)
                        cornerStatusTile(corner: .bottomRight)
                    }
                }

                // 選択中の角に競合または共存アクションが必要な場合のガイド
                if selectedCorner != .disabled, let native = selectedNative {
                    let isDirectConflict = !native.isDisabled && native.modifierMask == 0
                    let isHybridConfigured = !native.isDisabled && (native.modifierMask & DockHotCornerManager.optionModifierMask) != 0

                    if isDirectConflict {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.system(size: 12))
                                Text("「\(selectedCorner.displayName)」には Mac純正の「\(native.actionDisplayName)」がそのまま設定されているため、同時に反応してしまいます。")
                                    .font(.system(size: 11))
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            HStack(spacing: 8) {
                                Button("⌥キーで純正と共存させる（推奨）") {
                                    dockManager.applyHybridCoexistence(for: selectedCorner, appState: appState)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("この角の純正だけオフ") {
                                    dockManager.disableNativeCornerOnly(for: selectedCorner)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(9)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else if isHybridConfigured {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 12))
                            Text("共存中：通常は SnapMission、⌥＋\(selectedCorner.displayName) で純正「\(native.actionDisplayName)」が開きます（他の角も維持）。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 12))
                            Text("「\(selectedCorner.displayName)」は競合なしです。他の角の純正機能（スリープ等）もそのまま使えます。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if dockManager.hasBackup(for: selectedCorner) {
                        HStack {
                            Spacer()
                            Button("「\(selectedCorner.displayName)」の純正設定を元に戻す") {
                                dockManager.restoreOriginalNativeCorner(for: selectedCorner)
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 11))
                        }
                    }
                }

                if let msg = dockManager.lastOperationMessage {
                    Text(msg)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(4)
        } label: {
            Label("Mac純正ホットコーナーとの共存", systemImage: "square.grid.2x2")
                .font(.system(size: 12, weight: .semibold))
        }
    }

    @ViewBuilder
    private func cornerStatusTile(corner: HotCornerPosition) -> some View {
        let info = dockManager.nativeCorners[corner]
        let isAssignedToSnap = (appState.hotCorner == corner)

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(corner.displayName)
                    .font(.system(size: 11, weight: .bold))
                Spacer()
                if isAssignedToSnap {
                    Text("SnapMission")
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }
            Text("純正: \(info?.summaryText ?? "取得中")")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isAssignedToSnap ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isAssignedToSnap ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }

    // MARK: - 5. 表示＆ショートカット設定

    private var displayAndShortcutSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("背景の透過スタイル")
                        .font(.system(size: 12))
                    Picker("", selection: $appState.backgroundStyle) {
                        ForEach(BackgroundStyle.allCases) { style in
                            Text(style.shortTitle).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    Text(appState.backgroundStyle.displayName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("背景の暗さ（透過度）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(appState.backdropTintOpacity < 0.01 ? "0%（クリア）" : "\(Int(round(appState.backdropTintOpacity * 100)))%")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                    Slider(value: $appState.backdropTintOpacity, in: 0.0...0.70, step: 0.02)
                }

                Divider()

                Toggle("グローバルショートカット (⌃⌥M) で開閉する", isOn: $appState.shortcutEnabled)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)
                    .controlSize(.small)

                Toggle("ウィンドウ左上にクイック選択番号 (1〜9) を表示", isOn: $appState.showQuickNumberBadges)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(4)
        } label: {
            Label("操作・表示オプション", systemImage: "slider.horizontal.3")
                .font(.system(size: 12, weight: .semibold))
        }
    }

    // MARK: - 6. 権限ステータス

    private var permissionsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                permissionRow(
                    title: "画面収録（各アプリの開いている画面を表示）",
                    granted: appState.hasScreenRecordingPermission,
                    action: { appState.requestScreenRecordingPermission() }
                )

                if !appState.hasScreenRecordingPermission {
                    HStack(spacing: 8) {
                        Text("※ システム設定で許可した後、反映のため再起動が必要です")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("アプリを再起動して権限を反映") {
                            appState.relaunchApp()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                Divider()
                permissionRow(
                    title: "アクセシビリティ（特定ウィンドウ指定＆×閉じる）",
                    granted: appState.hasAccessibilityPermission,
                    action: { appState.requestAccessibilityPermission() }
                )
            }
            .padding(4)
        } label: {
            Label("macOS 権限ステータス", systemImage: "lock.shield")
                .font(.system(size: 12, weight: .semibold))
        }
    }

    @ViewBuilder
    private func permissionRow(title: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
                .font(.system(size: 13))
            Text(title)
                .font(.system(size: 11.5))
            Spacer()
            if granted {
                Text("許可済み")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)
            } else {
                Button("許可する") {
                    action()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
    }

    // MARK: - 7. フッター

    private var footerSection: some View {
        HStack {
            Button("状態を更新") {
                appState.refreshPermissions()
                dockManager.reloadNativeCorners()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()

            Button("SnapMission を終了", role: .destructive) {
                onQuit()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.top, 2)
    }
}
