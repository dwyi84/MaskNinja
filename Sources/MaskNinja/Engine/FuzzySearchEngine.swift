import CoreGraphics
import Foundation

struct SearchMatch: Identifiable, Equatable {
    let id: UUID
    let matchedText: String
    let similarity: Double
    let primaryPageIndex: Int
    let rectsByPage: [Int: [CGRect]]
    let rawCharIndices: [Int]
    let averageFontSize: CGFloat
    let snippet: String
    let sourceLabel: String

    static func == (lhs: SearchMatch, rhs: SearchMatch) -> Bool {
        lhs.id == rhs.id
    }
}

enum PIIPreset: String, CaseIterable, Identifiable, Codable {
    case koreanRRN = "주민등록번호"
    case phoneNumber = "전화번호"
    case email = "이메일"
    case accountOrCard = "계좌/카드번호"

    var id: String { rawValue }

    var pattern: String {
        switch self {
        case .koreanRRN:
            return #"\d{6}\s*-\s*[1-4]\d{6}"#
        case .phoneNumber:
            return #"(?:010|01[16789]|02|0[3-6]\d)[-\s.]?\d{3,4}[-\s.]?\d{4}"#
        case .email:
            return #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#
        case .accountOrCard:
            return #"\d{3,4}[-\s]\d{2,4}[-\s]\d{4,6}(?:[-\s]\d{2,4})?"#
        }
    }
}

struct KeywordPreset: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var keywords: [String]
}

final class KeywordPresetStore: ObservableObject {
    @Published var presets: [KeywordPreset] = []

    private let fileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MaskNinja", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("presets.json")
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([KeywordPreset].self, from: data) else {
            presets = [
                KeywordPreset(name: "샘플 회사 기밀", keywords: ["주식회사 멜리사소프트", "대외비"])
            ]
            return
        }
        presets = decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(presets) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func addPreset(name: String, keywords: [String]) {
        let cleaned = keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !name.isEmpty, !cleaned.isEmpty else { return }
        presets.append(KeywordPreset(name: name, keywords: cleaned))
        save()
    }

    func deletePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        save()
    }
}

enum FuzzySearchEngine {
    private static let corporateMarkers = [
        "주식회사", "(주)", "㈜", "유한회사", "(유)", "사단법인", "재단법인",
        "co.,ltd.", "co., ltd.", "inc.", "corp.", "llc"
    ]

    /// Searches the document index for one or more queries (newline/comma-separated)
    /// plus any enabled PII regex presets, returning deduplicated matches sorted by page & position.
    static func search(
        queryInput: String,
        piiPresets: Set<PIIPreset>,
        similarityThreshold: Double,
        in index: DocumentTextIndex
    ) -> [SearchMatch] {
        guard !index.isEmpty else { return [] }

        var allMatches: [SearchMatch] = []

        // 1. Parse multi-keyword input
        let queries = queryInput
            .components(separatedBy: CharacterSet(charactersIn: "\n,"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for query in queries {
            allMatches.append(contentsOf: searchKeyword(query, threshold: similarityThreshold, in: index))
        }

        // 2. PII regex presets on rawText
        for preset in piiPresets {
            allMatches.append(contentsOf: searchRegex(preset.pattern, label: preset.rawValue, in: index))
        }

        // 3. Deduplicate overlapping rawCharIndices ranges (keep highest similarity)
        let sorted = allMatches.sorted {
            if $0.similarity != $1.similarity { return $0.similarity > $1.similarity }
            return ($0.rawCharIndices.first ?? 0) < ($1.rawCharIndices.first ?? 0)
        }

        var accepted: [SearchMatch] = []
        var usedRawIndices = Set<Int>()

        for match in sorted {
            let matchSet = Set(match.rawCharIndices)
            let overlap = matchSet.intersection(usedRawIndices)
            if overlap.count * 2 <= matchSet.count {
                accepted.append(match)
                usedRawIndices.formUnion(matchSet)
            }
        }

        return accepted.sorted {
            ($0.rawCharIndices.first ?? 0) < ($1.rawCharIndices.first ?? 0)
        }
    }

    private static func searchKeyword(
        _ query: String,
        threshold: Double,
        in index: DocumentTextIndex
    ) -> [SearchMatch] {
        let variants = buildQueryVariants(for: query)
        var results: [SearchMatch] = []

        // A. Exact normalized substring matches for all variants (including stripped corporate core tokens)
        for (variant, baseScore) in variants {
            let vChars = Array(variant)
            guard !vChars.isEmpty, vChars.count <= index.normalizedChars.count else { continue }

            var i = 0
            while i <= index.normalizedChars.count - vChars.count {
                if Array(index.normalizedChars[i..<(i + vChars.count)]) == vChars {
                    let rawIndices = Array(index.normalizedToRawCharIndex[i..<(i + vChars.count)])
                    if let match = makeMatch(
                        rawIndices: rawIndices,
                        similarity: baseScore,
                        label: query,
                        in: index
                    ) {
                        results.append(match)
                    }
                    i += vChars.count
                } else {
                    i += 1
                }
            }
        }

        // B. Sliding-window fuzzy match on normalizedChars when threshold < 1.0
        if threshold < 0.99 {
            let fullNorm = normalize(query)
            let qChars = Array(fullNorm)
            if qChars.count >= 3 && qChars.count <= index.normalizedChars.count {
                let minLen = max(2, Int(floor(Double(qChars.count) * threshold)))
                let maxLen = min(index.normalizedChars.count, Int(ceil(Double(qChars.count) * (2.0 - threshold))) + 1)

                var start = 0
                while start <= index.normalizedChars.count - minLen {
                    var bestScore = 0.0
                    var bestEnd = start

                    let upperLen = min(maxLen, index.normalizedChars.count - start)
                    if upperLen >= minLen {
                        for len in minLen...upperLen {
                            let window = Array(index.normalizedChars[start..<(start + len)])
                            let score = normalizedLevenshteinSimilarity(qChars, window)
                            if score >= threshold && score > bestScore {
                                bestScore = score
                                bestEnd = start + len
                            }
                        }
                    }

                    if bestScore >= threshold && bestEnd > start {
                        let rawIndices = Array(index.normalizedToRawCharIndex[start..<bestEnd])
                        if let match = makeMatch(
                            rawIndices: rawIndices,
                            similarity: bestScore,
                            label: query,
                            in: index
                        ) {
                            results.append(match)
                        }
                        start = bestEnd
                    } else {
                        start += 1
                    }
                }
            }
        }

        return results
    }

    private static func searchRegex(
        _ pattern: String,
        label: String,
        in index: DocumentTextIndex
    ) -> [SearchMatch] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsString = index.rawText as NSString
        let matches = regex.matches(in: index.rawText, range: NSRange(location: 0, length: nsString.length))
        var results: [SearchMatch] = []

        for m in matches {
            guard let swiftRange = Range(m.range, in: index.rawText) else { continue }
            let startOffset = index.rawText.distance(from: index.rawText.startIndex, to: swiftRange.lowerBound)
            let endOffset = index.rawText.distance(from: index.rawText.startIndex, to: swiftRange.upperBound)
            guard startOffset >= 0, endOffset <= index.rawTextIndices.count, startOffset < endOffset else { continue }
            let rawIndices = Array(index.rawTextIndices[startOffset..<endOffset])
            if let match = makeMatch(rawIndices: rawIndices, similarity: 1.0, label: label, in: index) {
                results.append(match)
            }
        }
        return results
    }

    private static func makeMatch(
        rawIndices: [Int],
        similarity: Double,
        label: String,
        in index: DocumentTextIndex
    ) -> SearchMatch? {
        let rectsByPage = index.lineRectsByPage(forRawCharIndices: rawIndices)
        guard let firstPage = rectsByPage.keys.sorted().first else { return nil }
        let matchedString = rawIndices.map { String(index.rawChars[$0].unicode) }.joined()
        return SearchMatch(
            id: UUID(),
            matchedText: matchedString.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: ""),
            similarity: similarity,
            primaryPageIndex: firstPage,
            rectsByPage: rectsByPage,
            rawCharIndices: rawIndices,
            averageFontSize: index.averageFontSize(forRawCharIndices: rawIndices),
            snippet: index.snippet(aroundRawIndices: rawIndices),
            sourceLabel: label
        )
    }

    /// Generates normalized query variants:
    /// e.g. "주식회사 멜리사소프트" -> ("주식회사멜리사소프트", 1.0), ("멜리사소프트", 0.90), ("주식회사멜리사", 0.85), ("멜리사", 0.80)
    static func buildQueryVariants(for query: String) -> [(String, Double)] {
        let fullNorm = normalize(query)
        var variants: [(String, Double)] = []
        var seen = Set<String>()

        func add(_ s: String, _ score: Double) {
            let n = normalize(s)
            guard n.count >= 2, !seen.contains(n) else { return }
            seen.insert(n)
            variants.append((n, score))
        }

        add(fullNorm, 1.0)

        var stripped = query.lowercased()
        for marker in corporateMarkers {
            stripped = stripped.replacingOccurrences(of: marker, with: " ")
        }
        let core = normalize(stripped)
        if !core.isEmpty && core != fullNorm {
            add(core, 0.90)
        }

        // Sub-token prefixes for multi-syllable Korean/English company names (e.g. 멜리사소프트 -> 멜리사)
        if core.count >= 5 {
            let prefixLen = max(3, core.count / 2)
            let sub = String(core.prefix(prefixLen))
            add(sub, 0.78)
            if fullNorm != core {
                for marker in corporateMarkers {
                    let normMarker = normalize(marker)
                    if fullNorm.hasPrefix(normMarker) {
                        add(normMarker + sub, 0.84)
                    }
                }
            }
        }

        return variants
    }

    static func normalize(_ text: String) -> String {
        var out = ""
        for scalar in text.lowercased().unicodeScalars {
            if !scalar.properties.isWhitespace && scalar != "\u{00AD}" {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func normalizedLevenshteinSimilarity(_ a: [Character], _ b: [Character]) -> Double {
        let m = a.count
        let n = b.count
        if m == 0 && n == 0 { return 1.0 }
        if m == 0 || n == 0 { return 0.0 }

        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = (a[i - 1] == b[j - 1]) ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }
        let dist = prev[n]
        return 1.0 - (Double(dist) / Double(max(m, n)))
    }
}
