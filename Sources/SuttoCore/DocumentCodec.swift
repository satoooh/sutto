import Compression
import CryptoKit
import Foundation

public enum LineEnding: String, Codable, Sendable, Equatable {
    case lf
    case crlf
    case cr
    case mixed

    public var sequence: String {
        switch self {
        case .lf, .mixed:
            return "\n"
        case .crlf:
            return "\r\n"
        case .cr:
            return "\r"
        }
    }
}

public struct MixedLineEndingRecord: Codable, Sendable, Equatable {
    public static let maxSupportedLineCount = 2_000_000
    private static let allowedEndings: Set<String> = ["", "\n", "\r\n", "\r"]

    public let originalLineHashes: [UInt64]
    public let originalEndings: [String]
    public let fallbackEnding: LineEnding

    public init(originalLineHashes: [UInt64], originalEndings: [String], fallbackEnding: LineEnding) {
        self.originalLineHashes = originalLineHashes
        self.originalEndings = originalEndings
        self.fallbackEnding = fallbackEnding
    }

    private enum CodingKeys: String, CodingKey {
        case originalLineHashes
        case originalEndings
        case fallbackEnding
        case packedLineCount
        case packedHashesLZFSE
        case packedEndingsLZFSE
    }

    private static func boundedDecompressLZFSE(_ compressed: Data, expectedBytes: Int) -> Data? {
        guard expectedBytes >= 0 else { return nil }
        if expectedBytes == 0 {
            if compressed.isEmpty { return Data() }
            // Verify stream actually decodes to 0 bytes (not oversized)
            var probe = [UInt8](repeating: 0, count: 1)
            let decodedCount = compressed.withUnsafeBytes { srcRaw -> Int in
                guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(&probe, 1, srcBase, compressed.count, nil, COMPRESSION_LZFSE)
            }
            return decodedCount == 0 ? Data() : nil
        }
        guard !compressed.isEmpty else { return nil }
        // Allocate expectedBytes + 1 so any oversized stream (> expectedBytes) is detected without unbounded inflation
        let (bufSize, overflow) = expectedBytes.addingReportingOverflow(1)
        guard !overflow else { return nil }
        var dst = Data(count: bufSize)
        let decodedCount = dst.withUnsafeMutableBytes { dstRaw -> Int in
            guard let dstBase = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compressed.withUnsafeBytes { srcRaw -> Int in
                guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dstBase, bufSize, srcBase, compressed.count, nil, COMPRESSION_LZFSE)
            }
        }
        guard decodedCount == expectedBytes else { return nil }
        dst.count = expectedBytes
        return dst
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = try container.decode(LineEnding.self, forKey: .fallbackEnding)

        if let lineCount = try container.decodeIfPresent(Int.self, forKey: .packedLineCount),
           let compressedHashes = try container.decodeIfPresent(Data.self, forKey: .packedHashesLZFSE),
           let compressedEndings = try container.decodeIfPresent(Data.self, forKey: .packedEndingsLZFSE)
        {
            guard lineCount >= 0, lineCount <= Self.maxSupportedLineCount else {
                throw DecodingError.dataCorruptedError(
                    forKey: .packedLineCount,
                    in: container,
                    debugDescription: "Line count out of supported bounds"
                )
            }
            let (expectedHashBytes, hashOverflow) = lineCount.multipliedReportingOverflow(by: MemoryLayout<UInt64>.size)
            let (paddedLines, padOverflow) = lineCount.addingReportingOverflow(3)
            guard !hashOverflow, !padOverflow else {
                throw DecodingError.dataCorruptedError(
                    forKey: .packedLineCount,
                    in: container,
                    debugDescription: "Line count arithmetic overflow"
                )
            }
            let expectedEndingBytes = paddedLines / 4
            guard let hashBytes = Self.boundedDecompressLZFSE(compressedHashes, expectedBytes: expectedHashBytes),
                  let endingBytes = Self.boundedDecompressLZFSE(compressedEndings, expectedBytes: expectedEndingBytes)
            else {
                throw DecodingError.dataCorruptedError(
                    forKey: .packedLineCount,
                    in: container,
                    debugDescription: "Corrupted or mismatched compressed mixed line-ending payload"
                )
            }
            var hashes: [UInt64] = []
            hashes.reserveCapacity(lineCount)
            hashBytes.withUnsafeBytes { raw in
                let ptr = raw.bindMemory(to: UInt8.self)
                for i in 0..<lineCount {
                    let base = i * 8
                    var val: UInt64 = 0
                    for b in 0..<8 {
                        val |= UInt64(ptr[base + b]) << (UInt64(b) * 8)
                    }
                    hashes.append(val)
                }
            }
            var endings: [String] = []
            endings.reserveCapacity(lineCount)
            for i in 0..<lineCount {
                let code = (endingBytes[i >> 2] >> ((i & 3) * 2)) & 0x03
                switch code {
                case 1: endings.append("\n")
                case 2: endings.append("\r\n")
                case 3: endings.append("\r")
                default: endings.append("")
                }
            }
            self.originalLineHashes = hashes
            self.originalEndings = endings
            self.fallbackEnding = fallback
            return
        }

        // Backward-compatible decoding for legacy uncompressed drafts with strict pair/value validation
        let hashes = try container.decode([UInt64].self, forKey: .originalLineHashes)
        let endings = try container.decode([String].self, forKey: .originalEndings)
        guard hashes.count == endings.count,
              hashes.count <= Self.maxSupportedLineCount,
              endings.allSatisfy({ Self.allowedEndings.contains($0) })
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .originalEndings,
                in: container,
                debugDescription: "Invalid legacy mixed line-ending arrays"
            )
        }
        self.originalLineHashes = hashes
        self.originalEndings = endings
        self.fallbackEnding = fallback
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fallbackEnding, forKey: .fallbackEnding)

        guard originalLineHashes.count == originalEndings.count,
              originalLineHashes.count <= Self.maxSupportedLineCount
        else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "Mismatched or oversized mixed line-ending record"
                )
            )
        }
        let count = originalLineHashes.count
        var hashBytes = Data(count: count * 8)
        hashBytes.withUnsafeMutableBytes { raw in
            let ptr = raw.bindMemory(to: UInt8.self)
            for i in 0..<count {
                var val = originalLineHashes[i].littleEndian
                let base = i * 8
                for b in 0..<8 {
                    ptr[base + b] = UInt8(truncatingIfNeeded: val)
                    val >>= 8
                }
            }
        }
        var endingBytes = Data(count: (count + 3) / 4)
        for i in 0..<count {
            let code: UInt8
            switch originalEndings[i] {
            case "\n": code = 1
            case "\r\n": code = 2
            case "\r": code = 3
            default: code = 0
            }
            endingBytes[i >> 2] |= (code << ((i & 3) * 2))
        }

        let compressedHashes = try (hashBytes as NSData).compressed(using: .lzfse) as Data
        let compressedEndings = try (endingBytes as NSData).compressed(using: .lzfse) as Data
        try container.encode(count, forKey: .packedLineCount)
        try container.encode(compressedHashes, forKey: .packedHashesLZFSE)
        try container.encode(compressedEndings, forKey: .packedEndingsLZFSE)
    }
}

public struct TextMetadata: Codable, Sendable, Equatable {
    public var hasUTF8BOM: Bool
    public var lineEnding: LineEnding
    public var mixedRecord: MixedLineEndingRecord?

    public init(
        hasUTF8BOM: Bool = false,
        lineEnding: LineEnding = .lf,
        mixedRecord: MixedLineEndingRecord? = nil
    ) {
        self.hasUTF8BOM = hasUTF8BOM
        self.lineEnding = lineEnding
        self.mixedRecord = mixedRecord
    }

    private enum CodingKeys: String, CodingKey {
        case hasUTF8BOM
        case lineEnding
        case mixedRecord
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.hasUTF8BOM = try container.decode(Bool.self, forKey: .hasUTF8BOM)
        let decodedEnding = try container.decode(LineEnding.self, forKey: .lineEnding)
        // Resiliently decode optional mixed line-ending metadata so damaged binary metadata
        // never discards the user's intact recovery text.
        if container.contains(.mixedRecord) {
            if let record = try? container.decodeIfPresent(MixedLineEndingRecord.self, forKey: .mixedRecord) {
                self.lineEnding = decodedEnding
                self.mixedRecord = record
            } else {
                self.lineEnding = (decodedEnding == .mixed) ? .lf : decodedEnding
                self.mixedRecord = nil
            }
        } else {
            self.lineEnding = decodedEnding
            self.mixedRecord = nil
        }
    }
}

public struct DecodedDocument: Sendable, Equatable {
    public let text: String
    public let metadata: TextMetadata

    public init(text: String, metadata: TextMetadata) {
        self.text = text
        self.metadata = metadata
    }
}

public enum DocumentCodecError: Error, Equatable, Sendable, LocalizedError {
    case invalidUTF8(byteOffset: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8(let byteOffset):
            return "The file is not valid UTF-8 (invalid byte sequence at offset \(byteOffset)). Sutto will not replace invalid bytes."
        }
    }
}

public struct FileFingerprint: Codable, Sendable, Equatable {
    public let modificationDate: Date?
    public let fileSize: UInt64
    public let sha256Hex: String

    public init(modificationDate: Date?, fileSize: UInt64, sha256Hex: String) {
        self.modificationDate = modificationDate
        self.fileSize = fileSize
        self.sha256Hex = sha256Hex
    }

    public static func compute(for data: Data, modificationDate: Date? = nil) -> FileFingerprint {
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return FileFingerprint(
            modificationDate: modificationDate,
            fileSize: UInt64(data.count),
            sha256Hex: hex
        )
    }

    public static func read(from url: URL) throws -> FileFingerprint {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let values = try url.resourceValues(forKeys: [.contentModificationDateKey])
        return compute(for: data, modificationDate: values.contentModificationDate)
    }

    public func matchesContent(of other: FileFingerprint) -> Bool {
        fileSize == other.fileSize && sha256Hex == other.sha256Hex
    }
}

public enum FallbackTextEncoding: String, CaseIterable, Sendable, Equatable {
    case shiftJIS = "Shift_JIS"
    case eucJP = "EUC-JP"
    case utf16LE = "UTF-16 LE"
    case utf16BE = "UTF-16 BE"
    case isoLatin1 = "ISO-8859-1"

    public var displayName: String { rawValue }

    public var stringEncoding: String.Encoding {
        switch self {
        case .shiftJIS: return .shiftJIS
        case .eucJP: return .japaneseEUC
        case .utf16LE: return .utf16LittleEndian
        case .utf16BE: return .utf16BigEndian
        case .isoLatin1: return .isoLatin1
        }
    }
}

public enum DocumentCodec {
    private static let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]

    /// Decodes a non-UTF-8 file explicitly for **read-only inspection** using the user-selected legacy encoding.
    /// Never modifies original bytes; strips matching UTF-16 BOM and normalizes line endings for display.
    public static func decodeFallback(_ rawData: Data, encoding: FallbackTextEncoding) -> String? {
        var payload = rawData
        switch encoding {
        case .utf16LE:
            if payload.count >= 2 {
                let i0 = payload.startIndex
                let i1 = payload.index(after: i0)
                if payload[i0] == 0xFF && payload[i1] == 0xFE {
                    payload = payload.dropFirst(2)
                }
            }
            if payload.count % 2 != 0 { return nil }
        case .utf16BE:
            if payload.count >= 2 {
                let i0 = payload.startIndex
                let i1 = payload.index(after: i0)
                if payload[i0] == 0xFE && payload[i1] == 0xFF {
                    payload = payload.dropFirst(2)
                }
            }
            if payload.count % 2 != 0 { return nil }
        case .shiftJIS, .eucJP, .isoLatin1:
            break
        }
        guard let decoded = String(data: payload, encoding: encoding.stringEncoding) else {
            return nil
        }
        return normalizeToLF(decoded)
    }

    /// Suggests the most plausible starting encoding in the read-only picker:
    /// honors UTF-16 BOMs first, then picks the first legacy encoding that actually decodes cleanly
    /// so non-Japanese (e.g. ISO-8859-1) files never fail on the default choice.
    /// Still requires explicit user confirmation before displaying.
    public static func suggestedFallbackEncoding(for rawData: Data) -> FallbackTextEncoding {
        if rawData.count >= 2 {
            let i0 = rawData.startIndex
            let i1 = rawData.index(after: i0)
            if rawData[i0] == 0xFF && rawData[i1] == 0xFE { return .utf16LE }
            if rawData[i0] == 0xFE && rawData[i1] == 0xFF { return .utf16BE }
        }
        for candidate: FallbackTextEncoding in [.shiftJIS, .eucJP, .isoLatin1] {
            if decodeFallback(rawData, encoding: candidate) != nil {
                return candidate
            }
        }
        return .isoLatin1
    }

    public static func decode(_ rawData: Data) throws -> DecodedDocument {
        let hasBOM: Bool
        if rawData.count >= 3 {
            let i0 = rawData.startIndex
            let i1 = rawData.index(after: i0)
            let i2 = rawData.index(after: i1)
            hasBOM = rawData[i0] == utf8BOM[0] && rawData[i1] == utf8BOM[1] && rawData[i2] == utf8BOM[2]
        } else {
            hasBOM = false
        }

        let payload = hasBOM ? rawData.dropFirst(3) : rawData
        let rawString = try strictDecodeUTF8(payload, bomOffset: hasBOM ? 3 : 0)

        let analysis = analyzeAndNormalizeLineEndings(rawString)
        let metadata = TextMetadata(
            hasUTF8BOM: hasBOM,
            lineEnding: analysis.lineEnding,
            mixedRecord: analysis.mixedRecord
        )
        return DecodedDocument(text: analysis.normalizedText, metadata: metadata)
    }

    public static func normalizeToLF(_ text: String) -> String {
        guard text.utf8.contains(0x0D) else { return text }
        let bytes = Array(text.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x0D {
                out.append(0x0A)
                if i + 1 < bytes.count && bytes[i + 1] == 0x0A {
                    i += 2
                } else {
                    i += 1
                }
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    public static func encode(_ text: String, metadata: TextMetadata) -> Data {
        let normalizedText = normalizeToLF(text)
        var output = Data()
        if metadata.hasUTF8BOM {
            output.append(contentsOf: utf8BOM)
        }

        let serialized: String
        switch metadata.lineEnding {
        case .lf:
            serialized = normalizedText
        case .crlf:
            serialized = normalizedText.replacingOccurrences(of: "\n", with: "\r\n")
        case .cr:
            serialized = normalizedText.replacingOccurrences(of: "\n", with: "\r")
        case .mixed:
            serialized = serializeMixed(normalizedText, record: metadata.mixedRecord)
        }

        output.append(contentsOf: serialized.utf8)
        return output
    }

    public static func rebaselineMetadata(forEncodedData data: Data) -> TextMetadata {
        if let decoded = try? decode(data) {
            return decoded.metadata
        }
        return TextMetadata()
    }

    private static func strictDecodeUTF8(_ data: Data, bomOffset: Int) throws -> String {
        if data.isEmpty {
            return ""
        }
        return try data.withUnsafeBytes { rawBuffer -> String in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            var index = 0
            let count = bytes.count
            while index < count {
                let b0 = bytes[index]
                if b0 < 0x80 {
                    index += 1
                } else if b0 >= 0xC2 && b0 <= 0xDF {
                    guard index + 1 < count, (bytes[index + 1] & 0xC0) == 0x80 else {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    index += 2
                } else if b0 >= 0xE0 && b0 <= 0xEF {
                    guard index + 2 < count else {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    let b1 = bytes[index + 1]
                    let b2 = bytes[index + 2]
                    guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    if b0 == 0xE0 && b1 < 0xA0 {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    if b0 == 0xED && b1 >= 0xA0 {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    index += 3
                } else if b0 >= 0xF0 && b0 <= 0xF4 {
                    guard index + 3 < count else {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    let b1 = bytes[index + 1]
                    let b2 = bytes[index + 2]
                    let b3 = bytes[index + 3]
                    guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80, (b3 & 0xC0) == 0x80 else {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    if b0 == 0xF0 && b1 < 0x90 {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    if b0 == 0xF4 && b1 >= 0x90 {
                        throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                    }
                    index += 4
                } else {
                    throw DocumentCodecError.invalidUTF8(byteOffset: bomOffset + index)
                }
            }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    private struct LineEndingAnalysis {
        let normalizedText: String
        let lineEnding: LineEnding
        let mixedRecord: MixedLineEndingRecord?
    }

    private static func fnv1a64(_ slice: ArraySlice<UInt8>) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in slice {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    private static func fnv1a64(_ string: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    private static func analyzeAndNormalizeLineEndings(_ raw: String) -> LineEndingAnalysis {
        var lfCount = 0
        var crlfCount = 0
        var crCount = 0
        var normalizedBytes = [UInt8]()
        normalizedBytes.reserveCapacity(raw.utf8.count)

        let bytes = Array(raw.utf8)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x0D {
                if i + 1 < bytes.count && bytes[i + 1] == 0x0A {
                    crlfCount += 1
                    normalizedBytes.append(0x0A)
                    i += 2
                } else {
                    crCount += 1
                    normalizedBytes.append(0x0A)
                    i += 1
                }
            } else if b == 0x0A {
                lfCount += 1
                normalizedBytes.append(0x0A)
                i += 1
            } else {
                normalizedBytes.append(b)
                i += 1
            }
        }

        let normalized = String(decoding: normalizedBytes, as: UTF8.self)
        let presentKinds = (lfCount > 0 ? 1 : 0) + (crlfCount > 0 ? 1 : 0) + (crCount > 0 ? 1 : 0)
        if presentKinds == 0 {
            return LineEndingAnalysis(normalizedText: normalized, lineEnding: .lf, mixedRecord: nil)
        }
        if presentKinds == 1 {
            let kind: LineEnding = crlfCount > 0 ? .crlf : (crCount > 0 ? .cr : .lf)
            return LineEndingAnalysis(normalizedText: normalized, lineEnding: kind, mixedRecord: nil)
        }

        let fallback: LineEnding
        if crlfCount >= lfCount && crlfCount >= crCount {
            fallback = .crlf
        } else if crCount > lfCount {
            fallback = .cr
        } else {
            fallback = .lf
        }

        let (hashes, endings) = splitRawLineHashesAndEndings(bytes)
        let record = MixedLineEndingRecord(
            originalLineHashes: hashes,
            originalEndings: endings,
            fallbackEnding: fallback
        )
        return LineEndingAnalysis(normalizedText: normalized, lineEnding: .mixed, mixedRecord: record)
    }

    private static func splitRawLineHashesAndEndings(_ bytes: [UInt8]) -> ([UInt64], [String]) {
        var hashes: [UInt64] = []
        var endings: [String] = []
        var start = 0
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x0D {
                hashes.append(fnv1a64(bytes[start..<i]))
                if i + 1 < bytes.count && bytes[i + 1] == 0x0A {
                    endings.append("\r\n")
                    i += 2
                } else {
                    endings.append("\r")
                    i += 1
                }
                start = i
            } else if bytes[i] == 0x0A {
                hashes.append(fnv1a64(bytes[start..<i]))
                endings.append("\n")
                i += 1
                start = i
            } else {
                i += 1
            }
        }
        if start < bytes.count {
            hashes.append(fnv1a64(bytes[start..<bytes.count]))
            endings.append("")
        }
        return (hashes, endings)
    }

    private static func serializeMixed(_ normalizedText: String, record: MixedLineEndingRecord?) -> String {
        guard let record else {
            return normalizedText
        }
        var currentLines: [String] = []
        var hasNewline: [Bool] = []
        var start = normalizedText.startIndex
        var idx = start
        while idx < normalizedText.endIndex {
            if normalizedText[idx] == "\n" {
                currentLines.append(String(normalizedText[start..<idx]))
                hasNewline.append(true)
                idx = normalizedText.index(after: idx)
                start = idx
            } else {
                idx = normalizedText.index(after: idx)
            }
        }
        if start < normalizedText.endIndex {
            currentLines.append(String(normalizedText[start..<normalizedText.endIndex]))
            hasNewline.append(false)
        }

        let currentHashes = currentLines.map { fnv1a64($0) }
        let origHashes = record.originalLineHashes
        let origEndings = record.originalEndings
        let fallbackSeq = record.fallbackEnding.sequence

        let matchedEndings = matchLineEndings(
            currentHashes: currentHashes,
            origHashes: origHashes,
            origEndings: origEndings,
            fallbackSeq: fallbackSeq
        )

        var result = ""
        result.reserveCapacity(normalizedText.count + currentLines.count)
        var lastByteWasCR = false
        for lineIndex in 0..<currentLines.count {
            let line = currentLines[lineIndex]
            result.append(line)
            if !line.isEmpty {
                lastByteWasCR = false
            }
            guard hasNewline[lineIndex] else { continue }

            var ending = matchedEndings[lineIndex]
            if lastByteWasCR && line.isEmpty && ending == "\n" {
                ending = "\r"
            }
            result.append(ending)
            lastByteWasCR = (ending == "\r")
        }
        return result
    }

    private static func matchLineEndings(
        currentHashes: [UInt64],
        origHashes: [UInt64],
        origEndings: [String],
        fallbackSeq: String
    ) -> [String] {
        let m = currentHashes.count
        let n = origHashes.count
        var chosen = Array(repeating: fallbackSeq, count: m)

        var prefix = 0
        let maxPrefix = min(m, n)
        while prefix < maxPrefix && currentHashes[prefix] == origHashes[prefix] {
            let e = origEndings[prefix]
            chosen[prefix] = e.isEmpty ? fallbackSeq : e
            prefix += 1
        }

        var suffix = 0
        let maxSuffix = min(m - prefix, n - prefix)
        while suffix < maxSuffix && currentHashes[m - 1 - suffix] == origHashes[n - 1 - suffix] {
            let e = origEndings[n - 1 - suffix]
            chosen[m - 1 - suffix] = e.isEmpty ? fallbackSeq : e
            suffix += 1
        }

        let midCurStart = prefix
        let midCurEnd = m - suffix
        let midOrigStart = prefix
        let midOrigEnd = n - suffix
        let midCurCount = midCurEnd - midCurStart
        let midOrigCount = midOrigEnd - midOrigStart

        if midCurCount <= 0 || midOrigCount <= 0 {
            return chosen
        }

        if midCurCount == midOrigCount {
            for offset in 0..<midCurCount {
                let e = origEndings[midOrigStart + offset]
                chosen[midCurStart + offset] = e.isEmpty ? fallbackSeq : e
            }
            return chosen
        }

        var buckets: [UInt64: [Int]] = [:]
        buckets.reserveCapacity(midOrigCount)
        for oi in midOrigStart..<midOrigEnd {
            buckets[origHashes[oi], default: []].append(oi)
        }

        var cursor = midOrigStart
        for ci in midCurStart..<midCurEnd {
            let h = currentHashes[ci]
            if let candidates = buckets[h], let found = candidates.first(where: { $0 >= cursor }) {
                let e = origEndings[found]
                chosen[ci] = e.isEmpty ? fallbackSeq : e
                cursor = found + 1
            }
        }
        return chosen
    }
}
