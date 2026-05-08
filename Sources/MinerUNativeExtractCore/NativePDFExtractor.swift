import AppKit
import Foundation
import PDFKit

public struct NativePDFExtractor {
    public var layoutDetector: LayoutDetecting

    public init(layoutDetector: LayoutDetecting = PDFKitFallbackLayoutDetector()) {
        self.layoutDetector = layoutDetector
    }

    public func extract(options: ExtractionOptions) throws -> ExtractionResult {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: options.outputDirectory, withIntermediateDirectories: true)

        let assetsDirectory = options.outputDirectory.appendingPathComponent("assets", isDirectory: true)
        try fileManager.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
        let debugDirectory = options.outputDirectory.appendingPathComponent("debug", isDirectory: true)
        if options.writeLayoutDebugImages {
            try fileManager.createDirectory(at: debugDirectory, withIntermediateDirectories: true)
        }

        guard let document = PDFDocument(url: options.inputPDF) else {
            throw ExtractionError.unreadablePDF(options.inputPDF.path)
        }

        let pageCount = document.pageCount
        var markdownParts: [String] = []
        var blocks: [ExtractionManifest.Block] = []

        for zeroBasedPageIndex in 0..<pageCount {
            guard let page = document.page(at: zeroBasedPageIndex) else {
                continue
            }

            let pageNumber = zeroBasedPageIndex + 1
            let pageAssetName = String(format: "page-%03d.jpg", pageNumber)
            let pageAssetURL = assetsDirectory.appendingPathComponent(pageAssetName, isDirectory: false)
            try render(page: page, to: pageAssetURL, dpi: options.renderDPI, jpegQuality: options.jpegQuality)

            let pageBounds = page.bounds(for: .cropBox)
            blocks.append(
                ExtractionManifest.Block(
                    id: String(format: "page-%03d", pageNumber),
                    type: .page,
                    page: pageNumber,
                    bbox: pageBounds.manifestBBox,
                    asset: "assets/\(pageAssetName)"
                )
            )

            let detectedBlocks = try layoutDetector.detectBlocks(on: page, pageIndex: zeroBasedPageIndex)
            if options.writeLayoutDebugImages {
                let debugAssetName = String(format: "page-%03d-layout.jpg", pageNumber)
                let debugAssetURL = debugDirectory.appendingPathComponent(debugAssetName, isDirectory: false)
                try renderLayoutDebugOverlay(
                    page: page,
                    pageNumber: pageNumber,
                    blocks: detectedBlocks,
                    to: debugAssetURL,
                    dpi: options.renderDPI,
                    jpegQuality: options.jpegQuality
                )
            }
            let pageMarkdown = try buildPageMarkdown(
                page: page,
                pageNumber: pageNumber,
                detectedBlocks: detectedBlocks,
                assetsDirectory: assetsDirectory,
                options: options,
                blocks: &blocks
            )

            if !pageMarkdown.isEmpty {
                markdownParts.append(pageMarkdown)
            }
        }

        let manifest = ExtractionManifest(
            source: ExtractionManifest.Source(
                filename: options.inputPDF.lastPathComponent,
                pageCount: pageCount,
                layoutSource: options.layoutSource
            ),
            blocks: blocks
        )

        let markdown = markdownParts.joined(separator: "\n\n")
        let markdownURL = options.outputDirectory.appendingPathComponent("document.md", isDirectory: false)
        try markdown.write(to: markdownURL, atomically: true, encoding: .utf8)

        let manifestURL = options.outputDirectory.appendingPathComponent("manifest.json", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)

        return ExtractionResult(
            markdownURL: markdownURL,
            manifestURL: manifestURL,
            assetsDirectoryURL: assetsDirectory,
            manifest: manifest
        )
    }

    private func buildPageMarkdown(
        page: PDFPage,
        pageNumber: Int,
        detectedBlocks: [DetectedLayoutBlock],
        assetsDirectory: URL,
        options: ExtractionOptions,
        blocks: inout [ExtractionManifest.Block]
    ) throws -> String {
        var pageMarkdownParts: [String] = []

        for (blockIndex, block) in detectedBlocks.enumerated() {
            let id = String(format: "p%03d-b%03d", pageNumber, blockIndex + 1)
            switch block.kind {
            case .title:
                let text = block.text ?? ""
                guard !text.isEmpty else { continue }
                let markdown = "# \(text)"
                pageMarkdownParts.append(markdown)
                blocks.append(.init(id: id, type: .title, page: pageNumber, bbox: block.manifestBBoxValue, markdown: markdown))

            case .paragraph:
                let text = block.text ?? ""
                guard !text.isEmpty else { continue }
                pageMarkdownParts.append(text)
                blocks.append(.init(id: id, type: .paragraph, page: pageNumber, bbox: block.manifestBBoxValue, markdown: text))

            case .image, .chart, .table:
                let assetType = block.kind.manifestType
                let assetName = String(format: "page-%03d-%@-%03d.jpg", pageNumber, assetType.rawValue, blockIndex + 1)
                let assetURL = assetsDirectory.appendingPathComponent(assetName, isDirectory: false)
                try crop(page: page, bbox: block.bbox, to: assetURL, dpi: options.renderDPI, jpegQuality: options.jpegQuality)
                let caption = block.caption ?? ""
                let markdown = caption.isEmpty
                    ? "![\(assetType.rawValue)](assets/\(assetName))"
                    : "![\(caption)](assets/\(assetName))"
                pageMarkdownParts.append(markdown)
                blocks.append(
                    .init(
                        id: id,
                        type: assetType,
                        page: pageNumber,
                        bbox: block.manifestBBoxValue,
                        markdown: markdown,
                        asset: "assets/\(assetName)",
                        caption: caption.isEmpty ? nil : caption
                    )
                )
            }
        }

        return pageMarkdownParts.joined(separator: "\n\n")
    }
}

private extension DetectedLayoutBlock {
    var manifestBBoxValue: [Double] {
        manifestBBox ?? bbox.manifestBBox
    }
}

public struct ExtractionOptions: Equatable {
    public var inputPDF: URL
    public var outputDirectory: URL
    public var renderDPI: CGFloat
    public var jpegQuality: CGFloat
    public var layoutSource: String?
    public var writeLayoutDebugImages: Bool

    public init(
        inputPDF: URL,
        outputDirectory: URL,
        renderDPI: CGFloat = 200,
        jpegQuality: CGFloat = 0.88,
        layoutSource: String? = nil,
        writeLayoutDebugImages: Bool = false
    ) {
        self.inputPDF = inputPDF
        self.outputDirectory = outputDirectory
        self.renderDPI = renderDPI
        self.jpegQuality = jpegQuality
        self.layoutSource = layoutSource
        self.writeLayoutDebugImages = writeLayoutDebugImages
    }
}

public struct ExtractionResult {
    public var markdownURL: URL
    public var manifestURL: URL
    public var assetsDirectoryURL: URL
    public var manifest: ExtractionManifest

    public init(
        markdownURL: URL,
        manifestURL: URL,
        assetsDirectoryURL: URL,
        manifest: ExtractionManifest
    ) {
        self.markdownURL = markdownURL
        self.manifestURL = manifestURL
        self.assetsDirectoryURL = assetsDirectoryURL
        self.manifest = manifest
    }
}

public enum ExtractionError: Error, LocalizedError {
    case unreadablePDF(String)
    case cannotRenderPage(Int)
    case cannotEncodeJPEG(String)

    public var errorDescription: String? {
        switch self {
        case .unreadablePDF(let path):
            "Could not read PDF at \(path)."
        case .cannotRenderPage(let page):
            "Could not render page \(page)."
        case .cannotEncodeJPEG(let path):
            "Could not encode JPEG at \(path)."
        }
    }
}
