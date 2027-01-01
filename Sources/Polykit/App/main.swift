import AppKit

// A second copy of this program does the slow text recognition, so it can never freeze the app.
TextScan.runHelperIfAsked()

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    #if DEBUG
    if CommandLine.arguments.contains("--selftest") { SelfTest.run() }
    #endif
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
