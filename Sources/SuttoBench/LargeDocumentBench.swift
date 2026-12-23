import CMD4C
import Darwin
import Foundation
import SuttoCore

/// Run with `SuttoBench --large-doc [--iterations N] [--kib N] [--scenario NAME] [--profile]`.
/// Each line is a JSON record. Warm-ups, corpus construction and validation are outside the timer.
enum LargeDocumentBench {
    private static let settings = ExtensionSettings(
        githubAlertsEnabled: true, texMathEnabled: true, mermaidEnabled: true, markmapEnabled: true
    )

    private struct Change {
        let range: NSRange
        let replacement: String

        init(_ source: NSString, _ needle: String, _ replacement: String, insert: Bool = false) {
            let match = source.range(of: needle)
            precondition(match.location != NSNotFound)
            range = insert ? NSRange(location: match.location, length: 0) : match
            self.replacement = replacement
        }

        func delta(in source: NSString, undo: Bool, generation: UInt64) -> EditDelta {
            EditDelta(
                utf16Location: range.location, utf16Length: undo ? replacement.utf16.count : range.length,
                replacement: undo ? source.substring(with: range) : replacement, generation: generation
            )
        }
    }

    private struct Sample: Encodable {
        let bytes: Int
        let scenario: String
        let blocks: Int
        let maps: Int
        var ms: [Double] = []
        var cpuMs: [Double] = []
        var fastHits = 0
        var inserted = 0
        var unnecessaryMaps = 0
        var noopHunks = 0
        var liveBlocks = 0
        var liveBytes = 0
        var peakRSS = 0
    }

    private final class Latest: @unchecked Sendable {
        // Zero debounce emits synchronously inside each actor call.
        var output: PreviewRenderOutput?
    }

    private static func corpus(bytes: Int) -> String {
        var text = "# API 仕様書 🚀\n\n"
        text.reserveCapacity(bytes)
        var section = 0
        func fill(to target: Int) {
            while text.utf8.count + 5_000 < target {
                section += 1
                text += """
                ## サービス仕様 \(section)

                日本語と CJK 繁體字、絵文字 👩🏽‍💻、`get(id:)` の戻り値と **互換性** を記述する。
                [API](https://example.org/v1/\(section)) は *入力* を検証する。式 $x^2 + y^2$、画像 ![図](media/fig.png) も含む。

                - [x] タイムアウトを確認
                - [ ] レスポンスを検査
                  - エラー & 再試行

                > [!NOTE]
                > リクエスト \(section) の仕様を参照してください。

                | 項目 | 型 | 制約 |
                | --- | ---: | --- |
                | 名前 | String | UTF-8 |
                | 時刻 | UInt64 | 0 以上 |
                | 状態 | Bool | true |

                ```swift
                func fetch(_ id: Int) -> String {
                    return id < 0 ? "失敗" : "成功"
                }
                ```

                ## Example

                """
                text += "\n"
                if section.isMultiple(of: 9) {
                    text += """
                    ```markmap
                    # 設計 \(section) 🚀
                    - [x] **要件** & "テスト"
                      - [仕様](readme.md)
                      - 境界 < 12
                    - 実装 `Swift`
                    ```

                    """
                    text += "\n"
                }
                if section.isMultiple(of: 20) {
                    text += "| name | bytes |\n| --- | ---: |\n"
                    for i in 0..<64 { text += "| 行 \(i) | \(i * 64) |\n" }
                    text += "\n"
                    for i in 0..<64 { text += "- 集約先 \(i) 🎌\n" }
                    text += "\n"
                }
            }
        }
        fill(to: bytes / 2)
        text += """
        ## Target heading

        編集対象の入力箇所で改行と段落分割を試す。

        - task A
        - task B

        ```swift
        let editable = 123
        ```

        ````markmap
        # 編集対象マップ
        - [ ] 変更する枝
          - 🐳 "引用" & 詳細
        ````

        """
        text += "\n"
        fill(to: bytes)
        text += String(repeating: "x", count: bytes - text.utf8.count)
        text.makeContiguousUTF8()
        return text
    }

    private static func heap() -> malloc_statistics_t {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats
    }

    static func run() async {
        let args = CommandLine.arguments
        func value(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name) else { return nil }
            precondition(i + 1 < args.count)
            return args[i + 1]
        }
        let iterations = Int(value("--iterations") ?? "24")!
        let sizes = value("--kib").map { [Int($0)!] } ?? [100, 500, 1024]
        var scenarios = ["full_render", "fast_path_typing", "newline_and_block_edit", "markmap_edit", "noop_rediff"]
        if args.contains("--profile") {
            scenarios += ["md4c", "without_markmap", "full_pipeline", "diff_only"]
        }
        if let selected = value("--scenario") {
            precondition(scenarios.contains(selected))
            scenarios = [selected]
        }
        precondition(iterations > 0)
        for kib in sizes {
            precondition((100...1024).contains(kib))
            let text = corpus(bytes: kib * 1024)
            let source = text as NSString
            let base = MarkdownRenderer.render(text, settings: settings)
            let maps = base.blocks.filter(\.hasMarkmap).count
            precondition(maps >= 2 && !base.didFail)
            var unrelated = source.replacingOccurrences(of: "入力箇所", with: "速度箇所")
            unrelated.makeContiguousUTF8()
            let typing = ["あ", "🚀", "a"].map { Change(source, "箇所", $0, insert: true) }
            let structural = [
                Change(source, "で改行", "で\n改行"), Change(source, "と段落", "と\n\n段落"),
                Change(source, "task A", "task A\n- 新しい項目"), Change(source, "Target heading", "Example"),
                Change(source, "editable = 123", "editable = 42\nprint(editable)")
            ]
            let map = [Change(source, "変更する枝", "編集した枝"), Change(source, "変更する枝", "変更する枝🌸")]
            var plainSettings = settings
            plainSettings.markmapEnabled = false
            for scenario in scenarios {
                let pipe = PreviewPipeline(documentID: UUID(), debounceNs: 0, maxLatencyNs: 0)
                let box = Latest()
                await pipe.setOutputHandler { box.output = $0 }
                await pipe.activate(snapshot: text, generation: 1, settings: settings, isComposingIME: false)
                var sample = Sample(bytes: text.utf8.count, scenario: scenario, blocks: base.blocks.count, maps: maps)
                let changes = scenario == "fast_path_typing" ? typing : scenario == "markmap_edit" ? map : structural
                for index in 0..<(iterations + 4) {
                    let i = index - 4
                    let generation = UInt64(index + 2)
                    let change = changes[((i < 0 ? index : i) / 2) % changes.count]
                    let delta = change.delta(in: source, undo: !index.isMultiple(of: 2), generation: generation)
                    let input = scenario == "noop_rediff" && !index.isMultiple(of: 2) ? unrelated : text
                    // Keep the previous result live across the last sample to measure *retained*
                    // allocations (including the patch). These are not cumulative malloc calls.
                    let previous = box.output
                    var document: RenderedDocument?
                    var patch: BlockDiffPatch?
                    let before = (i == iterations - 1) ? heap() : nil
                    let cpuStart = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                    let start = DispatchTime.now().uptimeNanoseconds
                    switch scenario {
                    case "md4c":
                        var utf8 = text
                        utf8.withUTF8 { buffer in
                            let ptr = UnsafeRawPointer(buffer.baseAddress!).assumingMemoryBound(to: CChar.self)
                            var result = sutto_md4c_render(ptr, buffer.count, 15)
                            precondition(result.status == 0 && result.block_count == base.blocks.count)
                            sutto_md4c_free(&result)
                        }
                    case "full_render", "without_markmap":
                        document = MarkdownRenderer.render(input, settings: scenario == "full_render" ? settings : plainSettings)
                    case "noop_rediff", "diff_only":
                        document = scenario == "noop_rediff" ? MarkdownRenderer.render(input, settings: settings) : base
                        patch = BlockDiffer.diff(old: base.blocks, new: document!.blocks)
                    case "full_pipeline":
                        await pipe.activate(snapshot: text, generation: generation, settings: settings,
                                            isComposingIME: false, forceFullRefresh: true)
                    default:
                        let accepted = await pipe.enqueueDelta(delta)
                        precondition(accepted)
                    }
                    let elapsed = DispatchTime.now().uptimeNanoseconds - start
                    let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpuStart
                    if let before {
                        let after = heap()
                        sample.liveBlocks = Int(after.blocks_in_use) - Int(before.blocks_in_use)
                        sample.liveBytes = Int(after.size_in_use) - Int(before.size_in_use)
                    }
                    withExtendedLifetime(previous) {}
                    if scenario != "md4c" {
                        if document == nil {
                            let output = box.output!
                            precondition(output.generation == generation)
                            if i >= 0 && output.usedIncrementalFastPath { sample.fastHits += 1 }
                            document = output.rendered
                            patch = output.patch
                        }
                        precondition(!document!.didFail && document!.hasMarkmap == (scenario != "without_markmap"))
                    }
                    guard i >= 0 else { continue }
                    sample.ms.append(Double(elapsed) / 1_000_000)
                    sample.cpuMs.append(Double(cpu) / 1_000_000)
                    if let patch {
                        sample.inserted += patch.totalInsertedCount
                        if scenario == "noop_rediff" {
                            if i.isMultiple(of: 2) { sample.noopHunks += patch.hunks.count }
                            for hunk in patch.hunks {
                                sample.unnecessaryMaps += hunk.inserted.filter(\.hasMarkmap).count
                            }
                        }
                    }
                }
                if args.contains("--strict") {
                    precondition(sample.noopHunks == 0 && sample.unnecessaryMaps == 0)
                    if scenario == "fast_path_typing" { precondition(sample.fastHits == iterations) }
                }
                var usage = rusage()
                getrusage(RUSAGE_SELF, &usage)
                sample.peakRSS = usage.ru_maxrss
                print(String(decoding: try! JSONEncoder().encode(sample), as: UTF8.self))
            }
        }
    }
}
