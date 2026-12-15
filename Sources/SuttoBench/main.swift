import Foundation
import SuttoCore

func percentile(_ sorted: [Double], _ p: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let idx = min(sorted.count - 1, max(0, Int(ceil(p * Double(sorted.count))) - 1))
    return sorted[idx]
}

func makeJapaneseMarkdownDocument(targetBytes: Int) -> String {
    let section = """
    ## 日本語の編集とプレビュー性能の検証

    スッと開いて、すぐ書ける。絵文字 🎉🚀✨ と日本語と ASCII が混在する通常のドキュメントです。
    改行と段落、**強調**、*斜体*、~~取り消し線~~、`inline_code()`、[リンク](https://example.com) を含みます。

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
var errorCount = 0
let iterations = 30

for _ in 0..<iterations {
    let t0 = DispatchTime.now().uptimeNanoseconds
    do {
        let decoded = try DocumentCodec.decode(rawCRLF)
        let t1 = DispatchTime.now().uptimeNanoseconds
        let reencoded = DocumentCodec.encode(decoded.text, metadata: decoded.metadata)
        let t2 = DispatchTime.now().uptimeNanoseconds
        if reencoded != rawCRLF {
            errorCount += 1
        }
        decodeTimes.append(Double(t1 - t0) / 1_000_000.0)
        encodeTimes.append(Double(t2 - t1) / 1_000_000.0)
    } catch {
        errorCount += 1
    }
}

decodeTimes.sort()
encodeTimes.sort()

print(String(format: "SUTTO_BENCH_CODEC bytes=%d runs=%d errors=%d decode_p50=%.3fms decode_p95=%.3fms encode_p50=%.3fms encode_p95=%.3fms",
             rawCRLF.count, iterations, errorCount,
             percentile(decodeTimes, 0.50), percentile(decodeTimes, 0.95),
             percentile(encodeTimes, 0.50), percentile(encodeTimes, 0.95)))
if errorCount > 0 {
    exit(1)
}
