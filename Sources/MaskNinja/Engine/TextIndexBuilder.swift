import CPDFium
import CoreGraphics
import Foundation

/// A single extracted character on a PDF page with its exact PDF-space bounding box.
struct IndexedChar {
    let unicode: UnicodeScalar
    let pageIndex: Int
    let charIndex: Int
    let pdfRect: CGRect
    let fontSize: CGFloat
    let lineId: Int
}

/// Maps normalized (whitespace/newline-stripped) text indices back to exact
/// PDF page characters and multi-line bounding rectangles.
struct DocumentTextIndex {
    let rawChars: [IndexedChar]
    /// Raw text preserving spaces and newlines (used for regex & snippet context).
    let rawText: String
    /// Maps UTF-16/Character offset in `rawText` -> index in `rawChars`.
    let rawTextIndices: [Int]
    /// Normalized text with all whitespace and line-break hyphens removed.
    let normalizedText: String
    /// Maps each index in `normalizedChars` -> index in `rawChars`.
    let normalizedToRawCharIndex: [Int]
    let normalizedChars: [Character]

    var isEmpty: Bool { rawChars.isEmpty }

    /// Computes one PDF-space CGRect per line spanned by `rawCharIndices`.
    func lineRectsByPage(forRawCharIndices indices: [Int]) -> [Int: [CGRect]] {
        guard !indices.isEmpty else { return [:] }
        var grouped: [Int: [Int: CGRect]] = [:] // pageIndex -> [lineId: unionRect]

        for idx in indices {
            guard idx >= 0, idx < rawChars.count else { continue }
            let ch = rawChars[idx]
            // Skip invisible control chars with zero-width boxes
            if ch.unicode == "\n" || ch.unicode == "\r" { continue }
            if ch.pdfRect.width <= 0.01 && ch.pdfRect.height <= 0.01 { continue }

            var pageMap = grouped[ch.pageIndex, default: [:]]
            if let existing = pageMap[ch.lineId] {
                pageMap[ch.lineId] = existing.union(ch.pdfRect)
            } else {
                pageMap[ch.lineId] = ch.pdfRect
            }
            grouped[ch.pageIndex] = pageMap
        }

        var result: [Int: [CGRect]] = [:]
        for (page, lineMap) in grouped {
            let rects = lineMap.keys.sorted().compactMap { lineMap[$0] }
            if !rects.isEmpty {
                result[page] = rects
            }
        }
        return result
    }

    func averageFontSize(forRawCharIndices indices: [Int]) -> CGFloat {
        let sizes = indices.compactMap { idx -> CGFloat? in
            guard idx >= 0, idx < rawChars.count else { return nil }
            let s = rawChars[idx].fontSize
            return s > 0 ? s : nil
        }
        guard !sizes.isEmpty else { return 11 }
        return sizes.reduce(0, +) / CGFloat(sizes.count)
    }

    func snippet(aroundRawIndices indices: [Int], radius: Int = 22) -> String {
        guard let first = indices.first, let last = indices.last else { return "" }
        let start = max(0, first - radius)
        let end = min(rawChars.count - 1, last + radius)
        var out = ""
        if start > 0 { out += "…" }
        for i in start...end {
            let scalar = rawChars[i].unicode
            if scalar == "\n" || scalar == "\r" {
                out.append(" ")
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        if end < rawChars.count - 1 { out += "…" }
        return out.replacingOccurrences(of: "  ", with: " ")
    }
}

enum TextIndexBuilder {
    static func build(from session: PDFDocumentSession) -> DocumentTextIndex {
        var rawChars: [IndexedChar] = []
        var rawText = ""
        var rawTextIndices: [Int] = []
        var normalizedText = ""
        var normalizedToRawCharIndex: [Int] = []
        var normalizedChars: [Character] = []

        var globalLineId = 0

        for pageIndex in 0..<session.pageCount {
            guard let page = FPDF_LoadPage(session.document, Int32(pageIndex)) else { continue }
            defer { FPDF_ClosePage(page) }
            guard let textPage = FPDFText_LoadPage(page) else { continue }
            defer { FPDFText_ClosePage(textPage) }

            let charCount = Int(FPDFText_CountChars(textPage))
            var prevMidY: CGFloat?

            for charIndex in 0..<charCount {
                let code = FPDFText_GetUnicode(textPage, Int32(charIndex))
                guard let scalar = UnicodeScalar(code) else { continue }

                var left: Double = 0
                var right: Double = 0
                var bottom: Double = 0
                var top: Double = 0
                FPDFText_GetCharBox(textPage, Int32(charIndex), &left, &right, &bottom, &top)
                let rect = CGRect(
                    x: left,
                    y: bottom,
                    width: max(0, right - left),
                    height: max(0, top - bottom)
                )
                let fontSize = CGFloat(FPDFText_GetFontSize(textPage, Int32(charIndex)))

                let isNewline = (scalar == "\n" || scalar == "\r")
                if isNewline {
                    globalLineId += 1
                    prevMidY = nil
                } else if rect.height > 0 {
                    let midY = rect.midY
                    if let prev = prevMidY, abs(midY - prev) > max(4.0, fontSize * 0.45) {
                        globalLineId += 1
                    }
                    prevMidY = midY
                }

                let rawIdx = rawChars.count
                rawChars.append(
                    IndexedChar(
                        unicode: scalar,
                        pageIndex: pageIndex,
                        charIndex: charIndex,
                        pdfRect: rect,
                        fontSize: fontSize,
                        lineId: globalLineId
                    )
                )

                let ch = Character(scalar)
                rawText.append(ch)
                rawTextIndices.append(rawIdx)

                // Normalize: ignore whitespace and soft/line-break hyphens
                if !scalar.properties.isWhitespace && scalar != "\u{00AD}" {
                    let lowerCh = Character(String(ch).lowercased())
                    normalizedText.append(lowerCh)
                    normalizedChars.append(lowerCh)
                    normalizedToRawCharIndex.append(rawIdx)
                }
            }
            globalLineId += 1
        }

        return DocumentTextIndex(
            rawChars: rawChars,
            rawText: rawText,
            rawTextIndices: rawTextIndices,
            normalizedText: normalizedText,
            normalizedToRawCharIndex: normalizedToRawCharIndex,
            normalizedChars: normalizedChars
        )
    }
}
