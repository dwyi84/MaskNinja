import AppKit
import CPDFium
import CoreGraphics
import Foundation
import PDFKit

enum MaskStyle: String, CaseIterable, Identifiable {
    case whiteout = "백지화 (흰색)"
    case blackBox = "검은 박스"

    var id: String { rawValue }
}

struct RedactionResult {
    let redactedMatchCount: Int
    let modifiedPages: Set<Int>
}

enum PDFRedactor {
    /// Applies irreversible content-stream redaction for the given matches.
    /// Removes intersecting text glyphs from the PDF content stream, optionally
    /// inserts a white/black mask rect and replacement text, and regenerates page content.
    static func redact(
        matches: [SearchMatch],
        replacementText: String,
        maskStyle: MaskStyle,
        in session: PDFDocumentSession
    ) throws -> RedactionResult {
        guard !matches.isEmpty else {
            return RedactionResult(redactedMatchCount: 0, modifiedPages: [])
        }

        // Group all line-rects by pageIndex
        var rectsByPage: [Int: [(rect: CGRect, fontSize: CGFloat)]] = [:]
        for match in matches {
            for (pageIndex, rects) in match.rectsByPage {
                for r in rects {
                    rectsByPage[pageIndex, default: []].append((r, match.averageFontSize))
                }
            }
        }

        let trimmedReplacement = replacementText
        let needsText = !trimmedReplacement.isEmpty
        var cachedStandardFont: FPDF_FONT?
        var cachedSystemFont: FPDF_FONT?

        for (pageIndex, targets) in rectsByPage {
            guard let page = FPDF_LoadPage(session.document, Int32(pageIndex)) else { continue }
            defer { FPDF_ClosePage(page) }

            let textPage = FPDFText_LoadPage(page)
            defer {
                if let textPage { FPDFText_ClosePage(textPage) }
            }

            let targetRects = targets.map { $0.rect }
            stripIntersectingTextObjects(
                page: page,
                textPage: textPage,
                document: session.document,
                targetRects: targetRects,
                fallbackFontProvider: {
                    if cachedSystemFont == nil {
                        cachedSystemFont = loadMacSystemFont(document: session.document)
                    }
                    return cachedSystemFont
                }
            )

            // Draw visual mask rect + optional replacement text for each line segment
            for (index, target) in targets.enumerated() {
                let r = target.rect
                if let maskRect = FPDFPageObj_CreateNewRect(
                    Float(r.minX - 0.5),
                    Float(r.minY - 1.0),
                    Float(r.width + 1.0),
                    Float(r.height + 2.0)
                ) {
                    switch maskStyle {
                    case .whiteout:
                        FPDFPageObj_SetFillColor(maskRect, 255, 255, 255, 255)
                    case .blackBox:
                        FPDFPageObj_SetFillColor(maskRect, 18, 18, 22, 255)
                    }
                    FPDFPage_InsertObject(page, maskRect)
                }

                // Only insert replacement text on the first segment of a match (or each segment if short)
                if needsText && index == 0 || (needsText && targets.count == 1) {
                    let isASCII = trimmedReplacement.allSatisfy { $0.isASCII }
                    let font: FPDF_FONT?
                    if isASCII {
                        if cachedStandardFont == nil {
                            cachedStandardFont = FPDFText_LoadStandardFont(session.document, "Helvetica")
                        }
                        font = cachedStandardFont
                    } else {
                        if cachedSystemFont == nil {
                            cachedSystemFont = loadMacSystemFont(document: session.document)
                        }
                        font = cachedSystemFont
                    }

                    if let font {
                        let fontSize = Float(max(7.0, min(target.fontSize, r.height * 0.95)))
                        if let textObj = FPDFPageObj_CreateTextObj(session.document, font, fontSize) {
                            let utf16 = Array(trimmedReplacement.utf16) + [0]
                            let setOK = utf16.withUnsafeBufferPointer { buf in
                                FPDFText_SetText(textObj, buf.baseAddress)
                            }
                            if setOK != 0 {
                                switch maskStyle {
                                case .whiteout:
                                    FPDFPageObj_SetFillColor(textObj, 20, 20, 20, 255)
                                case .blackBox:
                                    FPDFPageObj_SetFillColor(textObj, 255, 255, 255, 255)
                                }
                                var matrix = FS_MATRIX(
                                    a: 1, b: 0, c: 0, d: 1,
                                    e: Float(r.minX),
                                    f: Float(r.minY + max(1.0, r.height * 0.15))
                                )
                                FPDFPageObj_SetMatrix(textObj, &matrix)
                                FPDFPage_InsertObject(page, textObj)
                            } else {
                                FPDFPageObj_Destroy(textObj)
                            }
                        }
                    }
                }
            }

            FPDFPage_GenerateContent(page)
        }

        try session.refreshSnapshotFromDocument()
        return RedactionResult(
            redactedMatchCount: matches.count,
            modifiedPages: Set(rectsByPage.keys)
        )
    }

    /// Strips annotations, embedded attachments, and document metadata (Author, Title, Subject, Keywords, etc.)
    /// when saving a sanitized copy for AI upload.
    static func saveSanitized(
        session: PDFDocumentSession,
        to destinationURL: URL,
        scrubMetadata: Bool
    ) throws {
        if scrubMetadata {
            // Remove all page annotations and document attachments via PDFium
            for pageIndex in 0..<session.pageCount {
                if let page = FPDF_LoadPage(session.document, Int32(pageIndex)) {
                    let annotCount = FPDFPage_GetAnnotCount(page)
                    if annotCount > 0 {
                        for idx in stride(from: annotCount - 1, through: 0, by: -1) {
                            FPDFPage_RemoveAnnot(page, idx)
                        }
                    }
                    FPDFPage_GenerateContent(page)
                    FPDF_ClosePage(page)
                }
            }

            let attachmentCount = FPDFDoc_GetAttachmentCount(session.document)
            if attachmentCount > 0 {
                for idx in stride(from: attachmentCount - 1, through: 0, by: -1) {
                    FPDFDoc_DeleteAttachment(session.document, idx)
                }
            }

            let rawData = try session.exportToMemory()
            if let kitDoc = PDFDocument(data: rawData) {
                kitDoc.documentAttributes = [:]
                if kitDoc.write(to: destinationURL) {
                    return
                }
            }
        }

        try session.save(to: destinationURL)
    }

    /// Re-extracts text from the current document and verifies 0 remaining matches for the given query.
    static func verifyZeroMatches(
        queryInput: String,
        piiPresets: Set<PIIPreset>,
        similarityThreshold: Double,
        in session: PDFDocumentSession
    ) -> Int {
        let index = TextIndexBuilder.build(from: session)
        let remaining = FuzzySearchEngine.search(
            queryInput: queryInput,
            piiPresets: piiPresets,
            similarityThreshold: similarityThreshold,
            in: index
        )
        return remaining.count
    }

    // MARK: - Content Stream Surgical Text Removal

    private static func stripIntersectingTextObjects(
        page: FPDF_PAGE,
        textPage: FPDF_TEXTPAGE?,
        document: FPDF_DOCUMENT,
        targetRects: [CGRect],
        fallbackFontProvider: () -> FPDF_FONT?
    ) {
        let objCount = FPDFPage_CountObjects(page)
        guard objCount > 0 else { return }

        // Collect all characters on textPage for partial-run splitting
        var pageChars: [(scalar: UnicodeScalar, box: CGRect, fontSize: CGFloat)] = []
        if let textPage {
            let charCount = Int(FPDFText_CountChars(textPage))
            for c in 0..<charCount {
                let code = FPDFText_GetUnicode(textPage, Int32(c))
                guard let scalar = UnicodeScalar(code) else { continue }
                var l: Double = 0, r: Double = 0, b: Double = 0, t: Double = 0
                FPDFText_GetCharBox(textPage, Int32(c), &l, &r, &b, &t)
                let box = CGRect(x: l, y: b, width: max(0, r - l), height: max(0, t - b))
                let fs = CGFloat(FPDFText_GetFontSize(textPage, Int32(c)))
                pageChars.append((scalar, box, fs))
            }
        }

        var toRemove: [FPDF_PAGEOBJECT] = []
        var toInsert: [FPDF_PAGEOBJECT] = []

        for i in 0..<objCount {
            guard let obj = FPDFPage_GetObject(page, i) else { continue }
            guard FPDFPageObj_GetType(obj) == FPDF_PAGEOBJ_TEXT else { continue }

            var left: Float = 0, bottom: Float = 0, right: Float = 0, top: Float = 0
            guard FPDFPageObj_GetBounds(obj, &left, &bottom, &right, &top) != 0 else { continue }
            let objRect = CGRect(
                x: CGFloat(left),
                y: CGFloat(bottom),
                width: CGFloat(max(0, right - left)),
                height: CGFloat(max(0, top - bottom))
            )

            let intersectsTarget = targetRects.contains { tRect in
                objRect.intersects(tRect.insetBy(dx: -0.5, dy: -0.5))
            }
            guard intersectsTarget else { continue }

            // Find characters belonging to this text object
            let objChars = pageChars.filter { ch in
                guard ch.box.width > 0 || ch.box.height > 0 else { return false }
                let center = CGPoint(x: ch.box.midX, y: ch.box.midY)
                return objRect.insetBy(dx: -1.5, dy: -1.5).contains(center)
            }

            // Partition into surviving vs redacted characters
            var survivingRuns: [[(scalar: UnicodeScalar, box: CGRect, fontSize: CGFloat)]] = []
            var currentRun: [(scalar: UnicodeScalar, box: CGRect, fontSize: CGFloat)] = []
            var hasRedactedChar = false

            for ch in objChars {
                let center = CGPoint(x: ch.box.midX, y: ch.box.midY)
                let isRedacted = targetRects.contains { tRect in
                    tRect.insetBy(dx: -0.5, dy: -0.5).contains(center)
                }
                if isRedacted {
                    hasRedactedChar = true
                    if !currentRun.isEmpty {
                        survivingRuns.append(currentRun)
                        currentRun = []
                    }
                } else {
                    currentRun.append(ch)
                }
            }
            if !currentRun.isEmpty {
                survivingRuns.append(currentRun)
            }

            if !hasRedactedChar && !objChars.isEmpty {
                // Bounding box overlap was incidental; keep original object untouched
                continue
            }

            toRemove.append(obj)

            // Recreate surviving character runs if the original object was a longer line
            var origMatrix = FS_MATRIX(a: 1, b: 0, c: 0, d: 1, e: 0, f: 0)
            FPDFPageObj_GetMatrix(obj, &origMatrix)
            var origFontSize: Float = 11
            FPDFTextObj_GetFontSize(obj, &origFontSize)
            var rCol: UInt32 = 0, gCol: UInt32 = 0, bCol: UInt32 = 0, aCol: UInt32 = 255
            FPDFPageObj_GetFillColor(obj, &rCol, &gCol, &bCol, &aCol)

            let origFont = FPDFTextObj_GetFont(obj)

            for run in survivingRuns {
                let runText = run.map { String($0.scalar) }.joined()
                    .trimmingCharacters(in: .newlines)
                guard !runText.isEmpty, let firstBox = run.first?.box else { continue }

                var created: FPDF_PAGEOBJECT?

                // Try original font first; fallback to macOS system font if subset encoding rejects SetText
                if let origFont, let candidate = FPDFPageObj_CreateTextObj(document, origFont, origFontSize) {
                    let utf16 = Array(runText.utf16) + [0]
                    let ok = utf16.withUnsafeBufferPointer { FPDFText_SetText(candidate, $0.baseAddress) }
                    if ok != 0 {
                        created = candidate
                    } else {
                        FPDFPageObj_Destroy(candidate)
                    }
                }

                if created == nil, let fbFont = fallbackFontProvider(),
                   let candidate = FPDFPageObj_CreateTextObj(document, fbFont, origFontSize) {
                    let utf16 = Array(runText.utf16) + [0]
                    let ok = utf16.withUnsafeBufferPointer { FPDFText_SetText(candidate, $0.baseAddress) }
                    if ok != 0 {
                        created = candidate
                    } else {
                        FPDFPageObj_Destroy(candidate)
                    }
                }

                if let newObj = created {
                    FPDFPageObj_SetFillColor(newObj, rCol, gCol, bCol, aCol)
                    var m = FS_MATRIX(
                        a: 1, b: 0, c: 0, d: 1,
                        e: Float(firstBox.minX),
                        f: Float(firstBox.minY + max(0.5, firstBox.height * 0.12))
                    )
                    FPDFPageObj_SetMatrix(newObj, &m)
                    toInsert.append(newObj)
                }
            }
        }

        for obj in toRemove {
            FPDFPage_RemoveObject(page, obj)
            FPDFPageObj_Destroy(obj)
        }
        for obj in toInsert {
            FPDFPage_InsertObject(page, obj)
        }
    }

    private static func loadMacSystemFont(document: FPDF_DOCUMENT) -> FPDF_FONT? {
        let candidatePaths = [
            "/System/Library/Fonts/Supplemental/AppleGothic.ttf",
            "/System/Library/Fonts/AppleSDGothicNeo.ttc",
            "/System/Library/Fonts/Helvetica.ttc"
        ]
        for path in candidatePaths {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { continue }
            let font = data.withUnsafeBytes { raw -> FPDF_FONT? in
                guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
                return FPDFText_LoadFont(document, ptr, UInt32(data.count), Int32(FPDF_FONT_TRUETYPE), 1)
            }
            if let font { return font }
        }
        return nil
    }
}
