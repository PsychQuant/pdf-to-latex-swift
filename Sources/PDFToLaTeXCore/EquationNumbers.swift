import Foundation

/// Equation numbers printed at the end of a text line, such as `(3)`, `(2.14)`,
/// `(A.1)` or `(5a)`: the unit formulas are matched by (PsychQuant/macdoc#246).
/// A formula's own glyphs often extract as nonsense, its number does not.
enum EquationNumbers {
    /// One text line, in displayed page coordinates (origin at the bottom left).
    struct Line: Equatable {
        /// 1-based.
        let page: Int
        let text: String
        let bounds: CGRect
    }

    /// A line that ends with an equation number.
    struct Candidate: Equatable {
        /// Without the parentheses.
        let number: String
        let line: Line
    }

    static func candidates(in lines: [Line]) -> [Candidate] {
        lines.compactMap { line in number(endingLine: line.text).map { Candidate(number: $0, line: line) } }
    }

    private static let pattern = #"^(?:[A-Z]\.?)?[0-9]+(?:[.\-][0-9]+)*[a-z]?'*$"#

    /// The number in parentheses that is the last word of `text`. A plain
    /// number of four digits or more is a year or a quantity, not a number.
    static func number(endingLine text: String) -> String? {
        guard var word = text.split(whereSeparator: \.isWhitespace).last.map(String.init) else { return nil }
        for (variant, plain) in ["（": "(", "）": ")", "–": "-", "−": "-", "′": "'", "’": "'"] {
            word = word.replacingOccurrences(of: variant, with: plain)
        }
        guard word.hasPrefix("("), word.hasSuffix(")") else { return nil }
        let number = String(word.dropFirst().dropLast())
        guard number.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return number.count >= 4 && number.allSatisfy(\.isNumber) ? nil : number
    }

    /// The part of the page that shows the formula: the full width, from the
    /// nearest other numbered line above to the nearest below. The formula's
    /// own outline is not known, and stopping at the next text line would cut
    /// a fraction or a matrix. Lines beside this one (another column) do not
    /// bound it.
    static func strip(around candidate: Candidate, among all: [Candidate], pageSize: CGSize) -> CGRect {
        let own = candidate.line.bounds
        var bottom: CGFloat = 0, top = pageSize.height
        for other in all where other.line.page == candidate.line.page && other != candidate {
            let bounds = other.line.bounds
            guard bounds.minX < own.maxX, own.minX < bounds.maxX else { continue }
            if bounds.midY > own.midY { top = min(top, max(bounds.minY, own.maxY)) }
            if bounds.midY < own.midY { bottom = max(bottom, min(bounds.maxY, own.minY)) }
        }
        return CGRect(x: 0, y: bottom, width: pageSize.width, height: top - bottom)
    }

    /// A rectangle in page space as it appears after the page's /Rotate, with
    /// the displayed box's lower left corner at the origin.
    static func displayed(_ rect: CGRect, in box: CGRect, rotation: Int) -> CGRect {
        let x = rect.minX - box.minX, y = rect.minY - box.minY
        let right = box.width - x - rect.width, above = box.height - y - rect.height
        switch (rotation % 360 + 360) % 360 {
        case 90: return CGRect(x: y, y: right, width: rect.height, height: rect.width)
        case 180: return CGRect(x: right, y: above, width: rect.width, height: rect.height)
        case 270: return CGRect(x: above, y: x, width: rect.height, height: rect.width)
        default: return CGRect(x: x, y: y, width: rect.width, height: rect.height)
        }
    }
}

/// Which numbered formulas of a PDF are in its re-typeset version, and where.
///
/// It never says that a formula is equal or passed: a number found once in each
/// PDF awaits a person's look, and one found several times is undecided.
/// Formulas without a number are not covered.
public struct FormulaCorrespondence: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        /// Only in the original.
        case missing
        /// Only in the reproduction.
        case extra
        /// Once in each.
        case awaitingConfirmation
        /// More than once in either, for example when a sentence ends with
        /// the number too.
        case undecided
    }

    public struct Entry: Codable, Equatable, Sendable {
        public let number: String
        public let outcome: Outcome
        /// 1-based page of every line that ends with the number.
        public let originalPages: [Int]
        public let reproducedPages: [Int]
        /// The side-by-side image, relative to the report's directory.
        public internal(set) var image: String?
    }

    /// In the original's order, then the extra ones in the reproduction's.
    public internal(set) var entries: [Entry]
    /// Numbers found once in each PDF that come before another such number in
    /// one PDF and after it in the other.
    public let outOfOrder: [String]
    /// 1-based pages that have no text, so nothing on them was checked. When
    /// a document has text on no page at all, `entries` is empty and the whole
    /// check is undecided.
    public let originalPagesWithoutText: [Int]
    public let reproducedPagesWithoutText: [Int]
    public let isDecidable: Bool

    init(original: [EquationNumbers.Line], originalPageCount: Int,
         reproduced: [EquationNumbers.Line], reproducedPageCount: Int) {
        func pagesWithoutText(_ lines: [EquationNumbers.Line], _ count: Int) -> [Int] {
            let withText = Set(lines.filter { !$0.text.allSatisfy(\.isWhitespace) }.map(\.page))
            return (0..<count).map { $0 + 1 }.filter { !withText.contains($0) }
        }
        originalPagesWithoutText = pagesWithoutText(original, originalPageCount)
        reproducedPagesWithoutText = pagesWithoutText(reproduced, reproducedPageCount)
        isDecidable = originalPagesWithoutText.count < originalPageCount
            && reproducedPagesWithoutText.count < reproducedPageCount
        guard isDecidable else {
            entries = []
            outOfOrder = []
            return
        }

        let a = EquationNumbers.candidates(in: original), b = EquationNumbers.candidates(in: reproduced)
        let pagesA = Dictionary(grouping: a, by: \.number).mapValues { $0.map(\.line.page) }
        let pagesB = Dictionary(grouping: b, by: \.number).mapValues { $0.map(\.line.page) }
        var seen = Set<String>()
        entries = (a + b).map(\.number).filter { seen.insert($0).inserted }.map { number in
            let inA = pagesA[number] ?? [], inB = pagesB[number] ?? []
            let outcome: Outcome
            if inA.count > 1 || inB.count > 1 {
                outcome = .undecided
            } else if inB.isEmpty {
                outcome = .missing
            } else if inA.isEmpty {
                outcome = .extra
            } else {
                outcome = .awaitingConfirmation
            }
            return Entry(number: number, outcome: outcome, originalPages: inA, reproducedPages: inB, image: nil)
        }

        let paired = entries.filter { $0.outcome == .awaitingConfirmation }.map(\.number)
        let position = Dictionary(b.enumerated().map { ($1.number, $0) }, uniquingKeysWith: { first, _ in first })
        outOfOrder = paired.enumerated().filter { i, number in
            paired.enumerated().contains { j, other in
                (i < j) != (position[number]! < position[other]!) && i != j
            }
        }.map(\.element)
    }

    /// The console section, one string per line.
    func reportLines() -> [String] {
        guard isDecidable else {
            return ["  無法判定：至少一份 PDF 完全沒有文字層，找不到公式編號"]
        }
        func pages(_ pages: [Int]) -> String { "第 \(pages.map(String.init).joined(separator: "、")) 頁" }
        func list(_ outcome: Outcome, _ title: String, _ describe: (Entry) -> String) -> [String] {
            let found = entries.filter { $0.outcome == outcome }
            return ["  \(title)：\(found.count)"] + found.map { "    (\($0.number))  \(describe($0))" }
        }
        func both(_ entry: Entry) -> String {
            [("原始", entry.originalPages), ("重製", entry.reproducedPages)]
                .map { "\($0)\($1.isEmpty ? "沒有" : pages($1))" }.joined(separator: "，")
        }
        var lines = list(.missing, "缺少（只在原始 PDF）") { pages($0.originalPages) }
        lines += list(.extra, "多出（只在重製 PDF）") { pages($0.reproducedPages) }
        lines += list(.undecided, "無法判定（同一個編號不只一處）", both)
        lines += list(.awaitingConfirmation, "待人工確認（兩份各有一處）") { both($0) + ($0.image.map { "，\($0)" } ?? "") }
        if !outOfOrder.isEmpty {
            lines.append("  前後順序不同：" + outOfOrder.map { "(\($0))" }.joined(separator: "、"))
        }
        for (title, missing) in [("原始", originalPagesWithoutText), ("重製", reproducedPagesWithoutText)] where !missing.isEmpty {
            lines.append("  \(title) PDF 有些頁沒有文字層，沒有檢查：\(pages(missing))")
        }
        lines.append("  只核對編號與位置，不判斷公式內容是否相同；沒有編號的公式沒有檢查")
        return lines
    }
}
