import AppKit
import Foundation
import UniformTypeIdentifiers

enum VerificationStatus: Equatable {
    case idle
    case verifiedZero
    case remaining(Int)
}

@MainActor
final class DocumentViewModel: ObservableObject {
    @Published private(set) var session: PDFDocumentSession?
    @Published private(set) var textIndex = DocumentTextIndex(
        rawChars: [],
        rawText: "",
        rawTextIndices: [],
        normalizedText: "",
        normalizedToRawCharIndex: [],
        normalizedChars: []
    )

    @Published var findQuery: String = ""
    @Published var replaceText: String = ""
    @Published var similarityThreshold: Double = 0.78
    @Published var enabledPIIPresets: Set<PIIPreset> = []
    @Published var maskStyle: MaskStyle = .whiteout
    @Published var scrubMetadata: Bool = true

    @Published private(set) var matches: [SearchMatch] = []
    @Published var selectedMatchID: UUID?
    @Published var scrollTargetPage: Int?

    @Published private(set) var isSearchablePDF: Bool = true
    @Published private(set) var verificationStatus: VerificationStatus = .idle
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var renderRevision: Int = 0

    @Published private(set) var undoStack: [Data] = []
    @Published private(set) var redoStack: [Data] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var documentTitle: String {
        session?.sourceURL.lastPathComponent ?? "MaskNinja"
    }

    func open(url: URL) {
        errorMessage = nil
        statusMessage = nil
        do {
            let newSession = try PDFDocumentSession(url: url)
            self.session = newSession
            self.isSearchablePDF = newSession.isSearchable()
            self.textIndex = TextIndexBuilder.build(from: newSession)
            self.matches = []
            self.selectedMatchID = nil
            self.undoStack = []
            self.redoStack = []
            self.verificationStatus = .idle
            self.renderRevision += 1
            if !isSearchablePDF {
                statusMessage = "텍스트 레이어가 없는 스캔(이미지) PDF입니다. v1에서는 Searchable PDF만 지원합니다."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            open(url: url)
        }
    }

    func findAll() {
        guard session != nil else { return }
        errorMessage = nil
        let found = FuzzySearchEngine.search(
            queryInput: findQuery,
            piiPresets: enabledPIIPresets,
            similarityThreshold: similarityThreshold,
            in: textIndex
        )
        matches = found
        selectedMatchID = found.first?.id
        if let first = found.first {
            scrollTargetPage = first.primaryPageIndex
        }
        statusMessage = found.isEmpty ? "일치하는 항목이 없습니다." : "\(found.count)건의 후보를 찾았습니다."
    }

    func findNext() {
        if matches.isEmpty {
            findAll()
            return
        }
        guard let currentID = selectedMatchID,
              let idx = matches.firstIndex(where: { $0.id == currentID }) else {
            selectedMatchID = matches.first?.id
            scrollTargetPage = matches.first?.primaryPageIndex
            return
        }
        let nextIdx = (idx + 1) % matches.count
        selectedMatchID = matches[nextIdx].id
        scrollTargetPage = matches[nextIdx].primaryPageIndex
    }

    func selectMatch(_ match: SearchMatch) {
        selectedMatchID = match.id
        scrollTargetPage = match.primaryPageIndex
    }

    func replaceCurrent() {
        guard let currentID = selectedMatchID,
              let match = matches.first(where: { $0.id == currentID }) else {
            findNext()
            return
        }
        applyRedaction(targets: [match])
    }

    func replaceAll() {
        if matches.isEmpty {
            findAll()
        }
        guard !matches.isEmpty else { return }
        applyRedaction(targets: matches)
    }

    private func applyRedaction(targets: [SearchMatch]) {
        guard let session else { return }
        errorMessage = nil
        do {
            undoStack.append(session.currentData)
            redoStack.removeAll()

            let result = try PDFRedactor.redact(
                matches: targets,
                replacementText: replaceText,
                maskStyle: maskStyle,
                in: session
            )

            textIndex = TextIndexBuilder.build(from: session)
            renderRevision += 1

            let remaining = FuzzySearchEngine.search(
                queryInput: findQuery,
                piiPresets: enabledPIIPresets,
                similarityThreshold: similarityThreshold,
                in: textIndex
            )
            matches = remaining
            selectedMatchID = remaining.first?.id
            if remaining.isEmpty {
                verificationStatus = .verifiedZero
                statusMessage = "\(result.redactedMatchCount)건 마스킹 완료 · 텍스트 추출 0건 검증됨"
            } else {
                verificationStatus = .remaining(remaining.count)
                statusMessage = "\(result.redactedMatchCount)건 마스킹 완료 · 잔존 후보 \(remaining.count)건"
            }
        } catch {
            errorMessage = "마스킹 적용 실패: \(error.localizedDescription)"
        }
    }

    func undo() {
        guard let session, let prev = undoStack.popLast() else { return }
        do {
            redoStack.append(session.currentData)
            try session.restore(from: prev)
            textIndex = TextIndexBuilder.build(from: session)
            renderRevision += 1
            findAll()
            verificationStatus = .idle
            statusMessage = "실행 취소됨"
        } catch {
            errorMessage = "실행 취소 실패: \(error.localizedDescription)"
        }
    }

    func redo() {
        guard let session, let next = redoStack.popLast() else { return }
        do {
            undoStack.append(session.currentData)
            try session.restore(from: next)
            textIndex = TextIndexBuilder.build(from: session)
            renderRevision += 1
            findAll()
            statusMessage = "다시 실행됨"
        } catch {
            errorMessage = "다시 실행 실패: \(error.localizedDescription)"
        }
    }

    func saveMaskedCopy() {
        guard let session else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        let baseName = session.sourceURL.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(baseName)_masked.pdf"
        panel.directoryURL = session.sourceURL.deletingLastPathComponent()

        if panel.runModal() == .OK, let destURL = panel.url {
            do {
                try PDFRedactor.saveSanitized(
                    session: session,
                    to: destURL,
                    scrubMetadata: scrubMetadata
                )
                statusMessage = "보안 사본 저장 완료: \(destURL.lastPathComponent)"
            } catch {
                errorMessage = "저장 실패: \(error.localizedDescription)"
            }
        }
    }
}
