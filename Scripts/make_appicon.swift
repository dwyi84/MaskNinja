import AppKit
import SwiftUI

// Generates MaskNinja's AppIcon.iconset (squircle night-sky plate with silver ninja mask & redaction bar).
// Usage: swift Scripts/make_appicon.swift <output-iconset-dir>

struct NinjaMaskIconView: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.181, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.13, green: 0.16, blue: 0.22),
                            Color(red: 0.03, green: 0.04, blue: 0.07)
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.181, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: max(1, size * 0.004))
                )
                .frame(width: size * 0.805, height: size * 0.805)

            // Stylized document + redaction visor
            RoundedRectangle(cornerRadius: size * 0.07, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.96, green: 0.97, blue: 1.0),
                            Color(red: 0.76, green: 0.80, blue: 0.86)
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                .frame(width: size * 0.42, height: size * 0.50)
                .shadow(color: .black.opacity(0.35), radius: size * 0.018, y: size * 0.012)

            // Ninja mask / redaction band across the document
            RoundedRectangle(cornerRadius: size * 0.025, style: .continuous)
                .fill(Color(red: 0.09, green: 0.10, blue: 0.14))
                .frame(width: size * 0.48, height: size * 0.13)

            // Twin ninja eyes on the band
            HStack(spacing: size * 0.08) {
                Capsule()
                    .fill(Color(red: 0.35, green: 0.85, blue: 0.65))
                    .frame(width: size * 0.085, height: size * 0.032)
                Capsule()
                    .fill(Color(red: 0.35, green: 0.85, blue: 0.65))
                    .frame(width: size * 0.085, height: size * 0.032)
            }
        }
        .frame(width: size, height: size)
    }
}

_ = NSApplication.shared

let arguments = CommandLine.arguments
let outputDir = arguments.count > 1 ? arguments[1] : "AppIcon.iconset"

try MainActor.assumeIsolated {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

    let slots: [(pixels: Int, name: String)] = [
        (16, "icon_16x16.png"),
        (32, "icon_16x16@2x.png"),
        (32, "icon_32x32.png"),
        (64, "icon_32x32@2x.png"),
        (128, "icon_128x128.png"),
        (256, "icon_128x128@2x.png"),
        (256, "icon_256x256.png"),
        (512, "icon_256x256@2x.png"),
        (512, "icon_512x512.png"),
        (1024, "icon_512x512@2x.png")
    ]

    for slot in slots {
        let view = NinjaMaskIconView(size: CGFloat(slot.pixels))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("render FAILED at \(slot.pixels)px")
            exit(1)
        }
        let url = URL(fileURLWithPath: outputDir).appendingPathComponent(slot.name)
        try png.write(to: url)
    }
}
