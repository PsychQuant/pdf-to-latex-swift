import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDFToLaTeXCore

/// PsychQuant/macdoc#246 on real PDFs: text layer, strips and images.
struct FormulaCorrespondenceTests {
    static let pageSize = CGSize(width: 612, height: 792)

    /// One page per element; each line is a formula on the left and its number
    /// at the right margin, with a filled bar under the formula.
    private static func makePDF(_ pages: [[(formula: String, number: String, y: CGFloat)]],
                                font name: String = "Helvetica") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("formulas-\(UUID().uuidString).pdf")
        let consumer = try #require(CGDataConsumer(url: url as CFURL))
        let context = try #require(CGContext(consumer: consumer, mediaBox: nil, nil))
        let font = CTFontCreateWithName(name as CFString, 12, nil)
        for lines in pages {
            var box = CGRect(origin: .zero, size: pageSize)
            context.beginPage(mediaBox: &box)
            for line in lines {
                for (text, x) in [(line.formula, CGFloat(150)), (line.number, 500)] {
                    context.textPosition = CGPoint(x: x, y: line.y)
                    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                        string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
                }
            }
            context.endPage()
        }
        context.closePDF()
        return url
    }

    private static func open(_ pages: [[(formula: String, number: String, y: CGFloat)]],
                             font: String = "Helvetica") throws -> PDFDocument {
        try #require(PDFDocument(url: makePDF(pages, font: font)))
    }

    @Test("a formula missing from the reproduction is listed with its page")
    func missing() throws {
        let result = try FormulaCorrespondence.compare(
            original: Self.open([[("x = y", "(1)", 600), ("u = v", "(2)", 400)]]),
            reproduced: Self.open([[("x = y", "(1)", 600)]]))
        #expect(result.entries.map(\.outcome) == [.awaitingConfirmation, .missing])
        #expect(result.entries.last?.originalPages == [1])
    }

    @Test("the same formula in another font awaits a person, it is not an error")
    func otherFont() throws {
        let page: [(formula: String, number: String, y: CGFloat)] = [("x = y", "(1)", 600)]
        let result = try FormulaCorrespondence.compare(
            original: Self.open([page]), reproduced: Self.open([[], page], font: "Times-Roman"))
        #expect(result.entries.map(\.outcome) == [.awaitingConfirmation])
        #expect(result.entries.first?.reproducedPages == [2])
        #expect(result.reproducedPagesWithoutText == [1])
    }

    @Test("a PDF without a text layer is undecided")
    func noTextLayer() throws {
        let result = try FormulaCorrespondence.compare(
            original: Self.open([[]]), reproduced: Self.open([[("x = y", "(1)", 600)]]))
        #expect(!result.isDecidable)
    }

    @Test("every rotation finds the line where the page shows it", arguments: [0, 90, 180, 270])
    func rotatedPage(rotation: Int) throws {
        let document = try Self.open([[("x = y", "(1)", 600)]])
        let page = try #require(document.page(at: 0))
        page.rotation = rotation
        let line = try #require(EquationNumbers.candidates(in: FormulaCorrespondence.lines(of: document)).first).line
        // Where the page draws its ink must be where the line is said to be.
        let isSideways = rotation % 180 == 90
        let width = Int(isSideways ? Self.pageSize.height : Self.pageSize.width)
        let height = Int(isSideways ? Self.pageSize.width : Self.pageSize.height)
        let ink = try Self.ink(width: width, height: height) { page.draw(with: .cropBox, to: $0) }
        #expect(ink.intersects(line.bounds), "ink \(ink), line \(line.bounds)")
    }

    @Test("the image shows both strips beside each other and the report names it")
    func image() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("formulas-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try Self.open([[("x = y", "(1)", 600), ("u = v", "(2')", 400)]])
        let reproduced = try Self.open([[("x = y", "(1)", 700)], [("u = v", "(2')", 100)]])
        let result = try FormulaCorrespondence.compare(original: original, reproduced: reproduced, reportDirectory: directory)
        #expect(result.entries.map(\.image) == ["formulas/formula-1.png", "formulas/formula-2-prime.png"])

        for entry in result.entries {
            let image = try CGImageHelper.load(from: directory.appendingPathComponent(try #require(entry.image)))
            #expect(image.width == Int((Self.pageSize.width * 2 + 6) * 2))
            let half = CGRect(x: 0, y: 0, width: Self.pageSize.width * 2, height: CGFloat(image.height))
            for side in [half, half.offsetBy(dx: Self.pageSize.width * 2 + 12, dy: 0)] {
                let part = try #require(image.cropping(to: side))
                let ink = try Self.ink(width: part.width, height: part.height) {
                    $0.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
                }
                // The formula starts at 150 pt and its number at 500 pt.
                #expect(abs(ink.minX - 300) < 12, "\(entry.number): \(ink)")
                #expect(ink.maxX > 1000, "\(entry.number): \(ink)")
            }
        }
    }

    @Test("compare reports formulas only when asked")
    func comparator() throws {
        let url = try Self.makePDF([[("x = y", "(1)", 600)]])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("formulas-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let report = directory.appendingPathComponent("comparison_report.json")

        #expect(try PDFComparator().compare(originalURL: url, reproducedURL: url, outputDir: directory).formulas == nil)
        #expect(try !String(contentsOf: report, encoding: .utf8).contains("formulas"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["comparison_report.json"])

        let found = try PDFComparator().compare(originalURL: url, reproducedURL: url, outputDir: directory, checksFormulas: true)
        #expect(found.formulas?.entries.map(\.image) == ["formulas/formula-1.png"])
        let saved = try JSONDecoder().decode(PDFComparisonReport.self, from: Data(contentsOf: report))
        #expect(saved.formulas == found.formulas)
    }

    /// The bounding box of the pixels that are not white, origin at the bottom left.
    private static func ink(width: Int, height: Int, draw: (CGContext) -> Void) throws -> CGRect {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var box = CGRect.null
        for row in 0..<height {
            for column in 0..<width where pixels[row * width + column] < 128 {
                box = box.union(CGRect(x: column, y: height - 1 - row, width: 1, height: 1))
            }
        }
        return box
    }
}
