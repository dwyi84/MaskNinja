// swift-tools-version:6.0
import PackageDescription
import Foundation

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let pdfiumInclude = "\(packageRoot)/Vendor/PDFium/include"
let pdfiumLib = "\(packageRoot)/Vendor/PDFium/lib"

let package = Package(
    name: "MaskNinja",
    platforms: [
        .macOS("14.0")
    ],
    products: [
        .executable(name: "MaskNinja", targets: ["MaskNinja"])
    ],
    targets: [
        .target(
            name: "CPDFium",
            path: "Sources/CPDFium",
            publicHeadersPath: ".",
            cSettings: [
                .unsafeFlags(["-I\(pdfiumInclude)"])
            ],
            linkerSettings: [
                .unsafeFlags(["-L\(pdfiumLib)", "-lpdfium"])
            ]
        ),
        .executableTarget(
            name: "MaskNinja",
            dependencies: ["CPDFium"],
            path: "Sources/MaskNinja",
            swiftSettings: [
                .unsafeFlags(["-Xcc", "-I\(pdfiumInclude)"])
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("PDFKit"),
                .linkedFramework("UniformTypeIdentifiers"),
                .unsafeFlags([
                    "-L\(pdfiumLib)",
                    "-lpdfium",
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                    "-Xlinker", "-rpath", "-Xlinker", pdfiumLib
                ])
            ]
        ),
        .testTarget(
            name: "MaskNinjaTests",
            dependencies: ["MaskNinja", "CPDFium"],
            path: "Tests/MaskNinjaTests",
            swiftSettings: [
                .unsafeFlags(["-Xcc", "-I\(pdfiumInclude)"])
            ],
            linkerSettings: [
                .linkedFramework("PDFKit"),
                .unsafeFlags([
                    "-L\(pdfiumLib)",
                    "-lpdfium",
                    "-Xlinker", "-rpath", "-Xlinker", pdfiumLib
                ])
            ]
        )
    ]
)
