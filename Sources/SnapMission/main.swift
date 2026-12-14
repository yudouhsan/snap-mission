import AppKit

/// SnapMission アプリケーションのエントリーポイント
@MainActor
private func startApplication() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

MainActor.assumeIsolated {
    startApplication()
}
