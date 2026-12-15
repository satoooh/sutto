import AppKit

let startNs = DispatchTime.now().uptimeNanoseconds
let rawArgs = CommandLine.arguments
let args = Set(rawArgs)
let benchLaunch = args.contains("--bench-launch")
let benchMem = args.contains("--bench-mem")
let benchPreview = args.contains("--bench-preview")
let benchExtensions = args.contains("--bench-extensions")
let benchToggle50 = args.contains("--bench-toggle-50")
let benchTyping = args.contains("--bench-typing")
let benchE2EGUI = args.contains("--bench-e2e-gui")
let captureScreenshotsDir: String? = rawArgs
    .first(where: { $0.hasPrefix("--capture-screenshots=") })
    .map { String($0.dropFirst("--capture-screenshots=".count)) }

let app = NSApplication.shared
let documentController = SuttoDocumentController()
let delegate = AppDelegate(
    benchLaunchMode: benchLaunch,
    benchMemoryMode: benchMem,
    benchPreviewMode: benchPreview,
    benchExtensionsMode: benchExtensions,
    benchToggle50Mode: benchToggle50,
    benchTypingMode: benchTyping,
    benchE2EGUIMode: benchE2EGUI,
    captureScreenshotsDir: captureScreenshotsDir,
    processStartTimeNs: startNs
)
app.delegate = delegate
withExtendedLifetime(documentController) {
    app.run()
}
