import CartographAnalysis
import CartographCore
import CartographTestSupport
@testable import CartographKit
import Foundation
import Testing

@Suite("기계적 수정 계획")
struct MechanicalFixTests {
    private static let sourcePath = "/p/Sources/A.swift"

    /// `import Combine` 하나와 쓰이지 않는 `retry` 파라미터를 가진 파일.
    private static let source = """
        import Combine

        func caller(retry: Int) -> Int {
            return 1
        }
        """

    /// 구문 위치와 일치하는 인덱스 스냅샷.
    private func snapshot(
        parameterLine: Int = 3, parameterColumn: Int = 13, sourcePath: String = Self.sourcePath
    ) -> IndexSnapshot {
        var builder = SnapshotBuilder(path: sourcePath)
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("caller", name: "caller()", kind: .function, path: sourcePath,
            line: 3, column: 6)
        builder.reference(from: "App", to: "caller", kind: .call, path: sourcePath)
        builder.parameter("param", name: "retry", functionUSR: "caller", path: sourcePath,
            line: parameterLine, column: parameterColumn, isReferenced: false)
        builder.fileModuleUsage(path: sourcePath, owningModule: "App")
        return builder.build()
    }

    private func service(
        snapshot: IndexSnapshot,
        fileSystem: any FileSystem,
        reportScope: ReportScope? = nil,
        projectPath: String = "/p",
        afterAnalysis: (@Sendable () -> Void)? = nil
    ) -> CartographService {
        var configuration = CartographConfiguration.default
        configuration.projectPath = projectPath
        var environment = CartographEnvironment(
            fileSystem: fileSystem,
            indexProviderOverride: StaticIndexProvider(snapshot),
            usesSyntaxCache: false
        )
        if let afterAnalysis {
            environment.queryPhaseObserver = { phase, _ in if phase == .syntaxContext { afterAnalysis() } }
        }
        return CartographService(configuration: configuration, environment: environment, reportScope: reportScope)
    }

    private func fileSystem(_ source: String = MechanicalFixTests.source) -> InMemoryFileSystem {
        InMemoryFileSystem(files: [Self.sourcePath: source])
    }

    private func document(_ outcome: CommandOutcome) throws -> MechanicalFixDocument {
        try JSONDecoder().decode(MechanicalFixDocument.self, from: Data(outcome.output.utf8))
    }

    private func contents(_ fileSystem: InMemoryFileSystem) throws -> String {
        try fileSystem.readText(at: Self.sourcePath)
    }

    @Test("드라이런은 계획만 세우고 파일을 건드리지 않는다")
    func dryRunPlansWithoutWriting() throws {
        let fileSystem = fileSystem()
        let outcome = try service(snapshot: snapshot(), fileSystem: fileSystem)
            .mechanicalFixes(apply: false, format: "json")
        let document = try document(outcome)

        #expect(!document.applied)
        #expect(document.editCount == 2)
        #expect(document.fileCount == 1)
        #expect(document.skippedCount == 0)
        #expect(document.edits.map(\.rule) == ["unused-import", "unused-parameter"])
        let importEdit = try #require(document.edits.first)
        #expect(importEdit.file == Self.sourcePath)
        #expect(importEdit.line == 1)
        #expect(importEdit.column == 1)
        #expect(importEdit.replacement.isEmpty)
        let parameterEdit = try #require(document.edits.last)
        #expect(parameterEdit.line == 3)
        #expect(parameterEdit.column == 13)
        #expect(parameterEdit.replacement == "retry _")
        // 계획 단계에서도 파일은 그대로다.
        #expect(try contents(fileSystem) == Self.source)
        // 드라이런의 남은 작업이 --strict 의 실패 사유다.
        #expect(outcome.findingCount == 2)
    }

    @Test("적용하면 import 줄을 지우고 파라미터 레이블을 남긴다")
    func applyWritesEdits() throws {
        let fileSystem = fileSystem()
        let outcome = try service(snapshot: snapshot(), fileSystem: fileSystem)
            .mechanicalFixes(apply: true, format: "text")
        #expect(outcome.output.contains("applied"))
        #expect(try contents(fileSystem) == """

            func caller(retry _: Int) -> Int {
                return 1
            }
            """)
        // 다 적용했으므로 strict 에 남는 발견이 없다.
        #expect(outcome.findingCount == 0)
    }

    @Test("적용 뒤 다시 돌려도 인덱스가 낡았으면 눈으로 보고 멈춘다")
    func appliesOnceWithoutBlindSecondEdit() throws {
        let fileSystem = fileSystem()
        let service = service(snapshot: snapshot(), fileSystem: fileSystem)
        _ = try service.mechanicalFixes(apply: true, format: "json")

        // 인덱스는 아직 import 와 3행의 파라미터를 가리킨다. 소스는 이미 바뀌었다.
        // import 발견은 다시 파싱한 소스에서 사라지고, 파라미터는 자리가 어긋나
        // 건너뛴다 — 낡은 인덱스로 두 번째 편집을 추측하지 않는다.
        let second = try document(try service.mechanicalFixes(apply: false, format: "json"))
        #expect(second.editCount == 0)
        #expect(second.skippedCount == 1)
        #expect(second.skipped.first?.reason == "notFound")
    }

    @Test("인덱스보다 새로운 소스의 import 는 지우지 않고, 인덱스가 따라잡으면 지운다")
    func leavesImportsOfStaleSourcesAlone() throws {
        // 인덱스를 만든 뒤 Combine 사용처를 더했다. import 자리는 그대로라 지우면 빌드가 깨진다.
        let edited = Self.source + "\nlet subject = PassthroughSubject<Int, Never>()\n"
        for (modified, removes) in [(200.0, false), (50.0, true)] {
            let fileSystem = fileSystem(edited)
            fileSystem.setModificationDate(Date(timeIntervalSince1970: modified), for: Self.sourcePath)
            var snapshot = snapshot()
            snapshot.indexedFileDates = [Self.sourcePath: Date(timeIntervalSince1970: 100)]
            let service = service(snapshot: snapshot, fileSystem: fileSystem)
            let plan = try document(try service.mechanicalFixes(apply: false, format: "json"))
            #expect(plan.edits.contains { $0.rule == "unused-import" } == removes)
            #expect(try service.detectUnusedCode().output.contains("import 'Combine' is never used") == removes)
            _ = try service.mechanicalFixes(apply: true, format: "json")
            #expect(try contents(fileSystem).contains("import Combine") == !removes)
        }
    }

    /// 분석이 끝난 뒤 편집기가 저장한 내용. 자리는 그대로라 위치 대조만으로는 바뀐 줄 모른다.
    private static let savedLater = source + "\nlet subject = PassthroughSubject<Int, Never>()\n"

    @Test("분석한 뒤 저장한 파일은 건너뛰고 이유를 남기며, 바뀌지 않은 파일은 그대로 고친다")
    func skipsFilesSavedAfterAnalysis() throws {
        // import 와 파라미터의 자리는 같지만 "안 쓴다"는 근거는 저장하기 전의 것이다. 지우면 빌드가 깨진다.
        let other = "/p/Sources/B.swift"
        var builder = SnapshotBuilder(path: other)
        builder.symbol("other", name: "other()", kind: .function, path: other, line: 3, column: 6)
        builder.reference(from: "App", to: "other", kind: .call, path: Self.sourcePath)
        builder.fileModuleUsage(path: other, owningModule: "App")
        var snapshot = snapshot()
        let extra = builder.build()
        snapshot.symbols += extra.symbols
        snapshot.references += extra.references
        snapshot.fileModuleUsages.merge(extra.fileModuleUsages) { first, _ in first }

        let fileSystem = InMemoryFileSystem(files: [
            Self.sourcePath: Self.source, other: "import Combine\n\nfunc other() {}\n",
        ])
        let service = service(snapshot: snapshot, fileSystem: fileSystem, afterAnalysis: {
            try? fileSystem.write(text: Self.savedLater, to: Self.sourcePath)
        })
        let outcome = try service.mechanicalFixes(apply: true, format: "json")
        let document = try document(outcome)
        #expect(document.edits.map(\.file) == [other])
        #expect(document.skipped.map(\.rule) == ["unused-import", "unused-parameter"])
        #expect(document.skipped.allSatisfy { $0.file == Self.sourcePath && $0.reason == "sourceChanged" })
        #expect(try contents(fileSystem) == Self.savedLater)
        #expect(fileSystem.text(at: other) == "\nfunc other() {}\n")
        // 적용하지 못한 편집은 `--strict` 의 실패 사유다.
        #expect(outcome.findingCount == 2)
    }

    @Test("드라이런도 분석한 뒤 저장한 파일의 편집을 계획에 넣지 않는다")
    func dryRunSkipsFilesSavedAfterAnalysis() throws {
        let fileSystem = fileSystem()
        let service = service(snapshot: snapshot(), fileSystem: fileSystem, afterAnalysis: {
            try? fileSystem.write(text: Self.savedLater, to: Self.sourcePath)
        })
        let outcome = try service.mechanicalFixes(apply: false, format: "text")
        #expect(outcome.output.contains("skipped \(Self.sourcePath):1:1: sourceChanged (unused-import)"))
        #expect(outcome.output.contains("0 fix(es) in 0 file(s) — dry run"))
    }

    @Test("편집을 준비하는 동안 저장한 파일은 쓰기 직전에 알아보고 덮어쓰지 않는다")
    func skipsFilesSavedWhilePreparingEdits() throws {
        // 수정 단계가 다시 읽은 바이트는 분석한 것과 같다. 그 읽기 바로 뒤에 저장하면 첫 대조는 통과한다.
        let fileSystem = fileSystem()
        let service = service(snapshot: snapshot(), fileSystem: fileSystem, afterAnalysis: {
            fileSystem.saveAfterNextRead(of: Self.sourcePath, contents: Self.savedLater)
        })
        let document = try document(try service.mechanicalFixes(apply: true, format: "json"))
        #expect(document.editCount == 0)
        #expect(document.skipped.map(\.reason) == ["sourceChanged", "sourceChanged"])
        #expect(try contents(fileSystem) == Self.savedLater)
    }

    @Test("다시 빌드해 인덱스가 사용처를 알면 저장한 import 를 보고하지 않는다")
    func rebuiltIndexKeepsTheImportSavedLater() throws {
        var rebuilt = snapshot()
        rebuilt.fileModuleUsages[Self.sourcePath]?.referencedModules.insert("Combine")
        let fileSystem = fileSystem(Self.savedLater)
        let service = service(snapshot: rebuilt, fileSystem: fileSystem)
        let document = try document(try service.mechanicalFixes(apply: true, format: "json"))
        #expect(document.edits.map(\.rule) == ["unused-parameter"])
        #expect(document.skippedCount == 0)
        #expect(try contents(fileSystem).hasPrefix("import Combine\n"))
    }

    @Test("검증을 고른 실행도 분석한 뒤 저장한 파일을 원본으로 삼지 않는다")
    func verifiedRunDoesNotAdoptFilesSavedAfterAnalysis() throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("fix-saved-later-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let fileSystem = LocalFileSystem()
        let project = try fileSystem.realPath(at: temporary.path) + "/project"
        let path = project + "/A.swift"
        try fileSystem.write(text: Self.source, to: path)
        let service = service(
            snapshot: snapshot(sourcePath: path), fileSystem: fileSystem, projectPath: project,
            afterAnalysis: { try? fileSystem.write(text: Self.savedLater, to: path) }
        )
        let document = try document(try service.mechanicalFixes(
            apply: true, format: "json",
            verification: .init(arguments: ["/usr/bin/true"], recoveryDirectory: temporary.path + "/recovery")
        ))
        #expect(document.editCount == 0)
        #expect(document.skipped.map(\.reason) == ["sourceChanged", "sourceChanged"])
        #expect(try fileSystem.readText(at: path) == Self.savedLater)
        #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path + "/recovery")
            .allSatisfy { !$0.hasPrefix("original-") })
    }

    @Test("BOM 으로 시작하는 파일도 바뀌지 않았으면 고친다")
    func fixesUnchangedFilesWithByteOrderMark() throws {
        // 지문은 디코딩한 텍스트가 아니라 바이트를 견준다. 한쪽만 BOM 을 버리면 영원히 "바뀐 파일"로 남는다.
        let fileSystem = fileSystem("\u{FEFF}" + Self.source)
        let document = try document(
            try service(snapshot: snapshot(), fileSystem: fileSystem).mechanicalFixes(apply: false, format: "json"))
        #expect(document.skipped.allSatisfy { $0.reason != "sourceChanged" })
        #expect(document.edits.contains { $0.rule == "unused-parameter" })
    }

    /// 같은 모듈을 두 줄에서 import 하는 파일.
    private static let duplicateImports = "import Combine\nimport Foundation\nimport Combine\n\nfunc caller() {}\n"

    private func duplicateImportService(
        fileSystem: InMemoryFileSystem, reportScope: ReportScope? = nil
    ) -> CartographService {
        var builder = SnapshotBuilder(path: Self.sourcePath)
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("caller", name: "caller()", kind: .function, path: Self.sourcePath, line: 5, column: 6)
        builder.reference(from: "App", to: "caller", kind: .call, path: Self.sourcePath)
        builder.fileModuleUsage(
            path: Self.sourcePath, owningModule: "App", referencedModules: ["App", "Foundation"])
        return service(snapshot: builder.build(), fileSystem: fileSystem, reportScope: reportScope)
    }

    @Test("같은 import 가 두 줄이면 발견마다 자기 줄을 고친다")
    func fixesEachDuplicateImportAtItsOwnLine() throws {
        let fileSystem = fileSystem(Self.duplicateImports)
        let service = duplicateImportService(fileSystem: fileSystem)
        let plan = try document(try service.mechanicalFixes(apply: false, format: "json"))
        #expect(plan.edits.map(\.line) == [1, 3])
        #expect(plan.skippedCount == 0)
        _ = try service.mechanicalFixes(apply: true, format: "json")
        #expect(try contents(fileSystem) == "import Foundation\n\nfunc caller() {}\n")
    }

    @Test("줄 범위가 둘째 import 만 고르면 첫째 줄은 건드리지 않는다", arguments: [1, 3])
    func scopedDuplicateImportEditsOnlyTheSelectedLine(line: Int) throws {
        let fileSystem = fileSystem(Self.duplicateImports)
        let service = duplicateImportService(fileSystem: fileSystem, reportScope: ReportScope(
            files: [Self.sourcePath], changedLines: [Self.sourcePath: [line...line]]))
        let plan = try document(try service.mechanicalFixes(apply: false, format: "json"))
        #expect(plan.edits.map(\.line) == [line])
        _ = try service.mechanicalFixes(apply: true, format: "json")
        let expected = line == 1
            ? "import Foundation\nimport Combine\n\nfunc caller() {}\n"
            : "import Combine\nimport Foundation\n\nfunc caller() {}\n"
        #expect(try contents(fileSystem) == expected)
    }

    @Test("베이스라인은 줄이 밀려도 두 줄의 같은 import 를 함께 받아들인다")
    func baselineKeepsDuplicateImportSubjectsStable() throws {
        // 줄을 주체에 넣으면 위에 한 줄만 더해도 받아들인 발견이 새 발견으로 돌아온다.
        let recorder = duplicateImportService(fileSystem: fileSystem(Self.duplicateImports))
        let moved = fileSystem("// moved\n" + Self.duplicateImports)
        try moved.write(
            JSONEncoder.cartographDefault().encode(Baseline.capturing(try recorder.collectAllDiagnostics())),
            to: "/p/.cartograph-baseline.json"
        )
        let plan = try document(
            try duplicateImportService(fileSystem: moved).mechanicalFixes(apply: false, format: "json"))
        #expect(plan.editCount == 0)
        #expect(plan.suppressedCount == 2)
    }

    @Test("자리가 어긋난 파라미터는 건너뛰고 이유를 남긴다")
    func skipsMismatchedParameterLocation() throws {
        let fileSystem = fileSystem()
        // 인덱스가 다른 줄을 가리키면 그 자리의 토큰을 파라미터로 오인하지 않는다.
        let outcome = try service(snapshot: snapshot(parameterLine: 9), fileSystem: fileSystem)
            .mechanicalFixes(apply: false, format: "json")
        let document = try document(outcome)
        #expect(document.editCount == 1)
        #expect(document.edits.first?.rule == "unused-import")
        #expect(document.skippedCount == 1)
        #expect(document.skipped.first?.reason == "notFound")
    }

    @Test("스코프 밖 발견은 보고에서 빠지고 계획에도 들어오지 않는다")
    func respectsReportScope() throws {
        let fileSystem = fileSystem()
        let outcome = try service(
            snapshot: snapshot(), fileSystem: fileSystem,
            reportScope: ReportScope(files: ["/p/Sources/Other.swift"])
        ).mechanicalFixes(apply: false, format: "json")
        let document = try document(outcome)
        #expect(document.editCount == 0)
        #expect(document.skippedCount == 0)
        // 스코프는 렌즈이지 베이스라인 억제가 아니다 — 억제 수에는 세지 않는다.
        #expect(document.suppressedCount == 0)
        #expect(try contents(fileSystem) == Self.source)
    }

    @Test("베이스라인이 억제한 발견은 건드리지 않는다")
    func respectsBaseline() throws {
        let fileSystem = fileSystem()
        let baseline = Baseline(fingerprints: [
            "unused-import|import:\(Self.sourcePath):Combine",
        ])
        try fileSystem.write(
            JSONEncoder.cartographDefault().encode(baseline), to: "/p/.cartograph-baseline.json"
        )
        let outcome = try service(snapshot: snapshot(), fileSystem: fileSystem)
            .mechanicalFixes(apply: false, format: "json")
        let document = try document(outcome)
        #expect(document.edits.map(\.rule) == ["unused-parameter"])
        #expect(document.suppressedCount == 1)
    }

    /// `projectRoot` 에 체크아웃한 프로젝트에서 `baseline` 을 기록하고 그 파일 내용을 돌려준다.
    ///
    /// 인덱스는 macOS 처럼 루트의 다른 표기(`indexRoot`, 링크를 푼 `/private/tmp`)로 경로를 적을 수 있다.
    private func recordBaseline(projectRoot: String, indexRoot: String) throws -> String {
        let sourcePath = indexRoot + "/Sources/A.swift"
        let fileSystem = InMemoryFileSystem(files: [sourcePath: Self.source])
        let recorder = service(
            snapshot: snapshot(sourcePath: sourcePath), fileSystem: fileSystem, projectPath: projectRoot
        )
        _ = try recorder.writeBaseline(
            diagnostics: try recorder.collectAllDiagnostics(), to: Cartograph.defaultBaselineFileName
        )
        return try fileSystem.readText(at: projectRoot + "/" + Cartograph.defaultBaselineFileName)
    }

    @Test("baseline 이 기록한 기존 import·파라미터는 계획에서 빠지고 드라이런 --strict 를 통과시킨다")
    func baselineRecordsTheFindingsFixLeavesAlone() throws {
        // README 는 baseline 을 "새 발견만 빌드를 실패시키는" 도입 경로로, fix 는 베이스라인이 이미 받아들인
        // 발견을 건드리지 않는다고 약속한다. baseline 이 두 경고를 기록하지 않으면 그 억제는 영원히 오지 않는다.
        let fileSystem = fileSystem()
        let service = service(snapshot: snapshot(), fileSystem: fileSystem)
        _ = try service.writeBaseline(
            diagnostics: try service.collectAllDiagnostics(), to: "/p/.cartograph-baseline.json"
        )
        let outcome = try service.mechanicalFixes(apply: false, format: "json")
        let document = try document(outcome)
        #expect(document.editCount == 0)
        #expect(document.suppressedCount == 2)
        #expect(outcome.findingCount == 0)
        #expect(try contents(fileSystem) == Self.source)
    }

    @Test("다른 경로에 체크아웃해도 커밋한 베이스라인이 같은 import·파라미터를 거른다",
          arguments: [("/q", "/q"), ("/tmp/q", "/private/tmp/q")])
    func committedBaselineMatchesAnotherCheckout(projectRoot: String, indexRoot: String) throws {
        // import 지문은 파일 경로를 품는다. 절대 경로로 기록하면 기록한 기계의 경로(사용자 홈 포함)가 커밋되고,
        // 체크아웃 경로가 다른 CI 에서는 하나도 맞지 않아 억제가 되살아난다.
        let recorded = try recordBaseline(projectRoot: "/tmp/p", indexRoot: "/private/tmp/p")
        #expect(!recorded.contains("/tmp/p"))
        let sourcePath = indexRoot + "/Sources/A.swift"
        let fileSystem = InMemoryFileSystem(files: [
            sourcePath: Self.source,
            projectRoot + "/" + Cartograph.defaultBaselineFileName: recorded,
        ])
        let outcome = try service(
            snapshot: snapshot(sourcePath: sourcePath), fileSystem: fileSystem, projectPath: projectRoot
        ).mechanicalFixes(apply: false, format: "json")
        #expect(try document(outcome).editCount == 0)
        #expect(outcome.suppressedCount == 2)
    }

    @Test("baseline 을 기록하면 dead 도 그 import·파라미터 경고를 보고하지 않고 억제 수로 센다")
    func deadCountsRecordedFixableWarningsAsSuppressed() throws {
        let fileSystem = fileSystem()
        let service = service(snapshot: snapshot(), fileSystem: fileSystem)
        let before = try service.detectUnusedCode()
        _ = try service.writeBaseline(
            diagnostics: try service.collectAllDiagnostics(), to: "/p/.cartograph-baseline.json"
        )
        let after = try service.detectUnusedCode()
        #expect(before.suppressedCount == 0)
        #expect(before.output.contains("import 'Combine' is never used"))
        #expect(after.suppressedCount == 2)
        #expect(!after.output.contains("is never used"))
        // 두 경고는 정보성이라 --strict 가 세는 발견 수는 그대로다.
        #expect(after.findingCount == before.findingCount)
    }

    @Test("text 출력은 계획과 요약을 사람이 읽을 수 있게 적는다")
    func rendersTextPlan() throws {
        let fileSystem = fileSystem()
        let outcome = try service(snapshot: snapshot(), fileSystem: fileSystem)
            .mechanicalFixes(apply: false, format: "text")
        #expect(outcome.output.contains("\(Self.sourcePath):1:1:"))
        #expect(outcome.output.contains("\(Self.sourcePath):3:13:"))
        #expect(outcome.output.contains("2 fix(es) in 1 file(s) — dry run; pass --apply to write"))
        #expect(try contents(fileSystem) == Self.source)
    }

    @Test("고칠 것이 없으면 계획이 비고 파일을 만들지 않는다")
    func reportsNoFixes() throws {
        var builder = SnapshotBuilder(path: Self.sourcePath)
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("caller", name: "caller()", kind: .function, path: Self.sourcePath,
            line: 1, column: 6)
        builder.reference(from: "App", to: "caller", kind: .call, path: Self.sourcePath)
        builder.fileModuleUsage(path: Self.sourcePath, owningModule: "App")
        let fileSystem = InMemoryFileSystem(files: [Self.sourcePath: "func caller() {}\n"])
        let outcome = try service(snapshot: builder.build(), fileSystem: fileSystem)
            .mechanicalFixes(apply: false, format: "text")
        #expect(outcome.output.contains("no mechanical fixes found"))
        #expect(outcome.findingCount == 0)
    }
}
