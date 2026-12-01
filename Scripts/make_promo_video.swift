import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Generates assets/maskninja-promo.mp4 (1280x800, 30fps) and assets/maskninja-promo.gif (800x500, 12fps)
// showcasing MaskNinja's use case: Drag PDF -> Fuzzy + Line-Wrap Search -> Irreversible Redaction -> 0-Match Verified.

let width = 1280
let height = 800
let fps: Int32 = 30
let totalSeconds = 11.5
let totalFrames = Int(Double(fps) * totalSeconds)

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let assetsDir = root.appendingPathComponent("assets", isDirectory: true)
try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

let mp4URL = assetsDir.appendingPathComponent("maskninja-promo.mp4")
let gifURL = assetsDir.appendingPathComponent("maskninja-promo.gif")
try? FileManager.default.removeItem(at: mp4URL)
try? FileManager.default.removeItem(at: gifURL)

// MARK: - Drawing Helpers

func drawRoundedRect(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat, fill: NSColor? = nil, stroke: NSColor? = nil, lineWidth: CGFloat = 1) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    if let fill {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(fill.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }
    if let stroke {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(stroke.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

func drawText(_ text: String, at point: CGPoint, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left, maxWidth: CGFloat? = nil) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: style
    ]
    if let maxWidth {
        let rect = CGRect(x: point.x, y: point.y, width: maxWidth, height: 200)
        (text as NSString).draw(in: rect, withAttributes: attrs)
    } else {
        (text as NSString).draw(at: point, withAttributes: attrs)
    }
}

func easeInOut(_ t: CGFloat) -> CGFloat {
    let c = max(0, min(1, t))
    return c * c * (3 - 2 * c)
}

func clamp01(_ v: Double) -> CGFloat {
    CGFloat(max(0, min(1, v)))
}

// MARK: - Frame Renderer (Top-down coordinates via flipped NSGraphicsContext)

func renderFrame(time t: Double, size: CGSize) -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: Int(size.width),
        height: Int(size.height),
        bitsPerComponent: 8,
        bytesPerRow: Int(size.width) * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    // Flip to top-left origin for easy layout
    ctx.translateBy(x: 0, y: size.height)
    ctx.scaleBy(x: 1, y: -1)

    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    // Background gradient
    let bgColors = [
        NSColor(red: 0.07, green: 0.09, blue: 0.14, alpha: 1).cgColor,
        NSColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
    }

    // Header Title + Tagline
    drawText(
        "MaskNinja",
        at: CGPoint(x: 64, y: 34),
        font: .systemFont(ofSize: 28, weight: .bold),
        color: .white
    )
    drawText(
        "Irreversible PDF Redaction before sharing with Gemini / ChatGPT",
        at: CGPoint(x: 222, y: 42),
        font: .systemFont(ofSize: 16, weight: .medium),
        color: NSColor(white: 0.72, alpha: 1)
    )

    // Step Pills at top-right
    let steps = ["1. Drag PDF", "2. Fuzzy Search", "3. Redact & Verify"]
    let activeStep = t < 2.5 ? 0 : (t < 6.8 ? 1 : 2)
    for (idx, label) in steps.enumerated() {
        let px = 760 + CGFloat(idx) * 155
        let isActive = idx == activeStep
        drawRoundedRect(
            ctx,
            CGRect(x: px, y: 36, width: 145, height: 30),
            radius: 15,
            fill: isActive ? NSColor.systemTeal.withAlphaComponent(0.24) : NSColor.white.withAlphaComponent(0.06),
            stroke: isActive ? NSColor.systemTeal : NSColor.white.withAlphaComponent(0.12),
            lineWidth: 1.2
        )
        drawText(
            label,
            at: CGPoint(x: px + 14, y: 43),
            font: .systemFont(ofSize: 12.5, weight: isActive ? .semibold : .regular),
            color: isActive ? NSColor.systemTeal : NSColor(white: 0.7, alpha: 1)
        )
    }

    // Main App Window Mockup
    let winRect = CGRect(x: 64, y: 92, width: 1152, height: 650)
    drawRoundedRect(
        ctx,
        winRect,
        radius: 14,
        fill: NSColor(red: 0.11, green: 0.13, blue: 0.17, alpha: 1),
        stroke: NSColor.white.withAlphaComponent(0.14),
        lineWidth: 1.5
    )

    // Window Titlebar
    drawRoundedRect(
        ctx,
        CGRect(x: 64, y: 92, width: 1152, height: 44),
        radius: 14,
        fill: NSColor(red: 0.15, green: 0.17, blue: 0.22, alpha: 1)
    )
    let dots: [NSColor] = [.systemRed, .systemYellow, .systemGreen]
    for (i, c) in dots.enumerated() {
        drawRoundedRect(ctx, CGRect(x: 84 + CGFloat(i) * 20, y: 108, width: 12, height: 12), radius: 6, fill: c)
    }
    drawText(
        t < 2.2 ? "MaskNinja" : "contract_2026.pdf — MaskNinja",
        at: CGPoint(x: 165, y: 105),
        font: .systemFont(ofSize: 13.5, weight: .semibold),
        color: NSColor(white: 0.88, alpha: 1)
    )

    // Verification Badge in Toolbar (appears after redaction at t >= 7.6)
    if t >= 7.6 {
        let badgeAlpha = easeInOut(clamp01((t - 7.6) / 0.4))
        drawRoundedRect(
            ctx,
            CGRect(x: 845, y: 101, width: 195, height: 26),
            radius: 13,
            fill: NSColor.systemGreen.withAlphaComponent(0.2 * badgeAlpha),
            stroke: NSColor.systemGreen.withAlphaComponent(0.7 * badgeAlpha)
        )
        drawText(
            "✓ 텍스트 추출 0건 검증됨",
            at: CGPoint(x: 860, y: 106),
            font: .systemFont(ofSize: 12, weight: .semibold),
            color: NSColor.systemGreen.withAlphaComponent(badgeAlpha)
        )
    }

    // Save Button
    drawRoundedRect(
        ctx,
        CGRect(x: 1054, y: 101, width: 144, height: 26),
        radius: 6,
        fill: t >= 9.2 ? NSColor.systemBlue : NSColor.systemBlue.withAlphaComponent(0.75)
    )
    drawText(
        "마스킹 사본 저장",
        at: CGPoint(x: 1074, y: 106),
        font: .systemFont(ofSize: 12, weight: .semibold),
        color: .white
    )

    // Scene 1: Drag & Drop PDF onto window (t < 2.5)
    if t < 2.5 {
        drawRoundedRect(
            ctx,
            CGRect(x: 96, y: 164, width: 1088, height: 546),
            radius: 12,
            fill: NSColor.white.withAlphaComponent(0.03),
            stroke: NSColor.systemTeal.withAlphaComponent(0.55),
            lineWidth: 2
        )
        drawText(
            "Searchable PDF를 앱 아이콘 또는 창에 드래그앤드롭하세요",
            at: CGPoint(x: 370, y: 450),
            font: .systemFont(ofSize: 20, weight: .semibold),
            color: NSColor(white: 0.85, alpha: 1)
        )

        // Animated floating PDF file icon dropping in
        let p = easeInOut(clamp01(t / 1.8))
        let fileX = 180 + p * 410
        let fileY = 180 + p * 170
        drawRoundedRect(
            ctx,
            CGRect(x: fileX, y: fileY, width: 110, height: 132),
            radius: 10,
            fill: .white,
            stroke: NSColor.systemTeal,
            lineWidth: 2.5
        )
        drawRoundedRect(ctx, CGRect(x: fileX + 14, y: fileY + 20, width: 82, height: 26), radius: 4, fill: .systemRed)
        drawText("PDF", at: CGPoint(x: fileX + 36, y: fileY + 24), font: .systemFont(ofSize: 14, weight: .bold), color: .white)
        drawText("contract_2026.pdf", at: CGPoint(x: fileX - 6, y: fileY + 140), font: .systemFont(ofSize: 12, weight: .medium), color: .white)
    } else {
        // Left: PDF Page Preview
        let pageRect = CGRect(x: 110, y: 166, width: 620, height: 548)
        drawRoundedRect(ctx, pageRect, radius: 6, fill: .white)

        let docFont = NSFont.systemFont(ofSize: 17, weight: .regular)
        let boldFont = NSFont.systemFont(ofSize: 21, weight: .bold)
        let isRedacted = t >= 7.6

        drawText("비밀유지 및 용역 계약서 (2026)", at: CGPoint(x: 154, y: 204), font: boldFont, color: .black)
        drawText("제1조 (당사자) 본 계약은 갑과 을(", at: CGPoint(x: 154, y: 262), font: docFont, color: .black)

        // Line-wrapped company name segment 1: "주식회사"
        let seg1Rect = CGRect(x: 425, y: 260, width: 72, height: 24)
        // Line-wrapped company name segment 2: "멜리사소프트"
        let seg2Rect = CGRect(x: 154, y: 294, width: 108, height: 24)

        if !isRedacted {
            drawText("주식회사", at: CGPoint(x: 428, y: 262), font: docFont, color: .black)
            drawText("멜리사소프트", at: CGPoint(x: 154, y: 296), font: docFont, color: .black)
        }
        drawText(") 간의 공동 프로젝트 수행을 목적으로 한다.", at: CGPoint(x: 266, y: 296), font: docFont, color: .black)

        drawText("제2조 (약칭) 이하 문건에서 ", at: CGPoint(x: 154, y: 348), font: docFont, color: .black)
        let seg3Rect = CGRect(x: 368, y: 346, width: 62, height: 24)
        if !isRedacted {
            drawText("멜리사", at: CGPoint(x: 370, y: 348), font: docFont, color: .black)
        }
        drawText("는 모든 산출물의 보안을 유지한다.", at: CGPoint(x: 432, y: 348), font: docFont, color: .black)

        drawText("제3조 (연락처) 담당자 직통 번호: ", at: CGPoint(x: 154, y: 400), font: docFont, color: .black)
        let seg4Rect = CGRect(x: 404, y: 398, width: 132, height: 24)
        if !isRedacted {
            drawText("010-1234-5678", at: CGPoint(x: 406, y: 400), font: docFont, color: .black)
        }

        drawText("제4조 (일반 조항) 본 문서는 AI 요약 전 로컬에서 마스킹됩니다.", at: CGPoint(x: 154, y: 454), font: docFont, color: .darkGray)

        // Highlights during Fuzzy Search (t in 4.0..<7.6)
        if t >= 4.2 && !isRedacted {
            let hlAlpha = easeInOut(clamp01((t - 4.2) / 0.4))
            for r in [seg1Rect, seg2Rect, seg3Rect, seg4Rect] {
                drawRoundedRect(
                    ctx,
                    r,
                    radius: 3,
                    fill: NSColor.systemYellow.withAlphaComponent(0.45 * hlAlpha),
                    stroke: NSColor.systemOrange.withAlphaComponent(hlAlpha),
                    lineWidth: 1.5
                )
            }
        }

        // Redacted appearance (whiteout + [회사명] / [연락처])
        if isRedacted {
            drawRoundedRect(ctx, seg1Rect, radius: 2, fill: .white, stroke: NSColor.systemGray.withAlphaComponent(0.25))
            drawText("[회사명]", at: CGPoint(x: 428, y: 263), font: .systemFont(ofSize: 15, weight: .medium), color: .black)
            drawRoundedRect(ctx, seg2Rect, radius: 2, fill: .white, stroke: NSColor.systemGray.withAlphaComponent(0.25))
            drawRoundedRect(ctx, seg3Rect, radius: 2, fill: .white, stroke: NSColor.systemGray.withAlphaComponent(0.25))
            drawText("[회사명]", at: CGPoint(x: 370, y: 349), font: .systemFont(ofSize: 15, weight: .medium), color: .black)
            drawRoundedRect(ctx, seg4Rect, radius: 2, fill: .white, stroke: NSColor.systemGray.withAlphaComponent(0.25))
            drawText("[연락처]", at: CGPoint(x: 408, y: 401), font: .systemFont(ofSize: 15, weight: .medium), color: .black)
        }

        // Saved Toast at t >= 9.3
        if t >= 9.3 {
            let toastA = easeInOut(clamp01((t - 9.3) / 0.35))
            drawRoundedRect(
                ctx,
                CGRect(x: 150, y: 615, width: 540, height: 62),
                radius: 10,
                fill: NSColor(red: 0.08, green: 0.22, blue: 0.16, alpha: 0.96 * toastA),
                stroke: NSColor.systemGreen.withAlphaComponent(toastA),
                lineWidth: 1.5
            )
            drawText(
                "✓ contract_2026_masked.pdf 저장 완료 (메타데이터/XMP 제거됨)",
                at: CGPoint(x: 175, y: 636),
                font: .systemFont(ofSize: 15, weight: .semibold),
                color: NSColor.white.withAlphaComponent(toastA)
            )
        }

        // Right: Notepad++ Style Find & Replace Sidebar
        let sideRect = CGRect(x: 756, y: 152, width: 444, height: 576)
        drawRoundedRect(
            ctx,
            sideRect,
            radius: 10,
            fill: NSColor(red: 0.14, green: 0.16, blue: 0.21, alpha: 1),
            stroke: NSColor.white.withAlphaComponent(0.08)
        )

        drawText("찾기 및 바꾸기 (Redaction)", at: CGPoint(x: 778, y: 170), font: .systemFont(ofSize: 15, weight: .bold), color: .white)

        // Find box with typing animation
        drawText("찾을 단어", at: CGPoint(x: 778, y: 204), font: .systemFont(ofSize: 12), color: NSColor(white: 0.65, alpha: 1))
        drawRoundedRect(ctx, CGRect(x: 778, y: 224, width: 400, height: 36), radius: 6, fill: NSColor(white: 0.08, alpha: 1), stroke: NSColor.white.withAlphaComponent(0.18))
        let fullQuery = "주식회사 멜리사소프트"
        let typedCount = t < 2.8 ? 0 : min(fullQuery.count, Int((t - 2.8) * 11))
        let typedQuery = String(fullQuery.prefix(typedCount))
        drawText(typedQuery, at: CGPoint(x: 790, y: 233), font: .systemFont(ofSize: 14, weight: .medium), color: .white)

        // Replace box
        drawText("바꿀 내용 (비우면 백지화)", at: CGPoint(x: 778, y: 274), font: .systemFont(ofSize: 12), color: NSColor(white: 0.65, alpha: 1))
        drawRoundedRect(ctx, CGRect(x: 778, y: 294, width: 400, height: 34), radius: 6, fill: NSColor(white: 0.08, alpha: 1), stroke: NSColor.white.withAlphaComponent(0.18))
        if t >= 3.8 {
            drawText("[회사명]", at: CGPoint(x: 790, y: 302), font: .systemFont(ofSize: 14, weight: .medium), color: NSColor.systemTeal)
        }

        // PII Chip + Action Buttons
        drawRoundedRect(ctx, CGRect(x: 778, y: 344, width: 120, height: 26), radius: 5, fill: NSColor.systemTeal.withAlphaComponent(0.22), stroke: NSColor.systemTeal)
        drawText("☑ 전화번호", at: CGPoint(x: 790, y: 349), font: .systemFont(ofSize: 12, weight: .medium), color: .systemTeal)

        drawRoundedRect(ctx, CGRect(x: 778, y: 386, width: 190, height: 32), radius: 6, fill: NSColor.white.withAlphaComponent(0.12))
        drawText("모두 찾기", at: CGPoint(x: 842, y: 394), font: .systemFont(ofSize: 13, weight: .semibold), color: .white)

        let replaceHighlight = t >= 6.8 && t < 7.6
        drawRoundedRect(ctx, CGRect(x: 982, y: 386, width: 196, height: 32), radius: 6, fill: replaceHighlight ? NSColor.systemOrange : NSColor.systemBlue)
        drawText("모두 바꾸기", at: CGPoint(x: 1044, y: 394), font: .systemFont(ofSize: 13, weight: .semibold), color: .white)

        // Find Results List
        let resultCount = (t >= 4.2 && !isRedacted) ? 3 : 0
        drawText("찾기 결과 (\(resultCount)건)", at: CGPoint(x: 778, y: 438), font: .systemFont(ofSize: 13, weight: .semibold), color: NSColor(white: 0.85, alpha: 1))

        if resultCount > 0 {
            let items = [
                ("p.1", "주식회사 멜리사소프트 (줄바꿈)", "100%"),
                ("p.1", "멜리사 (부분 유사어)", "78%"),
                ("p.1", "010-1234-5678 (전화번호)", "100%")
            ]
            for (i, item) in items.enumerated() {
                let ry = 468 + CGFloat(i) * 56
                drawRoundedRect(ctx, CGRect(x: 778, y: ry, width: 400, height: 48), radius: 6, fill: NSColor.white.withAlphaComponent(0.06))
                drawRoundedRect(ctx, CGRect(x: 788, y: ry + 13, width: 32, height: 20), radius: 4, fill: NSColor.systemBlue.withAlphaComponent(0.3))
                drawText(item.0, at: CGPoint(x: 794, y: ry + 15), font: .systemFont(ofSize: 11, weight: .bold), color: .white)
                drawText(item.1, at: CGPoint(x: 830, y: ry + 15), font: .systemFont(ofSize: 13, weight: .medium), color: .white)
                drawText(item.2, at: CGPoint(x: 1130, y: ry + 15), font: .systemFont(ofSize: 12), color: NSColor(white: 0.7, alpha: 1))
            }
        } else if isRedacted {
            drawText("잔존 민감정보 0건 — AI 업로드 준비 완료", at: CGPoint(x: 778, y: 476), font: .systemFont(ofSize: 13.5, weight: .medium), color: .systemGreen)
        }
    }

    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

// MARK: - Write MP4

let writer = try AVAssetWriter(outputURL: mp4URL, fileType: .mp4)
let videoSettings: [String: Any] = [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width,
    AVVideoHeightKey: height
]
let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
let adaptor = AVAssetWriterInputPixelBufferAdaptor(
    assetWriterInput: input,
    sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32ARGB),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height
    ]
)
writer.add(input)
writer.startWriting()
writer.startSession(atSourceTime: .zero)

var gifImages: [CGImage] = []
let gifFrameStride = 3 // 10fps GIF from 30fps timeline

for frameIdx in 0..<totalFrames {
    while !input.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.005)
    }
    let t = Double(frameIdx) / Double(fps)
    let cgImage = renderFrame(time: t, size: CGSize(width: width, height: height))

    if frameIdx % gifFrameStride == 0 {
        // Downscale to 800x500 for lightweight GitHub README GIF
        let gifW = 800, gifH = 500
        let cs = CGColorSpaceCreateDeviceRGB()
        if let gCtx = CGContext(data: nil, width: gifW, height: gifH, bitsPerComponent: 8, bytesPerRow: gifW * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            gCtx.interpolationQuality = .high
            gCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: gifW, height: gifH))
            if let scaled = gCtx.makeImage() {
                gifImages.append(scaled)
            }
        }
    }

    var pxBuffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pxBuffer)
    if let pxBuffer {
        CVPixelBufferLockBaseAddress(pxBuffer, [])
        let base = CVPixelBufferGetBaseAddress(pxBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pxBuffer)
        let cs = CGColorSpaceCreateDeviceRGB()
        if let bCtx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
            bCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        CVPixelBufferUnlockBaseAddress(pxBuffer, [])
        let pts = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
        adaptor.append(pxBuffer, withPresentationTime: pts)
    }
}

input.markAsFinished()
let sem = DispatchSemaphore(value: 0)
writer.finishWriting { sem.signal() }
sem.wait()
print("Wrote MP4: \(mp4URL.path)")

// MARK: - Write GIF

let gifDest = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, gifImages.count, nil)!
let fileProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
CGImageDestinationSetProperties(gifDest, fileProps)
let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary
for img in gifImages {
    CGImageDestinationAddImage(gifDest, img, frameProps)
}
CGImageDestinationFinalize(gifDest)
print("Wrote GIF: \(gifURL.path)")
