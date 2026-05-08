import Foundation
import PDFKit
import Testing

@testable import MinerUNativeExtractCore

@Test func manifestEncodesStableBlockShape() throws {
    let manifest = ExtractionManifest(
        source: .init(filename: "paper.pdf", pageCount: 1),
        blocks: [
            .init(
                id: "b001",
                type: .table,
                page: 1,
                bbox: [10, 20, 100, 50],
                markdown: "![table](assets/page-001-table-001.jpg)",
                asset: "assets/page-001-table-001.jpg"
            )
        ]
    )

    let data = try JSONEncoder().encode(manifest)
    let decoded = try JSONDecoder().decode(ExtractionManifest.self, from: data)

    #expect(decoded == manifest)
}

@Test func minerUMiddleJSONDetectorMapsBlocksAndCoordinates() throws {
    let middleJSON = """
    {
      "pdf_info": [
        {
          "page_size": [200, 300],
          "para_blocks": [
            {
              "type": "text",
              "bbox": [10, 20, 110, 70],
              "lines": [
                {
                  "spans": [
                    { "type": "text", "content": "Hello" },
                    { "type": "text", "content": " world" }
                  ]
                }
              ]
            },
            {
              "type": "interline_equation",
              "bbox": [30, 100, 130, 140],
              "lines": [
                {
                  "spans": [
                    { "type": "interline_equation", "content": "E=mc^2" }
                  ]
                }
              ]
            }
          ]
        }
      ]
    }
    """

    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("mineru-middle-\(UUID().uuidString).json")
    try middleJSON.write(to: tempURL, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let page = PDFPage()
    let detector = try MinerUMiddleJSONLayoutDetector(middleJSONURL: tempURL)

    let blocks = try detector.detectBlocks(on: page, pageIndex: 0)

    #expect(blocks.count == 1)
    #expect(blocks[0].kind == .paragraph)
    #expect(blocks[0].text == "Hello world")
    #expect(blocks[0].manifestBBox == [10, 20, 110, 70])
    #expect(blocks[0].bbox.origin.x == 10)
    #expect(blocks[0].bbox.origin.y == 230)
    #expect(blocks[0].bbox.width == 100)
    #expect(blocks[0].bbox.height == 50)
}
