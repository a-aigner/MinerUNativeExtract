import Foundation

public struct ExtractionManifest: Codable, Equatable {
    public var version: Int
    public var source: Source
    public var blocks: [Block]

    public init(version: Int = 1, source: Source, blocks: [Block]) {
        self.version = version
        self.source = source
        self.blocks = blocks
    }
}

public extension ExtractionManifest {
    struct Source: Codable, Equatable {
        public var filename: String
        public var pageCount: Int
        public var layoutSource: String?

        public init(
            filename: String,
            pageCount: Int,
            layoutSource: String? = nil
        ) {
            self.filename = filename
            self.pageCount = pageCount
            self.layoutSource = layoutSource
        }
    }

    struct Block: Codable, Equatable {
        public var id: String
        public var type: BlockType
        public var page: Int
        public var bbox: [Double]
        public var markdown: String?
        public var asset: String?
        public var caption: String?

        public init(
            id: String,
            type: BlockType,
            page: Int,
            bbox: [Double],
            markdown: String? = nil,
            asset: String? = nil,
            caption: String? = nil
        ) {
            self.id = id
            self.type = type
            self.page = page
            self.bbox = bbox
            self.markdown = markdown
            self.asset = asset
            self.caption = caption
        }
    }

    enum BlockType: String, Codable, Equatable {
        case page
        case title
        case paragraph
        case image
        case chart
        case table
    }
}
