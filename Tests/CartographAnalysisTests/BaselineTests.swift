@testable import CartographAnalysis
import CartographCore
import CartographTestSupport
import Testing

@Suite("베이스라인")
struct BaselineTests {
    private func diagnostic(_ subject: String, line: Int = 1) -> Diagnostic {
        Diagnostic(
            ruleIdentifier: "unused-symbol",
            severity: .warning,
            message: "unused",
            location: SourceLocation(path: "A.swift", line: line, column: 1),
            subject: subject
        )
    }

    @Test("베이스라인에 있는 진단은 걸러진다")
    func filtersKnownDiagnostics() {
        let baseline = Baseline.capturing([diagnostic("A"), diagnostic("B")])
        let filtered = baseline.filtering([diagnostic("A"), diagnostic("C")])
        #expect(filtered.map(\.subject) == ["C"])
    }

    @Test("줄 번호가 바뀌어도 같은 진단으로 본다")
    func lineMovesDoNotBreakBaseline() {
        let baseline = Baseline.capturing([diagnostic("A", line: 10)])
        #expect(baseline.contains(diagnostic("A", line: 480)))
        #expect(baseline.filtering([diagnostic("A", line: 480)]).isEmpty)
    }

    @Test("지문은 중복 없이 정렬되어 저장된다")
    func fingerprintsAreSortedAndUnique() {
        let baseline = Baseline(fingerprints: ["b", "a", "a"])
        #expect(baseline.fingerprints == ["a", "b"])
        #expect(baseline.version == Baseline.currentVersion)
        #expect(!baseline.isEmpty)
        #expect(Baseline(fingerprints: []).isEmpty)
    }

    @Test("캡처는 합집합이 아니라 대체다")
    func capturingReplacesRatherThanUnions() {
        // 합집합으로만 자라면 이미 고쳐진 문제가 영원히 남아
        // 나중에는 무엇이 실제로 남아 있는지 알 수 없게 된다.
        let new = Baseline.capturing([diagnostic("B")])
        #expect(new.fingerprints.count == 1)
    }

    @Test("파일로 저장하고 다시 읽을 수 있다")
    func roundTripsThroughFileSystem() throws {
        let fileSystem = InMemoryFileSystem()
        let store = BaselineStore(fileSystem: fileSystem)
        let baseline = Baseline.capturing([diagnostic("A")])

        try store.write(baseline, to: "/p/.cartograph-baseline.json")
        #expect(try store.load(from: "/p/.cartograph-baseline.json") == baseline)
        #expect(try store.loadIfPresent(at: "/p/.cartograph-baseline.json") == baseline)
        #expect(try store.loadIfPresent(at: nil) == nil)
        #expect(try store.loadIfPresent(at: "/p/none.json") == nil)
    }

    @Test("basePath가 주어지면 상대 경로와 기본 베이스라인을 basePath 기준으로 해결한다")
    func resolvesRelativeToBasePath() throws {
        let fileSystem = InMemoryFileSystem()
        let store = BaselineStore(fileSystem: fileSystem)
        let baseline = Baseline.capturing([diagnostic("A")])

        try store.write(baseline, to: "/project/.cartograph-baseline.json")
        try store.write(baseline, to: "/project/custom.json")

        #expect(try store.loadIfPresent(at: nil, basePath: "/project") == baseline)
        #expect(try store.loadIfPresent(at: "custom.json", basePath: "/project") == baseline)
        #expect(try store.loadIfPresent(at: "/project/custom.json", basePath: "/other") == baseline)
    }

    @Test("없는 파일이나 깨진 파일은 명확한 오류가 된다")
    func missingOrCorruptBaselineThrows() throws {
        let fileSystem = InMemoryFileSystem(files: ["/p/broken.json": "{ not json"])
        let store = BaselineStore(fileSystem: fileSystem)
        #expect(throws: CartographError.self) { try store.load(from: "/p/missing.json") }
        #expect(throws: CartographError.self) { try store.load(from: "/p/broken.json") }
    }

    /// `path` 의 쓰이지 않는 `import Combine` 진단. 주체 형식을 손으로 쓰지 않고 실제 변환으로 만든다.
    private func unusedImport(at path: String) throws -> Diagnostic {
        var builder = SnapshotBuilder(path: path)
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.importDecl("Combine", path: path)
        builder.fileModuleUsage(path: path, owningModule: "App", referencedModules: ["App"])
        let snapshot = builder.build()
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        let report = ReachabilityAnalyzer().analyze(graph: graph, snapshot: snapshot)
        return try #require(AnalysisDiagnostics.unusedImportDiagnostics(for: report).first)
    }

    @Test("프로젝트 안 import 지문은 루트 기준 상대 경로로 기록하고 다른 루트에서도 같은 import 를 거른다")
    func recordsImportFingerprintsRelativeToTheRoot() throws {
        // import 주체는 파일 절대 경로를 품는다. 그대로 적으면 커밋한 베이스라인이 기록한 기계의 경로를 담고,
        // 체크아웃 경로가 다른 CI 에서는 하나도 맞지 않는다.
        let recorded = Baseline.capturing(
            [try unusedImport(at: "/p/Sources/A.swift")], relativeToBaseVariants: ["/p"]
        )
        #expect(recorded.fingerprints == ["unused-import|import:Sources/A.swift:Combine"])

        let moved = recorded.resolvingRelativePaths(againstBaseVariants: ["/q"])
        #expect(moved.filtering([try unusedImport(at: "/q/Sources/A.swift")]).isEmpty)
        // 다른 파일의 같은 import 는 새 발견이다.
        #expect(moved.filtering([try unusedImport(at: "/q/Sources/B.swift")]).count == 1)
        // 루트가 `/` 여도 경로 구분자를 겹치지 않는다.
        let root = Baseline.capturing([try unusedImport(at: "/A.swift")], relativeToBaseVariants: ["/"])
        #expect(root.fingerprints == ["unused-import|import:A.swift:Combine"])
        let resolvedAtRoot = root.resolvingRelativePaths(againstBaseVariants: ["/"])
        #expect(resolvedAtRoot.filtering([try unusedImport(at: "/A.swift")]).isEmpty)
    }

    @Test("루트의 어느 표기로 적힌 인덱스 경로든 같은 상대 지문이 되고 다시 맞는다")
    func importFingerprintsFollowEveryRootSpelling() throws {
        // macOS 인덱스는 링크를 푼 `/private/tmp/...` 를, 사용자는 `/tmp/...` 를 쓴다.
        let recorded = Baseline.capturing(
            [try unusedImport(at: "/private/tmp/p/Sources/A.swift")],
            relativeToBaseVariants: ["/tmp/p", "/private/tmp/p"]
        )
        #expect(recorded.fingerprints == ["unused-import|import:Sources/A.swift:Combine"])
        let resolved = recorded.resolvingRelativePaths(againstBaseVariants: ["/tmp/q", "/private/tmp/q"])
        #expect(resolved.filtering([try unusedImport(at: "/private/tmp/q/Sources/A.swift")]).isEmpty)
        #expect(resolved.filtering([try unusedImport(at: "/tmp/q/Sources/A.swift")]).isEmpty)
    }

    @Test("루트 밖 import 와 경로를 품지 않는 지문은 그대로 기록한다")
    func keepsFingerprintsThatCannotBeRelativized() throws {
        let outside = try unusedImport(at: "/elsewhere/Sources/A.swift")
        // 주체가 `import:<위치 경로>:` 로 시작하지 않으면 경로와 표기를 가를 수 없으니 손대지 않는다.
        let unknownShape = Diagnostic(
            ruleIdentifier: "unused-import", severity: .warning, message: "unused",
            location: SourceLocation(path: "/p/Sources/A.swift", line: 1, column: 1), subject: "Combine"
        )
        let recorded = Baseline.capturing(
            [outside, unknownShape, diagnostic("s:App")], relativeToBaseVariants: ["/p"]
        )
        #expect(recorded.fingerprints == [outside.fingerprint, "unused-import|Combine", "unused-symbol|s:App"].sorted())
        // 기준 표기를 주지 않으면 예전과 같은 지문이다.
        #expect(Baseline.capturing([outside]).fingerprints == [outside.fingerprint])
    }

    /// `path` 의 불필요한 무시 주석 진단. 파일 범위면 주체가 경로를, 선언 범위면 USR 을 품는다.
    private func superfluousIgnore(at path: String, wholeFile: Bool) throws -> Diagnostic {
        var builder = SnapshotBuilder(path: path)
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Used", kind: .structType, path: path,
            attributes: wholeFile ? [.ignoreComment, .ignoreAllComment] : [.ignoreComment])
        builder.reference(from: "App", to: "Used", kind: .reference)
        let snapshot = builder.build()
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        let report = ReachabilityAnalyzer().analyze(graph: graph, snapshot: snapshot)
        return try #require(AnalysisDiagnostics.superfluousIgnoreDiagnostics(for: report).first)
    }

    @Test("파일 범위 무시 주석 지문도 루트 기준 상대 경로로 기록하고 다른 루트에서 맞는다")
    func recordsFileIgnoreFingerprintsRelativeToTheRoot() throws {
        let recorded = Baseline.capturing(
            [try superfluousIgnore(at: "/private/tmp/p/Sources/A.swift", wholeFile: true)],
            relativeToBaseVariants: ["/tmp/p", "/private/tmp/p"]
        )
        #expect(recorded.fingerprints == ["superfluous-ignore|ignore:file:Sources/A.swift"])
        let moved = recorded.resolvingRelativePaths(againstBaseVariants: ["/q"])
        #expect(moved.filtering([try superfluousIgnore(at: "/q/Sources/A.swift", wholeFile: true)]).isEmpty)
        #expect(moved.filtering([try superfluousIgnore(at: "/q/Sources/B.swift", wholeFile: true)]).count == 1)

        // 선언 하나의 주석은 경로를 품지 않고, 루트 밖 파일은 상대화할 수 없다.
        let declaration = try superfluousIgnore(at: "/p/Sources/A.swift", wholeFile: false)
        let outside = try superfluousIgnore(at: "/elsewhere/A.swift", wholeFile: true)
        let kept = Baseline.capturing([declaration, outside], relativeToBaseVariants: ["/p"])
        #expect(kept.fingerprints == [declaration.fingerprint, outside.fingerprint].sorted())
        // 예전처럼 절대 경로로 적힌 지문은 같은 자리에서 계속 맞는다.
        #expect(kept.resolvingRelativePaths(againstBaseVariants: ["/p"]).filtering([outside]).isEmpty)
    }

    @Test("예전처럼 절대 경로로 적은 import 지문도 같은 루트에서는 계속 거른다")
    func keepsMatchingAbsoluteImportFingerprints() throws {
        let inside = try unusedImport(at: "/p/Sources/A.swift")
        let legacy = Baseline(fingerprints: [inside.fingerprint, "unused-symbol|s:App"])
        let resolved = legacy.resolvingRelativePaths(againstBaseVariants: ["/p"])
        #expect(resolved.filtering([inside]).isEmpty)
        // 펼칠 상대 지문이 없으면 그대로다.
        #expect(resolved == legacy)
    }
}

@Suite("분석 결과 → 진단 변환")
struct AnalysisDiagnosticsTests {
    @Test("순환은 끊을 후보와 함께 보고된다")
    func cycleDiagnosticsIncludeWeakestLink() {
        let graph = CodeGraph(
            level: .module,
            nodes: [
                GraphNode(id: "A", name: "A", kind: .module,
                          location: SourceLocation(path: "A.swift", line: 1, column: 1)),
                GraphNode(id: "B", name: "B", kind: .module),
            ],
            edges: [
                GraphEdge(source: "A", target: "B", kind: .call, weight: 9),
                GraphEdge(source: "B", target: "A", kind: .call, weight: 1),
            ]
        )
        let cycles = CycleDetector().detectCycles(in: graph)
        let diagnostics = AnalysisDiagnostics.diagnostics(for: cycles, in: graph)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].ruleIdentifier == "cycle")
        #expect(diagnostics[0].severity == .error)
        #expect(diagnostics[0].message.contains("A → B → A"))
        #expect(diagnostics[0].details.contains { $0.contains("weakest link: B → A") })
        #expect(diagnostics[0].location?.path == "A.swift")
    }

    @Test("순환 지문은 경로 회전에 영향받지 않는다")
    func cycleFingerprintIsRotationStable() {
        let forward = TestGraph.make(["A": ["B"], "B": ["A"]])
        let reversed = TestGraph.make(["B": ["A"], "A": ["B"]])
        let first = AnalysisDiagnostics.diagnostics(
            for: CycleDetector().detectCycles(in: forward), in: forward
        )
        let second = AnalysisDiagnostics.diagnostics(
            for: CycleDetector().detectCycles(in: reversed), in: reversed
        )
        #expect(first[0].fingerprint == second[0].fingerprint)
    }

    @Test("미사용 선언은 종류와 이름을 담아 보고된다")
    func unusedDiagnostics() {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Dead", kind: .classType, module: "App")
        let snapshot = builder.build()
        let graph = GraphBuilder(options: .init(level: .symbol)).build(from: snapshot)
        let report = ReachabilityAnalyzer().analyze(graph: graph, snapshot: snapshot)

        let diagnostics = AnalysisDiagnostics.diagnostics(for: report)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].message == "class 'App.Dead' is never used")
        #expect(diagnostics[0].subject == "Dead")
        #expect(diagnostics[0].severity == .warning)
    }

    @Test("레이어 위반은 규칙 심각도를 따른다")
    func layerViolationSeverityFollowsRule() {
        let layers = [
            LayerDefinition(name: "P", patterns: ["P"]),
            LayerDefinition(name: "D", patterns: ["D"]),
        ]
        let graph = TestGraph.make(["P": ["D"]])
        let violations = LayerRuleEvaluator(
            layers: layers,
            rules: [LayerRule(from: "P", deny: ["D"], severity: .warning)]
        ).evaluate(graph: graph)

        let diagnostics = AnalysisDiagnostics.diagnostics(for: violations)
        #expect(diagnostics.count == 1)
        #expect(diagnostics[0].severity == .warning)
        #expect(diagnostics[0].ruleIdentifier == "layer-violation")
        #expect(diagnostics[0].details.first?.hasPrefix("rule:") == true)
    }

    @Test("레이어 위반은 규칙의 이유와 수정 안내를 싣되 지문은 바꾸지 않는다")
    func layerViolationCarriesRationaleWithoutChangingFingerprint() {
        let layers = [
            LayerDefinition(name: "P", patterns: ["P"]),
            LayerDefinition(name: "D", patterns: ["D"]),
        ]
        let graph = TestGraph.make(["P": ["D"]])
        func diagnostic(_ rule: LayerRule) -> Diagnostic? {
            let violations = LayerRuleEvaluator(layers: layers, rules: [rule]).evaluate(graph: graph)
            return AnalysisDiagnostics.diagnostics(for: violations).first
        }
        let plain = diagnostic(LayerRule(name: "no data", from: "P", deny: ["D"]))
        let explained = diagnostic(LayerRule(name: "no data", from: "P", deny: ["D"],
            rationale: "Views stay testable.", hint: "Inject a use case."))
        #expect(plain?.details == ["rule: no data"])
        #expect(explained?.details == ["rule: no data", "rationale: Views stay testable.", "hint: Inject a use case."])
        // 베이스라인이 이유 문구를 고칠 때마다 깨지면 안 된다.
        #expect(plain?.fingerprint == explained?.fingerprint)
    }

    @Test("코드로 만든 규칙도 여러 줄 설명을 한 줄로 접고 빈 설명은 없는 것으로 본다")
    func programmaticRuleNormalizesRationale() {
        let rule = LayerRule(from: "P", deny: ["D"], rationale: "Views stay testable\nwithout a database.", hint: " ")
        #expect(rule.rationale == "Views stay testable without a database.")
        #expect(rule.hint == nil)
        #expect(rule == LayerRule(from: "P", deny: ["D"], rationale: "Views stay testable without a database."))
        #expect(rule.violationDetails.allSatisfy { !$0.contains("\n") })
    }

    @Test("레이어 미지정 정점은 정보성으로 보고된다")
    func unassignedLayerDiagnostics() {
        let graph = TestGraph.make(["X": []])
        let diagnostics = AnalysisDiagnostics.unassignedLayerDiagnostics(for: [NodeID("X")], in: graph)
        #expect(diagnostics[0].severity == .info)
        #expect(diagnostics[0].message.contains("does not belong to any layer"))
    }

    @Test("지표 임계값 초과만 진단이 된다")
    func metricThresholds() {
        let metrics = [
            // I = 1.0, A = 1.0 → D = 1.0 (무용의 영역)
            NodeMetrics(node: "A", name: "A", afferentCoupling: 0, efferentCoupling: 4,
                        composition: TypeComposition(total: 1, abstract: 1)),
            // I = 0.5, A = 0.5 → D = 0 (주계열 위)
            NodeMetrics(node: "B", name: "B", afferentCoupling: 2, efferentCoupling: 2,
                        composition: TypeComposition(total: 2, abstract: 1)),
        ]
        let none = AnalysisDiagnostics.diagnostics(for: metrics, thresholds: .disabled)
        #expect(none.isEmpty)

        let strict = AnalysisDiagnostics.diagnostics(
            for: metrics,
            thresholds: Thresholds(maxInstability: 0.9, maxDistanceFromMainSequence: 0.1)
        )
        #expect(strict.contains { $0.ruleIdentifier == "instability" })
        #expect(strict.contains { $0.ruleIdentifier == "main-sequence-distance" })
        #expect(strict.allSatisfy { $0.subject == "A" })
    }

    @Test("개수 임계값은 초과할 때만 오류가 된다")
    func countThreshold() throws {
        try AnalysisDiagnostics.enforceCountThreshold(3, limit: nil, rule: "cycle")
        try AnalysisDiagnostics.enforceCountThreshold(0, limit: 0, rule: "cycle")
        #expect(throws: CartographError.self) {
            try AnalysisDiagnostics.enforceCountThreshold(1, limit: 0, rule: "cycle")
        }
    }
}

@Suite("베이스라인 포맷 버전")
struct BaselineVersionTests {
    @Test("지원하지 않는 포맷 버전은 거부하고 재생성을 안내한다")
    func rejectsUnsupportedVersion() throws {
        // 버전을 기록만 하고 검사하지 않으면, 지문 규칙이 바뀐 뒤 옛 파일이
        // 조용히 엉뚱한 진단을 억제한다. 억제는 침묵이라 아무도 알아채지 못한다.
        let future = """
            {"version": 99, "generatedBy": "cartograph", "fingerprints": ["unused-symbol|s:x"]}
            """
        let fileSystem = InMemoryFileSystem(files: ["/p/baseline.json": future])
        let store = BaselineStore(fileSystem: fileSystem)

        do {
            _ = try store.load(from: "/p/baseline.json")
            Issue.record("오류가 발생해야 한다")
        } catch let error as CartographError {
            let description = try #require(error.errorDescription)
            #expect(description.contains("format version 99"))
            #expect(description.contains("cartograph baseline"))
        }
    }

    @Test("현재 버전으로 쓴 파일은 그대로 읽힌다")
    func acceptsCurrentVersion() throws {
        let fileSystem = InMemoryFileSystem()
        let store = BaselineStore(fileSystem: fileSystem)
        let baseline = Baseline(fingerprints: ["unused-symbol|s:x"])
        try store.write(baseline, to: "/p/baseline.json")
        #expect(try store.load(from: "/p/baseline.json") == baseline)
    }
}
