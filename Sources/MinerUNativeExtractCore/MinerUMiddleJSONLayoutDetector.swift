import Foundation
import PDFKit

public struct MinerUMiddleJSONLayoutDetector: LayoutDetecting {
    private let pages: [[String: Any]]

    public init(middleJSONURL: URL) throws {
        let data = try Data(contentsOf: middleJSONURL)
        let object = try JSONSerialization.jsonObject(with: data)
        guard
            let root = object as? [String: Any],
            let pages = root["pdf_info"] as? [[String: Any]]
        else {
            throw MinerUMiddleJSONError.invalidShape
        }
        self.pages = pages
    }

    public func detectBlocks(on page: PDFPage, pageIndex: Int) throws -> [DetectedLayoutBlock] {
        guard pageIndex >= 0, pageIndex < pages.count else {
            return []
        }

        let pageInfo = pages[pageIndex]
        let pageBounds = page.bounds(for: .cropBox)
        let pageHeight = pageInfo.pageSize?.height ?? pageBounds.height
        let rawBlocks = (pageInfo["para_blocks"] as? [[String: Any]])
            ?? (pageInfo["preproc_blocks"] as? [[String: Any]])
            ?? []

        return rawBlocks.compactMap { rawBlock in
            makeDetectedBlock(from: rawBlock, pageBounds: pageBounds, pageHeight: pageHeight)
        }
    }

    private func makeDetectedBlock(
        from rawBlock: [String: Any],
        pageBounds: CGRect,
        pageHeight: CGFloat
    ) -> DetectedLayoutBlock? {
        guard
            let type = rawBlock["type"] as? String,
            let minerUBBox = rawBlock.bbox
        else {
            return nil
        }

        let pdfBBox = minerUBBox.pdfKitRect(pageBounds: pageBounds, pageHeight: pageHeight)
        let manifestBBox = minerUBBox.values

        switch type {
        case "doc_title":
            return .init(kind: .title, bbox: pdfBBox, text: rawBlock.plainText, manifestBBox: manifestBBox)
        case "paragraph_title":
            return .init(kind: .title, bbox: pdfBBox, text: rawBlock.plainText, manifestBBox: manifestBBox)
        case "text", "abstract", "list", "index", "reference_content":
            return .init(kind: .paragraph, bbox: pdfBBox, text: rawBlock.plainText, manifestBBox: manifestBBox)
        case "image":
            return .init(kind: .image, bbox: pdfBBox, caption: rawBlock.captionText(prefix: "image"), manifestBBox: manifestBBox)
        case "chart":
            return .init(kind: .chart, bbox: pdfBBox, caption: rawBlock.captionText(prefix: "chart"), manifestBBox: manifestBBox)
        case "table":
            return .init(kind: .table, bbox: pdfBBox, caption: rawBlock.captionText(prefix: "table"), manifestBBox: manifestBBox)
        default:
            return nil
        }
    }
}

public enum MinerUMiddleJSONError: Error, LocalizedError {
    case invalidShape

    public var errorDescription: String? {
        switch self {
        case .invalidShape:
            "MinerU middle JSON must contain a top-level pdf_info array."
        }
    }
}

private struct MinerUBBox {
    var x0: CGFloat
    var y0: CGFloat
    var x1: CGFloat
    var y1: CGFloat

    var values: [Double] {
        [Double(x0), Double(y0), Double(x1), Double(y1)]
    }

    func pdfKitRect(pageBounds: CGRect, pageHeight: CGFloat) -> CGRect {
        CGRect(
            x: pageBounds.minX + x0,
            y: pageBounds.minY + (pageHeight - y1),
            width: max(0, x1 - x0),
            height: max(0, y1 - y0)
        )
    }
}

private extension Dictionary where Key == String, Value == Any {
    var bbox: MinerUBBox? {
        guard let values = self["bbox"] as? [Any], values.count == 4 else {
            return nil
        }
        let doubles = values.compactMap { value -> Double? in
            if let double = value as? Double { return double }
            if let int = value as? Int { return Double(int) }
            if let number = value as? NSNumber { return number.doubleValue }
            return nil
        }
        guard doubles.count == 4 else {
            return nil
        }
        return MinerUBBox(
            x0: CGFloat(doubles[0]),
            y0: CGFloat(doubles[1]),
            x1: CGFloat(doubles[2]),
            y1: CGFloat(doubles[3])
        )
    }

    var pageSize: CGSize? {
        guard let values = self["page_size"] as? [Any], values.count == 2 else {
            return nil
        }
        let doubles = values.compactMap { value -> Double? in
            if let double = value as? Double { return double }
            if let int = value as? Int { return Double(int) }
            if let number = value as? NSNumber { return number.doubleValue }
            return nil
        }
        guard doubles.count == 2 else {
            return nil
        }
        return CGSize(width: CGFloat(doubles[0]), height: CGFloat(doubles[1]))
    }

    var plainText: String {
        let lines = self["lines"] as? [[String: Any]] ?? []
        let textLines = lines.map { line in
            let spans = line["spans"] as? [[String: Any]] ?? []
            return spans.compactMap { span in
                guard span["type"] as? String == "text" else { return nil }
                return span["content"] as? String
            }.joined()
        }
        return joinVisualLines(textLines)
    }

    func captionText(prefix: String) -> String? {
        guard let blocks = self["blocks"] as? [[String: Any]] else {
            return nil
        }
        let captions = blocks
            .filter { ($0["type"] as? String) == "\(prefix)_caption" }
            .map(\.plainText)
            .filter { !$0.isEmpty }
        let caption = captions.joined(separator: " ")
        return caption.isEmpty ? nil : caption
    }

    func firstSpanContent(type: String) -> String? {
        let lines = self["lines"] as? [[String: Any]] ?? []
        for line in lines {
            let spans = line["spans"] as? [[String: Any]] ?? []
            for span in spans where span["type"] as? String == type {
                if let content = span["content"] as? String, !content.isEmpty {
                    return content
                }
            }
        }
        return nil
    }

    private func joinVisualLines(_ lines: [String]) -> String {
        var result = ""
        for line in lines.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter({ !$0.isEmpty }) {
            if result.isEmpty {
                result = line
            } else if result.hasSuffix("-") {
                result.removeLast()
                result += line
            } else {
                result += " " + line
            }
        }
        return result
    }
}
