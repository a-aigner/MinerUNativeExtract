import Foundation
import MinerUNativeExtractCore

struct CLI {
    var inputPDF: URL?
    var outputDirectory: URL?
    var dpi: CGFloat = 200
    var jpegQuality: CGFloat = 0.88
    var minerUMiddleJSON: URL?
    var layoutCoreMLModel: URL?
    var layoutONNXModel: URL?
    var layoutInputName = "image"
    var layoutScaleFactorInputName = "scale_factor"
    var layoutBoxesOutputName = "boxes"
    var layoutScoresOutputName = "scores"
    var layoutClassesOutputName = "classes"
    var layoutDetectionsOutputName: String?
    var layoutDetectionsFormat = CoreMLLayoutDetector.DetectionOutputFormat.classScoreXYXY
    var layoutInputWidth = 640
    var layoutInputHeight = 640
    var layoutConfidenceThreshold = 0.3
    var layoutLabels: URL?
    var requireLayoutSource = false
    var layoutDebug = false
    var onnxCoreML = false

    init(arguments: [String]) throws {
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-p", "--path":
                inputPDF = URL(fileURLWithPath: try Self.value(after: argument, in: arguments, index: &index))
            case "-o", "--output":
                outputDirectory = URL(fileURLWithPath: try Self.value(after: argument, in: arguments, index: &index), isDirectory: true)
            case "--dpi":
                let value = try Self.value(after: argument, in: arguments, index: &index)
                guard let dpi = Double(value), dpi > 0 else {
                    throw CLIError.invalidValue(argument, value)
                }
                self.dpi = CGFloat(dpi)
            case "--jpeg-quality":
                let value = try Self.value(after: argument, in: arguments, index: &index)
                guard let quality = Double(value), quality >= 0, quality <= 1 else {
                    throw CLIError.invalidValue(argument, value)
                }
                self.jpegQuality = CGFloat(quality)
            case "--mineru-middle-json":
                minerUMiddleJSON = URL(fileURLWithPath: try Self.value(after: argument, in: arguments, index: &index))
            case "--layout-coreml-model":
                layoutCoreMLModel = URL(fileURLWithPath: try Self.value(after: argument, in: arguments, index: &index))
            case "--layout-onnx-model":
                layoutONNXModel = URL(fileURLWithPath: try Self.value(after: argument, in: arguments, index: &index))
            case "--layout-input-name":
                layoutInputName = try Self.value(after: argument, in: arguments, index: &index)
            case "--layout-scale-factor-input-name":
                layoutScaleFactorInputName = try Self.value(after: argument, in: arguments, index: &index)
            case "--layout-boxes-output-name":
                layoutBoxesOutputName = try Self.value(after: argument, in: arguments, index: &index)
            case "--layout-scores-output-name":
                layoutScoresOutputName = try Self.value(after: argument, in: arguments, index: &index)
            case "--layout-classes-output-name":
                layoutClassesOutputName = try Self.value(after: argument, in: arguments, index: &index)
            case "--layout-detections-output-name":
                layoutDetectionsOutputName = try Self.value(after: argument, in: arguments, index: &index)
            case "--layout-detections-format":
                let value = try Self.value(after: argument, in: arguments, index: &index)
                guard let format = CoreMLLayoutDetector.DetectionOutputFormat(rawValue: value) else {
                    throw CLIError.invalidValue(argument, value)
                }
                layoutDetectionsFormat = format
            case "--layout-input-size":
                let value = try Self.value(after: argument, in: arguments, index: &index)
                let size = try Self.parseSize(value, flag: argument)
                layoutInputWidth = size.width
                layoutInputHeight = size.height
            case "--layout-confidence":
                let value = try Self.value(after: argument, in: arguments, index: &index)
                guard let threshold = Double(value), threshold >= 0, threshold <= 1 else {
                    throw CLIError.invalidValue(argument, value)
                }
                layoutConfidenceThreshold = threshold
            case "--layout-labels":
                layoutLabels = URL(fileURLWithPath: try Self.value(after: argument, in: arguments, index: &index))
            case "--require-layout-json", "--require-layout-source":
                requireLayoutSource = true
            case "--layout-debug":
                layoutDebug = true
            case "--onnx-coreml":
                onnxCoreML = true
            case "-h", "--help":
                throw CLIError.helpRequested
            default:
                throw CLIError.unknownArgument(argument)
            }
            index += 1
        }
    }

    private static func value(after flag: String, in arguments: [String], index: inout Int) throws -> String {
        let valueIndex = index + 1
        guard valueIndex < arguments.count else {
            throw CLIError.missingValue(flag)
        }
        index = valueIndex
        return arguments[valueIndex]
    }

    private static func parseSize(_ value: String, flag: String) throws -> (width: Int, height: Int) {
        let parts = value.split(separator: "x")
        guard
            parts.count == 2,
            let width = Int(parts[0]),
            let height = Int(parts[1]),
            width > 0,
            height > 0
        else {
            throw CLIError.invalidValue(flag, value)
        }
        return (width, height)
    }
}

enum CLIError: Error, LocalizedError {
    case helpRequested
    case missingValue(String)
    case missingRequired(String)
    case invalidValue(String, String)
    case invalidCombination(String)
    case unknownArgument(String)

    var errorDescription: String? {
        switch self {
        case .helpRequested:
            Self.help
        case .missingValue(let flag):
            "Missing value for \(flag).\n\n\(Self.help)"
        case .missingRequired(let flag):
            "Missing required argument \(flag).\n\n\(Self.help)"
        case .invalidValue(let flag, let value):
            "Invalid value for \(flag): \(value)\n\n\(Self.help)"
        case .invalidCombination(let message):
            "\(message)\n\n\(Self.help)"
        case .unknownArgument(let argument):
            "Unknown argument: \(argument)\n\n\(Self.help)"
        }
    }

    static let help = """
    Usage:
      mineru-native-extract --path input.pdf --output extraction-dir [--dpi 200] [--jpeg-quality 0.88]

    Layout model:
      --layout-onnx-model PP-DocLayout-M.onnx
      --layout-labels labels.json
      --layout-input-size 640x640
      --layout-confidence 0.3

    Optional layout sources:
      --mineru-middle-json file.json
      --layout-coreml-model LayoutDetector.mlmodelc
      --layout-input-name image
      --layout-scale-factor-input-name scale_factor
      --layout-boxes-output-name boxes
      --layout-scores-output-name scores
      --layout-classes-output-name classes
      --layout-detections-output-name fetch_name_0
      --layout-detections-format class-score-xyxy

    Guards and debug:
      --require-layout-source
      --layout-debug
      --onnx-coreml

    Output:
      document.md
      manifest.json
      assets/*.jpg
      debug/page-001-layout.jpg, when --layout-debug is enabled
    """
}

do {
    let cli = try CLI(arguments: CommandLine.arguments)
    guard let inputPDF = cli.inputPDF else {
        throw CLIError.missingRequired("--path")
    }
    guard let outputDirectory = cli.outputDirectory else {
        throw CLIError.missingRequired("--output")
    }
    if cli.requireLayoutSource, cli.minerUMiddleJSON == nil, cli.layoutCoreMLModel == nil, cli.layoutONNXModel == nil {
        throw CLIError.invalidCombination("--require-layout-source needs --mineru-middle-json, --layout-coreml-model, or --layout-onnx-model.")
    }
    let layoutSourceCount = [cli.minerUMiddleJSON, cli.layoutCoreMLModel, cli.layoutONNXModel].compactMap(\.self).count
    if layoutSourceCount > 1 {
        throw CLIError.invalidCombination("Use only one layout source: --mineru-middle-json, --layout-coreml-model, or --layout-onnx-model.")
    }

    let layoutDetector: LayoutDetecting
    let layoutSource: String
    if let minerUMiddleJSON = cli.minerUMiddleJSON {
        layoutDetector = try MinerUMiddleJSONLayoutDetector(middleJSONURL: minerUMiddleJSON)
        layoutSource = "mineru-middle-json"
    } else if let layoutONNXModel = cli.layoutONNXModel {
        guard let layoutLabels = cli.layoutLabels else {
            throw CLIError.invalidCombination("--layout-onnx-model needs --layout-labels.")
        }
        layoutDetector = try ONNXLayoutDetector(
            configuration: .init(
                modelURL: layoutONNXModel,
                labelsURL: layoutLabels,
                imageInputName: cli.layoutInputName,
                scaleFactorInputName: cli.layoutScaleFactorInputName,
                detectionsOutputName: cli.layoutDetectionsOutputName ?? "fetch_name_0",
                inputWidth: cli.layoutInputWidth,
                inputHeight: cli.layoutInputHeight,
                confidenceThreshold: cli.layoutConfidenceThreshold,
                useCoreMLExecutionProvider: cli.onnxCoreML
            )
        )
        layoutSource = cli.onnxCoreML ? "onnx-coreml" : "onnx"
    } else if let layoutCoreMLModel = cli.layoutCoreMLModel {
        layoutDetector = try CoreMLLayoutDetector(
            configuration: .init(
                modelURL: layoutCoreMLModel,
                inputName: cli.layoutInputName,
                boxesOutputName: cli.layoutBoxesOutputName,
                scoresOutputName: cli.layoutScoresOutputName,
                classesOutputName: cli.layoutClassesOutputName,
                detectionsOutputName: cli.layoutDetectionsOutputName,
                detectionsFormat: cli.layoutDetectionsFormat,
                inputWidth: cli.layoutInputWidth,
                inputHeight: cli.layoutInputHeight,
                confidenceThreshold: cli.layoutConfidenceThreshold,
                labelsURL: cli.layoutLabels
            )
        )
        layoutSource = "coreml"
    } else {
        layoutDetector = PDFKitFallbackLayoutDetector()
        layoutSource = "pdfkit-fallback"
    }

    let extractor = NativePDFExtractor(layoutDetector: layoutDetector)
    let result = try extractor.extract(
        options: ExtractionOptions(
            inputPDF: inputPDF,
            outputDirectory: outputDirectory,
            renderDPI: cli.dpi,
            jpegQuality: cli.jpegQuality,
            layoutSource: layoutSource,
            writeLayoutDebugImages: cli.layoutDebug
        )
    )

    print(result.manifestURL.path)
} catch CLIError.helpRequested {
    print(CLIError.help)
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
