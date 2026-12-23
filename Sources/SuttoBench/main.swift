import Foundation
import SuttoCore

if CommandLine.arguments.contains("--large-doc") {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        await LargeDocumentBench.run()
        done.signal()
    }
    done.wait()
    exit(0)
}

func percentile(_ sorted: [Double], _ p: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let idx = min(sorted.count - 1, max(0, Int(ceil(p * Double(sorted.count))) - 1))
    return sorted[idx]
}

func makeJapaneseMarkdownDocument(targetBytes: Int) -> String {
    let section = """
    ## 日本語の編集とプレビュー性能の検証

    スッと開いて、すぐ書ける。絵文字 🎉🚀✨ と日本語と ASCII が混在する通常のドキュメントです。
    改行と段落、**強調**、*斜体*、~~取り消し線~~、`inline_code()`、[リンク](https://example.com)、![画像代替](assets/sample.png) を含みます。

    - タスク1: 原文の UTF-8 BOM と CRLF を保持する
    - タスク2: 日本語 IME の変換中に表示切替を保留する
    - [x] 完了済みの項目

    > 引用ブロックの中の文章です。
    > 複数行にわたる場合も正しく位置を対応させます。

    | 指標 | 目標 | 備考 |
    | --- | ---: | --- |
    | 起動 | 300 ms | p95 |
    | メモリ | 50 MiB | 編集単独 |

    ```swift
    func greet(_ name: String) -> String {
        "こんにちは、\\(name)!"
    }
    ```

    """
    var result = "# Sutto ベンチマーク文書\n\n"
    result.reserveCapacity(targetBytes + section.utf8.count)
    while result.utf8.count < targetBytes {
        result.append(section)
    }
    return result
}

let doc100K = makeJapaneseMarkdownDocument(targetBytes: 102_400)
let rawCRLF = Data(doc100K.replacingOccurrences(of: "\n", with: "\r\n").utf8)

var decodeTimes: [Double] = []
var encodeTimes: [Double] = []
var render100KTimes: [Double] = []
var diff100KTimes: [Double] = []
var errorCount = 0
let iterations = 30

let baseline100K = MarkdownRenderer.render(doc100K)
var edited100K = doc100K.replacingOccurrences(of: "スッと開いて", with: "スッと開いて即座に")
edited100K.makeContiguousUTF8()
// Warm up caches before measuring steady-state render latency
_ = MarkdownRenderer.render(edited100K)
_ = MarkdownRenderer.render(edited100K)

for _ in 0..<iterations {
    let t0 = DispatchTime.now().uptimeNanoseconds
    do {
        let decoded = try DocumentCodec.decode(rawCRLF)
        let t1 = DispatchTime.now().uptimeNanoseconds
        let reencoded = DocumentCodec.encode(decoded.text, metadata: decoded.metadata)
        let t2 = DispatchTime.now().uptimeNanoseconds
        if reencoded != rawCRLF { errorCount += 1 }
        decodeTimes.append(Double(t1 - t0) / 1_000_000.0)
        encodeTimes.append(Double(t2 - t1) / 1_000_000.0)
    } catch {
        errorCount += 1
    }

    let r0 = DispatchTime.now().uptimeNanoseconds
    let rendered = MarkdownRenderer.render(edited100K)
    let r1 = DispatchTime.now().uptimeNanoseconds
    let patch = BlockDiffer.diff(old: baseline100K.blocks, new: rendered.blocks)
    let r2 = DispatchTime.now().uptimeNanoseconds
    if rendered.blocks.isEmpty || patch.totalInsertedCount == 0 { errorCount += 1 }
    render100KTimes.append(Double(r1 - r0) / 1_000_000.0)
    diff100KTimes.append(Double(r2 - r1) / 1_000_000.0)
}

decodeTimes.sort()
encodeTimes.sort()
render100KTimes.sort()
diff100KTimes.sort()

print(String(format: "SUTTO_BENCH_CODEC bytes=%d runs=%d errors=%d decode_p50=%.3fms decode_p95=%.3fms encode_p50=%.3fms encode_p95=%.3fms",
             rawCRLF.count, iterations, errorCount,
             percentile(decodeTimes, 0.50), percentile(decodeTimes, 0.95),
             percentile(encodeTimes, 0.50), percentile(encodeTimes, 0.95)))

print(String(format: "SUTTO_BENCH_MD4C_100K bytes=%d blocks=%d runs=%d errors=%d render_p50=%.3fms render_p95=%.3fms diff_p50=%.3fms diff_p95=%.3fms",
             doc100K.utf8.count, baseline100K.blocks.count, iterations, errorCount,
             percentile(render100KTimes, 0.50), percentile(render100KTimes, 0.95),
             percentile(diff100KTimes, 0.50), percentile(diff100KTimes, 0.95)))

// Measure incremental local-paragraph fast path vs full render+diff on the EXACT same 100 KiB document
let cleanDoc = "Intro paragraph with 日本語テキスト。\n\n" + doc100K
let cleanBaseline = MarkdownRenderer.render(cleanDoc)
var sameDocFullRenderTimes: [Double] = []
var sameDocFullTotalTimes: [Double] = []
var mutatedSameDoc = cleanDoc
for _ in 0..<iterations {
    let idx = mutatedSameDoc.index(mutatedSameDoc.startIndex, offsetBy: 10)
    mutatedSameDoc.insert("あ", at: idx)
    let t0 = DispatchTime.now().uptimeNanoseconds
    let r = MarkdownRenderer.render(mutatedSameDoc)
    let t1 = DispatchTime.now().uptimeNanoseconds
    let p = BlockDiffer.diff(old: cleanBaseline.blocks, new: r.blocks)
    let t2 = DispatchTime.now().uptimeNanoseconds
    if r.blocks.isEmpty || p.hunks.isEmpty { errorCount += 1 }
    sameDocFullRenderTimes.append(Double(t1 - t0) / 1_000_000.0)
    sameDocFullTotalTimes.append(Double(t2 - t0) / 1_000_000.0)
}
sameDocFullRenderTimes.sort()
sameDocFullTotalTimes.sort()

let fastSema = DispatchSemaphore(value: 0)
final class FastBenchBox: @unchecked Sendable {
    var last: PreviewRenderOutput?
    var times: [Double] = []
    var hits = 0
}
let fastBox = FastBenchBox()
Task.detached {
    let pipe = PreviewPipeline(documentID: UUID(), debounceNs: 0, maxLatencyNs: 0)
    await pipe.setOutputHandler { out in
        fastBox.last = out
    }
    await pipe.activate(snapshot: cleanDoc, generation: 1, settings: .defaults, isComposingIME: false)
    let firstParaEndUTF16 = ("Intro paragraph with 日本語テキスト。" as NSString).length
    for i in 0..<iterations {
        let expectedGen = UInt64(i + 2)
        // Type sequentially at the END of the paragraph (real-world writing path)
        let ok = await pipe.enqueueDelta(
            EditDelta(utf16Location: firstParaEndUTF16 + i, utf16Length: 0, replacement: "あ", generation: expectedGen)
        )
        if ok, let out = fastBox.last, out.generation == expectedGen, out.usedIncrementalFastPath {
            fastBox.hits += 1
            fastBox.times.append(out.renderDurationMs)
        }
    }
    fastSema.signal()
}
fastSema.wait()
var fastTimes = fastBox.times
fastTimes.sort()
let fastP50 = percentile(fastTimes, 0.50)
let fastP95 = percentile(fastTimes, 0.95)
let fullRenderP95 = percentile(sameDocFullRenderTimes, 0.95)
let fullTotalP95 = percentile(sameDocFullTotalTimes, 0.95)
let ratioRender = fastP95 > 0 ? fullRenderP95 / fastP95 : 0
let ratioTotal = fastP95 > 0 ? fullTotalP95 / fastP95 : 0
if fastBox.hits < iterations || fastTimes.isEmpty {
    errorCount += 1
}
print(String(format: "SUTTO_BENCH_FASTPATH_100K bytes=%d hits=%d/%d full_render_p95=%.3fms full_total_p95=%.3fms fast_p50=%.4fms fast_p95=%.4fms speedup_vs_render=%.1fx speedup_vs_total=%.1fx",
             cleanDoc.utf8.count, fastBox.hits, iterations,
             fullRenderP95, fullTotalP95,
             fastP50, fastP95,
             ratioRender, ratioTotal))

let doc1M = makeJapaneseMarkdownDocument(targetBytes: 1_048_576)
let m1t0 = DispatchTime.now().uptimeNanoseconds
let res1M = MarkdownRenderer.render(doc1M)
let m1t1 = DispatchTime.now().uptimeNanoseconds
print(String(format: "SUTTO_BENCH_MD4C_1M bytes=%d blocks=%d render=%.3fms",
             doc1M.utf8.count, res1M.blocks.count, Double(m1t1 - m1t0) / 1_000_000.0))

let doc10M = makeJapaneseMarkdownDocument(targetBytes: 10_485_760)
let mirror10M = PreviewDocumentMirror(initialText: doc10M)
var mirrorDeltaTimes: [Double] = []
for i in 0..<30 {
    let dt0 = DispatchTime.now().uptimeNanoseconds
    let ok = mirror10M.apply(EditDelta(utf16Location: 500 + i, utf16Length: 0, replacement: "あ", generation: UInt64(i + 1)))
    let dt1 = DispatchTime.now().uptimeNanoseconds
    if !ok { errorCount += 1 }
    mirrorDeltaTimes.append(Double(dt1 - dt0) / 1_000_000.0)
}
mirrorDeltaTimes.sort()
print(String(format: "SUTTO_BENCH_MIRROR_10M bytes=%d runs=30 delta_p50=%.4fms delta_p95=%.4fms",
             doc10M.utf8.count, percentile(mirrorDeltaTimes, 0.50), percentile(mirrorDeltaTimes, 0.95)))

let hugeSingleLine = String(repeating: "日本語テスト1234 ", count: 40_000)
let h0 = DispatchTime.now().uptimeNanoseconds
let hugeRes = MarkdownRenderer.render(hugeSingleLine)
let h1 = DispatchTime.now().uptimeNanoseconds
print(String(format: "SUTTO_BENCH_HUGE_LINE bytes=%d blocks=%d render=%.3fms",
             hugeSingleLine.utf8.count, hugeRes.blocks.count, Double(h1 - h0) / 1_000_000.0))

if errorCount > 0 || percentile(render100KTimes, 0.95) > 5.0 {
    exit(1)
}
