import AppKit

let startNs = DispatchTime.now().uptimeNanoseconds
let launchMode = LaunchMode.parse(arguments: CommandLine.arguments)

let app = NSApplication.shared
let documentController = SuttoDocumentController()
let delegate = AppDelegate(launchMode: launchMode, processStartTimeNs: startNs)
app.delegate = delegate
withExtendedLifetime(documentController) {
    app.run()
}
