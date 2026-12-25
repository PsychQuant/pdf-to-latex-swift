import CoreGraphics
import Foundation
import PDFKit

extension FormulaCorrespondence {
    /// Reads both documents' text layers and matches their equation numbers.
    /// With `reportDirectory`, writes one image per number awaiting
    /// confirmation to `formulas/` in it: the original's strip of the page on
    /// the left, the reproduction's on the right.
    static func compare(
        original: PDFDocument, reproduced: PDFDocument, reportDirectory: URL? = nil
    ) throws -> FormulaCorrespondence {
        let linesA = lines(of: original), linesB = lines(of: reproduced)
        var result = FormulaCorrespondence(original: linesA, originalPageCount: original.pageCount,
                                           reproduced: linesB, reproducedPageCount: reproduced.pageCount)
        guard let reportDirectory else { return result }

        // Images of an earlier run would look like part of this one.
        let folder = reportDirectory.appendingPathComponent("formulas")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix("formula-") && name.hasSuffix(".png") {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }

        let a = EquationNumbers.candidates(in: linesA), b = EquationNumbers.candidates(in: linesB)
        for index in result.entries.indices where result.entries[index].outcome == .awaitingConfirmation {
            let number = result.entries[index].number
            guard let left = Strip(number, among: a, in: original),
                  let right = Strip(number, among: b, in: reproduced) else { continue }
            let name = "formulas/formula-\(number.replacingOccurrences(of: "'", with: "-prime")).png"
            try CGImageHelper.writePNG(try sideBySide(left, right), to: reportDirectory.appendingPathComponent(name))
            result.entries[index].image = name
        }
        return result
    }

    static func lines(of document: PDFDocument) -> [EquationNumbers.Line] {
        (0..<document.pageCount).flatMap { index -> [EquationNumbers.Line] in
            guard let page = document.page(at: index) else { return [] }
            let box = page.bounds(for: .cropBox)
            return (page.selection(for: box)?.selectionsByLine() ?? []).map { line in
                EquationNumbers.Line(
                    page: index + 1, text: line.string ?? "",
                    bounds: EquationNumbers.displayed(line.bounds(for: page), in: box, rotation: page.rotation))
            }
        }
    }

    /// The part of a page that shows one formula.
    struct Strip {
        let page: PDFPage
        let area: CGRect

        init?(_ number: String, among candidates: [EquationNumbers.Candidate], in document: PDFDocument) {
            guard let candidate = candidates.first(where: { $0.number == number }),
                  let page = document.page(at: candidate.line.page - 1) else { return nil }
            let size = page.bounds(for: .cropBox).size
            let isSideways = PDFScanner.rotationSwapsWidthAndHeight(page.rotation)
            self.page = page
            area = EquationNumbers.strip(
                around: candidate, among: candidates,
                pageSize: isSideways ? CGSize(width: size.height, height: size.width) : size)
        }
    }

    /// Both strips at 144 dpi, aligned at the top, with a grey bar between.
    static func sideBySide(_ left: Strip, _ right: Strip) throws -> CGImage {
        let scale: CGFloat = 2, gap: CGFloat = 6
        let size = CGSize(width: left.area.width + gap + right.area.width,
                          height: max(left.area.height, right.area.height))
        guard let context = CGContext(
            data: nil,
            width: max(Int((size.width * scale).rounded(.up)), 1),
            height: max(Int((size.height * scale).rounded(.up)), 1),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw PDFToLaTeXError.bitmapCreationFailed(left.page.pageRef?.pageNumber ?? 0)
        }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1))
        context.fill(CGRect(x: left.area.width, y: 0, width: gap, height: size.height))
        for (strip, x) in [(left, 0), (right, left.area.width + gap)] {
            context.saveGState()
            context.translateBy(x: x, y: size.height - strip.area.height)
            context.clip(to: CGRect(origin: .zero, size: strip.area.size))
            context.translateBy(x: 0, y: -strip.area.minY)
            strip.page.draw(with: .cropBox, to: context)
            context.restoreGState()
        }
        guard let image = context.makeImage() else {
            throw PDFToLaTeXError.imageCreationFailed(left.page.pageRef?.pageNumber ?? 0)
        }
        return image
    }
}
