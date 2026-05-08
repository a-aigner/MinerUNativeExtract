import AppKit
import Foundation
import PDFKit

extension NativePDFExtractor {
    func render(page: PDFPage, to outputURL: URL, dpi: CGFloat, jpegQuality: CGFloat) throws {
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
            throw ExtractionError.cannotRenderPage(page.pageRef?.pageNumber ?? 0)
        }

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: pixelSize))
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -pageBounds.minX, y: -pageBounds.minY)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()

        guard let image = context.makeImage() else {
            throw ExtractionError.cannotRenderPage(page.pageRef?.pageNumber ?? 0)
        }
        try writeJPEG(image, to: outputURL, quality: jpegQuality)
    }

    func crop(page: PDFPage, bbox: CGRect, to outputURL: URL, dpi: CGFloat, jpegQuality: CGFloat) throws {
        let pageBounds = page.bounds(for: .cropBox)
        let clampedBox = bbox.intersection(pageBounds)
        guard !clampedBox.isNull, clampedBox.width > 0, clampedBox.height > 0 else {
            try render(page: page, to: outputURL, dpi: dpi, jpegQuality: jpegQuality)
            return
        }

        let scale = dpi / 72.0
        let pixelSize = CGSize(width: clampedBox.width * scale, height: clampedBox.height * scale)
        guard let context = CGContext(
            data: nil,
            width: max(1, Int(pixelSize.width.rounded(.up))),
            height: max(1, Int(pixelSize.height.rounded(.up))),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ExtractionError.cannotRenderPage(page.pageRef?.pageNumber ?? 0)
        }

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: pixelSize))
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -clampedBox.minX, y: -clampedBox.minY)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()

        guard let image = context.makeImage() else {
            throw ExtractionError.cannotRenderPage(page.pageRef?.pageNumber ?? 0)
        }
        try writeJPEG(image, to: outputURL, quality: jpegQuality)
    }

    func writeJPEG(_ image: CGImage, to outputURL: URL, quality: CGFloat) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            "public.jpeg" as CFString,
            1,
            nil
        ) else {
            throw ExtractionError.cannotEncodeJPEG(outputURL.path)
        }

        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0, min(1, quality))
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ExtractionError.cannotEncodeJPEG(outputURL.path)
        }
    }
}

extension CGRect {
    var manifestBBox: [Double] {
        [
            Double(minX),
            Double(minY),
            Double(maxX),
            Double(maxY)
        ]
    }
}

private extension CGPDFPage {
    var pageNumber: Int {
        0
    }
}
