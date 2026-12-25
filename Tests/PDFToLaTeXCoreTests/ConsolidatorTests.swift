import XCTest
@testable import PDFToLaTeXCore

final class ConsolidatorTests: XCTestCase {
    func testMechanicalStepsOnSimpleInput() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let texURL = tmpDir.appendingPathComponent("accumulated.tex")
        let source = """
        \\documentclass{article}
        \\begin{document}
        \\chapter{Introduction}
        \\begin{equation}
        x = 1
        \\end{equation}
        \\end{document}
        """
        try source.write(to: texURL, atomically: true, encoding: .utf8)

        let consolidator = Consolidator()
        let result = try consolidator.runMechanicalSteps(texFileURL: texURL)

        let fixedContent = try String(contentsOf: texURL, encoding: .utf8)
        XCTAssertTrue(fixedContent.contains("\\documentclass{book}"))
        XCTAssertTrue(result.normalizeApplied)
        XCTAssertNotNil(result.projectReport)
        XCTAssertTrue(result.projectReport!.documentClassFixed)
    }

    func testMechanicalStepsWithExternalPreamble() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let preambleURL = tmpDir.appendingPathComponent("preamble.tex")
        try "\\documentclass[11pt]{article}\n\\usepackage{amsmath}".write(
            to: preambleURL, atomically: true, encoding: .utf8
        )

        let texURL = tmpDir.appendingPathComponent("accumulated.tex")
        try "\\input{preamble}\n\\begin{document}\n\\chapter{Ch}\n$\\E(x)$\n\\end{document}".write(
            to: texURL, atomically: true, encoding: .utf8
        )

        let consolidator = Consolidator()
        let result = try consolidator.runMechanicalSteps(texFileURL: texURL)

        XCTAssertTrue(result.normalizeApplied)
        XCTAssertNotNil(result.projectReport)
        XCTAssertTrue(result.projectReport!.documentClassFixed)
        XCTAssertTrue(result.projectReport!.mathOperatorsAdded.contains("E"))

        let preamble = try String(contentsOf: preambleURL, encoding: .utf8)
        XCTAssertTrue(preamble.contains("{book}"))
        XCTAssertTrue(preamble.contains("\\DeclareMathOperator{\\E}{E}"))
    }

    func testMechanicalStepsFixesUnclosedEnv() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let texURL = tmpDir.appendingPathComponent("test.tex")
        let source = "\\begin{equation}\nx = 1"
        try source.write(to: texURL, atomically: true, encoding: .utf8)

        let consolidator = Consolidator()
        let result = try consolidator.runMechanicalSteps(texFileURL: texURL)

        XCTAssertTrue(result.envCheckApplied)
        XCTAssertFalse(result.envIssuesFound.isEmpty)

        let fixedContent = try String(contentsOf: texURL, encoding: .utf8)
        XCTAssertTrue(fixedContent.contains("\\end{equation}"))
    }

    func testBuildAgentPromptContainsErrors() {
        let errors = [
            CompileError(category: .undefinedCommand, line: 42, message: "Undefined control sequence", rawLog: "..."),
            CompileError(category: .missingMath, line: 100, message: "Missing $", rawLog: "..."),
        ]
        let prompt = Consolidator.buildAgentPrompt(errors: errors, texFilePath: "/tmp/test.tex")
        XCTAssertTrue(prompt.contains("Undefined control sequence"))
        XCTAssertTrue(prompt.contains("line 42"))
        XCTAssertTrue(prompt.contains("Missing $"))
        XCTAssertTrue(prompt.contains("line 100"))
        XCTAssertTrue(prompt.contains("/tmp/test.tex"))
    }

    func testDryRunDoesNotInvokeAgent() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let texURL = tmpDir.appendingPathComponent("test.tex")
        let source = "\\documentclass{article}\n\\begin{document}\nHello\n\\end{document}"
        try source.write(to: texURL, atomically: true, encoding: .utf8)

        let consolidator = Consolidator()
        let result = try consolidator.consolidate(texFileURL: texURL, dryRun: true)

        XCTAssertFalse(result.agentInvoked)
        XCTAssertEqual(result.agentIterations, 0)
    }

    func testConsolidateCreatesBackup() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let texURL = tmpDir.appendingPathComponent("test.tex")
        let source = "\\documentclass{article}\n\\begin{document}\nHello\n\\end{document}"
        try source.write(to: texURL, atomically: true, encoding: .utf8)

        let consolidator = Consolidator()
        _ = try consolidator.consolidate(texFileURL: texURL, dryRun: true)

        let backupURL = texURL.appendingPathExtension("bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
    }

    func testConsolidateDoesNotOverwriteExistingBackup() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let texURL = tmpDir.appendingPathComponent("test.tex")
        let backupURL = texURL.appendingPathExtension("bak")

        // Create original backup with known content
        let originalContent = "ORIGINAL BACKUP CONTENT"
        try originalContent.write(to: backupURL, atomically: true, encoding: .utf8)

        // Create tex file
        try "\\documentclass{article}\n\\begin{document}\nHello\n\\end{document}".write(
            to: texURL, atomically: true, encoding: .utf8
        )

        let consolidator = Consolidator()
        _ = try consolidator.consolidate(texFileURL: texURL, dryRun: true)

        // Backup should NOT have been overwritten
        let backupContent = try String(contentsOf: backupURL, encoding: .utf8)
        XCTAssertEqual(backupContent, originalContent)
    }
    /// 用假的 pdflatex 和假的 claude 跑整個 consolidate；假的 claude 每被呼叫一次就在檔案裡記一行。
    private func consolidateWithFakes(
        pdflatex script: String, timeoutSeconds: TimeInterval
    ) throws -> (result: ConsolidationResult, agentCalls: Int) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ConsolidatorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let calls = directory.appendingPathComponent("agent-calls")
        for (name, body) in [("pdflatex", script), ("claude", "echo called >> '\(calls.path)'")] {
            let url = directory.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let texURL = directory.appendingPathComponent("main.tex")
        try "\\documentclass{book}\n\\begin{document}\nHello\n\\end{document}\n"
            .write(to: texURL, atomically: true, encoding: .utf8)

        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        setenv("PATH", directory.path + ":" + path, 1)
        defer { setenv("PATH", path, 1) }
        let consolidator = Consolidator(
            compileChecker: TexCompileChecker(options: TexCompileOptions(timeoutSeconds: timeoutSeconds))
        )
        let result = try consolidator.consolidate(texFileURL: texURL)
        let log = (try? String(contentsOf: calls, encoding: .utf8)) ?? ""
        return (result, log.split(separator: "\n").count)
    }

    func testACompileTimeoutIsReportedAndNotSentToTheAgent() throws {
        let (result, agentCalls) = try consolidateWithFakes(pdflatex: "sleep 10", timeoutSeconds: 0.2)

        XCTAssertEqual(agentCalls, 0)
        XCTAssertFalse(result.agentInvoked)
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.finalErrors.map(\.category), [.timeout])
    }

    func testALaTeXErrorIsStillSentToTheAgent() throws {
        let (result, agentCalls) = try consolidateWithFakes(
            pdflatex: "echo '! Undefined control sequence.'", timeoutSeconds: 10
        )

        XCTAssertEqual(agentCalls, 3)
        XCTAssertEqual(result.agentIterations, 3)
        XCTAssertEqual(result.finalErrors.map(\.category), [.undefinedCommand])
    }
}
