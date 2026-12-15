import AppKit

let startNs = DispatchTime.now().uptimeNanoseconds
let args = Set(CommandLine.arguments)
let benchLaunch = args.contains("--bench-launch")
let benchMem = args.contains("--bench-mem")

let app = NSApplication.shared
let documentController = SuttoDocumentController()
let delegate = AppDelegate(
    benchLaunchMode: benchLaunch,
    benchMemoryMode: benchMem,
    processStartTimeNs: startNs
)
app.delegate = delegate
withExtendedLifetime(documentController) {
    app.run()
}
