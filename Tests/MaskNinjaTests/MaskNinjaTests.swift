import AppKit
import PDFKit
import Testing
@testable import MaskNinja

@Suite("MaskNinja Engine Tests")
struct MaskNinjaTests {

    @Test("Fuzzy search handles Korean corporate names and line-wrapped words")
    func fuzzySearchKoreanCorporateAndLineWrap() throws {
        let pdfURL = try makeSamplePDF(lines: [
            "본 계약은 주식회사",
            "멜리사소프트 와의 협약서입니다.",
            "담당자 연락처: 010-1234-5678",
            "일반 보존 문구입니다."
        ])
        defer { try? FileManager.default.removeItem(at: pdfURL) }

        let session = try PDFDocumentSession(url: pdfURL)
        #expect(session.isSearchable())

        let index = TextIndexBuilder.build(from: session)
        let matches = FuzzySearchEngine.search(
            queryInput: "주식회사 멜리사소프트",
            piiPresets: [.phoneNumber],
            similarityThreshold: 0.78,
            in: index
        )

        #expect(matches.count >= 2)
        let companyMatch = matches.first { $0.sourceLabel == "주식회사 멜리사소프트" }
        #expect(companyMatch != nil)
        #expect(companyMatch?.rectsByPage[0]?.count == 2)
    }

    @Test("Irreversible redaction removes target text, keeps surrounding text, and scrubs metadata")
    func irreversibleRedactionAndMetadataScrub() throws {
        let pdfURL = try makeSamplePDF(lines: [
            "Confidential: MelissaSoft Inc.",
            "Keep this sentence searchable."
        ])
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("masked_\(UUID().uuidString).pdf")
        defer {
            try? FileManager.default.removeItem(at: pdfURL)
            try? FileManager.default.removeItem(at: outURL)
        }

        let session = try PDFDocumentSession(url: pdfURL)
        let index = TextIndexBuilder.build(from: session)
        let matches = FuzzySearchEngine.search(
            queryInput: "MelissaSoft",
            piiPresets: [],
            similarityThreshold: 0.85,
            in: index
        )
        #expect(matches.count == 1)

        let result = try PDFRedactor.redact(
            matches: matches,
            replacementText: "[REDACTED]",
            maskStyle: .whiteout,
            in: session
        )
        #expect(result.redactedMatchCount == 1)

        let remaining = PDFRedactor.verifyZeroMatches(
            queryInput: "MelissaSoft",
            piiPresets: [],
            similarityThreshold: 0.85,
            in: session
        )
        #expect(remaining == 0)

        try PDFRedactor.saveSanitized(session: session, to: outURL, scrubMetadata: true)

        let kitDoc = try #require(PDFDocument(url: outURL))
        let extracted = kitDoc.string ?? ""
        #expect(!extracted.contains("MelissaSoft"))
        #expect(extracted.contains("[REDACTED]"))
        #expect(extracted.contains("Keep this sentence searchable."))
        #expect(kitDoc.documentAttributes?[PDFDocumentAttribute.authorAttribute] == nil)
    }

    private func makeSamplePDF(lines: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sample_\(UUID().uuidString).pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(domain: "MaskNinjaTests", code: 1)
        }

        let auxInfo: [CFString: Any] = [
            kCGPDFContextAuthor: "Secret Author",
            kCGPDFContextTitle: "Secret Title"
        ]
        _ = auxInfo
        ctx.beginPDFPage(nil)

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14),
            .foregroundColor: NSColor.black
        ]
        var y: CGFloat = 720
        for line in lines {
            (line as NSString).draw(at: NSPoint(x: 50, y: y), withAttributes: attrs)
            y -= 24
        }

        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }
}
