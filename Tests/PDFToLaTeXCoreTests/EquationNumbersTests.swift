import Foundation
import Testing
@testable import PDFToLaTeXCore

/// PsychQuant/macdoc#246: matching formulas by their printed number.
struct EquationNumbersTests {
    private static func line(_ text: String, page: Int = 1, y: CGFloat = 0, x: CGFloat = 72, width: CGFloat = 400) -> EquationNumbers.Line {
        EquationNumbers.Line(page: page, text: text, bounds: CGRect(x: x, y: y, width: width, height: 10))
    }

    private static func match(_ original: [EquationNumbers.Line], _ reproduced: [EquationNumbers.Line],
                              pages: Int = 1) -> FormulaCorrespondence {
        FormulaCorrespondence(original: original, originalPageCount: pages, reproduced: reproduced, reproducedPageCount: pages)
    }

    @Test("the last word of a line is a number in parentheses", arguments: [
        ("x = y (3)", "3"), ("(2.14)", "2.14"), ("a\t(A.1)\n", "A.1"), ("b (5a)", "5a"), ("c （2–3）", "2-3"),
        ("d (S1)", "S1"), ("（３）", "3"), ("a = b……(3)", "3"), ("⋯(4)", "4"), ("c....(5)", "5"), ("(A-1)", "A-1"), ("(IV.2)", "IV.2"), ("e (4′)", "4'"), ("f (1.2.3)", "1.2.3"),
    ])
    func numbers(text: String, number: String) {
        #expect(EquationNumbers.number(endingLine: text) == number)
    }

    @Test("other line ends are not equation numbers", arguments: [
        "", "x = y", "f(3)", "(3) x", "see (3).", "Smith (2020)", "Smith (2020a)", "(2010-2015)", "(1234.5)", "n (10000)", "0.35 (0.12)", "sec.(3)", "(3),", "SS / (N−1)", "(1−2)", "(a)", "(iv)", "(n = 3)", "(3", "( 3 )", "()",
    ])
    func notNumbers(text: String) {
        #expect(EquationNumbers.number(endingLine: text) == nil)
    }

    @Test("a number in one PDF only is missing or extra, one in both awaits a person")
    func outcomes() {
        let result = Self.match([Self.line("a (1)"), Self.line("b (2)", page: 2)],
                                [Self.line("a (1)", page: 2), Self.line("c (3)")], pages: 2)
        #expect(result.entries.map(\.number) == ["1", "2", "3"])
        #expect(result.entries.map(\.outcome) == [.awaitingConfirmation, .missing, .extra])
        #expect(result.entries.map(\.originalPages) == [[1], [2], []])
        #expect(result.entries.map(\.reproducedPages) == [[2], [], [1]])
        #expect(result.outOfOrder == [])
    }

    @Test("a number that occurs twice in either PDF is undecided, with every page")
    func repeated() {
        let twice = [Self.line("a (3)"), Self.line("as in (3)", page: 2)], once = [Self.line("a (3)")]
        #expect(Self.match(twice, once, pages: 2).entries.map(\.outcome) == [.undecided])
        #expect(Self.match(once, twice, pages: 2).entries.map(\.outcome) == [.undecided])
        #expect(Self.match(twice, [Self.line("b")], pages: 2).entries.map(\.outcome) == [.undecided])
        #expect(Self.match(twice, once, pages: 2).entries.first?.originalPages == [1, 2])
    }

    @Test("numbers in another order are listed")
    func order() {
        func lines(_ numbers: String...) -> [EquationNumbers.Line] { numbers.map { Self.line("x (\($0))") } }
        #expect(Self.match(lines("1", "2", "3"), lines("1", "3", "2")).outOfOrder == ["2", "3"])
        // Missing, extra and repeated numbers have no order to compare.
        #expect(Self.match(lines("1", "2", "3"), lines("9", "1", "3")).outOfOrder == [])
    }

    @Test("a document without text is undecided, not a document without formulas")
    func noTextLayer() {
        for result in [Self.match([], [Self.line("a (1)")]), Self.match([Self.line("a (1)")], [Self.line(" \n")])] {
            #expect(!result.isDecidable)
            #expect(result.entries.isEmpty)
            #expect(result.reportLines() == ["  無法判定：至少一份 PDF 完全沒有文字層，找不到公式編號"])
        }
        let partly = Self.match([Self.line("a (1)", page: 2)], [Self.line("a (1)"), Self.line("b", page: 2)], pages: 2)
        #expect(partly.isDecidable)
        #expect(partly.originalPagesWithoutText == [1])
        #expect(partly.reportLines().contains("  原始 PDF 有些頁沒有文字，沒有檢查；「多出」的公式可能就在這些頁：第 1 頁"))
    }

    @Test("the report never says that a formula is equal or passed, and says what it did not check")
    func report() {
        let lines = Self.match([Self.line("a (1)"), Self.line("b (2)")], [Self.line("a (1)")]).reportLines()
        #expect(lines == [
            "  缺少（只在原始 PDF）：1", "    (2)  第 1 頁",
            "  多出（只在重製 PDF）：0",
            "  無法判定（同一個編號不只一處）：0",
            "  待人工確認（兩份各有一處）：1", "    (1)  原始第 1 頁，重製第 1 頁",
            "  只核對編號與位置，不判斷公式內容是否相同；沒有編號或編號格式認不得的公式沒有檢查",
        ])
    }

    @Test("the strip reaches the next numbered line, not the next text line or another column")
    func strip() throws {
        let all = EquationNumbers.candidates(in: [
            Self.line("a (1)", y: 700), Self.line("b (2)", y: 500), Self.line("c (3)", y: 300),
            Self.line("d (4)", y: 520, x: 480), Self.line("e (5)", page: 2, y: 510),
        ])
        let page = CGSize(width: 900, height: 800)
        func strip(_ k: Int) -> CGRect { EquationNumbers.strip(around: all[k], among: all, pageSize: page) }
        #expect(strip(0) == CGRect(x: 0, y: 510, width: 900, height: 290))
        #expect(strip(1) == CGRect(x: 0, y: 310, width: 900, height: 390))
        #expect(strip(2) == CGRect(x: 0, y: 0, width: 900, height: 500))
        #expect(strip(4) == CGRect(x: 0, y: 0, width: 900, height: 800))
    }

    @Test("a strip never cuts its own line when numbered lines overlap")
    func overlappingLines() {
        let all = EquationNumbers.candidates(in: [Self.line("a (1)", y: 106), Self.line("b (2)", y: 100)])
        let strips = all.map { EquationNumbers.strip(around: $0, among: all, pageSize: CGSize(width: 600, height: 800)) }
        for (candidate, strip) in zip(all, strips) { #expect(strip.contains(candidate.line.bounds)) }
    }

    @Test("rectangles follow the page's rotation and the box's origin")
    func rotation() {
        let box = CGRect(x: 10, y: 20, width: 200, height: 300), rect = CGRect(x: 30, y: 60, width: 50, height: 10)
        func shown(_ rotation: Int) -> CGRect { EquationNumbers.displayed(rect, in: box, rotation: rotation) }
        #expect(shown(0) == CGRect(x: 20, y: 40, width: 50, height: 10))
        #expect(shown(90) == CGRect(x: 40, y: 130, width: 10, height: 50))
        #expect(shown(180) == CGRect(x: 130, y: 250, width: 50, height: 10))
        #expect(shown(270) == CGRect(x: 250, y: 20, width: 10, height: 50))
        #expect(shown(-90) == shown(270))
    }
}
