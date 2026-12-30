import XCTest
@testable import PDFToLaTeXCore

final class TexCompileCheckerTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TexCompileCheckerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func isCommandAvailable(_ command: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["sh", "-c", "command -v \(command) >/dev/null 2>&1"]
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    func testParseUndefinedCommand() {
        let log = """
        ! Undefined control sequence.
        l.42 \\bm
                {x}
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors[0].category, .undefinedCommand)
        XCTAssertEqual(errors[0].line, 42)
    }

    func testParseMissingMath() {
        let log = """
        ! Missing $ inserted.
        <inserted text>
                        $
        l.100 Some text with x_i
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors[0].category, .missingMath)
        XCTAssertEqual(errors[0].line, 100)
    }

    func testParseMissingBrace() {
        let log = """
        ! Missing } inserted.
        l.55 \\textbf{hello
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors[0].category, .missingBrace)
        XCTAssertEqual(errors[0].line, 55)
    }

    func testParseEnvironmentError() {
        let log = """
        ! LaTeX Error: \\begin{equation} on input line 10 ended by \\end{align}.
        l.12 \\end{align}
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors[0].category, .environment)
    }

    func testParseMultipleErrors() {
        let log = """
        ! Undefined control sequence.
        l.10 \\bm
                {x}

        ! Missing $ inserted.
        l.20 some x_i

        ! Missing } inserted.
        l.30 \\textbf{hello
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertEqual(errors.count, 3)
        XCTAssertEqual(errors[0].category, .undefinedCommand)
        XCTAssertEqual(errors[1].category, .missingMath)
        XCTAssertEqual(errors[2].category, .missingBrace)
    }

    func testParseCleanLog() {
        let log = """
        This is pdfTeX, Version 3.14
        Output written on test.pdf (1 page)
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertTrue(errors.isEmpty)
    }

    func testParseOtherError() {
        let log = """
        ! Some unknown error here.
        l.5 blah
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors[0].category, .other)
    }

    func testParseFileLineErrorFormat() {
        let log = """
        ./accumulated.tex:425: Undefined control sequence.
        ./accumulated.tex:467: Undefined control sequence.
        ./accumulated.tex:100: Missing $ inserted.
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertEqual(errors.count, 3)
        XCTAssertEqual(errors[0].category, .undefinedCommand)
        XCTAssertEqual(errors[0].line, 425)
        XCTAssertEqual(errors[1].line, 467)
        XCTAssertEqual(errors[2].category, .missingMath)
        XCTAssertEqual(errors[2].line, 100)
    }

    func testParseFileLineErrorIgnoresNonErrors() {
        let log = """
        This is pdfTeX, Version 3.141592653
        ./accumulated.tex:425: Undefined control sequence.
        [1] [2] [3]
        Output written on test.pdf
        """
        let errors = TexCompileChecker.parseLog(log)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors[0].category, .undefinedCommand)
    }

    func testCompileReportEncoding() throws {
        let report = CompileReport(
            texFile: "/tmp/test.tex",
            errors: [
                CompileError(category: .undefinedCommand, line: 42, message: "Undefined", rawLog: "...")
            ],
            warningCount: 2,
            success: false
        )
        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(CompileReport.self, from: data)
        XCTAssertEqual(decoded.errors.count, 1)
        XCTAssertEqual(decoded.errors[0].category, .undefinedCommand)
        XCTAssertEqual(decoded.warningCount, 2)
        XCTAssertFalse(decoded.success)
    }

    func testCompileMalformedTexReturnsPromptly() throws {
        guard isCommandAvailable("pdflatex") else {
            throw XCTSkip("pdflatex is not installed")
        }

        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let texURL = tempDir.appendingPathComponent("broken.tex")
        let source = """
        \\documentclass{article}
        \\begin{document}
        \\textbf{missing close
        \\end{document}
        """
        try source.write(to: texURL, atomically: true, encoding: .utf8)

        let checker = TexCompileChecker(options: TexCompileOptions(timeoutSeconds: 5))
        let start = Date()
        let report = try checker.compile(texFileURL: texURL)
        let duration = Date().timeIntervalSince(start)

        XCTAssertLessThan(duration, 5)
        XCTAssertFalse(report.success)
    }

    func testCompileTimeoutReturnsFailedReport() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakePdfLatex = tempDir.appendingPathComponent("pdflatex-sleeps")
        try """
        #!/bin/sh
        sleep 10
        """.write(to: fakePdfLatex, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: fakePdfLatex.path
        )

        let texURL = tempDir.appendingPathComponent("input.tex")
        try "\\documentclass{article}\\begin{document}x\\end{document}"
            .write(to: texURL, atomically: true, encoding: .utf8)

        let checker = TexCompileChecker(options: TexCompileOptions(
            pdflatexCommand: fakePdfLatex.path,
            timeoutSeconds: 0.2
        ))
        let start = Date()
        let report = try checker.compile(texFileURL: texURL)
        let duration = Date().timeIntervalSince(start)

        XCTAssertLessThan(duration, 3)
        XCTAssertFalse(report.success)
        XCTAssertEqual(report.errors.first?.category, .timeout)
        XCTAssertTrue(report.errors.first?.message.contains("timed out") == true)
    }
    /// 一個假的 pdflatex 和一份最小的 .tex。
    private func makeFixture(script: String) throws -> (directory: URL, command: String, tex: URL) {
        let directory = try makeTempDirectory()
        let command = directory.appendingPathComponent("fake-pdflatex")
        try ("#!/bin/sh\n" + script + "\n").write(to: command, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
        let tex = directory.appendingPathComponent("input.tex")
        try "\\documentclass{article}\\begin{document}x\\end{document}"
            .write(to: tex, atomically: true, encoding: .utf8)
        return (directory, command.path, tex)
    }

    func testOutputLargerThanAPipeIsNotATimeout() throws {
        // 200 KB，超過 pipe 的容量：沒有人讀的 pipe 會讓這個指令卡住。
        let fixture = try makeFixture(script: "head -c 200000 /dev/zero | tr '\\0' 'x'; echo; echo '! Undefined control sequence.'")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let report = try TexCompileChecker(options: TexCompileOptions(pdflatexCommand: fixture.command, timeoutSeconds: 10))
            .compile(texFileURL: fixture.tex)

        // 沒有 .log 時改讀輸出，所以最後一行的錯誤也要讀得到。
        XCTAssertEqual(report.errors.map(\.category), [.undefinedCommand])
    }

    func testPdflatexRunsInBatchmodeWithNoInput() throws {
        let fixture = try makeFixture(script: """
        case " $* " in *" -interaction=batchmode "*) ;; *) echo '! not batchmode'; exit 1 ;; esac
        cat > /dev/null
        """)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        // 測試行程的標準輸入換成一個不會結束的 pipe：pdflatex 若繼承它，上面的 cat 會一直等。
        let endless = Pipe()
        let saved = dup(0)
        dup2(endless.fileHandleForReading.fileDescriptor, 0)
        defer { dup2(saved, 0); close(saved); _ = endless }

        let report = try TexCompileChecker(options: TexCompileOptions(pdflatexCommand: fixture.command, timeoutSeconds: 3))
            .compile(texFileURL: fixture.tex)

        XCTAssertEqual(report.errors, [])
        XCTAssertTrue(report.success)
    }

    func testATimeLimitThatIsNotANormalNumberDoesNotCrash() throws {
        let fixture = try makeFixture(script: "exit 0")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        for limit in [TimeInterval.infinity, .nan, .greatestFiniteMagnitude] {
            let report = try TexCompileChecker(options: TexCompileOptions(pdflatexCommand: fixture.command, timeoutSeconds: limit))
                .compile(texFileURL: fixture.tex)
            XCTAssertTrue(report.success, "\(limit)")
        }
    }
}
