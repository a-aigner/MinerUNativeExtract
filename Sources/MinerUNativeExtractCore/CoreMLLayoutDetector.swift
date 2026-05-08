import AppKit
import CoreML
import Foundation
import PDFKit

public struct CoreMLLayoutDetector: LayoutDetecting {
    private let model: MLModel
    private let configuration: Configuration
    private let labels: LayoutLabels

    public init(configuration: Configuration) throws {
        self.configuration = configuration
        self.model = try Self.loadModel(at: configuration.modelURL)
        if let labelsURL = configuration.labelsURL {
            self.labels = try LayoutLabels(url: labelsURL)
        } else {
            self.labels = LayoutLabels(labelsByID: [:])
        }
    }

    public func detectBlocks(on page: PDFPage, pageIndex: Int) throws -> [DetectedLayoutBlock] {
        let pageBounds = page.bounds(for: .cropBox)
        let renderedInput = try LayoutImagePreprocessor.pixelBuffer(
            from: page,
            width: configuration.inputWidth,
            height: configuration.inputHeight
        )
        let input = try MLDictionaryFeatureProvider(dictionary: [
            configuration.inputName: MLFeatureValue(pixelBuffer: renderedInput.pixelBuffer)
        ])
        let output = try model.prediction(from: input)
        let detections = try parseDetections(from: output)

        var blocks: [DetectedLayoutBlock] = []
        for detection in detections where detection.score >= configuration.confidenceThreshold {
            let classID = detection.classID
            let label = labels.label(for: classID)
            guard let kind = DetectedLayoutBlock.Kind(layoutLabel: label, classID: classID) else {
                continue
            }

            let modelBox = detection.box
            let inputBox = detection.isNormalized
                ? CGRect(
                    x: modelBox[0] * CGFloat(configuration.inputWidth),
                    y: modelBox[1] * CGFloat(configuration.inputHeight),
                    width: (modelBox[2] - modelBox[0]) * CGFloat(configuration.inputWidth),
                    height: (modelBox[3] - modelBox[1]) * CGFloat(configuration.inputHeight)
                )
                : CGRect(
                    x: modelBox[0],
                    y: modelBox[1],
                    width: modelBox[2] - modelBox[0],
                    height: modelBox[3] - modelBox[1]
                )
            let pdfBox = renderedInput.pdfRect(fromInputImageRect: inputBox, pageBounds: pageBounds)
            guard !pdfBox.isNull, pdfBox.width > 0, pdfBox.height > 0 else {
                continue
            }

            let text = kind.needsPDFText ? page.selection(for: pdfBox)?.string?.cleanedLayoutText : nil
            blocks.append(
                DetectedLayoutBlock(
                    kind: kind,
                    bbox: pdfBox,
                    text: text
                )
            )
        }

        return blocks.sortedForReadingOrder(in: pageBounds)
    }

    private func parseDetections(from output: MLFeatureProvider) throws -> [LayoutDetection] {
        if let detectionsOutputName = configuration.detectionsOutputName,
           let detections = output.featureValue(for: detectionsOutputName)?.multiArrayValue {
            return detections.detectionRows(format: configuration.detectionsFormat)
        }

        guard
            let boxes = output.featureValue(for: configuration.boxesOutputName)?.multiArrayValue,
            let scores = output.featureValue(for: configuration.scoresOutputName)?.multiArrayValue,
            let classes = output.featureValue(for: configuration.classesOutputName)?.multiArrayValue
        else {
            throw CoreMLLayoutDetectorError.missingOutput
        }

        let rawBoxes = boxes.cgFloatRows(width: 4)
        let scoreValues = scores.doubleValues
        let classValues = classes.intValues
        let normalizedBoxes = rawBoxes.flatMap { $0 }.max() ?? 0 <= 1.5
        let count = min(rawBoxes.count, scoreValues.count, classValues.count)
        return (0..<count).map { index in
            LayoutDetection(
                classID: classValues[index],
                score: scoreValues[index],
                box: rawBoxes[index],
                isNormalized: normalizedBoxes
            )
        }
    }

    private static func loadModel(at url: URL) throws -> MLModel {
        if url.pathExtension == "mlmodel" {
            let compiledURL = try MLModel.compileModel(at: url)
            return try MLModel(contentsOf: compiledURL)
        }
        return try MLModel(contentsOf: url)
    }
}

public extension CoreMLLayoutDetector {
    struct Configuration: Equatable {
        public var modelURL: URL
        public var inputName: String
        public var boxesOutputName: String
        public var scoresOutputName: String
        public var classesOutputName: String
        public var detectionsOutputName: String?
        public var detectionsFormat: DetectionOutputFormat
        public var inputWidth: Int
        public var inputHeight: Int
        public var confidenceThreshold: Double
        public var labelsURL: URL?

        public init(
            modelURL: URL,
            inputName: String = "image",
            boxesOutputName: String = "boxes",
            scoresOutputName: String = "scores",
            classesOutputName: String = "classes",
            detectionsOutputName: String? = nil,
            detectionsFormat: DetectionOutputFormat = .classScoreXYXY,
            inputWidth: Int = 1024,
            inputHeight: Int = 1024,
            confidenceThreshold: Double = 0.35,
            labelsURL: URL? = nil
        ) {
            self.modelURL = modelURL
            self.inputName = inputName
            self.boxesOutputName = boxesOutputName
            self.scoresOutputName = scoresOutputName
            self.classesOutputName = classesOutputName
            self.detectionsOutputName = detectionsOutputName
            self.detectionsFormat = detectionsFormat
            self.inputWidth = inputWidth
            self.inputHeight = inputHeight
            self.confidenceThreshold = confidenceThreshold
            self.labelsURL = labelsURL
        }
    }

    enum DetectionOutputFormat: String, Equatable {
        case classScoreXYXY = "class-score-xyxy"
        case scoreClassXYXY = "score-class-xyxy"
        case xyxyScoreClass = "xyxy-score-class"
    }
}

public enum CoreMLLayoutDetectorError: Error, LocalizedError {
    case missingOutput
    case cannotCreatePixelBuffer
    case cannotCreateGraphicsContext
    case invalidLabels(String)

    public var errorDescription: String? {
        switch self {
        case .missingOutput:
            "The Core ML layout model did not return boxes, scores, and classes outputs."
        case .cannotCreatePixelBuffer:
            "Could not allocate a Core Video pixel buffer for layout detection."
        case .cannotCreateGraphicsContext:
            "Could not create a graphics context for layout detection preprocessing."
        case .invalidLabels(let path):
            "Could not read layout labels from \(path)."
        }
    }
}

private struct LayoutLabels {
    private let labelsByID: [Int: String]

    init(labelsByID: [Int: String]) {
        self.labelsByID = labelsByID
    }

    init(url: URL) throws {
        let data = try Data(contentsOf: url)
        if let text = String(data: data, encoding: .utf8), !url.pathExtension.localizedCaseInsensitiveContains("json") {
            let labels = text
                .components(separatedBy: CharacterSet.newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            self.labelsByID = Dictionary(uniqueKeysWithValues: labels.enumerated().map { ($0.offset, $0.element) })
            return
        }

        let object = try JSONSerialization.jsonObject(with: data)
        if let values = object as? [String] {
            self.labelsByID = Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.offset, $0.element) })
        } else if let values = object as? [String: String] {
            self.labelsByID = Dictionary(
                uniqueKeysWithValues: values.compactMap { key, value in
                    guard let id = Int(key) else { return nil }
                    return (id, value)
                }
            )
        } else {
            throw CoreMLLayoutDetectorError.invalidLabels(url.path)
        }
    }

    func label(for classID: Int) -> String {
        labelsByID[classID] ?? String(classID)
    }
}

private struct LayoutDetection {
    var classID: Int
    var score: Double
    var box: [CGFloat]
    var isNormalized: Bool
}

private struct RenderedLayoutInput {
    var pixelBuffer: CVPixelBuffer
    var drawRect: CGRect
    var inputSize: CGSize

    func pdfRect(fromInputImageRect rect: CGRect, pageBounds: CGRect) -> CGRect {
        let contentRect = rect.intersection(drawRect)
        guard !contentRect.isNull, contentRect.width > 0, contentRect.height > 0 else {
            return .null
        }

        let scale = drawRect.width / pageBounds.width
        let x0 = pageBounds.minX + (contentRect.minX - drawRect.minX) / scale
        let x1 = pageBounds.minX + (contentRect.maxX - drawRect.minX) / scale
        let y0Top = (contentRect.minY - drawRect.minY) / scale
        let y1Top = (contentRect.maxY - drawRect.minY) / scale
        let pdfY0 = pageBounds.maxY - y1Top
        let pdfY1 = pageBounds.maxY - y0Top
        return CGRect(x: x0, y: pdfY0, width: x1 - x0, height: pdfY1 - pdfY0).intersection(pageBounds)
    }
}

private enum LayoutImagePreprocessor {
    static func pixelBuffer(from page: PDFPage, width: Int, height: Int) throws -> RenderedLayoutInput {
        let pageBounds = page.bounds(for: .cropBox)
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32ARGB,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ] as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw CoreMLLayoutDetectorError.cannotCreatePixelBuffer
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixelBuffer),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
            )
        else {
            throw CoreMLLayoutDetectorError.cannotCreateGraphicsContext
        }

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let inputSize = CGSize(width: width, height: height)
        let renderScale = min(inputSize.width / pageBounds.width, inputSize.height / pageBounds.height)
        let drawSize = CGSize(width: pageBounds.width * renderScale, height: pageBounds.height * renderScale)
        let drawRect = CGRect(
            x: (inputSize.width - drawSize.width) / 2,
            y: (inputSize.height - drawSize.height) / 2,
            width: drawSize.width,
            height: drawSize.height
        )

        context.saveGState()
        context.translateBy(x: drawRect.minX, y: drawRect.minY + drawRect.height)
        context.scaleBy(x: renderScale, y: -renderScale)
        context.translateBy(x: -pageBounds.minX, y: -pageBounds.minY)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()

        return RenderedLayoutInput(pixelBuffer: pixelBuffer, drawRect: drawRect, inputSize: inputSize)
    }
}

private extension DetectedLayoutBlock.Kind {
    init?(layoutLabel: String, classID: Int) {
        let label = layoutLabel.lowercased()
        switch label {
        case "formula":
            return nil
        case "table":
            self = .table
        case "chart":
            self = .chart
        case "image", "header_image", "footer_image":
            self = .image
        case "doc_title", "paragraph_title":
            self = .title
        case "text", "abstract", "content", "reference", "footnote", "aside_text", "figure_title", "chart_title", "table_title", "algorithm":
            self = .paragraph
        case "number", "formula_number", "header", "footer", "seal":
            return nil
        default:
            if [0, 1, 2, 3, 4, 5].contains(classID) {
            self = classID == 0 ? .paragraph : .image
            } else {
            return nil
            }
        }
    }

    var needsPDFText: Bool {
        switch self {
        case .title, .paragraph:
            true
        case .image, .chart, .table:
            false
        }
    }
}

private extension MLMultiArray {
    var doubleValues: [Double] {
        (0..<count).map { self[$0].doubleValue }
    }

    var intValues: [Int] {
        (0..<count).map { self[$0].intValue }
    }

    func cgFloatRows(width: Int) -> [[CGFloat]] {
        guard width > 0 else { return [] }
        let values = (0..<count).map { CGFloat(truncating: self[$0]) }
        return stride(from: 0, to: values.count, by: width).compactMap { offset in
            guard offset + width <= values.count else { return nil }
            return Array(values[offset..<(offset + width)])
        }
    }

    func detectionRows(format: CoreMLLayoutDetector.DetectionOutputFormat) -> [LayoutDetection] {
        let rows = cgFloatRows(width: 6)
        let maxBoxValue = rows.flatMap { row in
            switch format {
            case .classScoreXYXY, .scoreClassXYXY:
                return Array(row[2...5])
            case .xyxyScoreClass:
                return Array(row[0...3])
            }
        }.max() ?? CGFloat(0)
        let normalizedBoxes = maxBoxValue <= 1.5

        return rows.compactMap { row in
            switch format {
            case .classScoreXYXY:
                LayoutDetection(
                    classID: Int(row[0]),
                    score: Double(row[1]),
                    box: Array(row[2...5]),
                    isNormalized: normalizedBoxes
                )
            case .scoreClassXYXY:
                LayoutDetection(
                    classID: Int(row[1]),
                    score: Double(row[0]),
                    box: Array(row[2...5]),
                    isNormalized: normalizedBoxes
                )
            case .xyxyScoreClass:
                LayoutDetection(
                    classID: Int(row[5]),
                    score: Double(row[4]),
                    box: Array(row[0...3]),
                    isNormalized: normalizedBoxes
                )
            }
        }
    }
}

private extension Array where Element == DetectedLayoutBlock {
    func sortedForReadingOrder(in pageBounds: CGRect) -> [DetectedLayoutBlock] {
        sorted { lhs, rhs in
            let lhsTop = pageBounds.maxY - lhs.bbox.maxY
            let rhsTop = pageBounds.maxY - rhs.bbox.maxY
            if abs(lhsTop - rhsTop) > 8 {
                return lhsTop < rhsTop
            }
            return lhs.bbox.minX < rhs.bbox.minX
        }
    }
}

private extension String {
    var cleanedLayoutText: String {
        replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
