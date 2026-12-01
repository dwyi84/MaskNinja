import SwiftUI
import UniformTypeIdentifiers

private final class EditorUIState: ObservableObject {
    @Published var isDropTargeted = false
    @Published var showPresetSaveSheet = false
    @Published var newPresetName = ""
    @Published var zoomScale: CGFloat = 1.25
}

struct MainEditorView: View {
    @ObservedObject var viewModel: DocumentViewModel
    @EnvironmentObject private var updateChecker: UpdateChecker
    @EnvironmentObject private var presetStore: KeywordPresetStore

    @StateObject private var uiState = EditorUIState()

    var body: some View {
        VStack(spacing: 0) {
            toolbarView
            Divider()

            if let session = viewModel.session {
                HSplitView {
                    pdfPreviewArea(session: session)
                        .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)

                    searchAndReplaceSidebar
                        .frame(minWidth: 340, idealWidth: 380, maxWidth: 440, maxHeight: .infinity)
                }
            } else {
                emptyDropZone
            }

            statusBarView
        }
        .onDrop(of: [.fileURL], isTargeted: $uiState.isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if uiState.isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .background(Color.accentColor.opacity(0.08))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $uiState.showPresetSaveSheet) {
            savePresetSheet
        }
    }

    // MARK: - Toolbar

    private var toolbarView: some View {
        HStack(spacing: 12) {
            Button {
                viewModel.openWithPanel()
            } label: {
                Label("PDF 열기", systemImage: "doc.badge.plus")
            }

            Button {
                viewModel.undo()
            } label: {
                Label("실행 취소", systemImage: "arrow.uturn.backward")
            }
            .disabled(!viewModel.canUndo)
            .keyboardShortcut("z", modifiers: .command)

            Button {
                viewModel.redo()
            } label: {
                Label("다시 실행", systemImage: "arrow.uturn.forward")
            }
            .disabled(!viewModel.canRedo)
            .keyboardShortcut("z", modifiers: [.command, .shift])

            Divider().frame(height: 18)

            HStack(spacing: 6) {
                Button {
                    uiState.zoomScale = max(0.6, uiState.zoomScale - 0.15)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                Text("\(Int((uiState.zoomScale * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 42)
                Button {
                    uiState.zoomScale = min(2.5, uiState.zoomScale + 0.15)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
            }
            .disabled(viewModel.session == nil)

            Spacer()

            verificationBadge

            if case .available(let release) = updateChecker.updateState {
                Button("v\(release.version) 업데이트") {
                    updateChecker.presentUpdateConfirmation()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }

            Button {
                viewModel.saveMaskedCopy()
            } label: {
                Label("마스킹 사본 저장", systemImage: "lock.doc")
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.session == nil)
            .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder
    private var verificationBadge: some View {
        switch viewModel.verificationStatus {
        case .idle:
            EmptyView()
        case .verifiedZero:
            Label("텍스트 추출 0건 검증됨", systemImage: "checkmark.shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.12), in: Capsule())
        case .remaining(let count):
            Label("잔존 후보 \(count)건", systemImage: "exclamationmark.shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.12), in: Capsule())
        }
    }

    // MARK: - Empty Drop Zone

    private var emptyDropZone: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("Searchable PDF를 여기에 드래그앤드롭하세요")
                .font(.title3.weight(.semibold))
            Text("앱 아이콘에 PDF를 바로 던져서 열 수도 있습니다.\nGemini·ChatGPT 업로드 전 기업명/개인정보를 비가역 백지화·치환합니다.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("PDF 파일 선택…") {
                viewModel.openWithPanel()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - PDF Preview

    private func pdfPreviewArea(session: PDFDocumentSession) -> some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 18) {
                    ForEach(0..<session.pageCount, id: \.self) { pageIndex in
                        PDFPageCanvas(
                            session: session,
                            pageIndex: pageIndex,
                            zoomScale: uiState.zoomScale,
                            matches: viewModel.matches,
                            selectedMatchID: viewModel.selectedMatchID,
                            renderRevision: viewModel.renderRevision
                        )
                        .id(pageIndex)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            .onChange(of: viewModel.scrollTargetPage) { _, target in
                if let target {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
            }
        }
    }

    // MARK: - Notepad++ Style Find & Replace Sidebar

    private var searchAndReplaceSidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("찾기 및 바꾸기 (Redaction)")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("찾을 단어 (쉼표/줄바꿈으로 다중 입력)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu("프리셋") {
                        ForEach(presetStore.presets) { preset in
                            Button(preset.name) {
                                viewModel.findQuery = preset.keywords.joined(separator: "\n")
                            }
                        }
                        Divider()
                        Button("현재 검색어를 프리셋으로 저장…") {
                            uiState.newPresetName = ""
                            uiState.showPresetSaveSheet = true
                        }
                        .disabled(viewModel.findQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .controlSize(.small)
                }

                TextEditor(text: $viewModel.findQuery)
                    .font(.body)
                    .frame(height: 64)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.25))
                    )
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("바꿀 내용 (비워두면 완전 백지화)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("예: [회사명] 또는 *** (비우면 백지화)", text: $viewModel.replaceText)
                    .textFieldStyle(.roundedBorder)
            }

            // Similarity & Style
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("유사도 임계값")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int((viewModel.similarityThreshold * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                }
                Slider(value: $viewModel.similarityThreshold, in: 0.60...1.00, step: 0.02)

                Picker("마스킹 스타일", selection: $viewModel.maskStyle) {
                    ForEach(MaskStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("저장 시 메타데이터·주석·첨부파일 자동 제거", isOn: $viewModel.scrubMetadata)
                    .font(.caption)
            }

            // PII Regex Presets
            VStack(alignment: .leading, spacing: 6) {
                Text("개인정보 자동 탐지")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(PIIPreset.allCases) { preset in
                        let active = viewModel.enabledPIIPresets.contains(preset)
                        Button {
                            if active {
                                viewModel.enabledPIIPresets.remove(preset)
                            } else {
                                viewModel.enabledPIIPresets.insert(preset)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: active ? "checkmark.square.fill" : "square")
                                Text(preset.rawValue)
                                    .lineLimit(1)
                            }
                            .font(.caption)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                        .tint(active ? .accentColor : .secondary)
                    }
                }
            }

            // Notepad++ Action Buttons
            HStack(spacing: 8) {
                Button("모두 찾기") {
                    viewModel.findAll()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("다음 찾기") {
                    viewModel.findNext()
                }
                .keyboardShortcut("g", modifiers: .command)

                Button("바꾸기") {
                    viewModel.replaceCurrent()
                }
                .disabled(viewModel.selectedMatchID == nil)

                Button("모두 바꾸기") {
                    viewModel.replaceAll()
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.findQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && viewModel.enabledPIIPresets.isEmpty)
            }
            .controlSize(.small)

            Divider()

            // Find Results List
            HStack {
                Text("찾기 결과 (\(viewModel.matches.count)건)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            List(viewModel.matches, selection: $viewModel.selectedMatchID) { match in
                Button {
                    viewModel.selectMatch(match)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("p.\(match.primaryPageIndex + 1)")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                            Text(match.matchedText)
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text("\(Int((match.similarity * 100).rounded()))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(match.snippet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Status Bar

    private var statusBarView: some View {
        HStack(spacing: 12) {
            if let error = viewModel.errorMessage {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            } else if let status = viewModel.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("준비됨")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let session = viewModel.session {
                Text("\(session.pageCount) 페이지 · \(session.sourceURL.path)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: - Helpers

    private var savePresetSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("키워드 프리셋 저장")
                .font(.headline)
            TextField("프리셋 이름 (예: 사내 기밀 키워드)", text: $uiState.newPresetName)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("취소") { uiState.showPresetSaveSheet = false }
                Button("저장") {
                    let keywords = viewModel.findQuery
                        .components(separatedBy: CharacterSet(charactersIn: "\n,"))
                    presetStore.addPreset(name: uiState.newPresetName, keywords: keywords)
                    uiState.showPresetSaveSheet = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(uiState.newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil),
                          url.pathExtension.lowercased() == "pdf" else {
                        return
                    }
                    Task { @MainActor in
                        viewModel.open(url: url)
                    }
                }
                return true
            }
        }
        return false
    }
}

private struct PDFPageCanvas: View {
    let session: PDFDocumentSession
    let pageIndex: Int
    let zoomScale: CGFloat
    let matches: [SearchMatch]
    let selectedMatchID: UUID?
    let renderRevision: Int

    var body: some View {
        let ptSize = session.pageSize(at: pageIndex)
        let displaySize = CGSize(width: ptSize.width * zoomScale, height: ptSize.height * zoomScale)

        ZStack(alignment: .topLeading) {
            if let cgImage = session.renderPage(at: pageIndex, scale: max(2.0, zoomScale * 2.0)) {
                Image(decorative: cgImage, scale: 1.0)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: displaySize.width, height: displaySize.height)
            } else {
                Rectangle()
                    .fill(Color.white)
                    .frame(width: displaySize.width, height: displaySize.height)
            }

            // Highlight overlays (converting PDF bottom-left origin to SwiftUI top-left origin)
            ForEach(matches) { match in
                if let rects = match.rectsByPage[pageIndex] {
                    let isSelected = (match.id == selectedMatchID)
                    ForEach(Array(rects.enumerated()), id: \.offset) { _, pdfRect in
                        let viewX = pdfRect.minX * zoomScale
                        let viewY = (ptSize.height - pdfRect.maxY) * zoomScale
                        let viewW = max(2, pdfRect.width * zoomScale)
                        let viewH = max(2, pdfRect.height * zoomScale)

                        Rectangle()
                            .fill(isSelected ? Color.orange.opacity(0.38) : Color.yellow.opacity(0.32))
                            .overlay(
                                Rectangle()
                                    .stroke(isSelected ? Color.orange : Color.yellow.opacity(0.8), lineWidth: isSelected ? 2 : 1)
                            )
                            .frame(width: viewW, height: viewH)
                            .offset(x: viewX, y: viewY)
                    }
                }
            }
        }
        .id("\(pageIndex)-\(renderRevision)")
        .background(Color.white)
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }
}
