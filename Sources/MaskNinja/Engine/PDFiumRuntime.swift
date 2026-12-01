import AppKit
import CPDFium
import Foundation

/// Initializes PDFium once per process.
enum PDFiumRuntime {
    private static let initialized: Void = {
        var config = FPDF_LIBRARY_CONFIG()
        config.version = 2
        config.m_pUserFontPaths = nil
        config.m_pIsolate = nil
        config.m_v8EmbedderSlot = 0
        FPDF_InitLibraryWithConfig(&config)
    }()

    static func ensureInitialized() {
        _ = initialized
    }
}

enum PDFDocumentError: LocalizedError {
    case failedToOpen(URL)
    case failedToSave(URL)
    case memoryExportFailed

    var errorDescription: String? {
        switch self {
        case .failedToOpen(let url):
            return "PDF 파일을 열 수 없습니다: \(url.lastPathComponent)"
        case .failedToSave(let url):
            return "PDF 파일을 저장할 수 없습니다: \(url.lastPathComponent)"
        case .memoryExportFailed:
            return "메모리 버퍼로 PDF를 내보내지 못했습니다."
        }
    }
}

/// Manages an open PDFium document, in-memory reloadable snapshots (for Undo),
/// and a memory-bounded page image cache.
final class PDFDocumentSession {
    private(set) var document: FPDF_DOCUMENT
    let sourceURL: URL
    private let pageCache = NSCache<NSNumber, CGImage>()

    init(url: URL) throws {
        PDFiumRuntime.ensureInitialized()
        let data = try Data(contentsOf: url)
        guard let doc = Self.loadDocument(from: data) else {
            throw PDFDocumentError.failedToOpen(url)
        }
        self.sourceURL = url
        self.document = doc
        self.currentData = data
        self.pageCache.countLimit = 24
    }

    init(data: Data, sourceURL: URL) throws {
        PDFiumRuntime.ensureInitialized()
        guard let doc = Self.loadDocument(from: data) else {
            throw PDFDocumentError.failedToOpen(sourceURL)
        }
        self.sourceURL = sourceURL
        self.document = doc
        self.currentData = data
        self.pageCache.countLimit = 24
    }

    deinit {
        FPDF_CloseDocument(document)
    }

    /// Backing PDF bytes kept in sync on mutations so UndoManager can snapshot/restore cleanly.
    private(set) var currentData: Data

    var pageCount: Int {
        Int(FPDF_GetPageCount(document))
    }

    func pageSize(at pageIndex: Int) -> CGSize {
        var width: Double = 0
        var height: Double = 0
        FPDF_GetPageSizeByIndex(document, Int32(pageIndex), &width, &height)
        return CGSize(width: width, height: height)
    }

    /// Returns true if at least one page contains extractable characters.
    func isSearchable() -> Bool {
        for i in 0..<pageCount {
            guard let page = FPDF_LoadPage(document, Int32(i)) else { continue }
            defer { FPDF_ClosePage(page) }
            guard let textPage = FPDFText_LoadPage(page) else { continue }
            defer { FPDFText_ClosePage(textPage) }
            let count = Int(FPDFText_CountChars(textPage))
            if count > 0 {
                for c in 0..<min(count, 200) {
                    let ch = FPDFText_GetUnicode(textPage, Int32(c))
                    if ch > 32 { return true }
                }
            }
        }
        return false
    }

    func invalidateCache() {
        pageCache.removeAllObjects()
    }

    func snapshotData() throws -> Data {
        try exportToMemory()
    }

    func restore(from data: Data) throws {
        guard let newDoc = Self.loadDocument(from: data) else {
            throw PDFDocumentError.failedToOpen(sourceURL)
        }
        FPDF_CloseDocument(document)
        document = newDoc
        currentData = data
        pageCache.removeAllObjects()
    }

    func refreshSnapshotFromDocument() throws {
        currentData = try exportToMemory()
        pageCache.removeAllObjects()
    }

    func exportToMemory() throws -> Data {
        var ptr: UnsafeMutableRawPointer?
        var size: UInt = 0
        guard maskninja_save_pdf_to_memory(document, &ptr, &size) == 1, let ptr else {
            throw PDFDocumentError.memoryExportFailed
        }
        defer { maskninja_free_buffer(ptr) }
        return Data(bytes: ptr, count: Int(size))
    }

    func save(to url: URL) throws {
        let ok = url.path.withCString { cPath in
            maskninja_save_pdf_to_path(document, cPath)
        }
        guard ok == 1 else {
            throw PDFDocumentError.failedToSave(url)
        }
    }

    func renderPage(at pageIndex: Int, scale: CGFloat = 2.0) -> CGImage? {
        let key = NSNumber(value: pageIndex * 1000 + Int((scale * 10).rounded()))
        if let cached = pageCache.object(forKey: key) {
            return cached
        }

        guard let page = FPDF_LoadPage(document, Int32(pageIndex)) else { return nil }
        defer { FPDF_ClosePage(page) }

        let ptWidth = FPDF_GetPageWidthF(page)
        let ptHeight = FPDF_GetPageHeightF(page)
        let pxWidth = max(1, Int((CGFloat(ptWidth) * scale).rounded()))
        let pxHeight = max(1, Int((CGFloat(ptHeight) * scale).rounded()))

        guard let bitmap = FPDFBitmap_Create(Int32(pxWidth), Int32(pxHeight), 0) else {
            return nil
        }
        defer { FPDFBitmap_Destroy(bitmap) }

        FPDFBitmap_FillRect(bitmap, 0, 0, Int32(pxWidth), Int32(pxHeight), 0xFFFFFFFF)
        FPDF_RenderPageBitmap(
            bitmap,
            page,
            0,
            0,
            Int32(pxWidth),
            Int32(pxHeight),
            0,
            Int32(FPDF_ANNOT)
        )

        guard let buffer = FPDFBitmap_GetBuffer(bitmap) else { return nil }
        let stride = Int(FPDFBitmap_GetStride(bitmap))
        let totalBytes = stride * pxHeight
        let data = Data(bytes: buffer, count: totalBytes)

        guard let provider = CGDataProvider(data: data as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }

        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
            .union(.byteOrder32Little)

        guard let cgImage = CGImage(
            width: pxWidth,
            height: pxHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: stride,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else {
            return nil
        }

        pageCache.setObject(cgImage, forKey: key)
        return cgImage
    }

    private static func loadDocument(from data: Data) -> FPDF_DOCUMENT? {
        data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return nil }
            return FPDF_LoadMemDocument(baseAddress, Int32(data.count), nil)
        }
    }
}
