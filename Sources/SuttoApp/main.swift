import AppKit

let startNs = DispatchTime.now().uptimeNanoseconds
let args = Set(CommandLine.arguments)
let benchLaunch = args.contains("--bench-launch")
let benchMem = args.contains("--bench-mem")
let benchPreview = args.contains("--bench-preview")
let benchExtensions = args.contains("--bench-extensions")
let benchToggle50 = args.contains("--bench-toggle-50")

let app = NSApplication.shared
let documentController = SuttoDocumentController()
let delegate = AppDelegate(
    benchLaunchMode: benchLaunch,
    benchMemoryMode: benchMem,
    benchPreviewMode: benchPreview,
    benchExtensionsMode: benchExtensions,
    benchToggle50Mode: benchToggle50,
    processStartTimeNs: startNs
)
app.delegate = delegate
withExtendedLifetime(documentController) {
    app.run()
}
