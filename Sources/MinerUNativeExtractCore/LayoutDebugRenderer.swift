import AppKit
import Foundation
import PDFKit

extension NativePDFExtractor {
    func renderLayoutDebugOverlay(
        page: PDFPage,
        pageNumber: Int,
        blocks: [DetectedLayoutBlock],
        to outputURL: URL,
        dpi: CGFloat,
        jpegQuality: CGFloat
    ) throws {
        let pageBounds = page.bounds(for: .cropBox)
        let scale = dpi / 72.0
        let pixelSize = CGSize(width: pageBounds.width * scale, height: pageBounds.height * scale)

        guard let context = CGContext(
            data: nil,
            width: max(1, Int(pixelSize.width.rounded(.up))),
            height: max(1, Int(pixelSize.height.rounded(.up))),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ExtractionError.cannotRenderPage(pageNumber)
        }

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: pixelSize))
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -pageBounds.minX, y: -pageBounds.minY)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()

        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -pageBounds.minX, y: -pageBounds.minY)

        for (index, block) in blocks.enumerated() {
            let color = block.kind.debugColor
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2 / scale)
            context.stroke(block.bbox)
            drawLabel(
                "\(index + 1) \(block.kind.debugName)",
                at: CGPoint(x: block.bbox.minX, y: block.bbox.maxY),
                color: color,
                scale: scale,
                context: context
            )
        }

        context.restoreGState()

        guard let image = context.makeImage() else {
            throw ExtractionError.cannotRenderPage(pageNumber)
        }
        try writeJPEG(image, to: outputURL, quality: jpegQuality)
    }

    private func drawLabel(_ text: String, at point: CGPoint, color: NSColor, scale: CGFloat, context: CGContext) {
        let fontSize = max(7, 9 / scale)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let size = attributed.size()
        let rect = CGRect(
            x: point.x,
            y: point.y - size.height - 2 / scale,
            width: size.width + 6 / scale,
            height: size.height + 3 / scale
        )

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.setFillColor(color.withAlphaComponent(0.88).cgColor)
        context.fill(rect)
        attributed.draw(at: CGPoint(x: rect.minX + 3 / scale, y: rect.minY + 1 / scale))
        NSGraphicsContext.restoreGraphicsState()
    }
}

private extension DetectedLayoutBlock.Kind {
    var debugName: String {
        switch self {
        case .title: "title"
        case .paragraph: "text"
        case .image: "image"
        case .chart: "chart"
        case .table: "table"
        }
    }

    var debugColor: NSColor {
        switch self {
        case .title: NSColor.systemPurple
        case .paragraph: NSColor.systemBlue
        case .image: NSColor.systemGreen
        case .chart: NSColor.systemOrange
        case .table: NSColor.systemRed
        }
    }
}
