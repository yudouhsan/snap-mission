import AppKit
import SwiftUI

/// 空間ズーム整列アニメーション対応のフルスクリーンオーバーレイ UI
struct OverlayView: View {
    @ObservedObject var appState: AppState
    let onSelectWindow: (WindowItem) -> Void
    let onCloseWindow: (WindowItem) -> Void
    let onDismiss: () -> Void
    let onOpenSettings: () -> Void

    @State private var hoveredWindowID: CGWindowID?

    private var displayedWindows: [WindowItem] {
        let filtered = appState.filteredWindows
        if appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return filtered
        }
        return LayoutEngine.computeLayout(for: filtered, in: appState.overlayScreenSize)
    }

    var body: some View {
        let items = displayedWindows
        let needsScreenRecordingBanner = !appState.hasScreenRecordingPermission && !items.contains(where: { $0.thumbnail != nil })

        ZStack(alignment: .top) {
            // 純正Mission Control風の透過背景レイヤー（クリックでキャンセル閉じる）
            backdropLayer
                .ignoresSafeArea()
                .opacity(appState.backdropVisible ? 1.0 : 0.0)
                .contentShape(Rectangle())
                .onTapGesture {
                    onDismiss()
                }

            // ウィンドウカード空間配置レイヤー（左上原点）
            ZStack(alignment: .topLeading) {
                Color.clear

                if items.isEmpty {
                    emptyStateView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(appState.backdropVisible ? 1.0 : 0.0)
                } else {
                    ForEach(Array(items.enumerated()), id: \.element.windowID) { index, item in
                        let rect = appState.isLayoutExpanded ? item.targetGridRect : item.originalLocalRect
                        let isSelected = (appState.selectedIndex == index)
                        let isHovered = (hoveredWindowID == item.windowID)

                        WindowCardView(
                            item: item,
                            quickNumber: (appState.showQuickNumberBadges && index < 9) ? (index + 1) : nil,
                            isExpanded: appState.isLayoutExpanded,
                            isSelected: isSelected,
                            isHovered: isHovered,
                            showCloseButton: appState.hasAccessibilityPermission,
                            onSelect: {
                                onSelectWindow(item)
                            },
                            onClose: {
                                onCloseWindow(item)
                            }
                        )
                        .frame(width: max(40, rect.width), height: max(40, rect.height))
                        .position(x: rect.midX, y: rect.midY)
                        .zIndex(isHovered || isSelected ? 1000 : Double(items.count - item.zOrderIndex))
                        .onHover { hovering in
                            if hovering {
                                hoveredWindowID = item.windowID
                                appState.selectedIndex = index
                            } else if hoveredWindowID == item.windowID {
                                hoveredWindowID = nil
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 上部コントロールバー＆権限案内バナー
            VStack(spacing: 10) {
                topControlBar(windowCount: items.count)

                if needsScreenRecordingBanner {
                    screenRecordingGuideBanner
                }
            }
            .padding(.top, 16)
            .padding(.horizontal, 28)
            .opacity(appState.backdropVisible ? 1.0 : 0.0)
            .offset(y: appState.backdropVisible ? 0 : -12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 透過背景レイヤー

    @ViewBuilder
    private var backdropLayer: some View {
        switch appState.backgroundStyle {
        case .clearGlass:
            ZStack {
                VisualEffectBackground(material: .fullScreenUI, blendingMode: .behindWindow)
                    .opacity(0.58)
                Color.black.opacity(appState.backdropTintOpacity)
            }

        case .seeThrough:
            // ブラーなし完全透過（クリック判定維持のため最小限の 0.01 不透明度を確保）
            Color.black.opacity(max(0.01, appState.backdropTintOpacity))

        case .wallpaper:
            if let wallpaper = appState.currentWallpaper {
                ZStack {
                    Image(nsImage: wallpaper)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .blur(radius: 14)
                    Color.black.opacity(appState.backdropTintOpacity)
                }
            } else {
                ZStack {
                    VisualEffectBackground(material: .fullScreenUI, blendingMode: .behindWindow)
                        .opacity(0.58)
                    Color.black.opacity(appState.backdropTintOpacity)
                }
            }
        }
    }

    // MARK: - 上部バー

    @ViewBuilder
    private func topControlBar(windowCount: Int) -> some View {
        HStack(spacing: 10) {
            // アプリバッジ＆現在速度モード表示
            HStack(spacing: 6) {
                Image(systemName: "rectangle.3.group.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.cyan)
                Text("SnapMission")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                Divider()
                    .frame(height: 14)
                    .background(Color.white.opacity(0.25))
                Text(appState.activeModeBadgeText)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                Text("・ \(windowCount)枚")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.black.opacity(0.52), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))

            // リアルタイム検索ボックス
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                TextField("アプリ名・タイトルで絞り込み（数字1-9で即選択）", text: $appState.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white)
                    .frame(width: 240)
                if !appState.searchQuery.isEmpty {
                    Button {
                        appState.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.black.opacity(0.54), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 1))

            Spacer()

            // 背景透過スタイル リアルタイム切替セグメント
            HStack(spacing: 2) {
                ForEach(BackgroundStyle.allCases) { style in
                    let active = (appState.backgroundStyle == style)
                    Button {
                        appState.backgroundStyle = style
                    } label: {
                        Text(style.shortTitle)
                            .font(.system(size: 11, weight: active ? .bold : .medium))
                            .foregroundStyle(.white.opacity(active ? 1.0 : 0.72))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                active ? Color.cyan.opacity(0.65) : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color.black.opacity(0.52), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))

            // 右側：設定ボタン ＋ 閉じるボタン
            HStack(spacing: 8) {
                Button {
                    onDismiss()
                    onOpenSettings()
                } label: {
                    Label("設定", systemImage: "gearshape.fill")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.52), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(Color.black.opacity(0.52), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .help("閉じる (Esc)")
            }
        }
        .padding(.vertical, 4)
    }

    private var screenRecordingGuideBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "video.badge.plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)

            Text("各アプリの開いている画面（ライブプレビュー）を表示するには「画面収録」の許可が必要です")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)

            Button {
                onDismiss()
                appState.requestScreenRecordingPermission()
            } label: {
                Text("1. 画面収録を許可する")
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.orange, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                appState.relaunchApp()
            } label: {
                Text("2. 再起動して反映")
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.cyan.opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.68), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.orange.opacity(0.65), lineWidth: 1))
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.white.opacity(0.8))
            Text(appState.searchQuery.isEmpty ? "表示中のウィンドウが見つかりません" : "「\(appState.searchQuery)」に一致するウィンドウがありません")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
            Text("Escキーまたは背景クリックで閉じます")
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(28)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// 純正Mission Control風の立体ウィンドウプレビューカード
private struct WindowCardView: View {
    let item: WindowItem
    let quickNumber: Int?
    let isExpanded: Bool
    let isSelected: Bool
    let isHovered: Bool
    let showCloseButton: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    private var isHighlighted: Bool {
        isHovered || isSelected
    }

    var body: some View {
        VStack(spacing: 6) {
            // ウィンドウサムネイル本体（実際のウィンドウ形状に沿ったフィット表示）
            thumbnailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 下部ラベルカプセル（透過背景上でも確実に読める高コントラストデザイン）
            if isExpanded {
                HStack(spacing: 7) {
                    if let icon = item.appIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 22, height: 22)
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    } else {
                        Image(systemName: "macwindow")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.9))
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.windowTitle)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if item.windowTitle != item.appName {
                            Text(item.appName)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Color.black.opacity(isHighlighted ? 0.74 : 0.54),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        isHighlighted ? Color.cyan.opacity(0.85) : Color.white.opacity(0.18),
                        lineWidth: 1
                    )
                )
                .frame(height: max(30, LayoutEngine.labelFooterHeight - 6))
                .transition(.opacity)
            }
        }
        .scaleEffect(isExpanded && isHovered ? 1.02 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
    }

    @ViewBuilder
    private var thumbnailContent: some View {
        if let cgImage = item.thumbnail {
            Image(decorative: cgImage, scale: 1.0)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isHighlighted ? Color.cyan : Color.white.opacity(0.28),
                            lineWidth: isHighlighted ? 2.8 : 1.0
                        )
                )
                .overlay(alignment: .topLeading) {
                    cardBadgesOverlay
                }
                .shadow(
                    color: isHighlighted ? Color.cyan.opacity(0.45) : Color.black.opacity(0.42),
                    radius: isHighlighted ? 18 : 12,
                    y: isHighlighted ? 6 : 5
                )
        } else {
            // サムネイル未取得時・画面収録未許可時のすりガラスカード
            ZStack {
                VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                    .opacity(0.85)
                Color.white.opacity(0.08)

                VStack(spacing: 8) {
                    if let icon = item.appIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 56, height: 56)
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    }
                    Text(item.windowTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)

                    Text("\(item.appName) ・ \(Int(item.originalLocalRect.width))×\(Int(item.originalLocalRect.height))")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isHighlighted ? Color.cyan : Color.white.opacity(0.28),
                        lineWidth: isHighlighted ? 2.8 : 1.0
                    )
            )
            .overlay(alignment: .topLeading) {
                cardBadgesOverlay
            }
            .shadow(
                color: isHighlighted ? Color.cyan.opacity(0.45) : Color.black.opacity(0.38),
                radius: isHighlighted ? 18 : 12,
                y: isHighlighted ? 6 : 5
            )
        }
    }

    @ViewBuilder
    private var cardBadgesOverlay: some View {
        ZStack(alignment: .topLeading) {
            Color.clear

            if let quickNumber, isExpanded {
                Text("\(quickNumber)")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(
                        isHighlighted ? Color.cyan : Color.black.opacity(0.72),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.3), lineWidth: 0.8)
                    )
                    .padding(8)
            }

            if isHovered && isExpanded && showCloseButton {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            onClose()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(Color.black.opacity(0.76), in: Circle())
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .help("このウィンドウを閉じる")
                        .padding(8)
                    }
                    Spacer()
                }
            }
        }
    }
}

/// AppKit NSVisualEffectView を SwiftUI で扱うラッパー
private struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
