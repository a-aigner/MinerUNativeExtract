import Foundation
import PDFKit

public protocol LayoutDetecting {
    func detectBlocks(on page: PDFPage, pageIndex: Int) throws -> [DetectedLayoutBlock]
}

public struct DetectedLayoutBlock: Equatable {
    public var kind: Kind
    public var bbox: CGRect
    public var text: String?
    public var caption: String?
    public var manifestBBox: [Double]?

    public init(
        kind: Kind,
        bbox: CGRect,
        text: String? = nil,
        caption: String? = nil,
        manifestBBox: [Double]? = nil
    ) {
        self.kind = kind
        self.bbox = bbox
        self.text = text
        self.caption = caption
        self.manifestBBox = manifestBBox
    }
}

public extension DetectedLayoutBlock {
    enum Kind: Equatable {
        case title
        case paragraph
        case image
        case chart
        case table

        var manifestType: ExtractionManifest.BlockType {
            switch self {
            case .title:
                .title
            case .paragraph:
                .paragraph
            case .image:
                .image
            case .chart:
                .chart
            case .table:
                .table
            }
        }
    }
}

public struct PDFKitFallbackLayoutDetector: LayoutDetecting {
    public init() {}

    public func detectBlocks(on page: PDFPage, pageIndex: Int) throws -> [DetectedLayoutBlock] {
        let text = (page.string ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return []
        }

        let pageBounds = page.bounds(for: .cropBox)
        let paragraphs = normalizedParagraphs(from: text)

        guard !paragraphs.isEmpty else {
            return []
        }

        var blocks: [DetectedLayoutBlock] = []
        for (index, paragraph) in paragraphs.enumerated() {
            let kind: DetectedLayoutBlock.Kind = index == 0 && looksLikeTitle(paragraph) ? .title : .paragraph
            blocks.append(
                DetectedLayoutBlock(
                    kind: kind,
                    bbox: pageBounds,
                    text: paragraph
                )
            )
        }
        return blocks
    }

    private func looksLikeTitle(_ text: String) -> Bool {
        text.count >= 12 && text.count <= 180 && !text.localizedCaseInsensitiveContains("abstract")
    }

    private func normalizedParagraphs(from text: String) -> [String] {
        let rawLines = text
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        var groups: [[String]] = []
        var currentGroup: [String] = []
        for line in rawLines {
            if line.isEmpty {
                if !currentGroup.isEmpty {
                    groups.append(currentGroup)
                    currentGroup.removeAll(keepingCapacity: true)
                }
                continue
            }
            currentGroup.append(line)
        }
        if !currentGroup.isEmpty {
            groups.append(currentGroup)
        }

        if groups.count == 1, let onlyGroup = groups.first, onlyGroup.count > 1 {
            let first = onlyGroup[0]
            let rest = joinVisualLines(Array(onlyGroup.dropFirst()))
            return [first, rest].filter { !$0.isEmpty }
        }

        return groups
            .map(joinVisualLines)
            .filter { !$0.isEmpty }
    }

    private func joinVisualLines(_ lines: [String]) -> String {
        var result = ""
        for line in lines {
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
