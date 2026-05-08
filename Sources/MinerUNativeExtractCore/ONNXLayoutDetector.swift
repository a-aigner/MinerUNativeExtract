import AppKit
import Foundation
import OnnxRuntimeBindings
import PDFKit

public struct ONNXLayoutDetector: LayoutDetecting {
    private let env: ORTEnv
    private let session: ORTSession
    private let configuration: Configuration
    private let labels: ONNXLayoutLabels

    public init(configuration: Configuration) throws {
        self.configuration = configuration
        self.labels = try ONNXLayoutLabels(url: configuration.labelsURL)

        let env = try ORTEnv(loggingLevel: .warning)
        let sessionOptions = try ORTSessionOptions()
        try sessionOptions.setIntraOpNumThreads(Int32(configuration.threadCount))
        try sessionOptions.setGraphOptimizationLevel(.all)
        if configuration.useCoreMLExecutionProvider {
            let options = ORTCoreMLExecutionProviderOptions()
            options.enableOnSubgraphs = true
            options.onlyAllowStaticInputShapes = true
            options.createMLProgram = true
            try sessionOptions.appendCoreMLExecutionProvider(with: options)
        }
        self.env = env
        self.session = try ORTSession(env: env, modelPath: configuration.modelURL.path, sessionOptions: sessionOptions)
    }

    public func detectBlocks(on page: PDFPage, pageIndex: Int) throws -> [DetectedLayoutBlock] {
        let pageBounds = page.bounds(for: .cropBox)
        let input = try ONNXLayoutPreprocessor.makeInput(
            page: page,
            width: configuration.inputWidth,
            height: configuration.inputHeight,
            renderDPI: configuration.renderDPI
        )

        let imageValue = try input.imageData.withORTFloatTensor(shape: [
            1,
            3,
            NSNumber(value: configuration.inputHeight),
            NSNumber(value: configuration.inputWidth)
        ])
        let scaleValue = try input.scaleFactorData.withORTFloatTensor(shape: [1, 2])

        let outputs = try session.run(
            withInputs: [
                configuration.imageInputName: imageValue,
                configuration.scaleFactorInputName: scaleValue
            ],
            outputNames: [configuration.detectionsOutputName],
            runOptions: nil
        )

        guard let detectionsValue = outputs[configuration.detectionsOutputName] else {
            throw ONNXLayoutDetectorError.missingOutput(configuration.detectionsOutputName)
        }
        let detections = try detectionsValue.floatTensorRows(width: 6)

        var candidates: [ONNXLayoutCandidate] = []
        for row in detections {
            let classID = Int(row[0])
            let score = Double(row[1])
            guard score >= configuration.confidenceThreshold else {
                continue
            }
            let label = labels.label(for: classID)
            guard let kind = DetectedLayoutBlock.Kind(onnxLayoutLabel: label, classID: classID) else {
                continue
            }

            let imageBox = CGRect(
                x: CGFloat(row[2]),
                y: CGFloat(row[3]),
                width: CGFloat(row[4] - row[2]),
                height: CGFloat(row[5] - row[3])
            )
            let pdfBox = input.pdfRect(fromRenderedImageRect: imageBox, pageBounds: pageBounds)
            guard !pdfBox.isNull, pdfBox.width > 0, pdfBox.height > 0 else {
                continue
            }

            let text = kind.onnxNeedsPDFText ? page.selection(for: pdfBox)?.string?.onnxCleanedLayoutText : nil
            candidates.append(
                ONNXLayoutCandidate(
                    block: DetectedLayoutBlock(
                    kind: kind,
                    bbox: pdfBox,
                    text: text
                    ),
                    score: score
                )
            )
        }

        return candidates
            .nonMaxSuppressed(iouThreshold: configuration.iouThreshold)
            .map(\.block)
            .onnxSortedForReadingOrder(in: pageBounds)
    }
}

private struct ONNXLayoutLabels {
    private let labelsByID: [Int: String]

    init(url: URL) throws {
        let data = try Data(contentsOf: url)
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

public extension ONNXLayoutDetector {
    struct Configuration: Equatable {
        public var modelURL: URL
        public var labelsURL: URL
        public var imageInputName: String
        public var scaleFactorInputName: String
        public var detectionsOutputName: String
        public var inputWidth: Int
        public var inputHeight: Int
        public var confidenceThreshold: Double
        public var iouThreshold: Double
        public var threadCount: Int
        public var useCoreMLExecutionProvider: Bool
        public var renderDPI: Double

        public init(
            modelURL: URL,
            labelsURL: URL,
            imageInputName: String = "image",
            scaleFactorInputName: String = "scale_factor",
            detectionsOutputName: String = "fetch_name_0",
            inputWidth: Int = 640,
            inputHeight: Int = 640,
            confidenceThreshold: Double = 0.3,
            iouThreshold: Double = 0.65,
            threadCount: Int = 2,
            useCoreMLExecutionProvider: Bool = false,
            renderDPI: Double = 200
        ) {
            self.modelURL = modelURL
            self.labelsURL = labelsURL
            self.imageInputName = imageInputName
            self.scaleFactorInputName = scaleFactorInputName
            self.detectionsOutputName = detectionsOutputName
            self.inputWidth = inputWidth
            self.inputHeight = inputHeight
            self.confidenceThreshold = confidenceThreshold
            self.iouThreshold = iouThreshold
            self.threadCount = threadCount
            self.useCoreMLExecutionProvider = useCoreMLExecutionProvider
            self.renderDPI = renderDPI
        }
    }
}

private struct ONNXLayoutCandidate {
    var block: DetectedLayoutBlock
    var score: Double
}

public enum ONNXLayoutDetectorError: Error, LocalizedError {
    case cannotCreateGraphicsContext
    case cannotRenderPage
    case missingOutput(String)
    case invalidOutput(String)

    public var errorDescription: String? {
        switch self {
        case .cannotCreateGraphicsContext:
            "Could not create a graphics context for ONNX layout preprocessing."
        case .cannotRenderPage:
            "Could not render a PDF page for ONNX layout preprocessing."
        case .missingOutput(let name):
            "The ONNX layout model did not return output '\(name)'."
        case .invalidOutput(let name):
            "The ONNX layout model output '\(name)' is not a float tensor with six values per row."
        }
    }
}

private struct ONNXLayoutInput {
    var imageData: NSMutableData
    var scaleFactorData: NSMutableData
    var renderedSize: CGSize

    func pdfRect(fromRenderedImageRect rect: CGRect, pageBounds: CGRect) -> CGRect {
        let scaleX = renderedSize.width / pageBounds.width
        let scaleY = renderedSize.height / pageBounds.height
        let x0 = pageBounds.minX + rect.minX / scaleX
        let x1 = pageBounds.minX + rect.maxX / scaleX
        let pdfY0 = pageBounds.maxY - rect.maxY / scaleY
        let pdfY1 = pageBounds.maxY - rect.minY / scaleY
        return CGRect(x: x0, y: pdfY0, width: x1 - x0, height: pdfY1 - pdfY0).intersection(pageBounds)
    }
}

private enum ONNXLayoutPreprocessor {
    static func makeInput(page: PDFPage, width: Int, height: Int, renderDPI: Double) throws -> ONNXLayoutInput {
        let pageBounds = page.bounds(for: .cropBox)
        let renderScale = CGFloat(renderDPI) / 72.0
        let renderedWidth = max(1, Int((pageBounds.width * renderScale).rounded(.up)))
        let renderedHeight = max(1, Int((pageBounds.height * renderScale).rounded(.up)))

        guard
            let context = CGContext(
                data: nil,
                width: renderedWidth,
                height: renderedHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            throw ONNXLayoutDetectorError.cannotCreateGraphicsContext
        }

        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: renderedWidth, height: renderedHeight))
        context.saveGState()
        context.scaleBy(x: renderScale, y: renderScale)
        context.translateBy(x: -pageBounds.minX, y: -pageBounds.minY)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()

        guard let rendered = context.makeImage() else {
            throw ONNXLayoutDetectorError.cannotRenderPage
        }

        let imageData = NSMutableData(length: width * height * 3 * MemoryLayout<Float>.size)!
        imageData.mutableBytes.bindMemory(to: Float.self, capacity: width * height * 3).initialize(repeating: 0, count: width * height * 3)

        guard
            let bitmapData = calloc(width * height * 4, MemoryLayout<UInt8>.size),
            let bitmapContext = CGContext(
                data: bitmapData,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            throw ONNXLayoutDetectorError.cannotCreateGraphicsContext
        }
        defer { free(bitmapData) }

        bitmapContext.draw(rendered, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = bitmapData.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let floats = imageData.mutableBytes.bindMemory(to: Float.self, capacity: width * height * 3)
        let channelSize = width * height
        let mean: [Float] = [0.485, 0.456, 0.406]
        let std: [Float] = [0.229, 0.224, 0.225]

        for y in 0..<height {
            for x in 0..<width {
                let pixelIndex = (y * width + x) * 4
                let outputIndex = y * width + x
                let red = Float(pixels[pixelIndex]) / 255.0
                let green = Float(pixels[pixelIndex + 1]) / 255.0
                let blue = Float(pixels[pixelIndex + 2]) / 255.0
                floats[outputIndex] = (red - mean[0]) / std[0]
                floats[channelSize + outputIndex] = (green - mean[1]) / std[1]
                floats[channelSize * 2 + outputIndex] = (blue - mean[2]) / std[2]
            }
        }

        let scaleFactorData = NSMutableData(length: 2 * MemoryLayout<Float>.size)!
        let scale = scaleFactorData.mutableBytes.bindMemory(to: Float.self, capacity: 2)
        scale[0] = Float(height) / Float(renderedHeight)
        scale[1] = Float(width) / Float(renderedWidth)

        return ONNXLayoutInput(
            imageData: imageData,
            scaleFactorData: scaleFactorData,
            renderedSize: CGSize(width: renderedWidth, height: renderedHeight)
        )
    }
}

private extension NSMutableData {
    func withORTFloatTensor(shape: [NSNumber]) throws -> ORTValue {
        try ORTValue(tensorData: self, elementType: .float, shape: shape)
    }
}

private extension ORTValue {
    func floatTensorRows(width: Int) throws -> [[Float]] {
        let data = try tensorData()
        guard data.length % MemoryLayout<Float>.size == 0 else {
            throw ONNXLayoutDetectorError.invalidOutput("tensor")
        }
        let count = data.length / MemoryLayout<Float>.size
        guard width > 0, count % width == 0 else {
            throw ONNXLayoutDetectorError.invalidOutput("tensor")
        }
        let values = data.bytes.bindMemory(to: Float.self, capacity: count)
        return stride(from: 0, to: count, by: width).map { offset in
            (0..<width).map { values[offset + $0] }
        }
    }
}

private extension DetectedLayoutBlock.Kind {
    init?(onnxLayoutLabel: String, classID: Int) {
        let label = onnxLayoutLabel.lowercased()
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

    var onnxNeedsPDFText: Bool {
        switch self {
        case .title, .paragraph:
            true
        case .image, .chart, .table:
            false
        }
    }
}

private extension Array where Element == DetectedLayoutBlock {
    func onnxSortedForReadingOrder(in pageBounds: CGRect) -> [DetectedLayoutBlock] {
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

private extension Array where Element == ONNXLayoutCandidate {
    func nonMaxSuppressed(iouThreshold: Double) -> [ONNXLayoutCandidate] {
        var kept: [ONNXLayoutCandidate] = []
        for candidate in sorted(by: { $0.score > $1.score }) {
            let overlapsKept = kept.contains { keptCandidate in
                guard candidate.block.kind.shouldSuppress(with: keptCandidate.block.kind) else {
                    return false
                }
                return candidate.block.bbox.iou(with: keptCandidate.block.bbox) >= CGFloat(iouThreshold)
            }
            if !overlapsKept {
                kept.append(candidate)
            }
        }
        return kept
    }
}

private extension DetectedLayoutBlock.Kind {
    func shouldSuppress(with other: DetectedLayoutBlock.Kind) -> Bool {
        if self == other {
            return true
        }
        if isVisualAsset && other.isVisualAsset {
            return true
        }
        return isTextual && other.isTextual
    }

    var isTextual: Bool {
        switch self {
        case .title, .paragraph:
            true
        case .image, .chart, .table:
            false
        }
    }

    var isVisualAsset: Bool {
        switch self {
        case .image, .chart, .table:
            true
        case .title, .paragraph:
            false
        }
    }
}

private extension CGRect {
    func iou(with other: CGRect) -> CGFloat {
        let intersection = intersection(other)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return 0
        }
        let intersectionArea = intersection.width * intersection.height
        let unionArea = width * height + other.width * other.height - intersectionArea
        guard unionArea > 0 else {
            return 0
        }
        return intersectionArea / unionArea
    }
}

private extension String {
    var onnxCleanedLayoutText: String {
        replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
