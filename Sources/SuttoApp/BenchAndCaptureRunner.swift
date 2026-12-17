import AppKit
import Darwin
import QuartzCore
import SuttoCore
import WebKit

struct IsolatedBenchEnvironment {
    let suiteName: String
    let tempDir: URL
    let extraDirs: [URL]
}

struct PreviewMetricsSnapshot: Sendable {
    let blockCount: Int?
    let patchCount: Int?
    let loadedExtensions: [String]?
    let firstText: String
    let secondText: String
    let mermaidRenders: Int
    let alertCount: Int
    let katexCount: Int
    let mermaidSvgCount: Int
    let mermaidFallbackCount: Int
    let mathFallbackCount: Int
    let hasJavascriptHref: Int
    let imgTagCount: Int
    let taggedSvgUnchanged: Bool

    init(dictionary: [String: Any]) {
        self.blockCount = dictionary["blockCount"] as? Int
        self.patchCount = dictionary["patchCount"] as? Int
        self.loadedExtensions = dictionary["loadedExtensions"] as? [String]
        self.firstText = dictionary["firstText"] as? String ?? ""
        self.secondText = dictionary["secondText"] as? String ?? ""
        self.mermaidRenders = dictionary["mermaidRenders"] as? Int ?? -1
        self.alertCount = dictionary["alertCount"] as? Int ?? -1
        self.katexCount = dictionary["katexCount"] as? Int ?? -1
        self.mermaidSvgCount = dictionary["mermaidSvgCount"] as? Int ?? -1
        self.mermaidFallbackCount = dictionary["mermaidFallbackCount"] as? Int ?? -1
        self.mathFallbackCount = dictionary["mathFallbackCount"] as? Int ?? -1
        self.hasJavascriptHref = dictionary["hasJavascriptHref"] as? Int ?? -1
        self.imgTagCount = dictionary["imgTagCount"] as? Int ?? -1
        self.taggedSvgUnchanged = dictionary["taggedSvgUnchanged"] as? Bool ?? false
    }
}

@MainActor
enum BenchAndCaptureRunner {
    enum TargetDisplayMode {
        case editor
        case preview
        case split
    }

    static func run(mode: LaunchMode, processStartTimeNs: UInt64) {
        switch mode {
        case .interactive:
            return
        case .benchLaunch:
            runLaunchBenchmark(processStartTimeNs: processStartTimeNs)
        case .benchMemory:
            runMemoryFootprintBenchmark()
        case .benchPreview:
            runPreviewEndToEndBenchmark()
        case .benchExtensions:
            runExtensionsLiveVerification()
        case .benchToggle50:
            runToggle50AndIdleCPUBenchmark()
        case .benchTyping:
            runTypingLatencyBenchmark()
        case .benchE2EGUI:
            runGUIEndToEndVerification()
        case .captureScreenshots(let outputDirectory):
            runScreenshotCapture(outputDirectory: outputDirectory)
        }
    }

    // MARK: - Shared Harness Utilities

    static func primaryDocumentAndWindowController() -> (SuttoDocument, SuttoWindowController)? {
        guard let doc = NSDocumentController.shared.documents.first as? SuttoDocument,
              let wc = doc.windowControllers.first as? SuttoWindowController
        else { return nil }
        return (doc, wc)
    }

    static func currentPhysicalFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func sleepMs(_ milliseconds: UInt64) async {
        try? await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }

    @discardableResult
    static func waitUntil(
        attempts: Int,
        intervalMs: UInt64,
        condition: () async -> Bool
    ) async -> Bool {
        if await condition() { return true }
        for _ in 0..<attempts {
            await sleepMs(intervalMs)
            if await condition() { return true }
        }
        return false
    }

    static func withIsolatedBenchEnvironment(
        suitePrefix: String,
        tempDirPrefix: String? = nil,
        extraTempDirPrefixes: [String] = [],
        errorPrefix: String,
        initialPreferences: AppPreferences,
        body: @escaping @MainActor (IsolatedBenchEnvironment) async -> Int32
    ) {
        let suiteName = "\(suitePrefix).\(UUID().uuidString)"
        guard let benchDefaults = UserDefaults(suiteName: suiteName) else {
            fputs("\(errorPrefix): failed to create isolated UserDefaults suite\n", stderr)
            exit(1)
        }
        ExtensionSettingsStore.activeDefaults = benchDefaults
        AppPreferencesStore.activeDefaults = benchDefaults
        updatePreferences { $0 = initialPreferences }

        let tempBase = FileManager.default.temporaryDirectory
        let tempDir: URL
        if let tempDirPrefix {
            tempDir = tempBase.appendingPathComponent("\(tempDirPrefix)-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } else {
            tempDir = tempBase
        }
        let extraDirs: [URL] = extraTempDirPrefixes.map { prefix in
            let url = tempBase.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        let env = IsolatedBenchEnvironment(suiteName: suiteName, tempDir: tempDir, extraDirs: extraDirs)
        Task { @MainActor in
            let exitCode = await body(env)
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            if tempDirPrefix != nil {
                try? FileManager.default.removeItem(at: tempDir)
            }
            for dir in extraDirs {
                try? FileManager.default.removeItem(at: dir)
            }
            fflush(stdout)
            fflush(stderr)
            exit(exitCode)
        }
    }

    @discardableResult
    static func saveDocumentAsync(
        _ doc: SuttoDocument,
        to url: URL,
        ofType typeName: String = "net.daringfireball.markdown",
        for operation: NSDocument.SaveOperationType = .saveAsOperation
    ) async -> Error? {
        await withCheckedContinuation { cont in
            doc.save(to: url, ofType: typeName, for: operation) { err in
                cont.resume(returning: err)
            }
        }
    }

    static func findInPreviewAsync(
        _ preview: MarkdownPreviewController,
        query: String
    ) async -> (Int, Int) {
        await withCheckedContinuation { cont in
            preview.findInPreview(query: query) { cur, total, _ in
                cont.resume(returning: (cur, total))
            }
        }
    }

    static func stepFindInPreviewAsync(
        _ preview: MarkdownPreviewController,
        delta: Int
    ) async -> (Int, Int) {
        await withCheckedContinuation { cont in
            preview.stepFindInPreview(delta: delta) { cur, total, _ in
                cont.resume(returning: (cur, total))
            }
        }
    }

    static func fetchMetricsAsync(_ preview: MarkdownPreviewController) async -> PreviewMetricsSnapshot? {
        await withCheckedContinuation { cont in
            preview.fetchMetrics { dict in
                cont.resume(returning: dict.map(PreviewMetricsSnapshot.init(dictionary:)))
            }
        }
    }

    static func fetchMermaidCounts(controller: MarkdownPreviewController) async -> (Int, Int) {
        let metrics = await fetchMetricsAsync(controller)
        return (max(0, metrics?.mermaidFallbackCount ?? 0), max(0, metrics?.mermaidSvgCount ?? 0))
    }

    static func evalJSBool(webView: WKWebView?, script: String) async -> Bool? {
        guard let webView else { return nil }
        return (try? await webView.evaluateJavaScript(script)) as? Bool
    }

    static func evalPreviewBool(_ wc: SuttoWindowController, _ script: String) async -> Bool {
        await evalJSBool(webView: wc.markdownPreview.webView, script: script) ?? false
    }

    static func evalJSDouble(webView: WKWebView?, script: String) async -> Double? {
        guard let webView else { return nil }
        let val = try? await webView.evaluateJavaScript(script)
        if let d = val as? Double { return d }
        if let n = val as? NSNumber { return n.doubleValue }
        return nil
    }

    static func evalCSPContent(webView: WKWebView?) async -> String {
        guard let webView else { return "" }
        let script = """
        (() => {
            const meta = document.querySelector('meta[http-equiv="Content-Security-Policy"]');
            return meta ? (meta.getAttribute('content') || '') : '';
        })()
        """
        return (try? await webView.evaluateJavaScript(script)) as? String ?? ""
    }

    static func ensureDisplayMode(_ target: TargetDisplayMode, on wc: SuttoWindowController) {
        switch target {
        case .editor:
            if wc.currentDisplayMode != .editor {
                wc.togglePreview(nil)
                if wc.currentDisplayMode != .editor {
                    wc.togglePreview(nil)
                }
            }
        case .preview:
            if wc.currentDisplayMode != .preview {
                wc.togglePreview(nil)
            }
        case .split:
            if !(wc.currentDisplayMode.showsEditor && wc.currentDisplayMode.showsPreview) {
                wc.toggleSplitView(nil)
            }
        }
    }

    @discardableResult
    static func updatePreferences(_ mutate: (inout AppPreferences) -> Void) -> AppPreferences {
        AppPreferencesStore().update(mutate)
    }

    @discardableResult
    static func updateExtensions(_ mutate: (inout ExtensionSettings) -> Void) -> ExtensionSettings {
        ExtensionSettingsStore().update(mutate)
    }

    static func collectButtonTitles(in view: NSView?) -> [String] {
        guard let view else { return [] }
        var out: [String] = []
        if let btn = view as? NSButton, !btn.title.isEmpty {
            out.append(btn.title)
        }
        for sub in view.subviews {
            out.append(contentsOf: collectButtonTitles(in: sub))
        }
        return out
    }

    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(ceil(p * Double(sorted.count))) - 1))
        return sorted[idx]
    }

    // MARK: - Launch, Memory, Preview, Extensions, Toggle50, and Typing Benchmarks

    private static func runLaunchBenchmark(processStartTimeNs: UInt64) {
        DispatchQueue.main.async {
            let docs = NSDocumentController.shared.documents
            let wc = docs.first?.windowControllers.first as? SuttoWindowController
            let window = wc?.window ?? NSApp.keyWindow ?? NSApp.windows.first
            window?.displayIfNeeded()
            let readyNs = DispatchTime.now().uptimeNanoseconds
            let inProcessMs = Double(readyNs - processStartTimeNs) / 1_000_000.0
            let firstResp = window?.firstResponder
            let tv = wc?.textView
            let isTK2 = tv?.isUsingTextKit2 ?? false
            let isFocused = (firstResp is SuttoTextView)
            let hasWebView = wc?.markdownPreview.webView != nil
            print(String(
                format: "SUTTO_LAUNCH_READY in_process_ms=%.3f docs=%d textkit2=%@ focused=%@ webview=%@",
                inProcessMs,
                docs.count,
                isTK2 ? "true" : "false",
                isFocused ? "true" : "false",
                hasWebView ? "true" : "false"
            ))
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }

    private static func runMemoryFootprintBenchmark() {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) {
            let footprintBytes = currentPhysicalFootprintBytes()
            let mib = Double(footprintBytes) / (1024.0 * 1024.0)
            print(String(format: "SUTTO_MEMORY_FOOTPRINT bytes=%llu mib=%.2f", footprintBytes, mib))
            fflush(stdout)
            exit(0)
        }
    }

    private static func runPreviewEndToEndBenchmark() {
        guard let (_, wc) = primaryDocumentAndWindowController() else {
            fputs("SUTTO_BENCH_PREVIEW_ERROR no document\n", stderr)
            NSApp.terminate(nil)
            return
        }

        let sampleUnit = """
        ## 日本語プレビュー性能測定

        スッと開いてすぐ書ける。**強調**と*斜体*と~~取り消し線~~と`code()`と[リンク](https://example.com)と![代替](img/sample.png)。

        - 項目1
        - [x] タスク完了
        - [ ] 未完了タスク

        > 引用文の段落です。

        | 項目 | 値 |
        | --- | ---: |
        | 速度 | 高速 |

        ```swift
        let answer = 42
        ```

        """
        var text = "# Sutto 100 KiB Benchmark\n\nIntro paragraph for single-block DOM patch test.\n\n"
        while text.utf8.count < 102_400 {
            text.append(sampleUnit)
        }
        wc.loadInitialText(text)
        let bytesCount = text.utf8.count
        let firstPreviewStart = DispatchTime.now().uptimeNanoseconds

        var phase = 0
        var firstPreviewMs = 0.0
        var splitUpdateStart: UInt64 = 0
        var splitUpdateMs = 0.0
        var patchDomMs = 0.0

        wc.markdownPreview.onPatchApplied = { [weak wc] _, domMs in
            guard let wc else { return }
            if phase == 0 {
                firstPreviewMs = Double(DispatchTime.now().uptimeNanoseconds - firstPreviewStart) / 1_000_000.0
                phase = 1
                wc.toggleSplitView(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    splitUpdateStart = DispatchTime.now().uptimeNanoseconds
                    wc.textView.insertText("SUTTO_PATCH_MARKER ", replacementRange: NSRange(location: 28, length: 0))
                }
            } else if phase == 1 {
                splitUpdateMs = Double(DispatchTime.now().uptimeNanoseconds - splitUpdateStart) / 1_000_000.0
                patchDomMs = domMs
                phase = 2
                Task { @MainActor in
                    let metrics = await fetchMetricsAsync(wc.markdownPreview)
                    let nativeShellLoads = wc.markdownPreview.nativeShellLoadCount
                    let patchCount = metrics?.patchCount ?? -1
                    let blockCount = metrics?.blockCount ?? -1
                    let loadedExts = metrics?.loadedExtensions?.count ?? -1
                    let firstText = metrics?.firstText ?? ""
                    let secondText = metrics?.secondText ?? ""
                    let markerPresent = firstText.contains("SUTTO_PATCH_MARKER") || secondText.contains("SUTTO_PATCH_MARKER")
                    let appMemMiB = Double(currentPhysicalFootprintBytes()) / (1024.0 * 1024.0)
                    let isTK2 = wc.textView.isUsingTextKit2
                    print(String(
                        format: "SUTTO_PREVIEW_BENCH bytes=%d first_preview_ms=%.2f split_update_ms=%.2f dom_patch_ms=%.2f shell_loads=%d patches=%d blocks=%d loaded_exts=%d marker=%@ app_mib=%.2f textkit2=%@",
                        bytesCount, firstPreviewMs, splitUpdateMs, patchDomMs,
                        nativeShellLoads, patchCount, blockCount, loadedExts,
                        markerPresent ? "true" : "false",
                        appMemMiB,
                        isTK2 ? "true" : "false"
                    ))
                    fflush(stdout)
                    if CommandLine.arguments.contains("--hold") {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        let settledMiB = Double(currentPhysicalFootprintBytes()) / (1024.0 * 1024.0)
                        print(String(format: "SUTTO_PREVIEW_SETTLED app_mib=%.2f", settledMiB))
                        fflush(stdout)
                        exit(0)
                    } else if let holdArg = CommandLine.arguments.first(where: { $0.hasPrefix("--hold-seconds=") }),
                              let secs = Double(holdArg.dropFirst("--hold-seconds=".count)),
                              secs > 0
                    {
                        try? await Task.sleep(nanoseconds: UInt64(secs * 1_000_000_000))
                        exit(0)
                    } else {
                        exit(0)
                    }
                }
            }
        }

        wc.togglePreview(nil)
    }

    private static func runExtensionsLiveVerification() {
        guard let (_, wc) = primaryDocumentAndWindowController() else {
            fputs("SUTTO_EXT_ERROR no document\n", stderr)
            NSApp.terminate(nil)
            return
        }

        withIsolatedBenchEnvironment(
            suitePrefix: "sutto.bench.extensions",
            errorPrefix: "SUTTO_EXT_ERROR",
            initialPreferences: AppPreferences(
                appearance: .system,
                autosaveEnabled: false,
                loadRemoteMediaEnabled: false
            )
        ) { _ in
            updateExtensions {
                $0 = ExtensionSettings(githubAlertsEnabled: true, texMathEnabled: true, mermaidEnabled: true)
            }
            wc.loadInitialText("# Plain Heading\n\nJust normal text with $5 and $10.\n")
            wc.toggleSplitView(nil)

            await sleepMs(800)
            guard let plainMetrics = await fetchMetricsAsync(wc.markdownPreview),
                  let plainLoaded = plainMetrics.loadedExtensions,
                  let plainBlocks = plainMetrics.blockCount,
                  plainBlocks == 2
            else {
                fputs("SUTTO_EXT_PLAIN_FAIL metrics=invalid\n", stderr)
                return 1
            }
            print("SUTTO_EXT_PLAIN blocks=\(plainBlocks) loaded_exts=\(plainLoaded.count) list=\(plainLoaded)")

            let richMD = """
            Editable intro paragraph.

            > [!NOTE]
            > Note text

            > [!TIP]
            > Tip text

            > [!IMPORTANT]
            > Important text

            > [!WARNING]
            > Warning text

            > [!CAUTION]
            > Caution text

            Inline $a_1 + b_2 = \\frac{1}{2}$ and broken $\\unknowncmd{$ and untrusted $\\href{javascript:alert(1)}{click}$.

            $$
            \\begin{aligned}
            x_1 &= 1 \\\\
            + x_2 &= 2
            \\end{aligned}
            $$

            ```math
            E = mc^2
            ```

            ```mermaid
            graph TD
                A["<img src=x onerror=alert(1)>"] --> B[Write]
                B --> C[Preview]
                click A "javascript:alert(1)"
            ```

            ```mermaid
            graph TD
                BROKEN -->> [invalid syntax
            ```
            """
            wc.loadInitialText(richMD)

            await sleepMs(1800)
            _ = try? await wc.markdownPreview.webView?.evaluateJavaScript("window.__sutto && window.__sutto.tagFirstMermaidSvg();")
            guard let beforeEdit = await fetchMetricsAsync(wc.markdownPreview) else {
                fputs("SUTTO_EXT_RICH_FAIL nil metrics\n", stderr)
                return 1
            }
            let mmdBefore = beforeEdit.mermaidRenders
            let alerts = beforeEdit.alertCount
            let katex = beforeEdit.katexCount
            let mmdSvg = beforeEdit.mermaidSvgCount
            let mmdFallback = beforeEdit.mermaidFallbackCount
            let mathFallback = beforeEdit.mathFallbackCount
            let jsHref = beforeEdit.hasJavascriptHref
            let imgCount = beforeEdit.imgTagCount
            let loaded = beforeEdit.loadedExtensions ?? []
            print("SUTTO_EXT_RICH alerts=\(alerts) katex=\(katex) math_fallback=\(mathFallback) mermaid_svg=\(mmdSvg) mermaid_fallback=\(mmdFallback) mmd_renders=\(mmdBefore) js_href=\(jsHref) img_tags=\(imgCount) loaded=\(loaded)")

            wc.textView.insertText("UPDATED ", replacementRange: NSRange(location: 0, length: 0))

            await sleepMs(600)
            guard let afterEdit = await fetchMetricsAsync(wc.markdownPreview) else {
                fputs("SUTTO_EXT_AFTER_FAIL nil metrics\n", stderr)
                return 1
            }
            let mmdAfter = afterEdit.mermaidRenders
            let shellLoads = wc.markdownPreview.nativeShellLoadCount
            let editedOK = afterEdit.firstText.contains("UPDATED")
            let svgSameNode = afterEdit.taggedSvgUnchanged
            print("SUTTO_EXT_AFTER_EDIT shell_loads=\(shellLoads) mmd_renders_before=\(mmdBefore) mmd_renders_after=\(mmdAfter) svg_same_node=\(svgSameNode) edited_ok=\(editedOK)")

            let pass = plainLoaded.isEmpty
                && alerts == 5
                && katex == 4
                && mathFallback == 1
                && mmdSvg == 1
                && mmdFallback == 1
                && jsHref == 0
                && imgCount == 0
                && shellLoads == 1
                && mmdBefore == 1
                && mmdAfter == 1
                && svgSameNode
                && editedOK
            print("SUTTO_EXT_VERDICT=\(pass ? "PASS" : "FAIL")")
            return pass ? 0 : 1
        }
    }

    private static func runToggle50AndIdleCPUBenchmark() {
        guard let (_, wc) = primaryDocumentAndWindowController() else {
            fputs("SUTTO_STRESS_ERROR no document\n", stderr)
            NSApp.terminate(nil)
            return
        }

        var text = "# Stress Test\n\n"
        for i in 0..<200 {
            text.append("段落 \(i): スッと切り替えるテスト **強調** と `code`。\n\n")
        }
        wc.loadInitialText(text)
        let savedRange = NSRange(location: 16, length: 5)
        wc.textView.setSelectedRange(savedRange)

        Task { @MainActor in
            let totalToggles = 50
            for step in 0..<totalToggles {
                if step % 3 == 1 {
                    wc.toggleSplitView(nil)
                } else {
                    wc.togglePreview(nil)
                }
                await sleepMs(25)
            }
            ensureDisplayMode(.editor, on: wc)
            let restoredRange = wc.textView.selectedRange()
            let memAfterToggles = Double(currentPhysicalFootprintBytes()) / (1024.0 * 1024.0)
            let shellLoads = wc.markdownPreview.nativeShellLoadCount
            print(String(
                format: "SUTTO_TOGGLE_50 toggles=%d shell_loads=%d selection_preserved=%@ mem_mib=%.2f textkit2=%@",
                totalToggles, shellLoads,
                (restoredRange == savedRange) ? "true" : "false",
                memAfterToggles,
                wc.textView.isUsingTextKit2 ? "true" : "false"
            ))
            fflush(stdout)
            let pass = (restoredRange == savedRange) && wc.textView.isUsingTextKit2 && shellLoads == 1
            exit(pass ? 0 : 1)
        }
    }

    private static func runTypingLatencyBenchmark() {
        guard let (_, wc) = primaryDocumentAndWindowController() else {
            exit(1)
        }

        let sampleUnit = """
        ## 日本語入力フレーム応答ベンチマーク

        スッと開いてすぐ書ける。**強調**と*斜体*と`code()`と[リンク](https://example.com)。
        日本語の変換や長文編集でも 1 フレーム以内に描画を完了します。

        - 項目 1
        - 項目 2

        """
        var text = "# Typing Latency 100 KiB Benchmark\n\n"
        while text.utf8.count < 102_400 {
            text.append(sampleUnit)
        }
        wc.loadInitialText(text)
        let bytesCount = text.utf8.count

        let window = wc.window
        window?.makeKeyAndOrderFront(nil)
        window?.displayIfNeeded()

        let refreshHz = max(60, window?.screen?.maximumFramesPerSecond ?? 60)
        let frameBudgetMs = 1000.0 / Double(refreshHz)
        let chars = ["あ", "い", "う", "え", "お", "漢", "字", "a", "b", " "]

        func measureBurst(count: Int, intervalNs: UInt64) async -> [Double] {
            var samples: [Double] = []
            samples.reserveCapacity(count)
            wc.textView.setSelectedRange(NSRange(location: 38, length: 0))
            for i in 0..<(count + 5) {
                let ch = chars[i % chars.count]
                let loc = 38 + (i % 20)
                let t0 = DispatchTime.now().uptimeNanoseconds
                wc.textView.insertText(ch, replacementRange: NSRange(location: loc, length: 0))
                CATransaction.flush()
                window?.displayIfNeeded()
                let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
                if i >= 5 {
                    samples.append(elapsedMs)
                }
                if intervalNs > 0 {
                    try? await Task.sleep(nanoseconds: intervalNs)
                }
            }
            return samples
        }

        Task { @MainActor in
            let editorSamples = await measureBurst(count: 60, intervalNs: 5_000_000)

            var splitReady = false
            wc.markdownPreview.onPatchApplied = { _, _ in
                splitReady = true
            }
            wc.toggleSplitView(nil)
            _ = await waitUntil(attempts: 100, intervalMs: 20) { splitReady }
            await sleepMs(100)

            let splitSamples = await measureBurst(count: 60, intervalNs: 16_000_000)

            let editorSorted = editorSamples.sorted()
            let splitSorted = splitSamples.sorted()
            let edP50 = percentile(editorSorted, 0.50)
            let edP95 = percentile(editorSorted, 0.95)
            let edMax = editorSorted.last ?? 0
            let spP50 = percentile(splitSorted, 0.50)
            let spP95 = percentile(splitSorted, 0.95)
            let spMax = splitSorted.last ?? 0
            let isTK2 = wc.textView.isUsingTextKit2
            let pass = splitReady && isTK2 && edP95 <= frameBudgetMs && spP95 <= frameBudgetMs

            print(String(
                format: "SUTTO_TYPING_BENCH bytes=%d refresh_hz=%d frame_budget_ms=%.2f editor_p50_ms=%.3f editor_p95_ms=%.3f editor_max_ms=%.3f split_p50_ms=%.3f split_p95_ms=%.3f split_max_ms=%.3f textkit2=%@ verdict=%@",
                bytesCount, refreshHz, frameBudgetMs,
                edP50, edP95, edMax,
                spP50, spP95, spMax,
                isTK2 ? "true" : "false",
                pass ? "PASS" : "FAIL"
            ))
            fflush(stdout)
            exit(pass ? 0 : 1)
        }
    }
}
