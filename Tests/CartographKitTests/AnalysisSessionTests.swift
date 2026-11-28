import CartographCore
@testable import CartographKit
import CartographTestSupport
import Foundation
import Testing

@Suite("재사용 가능한 분석 세션")
struct AnalysisSessionTests {
    @Test("같은 입력에서는 문맥과 인덱스를 재사용하고 질의 세션은 첫 질의 때 만든다")
    func reusesPreparedContextAndLazyQuerySession() throws {
        let state = SessionState(snapshot: makeSnapshot())
        let session = try makeSession(state)

        #expect(state.factoryCount == 1)
        #expect(state.indexLoadCount == 1)
        #expect(session.metadata?.generation == 1)

        let first = try session.query(symbols: ["App"])
        let second = try session.query(symbols: ["Service"])
        let impact = try session.impact(symbols: ["App"])
        let check = try session.check()

        #expect(first.format == "symbol-query-batch")
        #expect(first.version == 1)
        #expect(first.results.first?.requested == "App")
        #expect(first.results.first?.level == "symbol")
        #expect(second.results.first?.status == "found")
        #expect(impact.status == "found")
        #expect(check.format == "project-check")
        #expect(state.factoryCount == 1)
        #expect(state.indexLoadCount == 1)
        #expect(session.metadata?.nodeCount == 2)
        #expect(session.metadata?.fileCount == 2)
        #expect(try session.status().generation == 1)
    }

    @Test("모호한 첫 질의 뒤 found 질의가 같은 세션 facts를 한 번만 만든다")
    func upgradesFoundFactsOnceAfterAmbiguousQuery() throws {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("left", name: "Duplicate", kind: .structType, path: "/p/Left.swift")
        builder.symbol("right", name: "Duplicate", kind: .structType, path: "/p/Right.swift")
        let state = SessionState(snapshot: builder.build())
        let session = try makeSession(state)

        let ambiguous = try session.query(symbols: ["Duplicate"])
        #expect(ambiguous.results.first?.status == "ambiguous")
        #expect(session.querySession?.foundFactsBuildCount == 0)

        let found = try session.query(symbols: ["App"])
        #expect(found.results.first?.status == "found")
        #expect(session.querySession?.foundFactsBuildCount == 1)

        _ = try session.query(symbols: ["App"])
        #expect(session.querySession?.foundFactsBuildCount == 1)
    }

    @Test("모호한 뒤 found로 승격한 query JSON은 처음부터 found한 세션과 근거 예산까지 같다")
    func promotedFoundQueryMatchesFreshFoundSession() throws {
        let path = "/p/Local.swift"
        let fileSystem = InMemoryFileSystem(files: [
            path: "func owner() {\n    func hidden() {}\n}\n",
        ])
        fileSystem.setModificationDate(Date(timeIntervalSince1970: 10), for: path)
        var builder = SnapshotBuilder(path: path)
        builder.symbol("owner", name: "owner()", kind: .function, path: path, line: 1, column: 6)
        builder.symbol("target", name: "target()", kind: .function, path: path, line: 4, column: 6)
        builder.symbol("left", name: "Duplicate", path: "/p/Left.swift")
        builder.symbol("right", name: "Duplicate", path: "/p/Right.swift")
        builder.reference(from: "owner", to: "target", kind: .call, path: path, line: 1)
        var snapshot = builder.build()
        snapshot.indexedFileDates = [path: Date(timeIntervalSince1970: 20)]
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        let service = CartographService(
            configuration: configuration,
            environment: CartographEnvironment(
                fileSystem: fileSystem, indexProviderOverride: StaticIndexProvider(snapshot)
            )
        )
        let makeSession = { try AnalysisSession(service: service) }
        let promotedSession = try makeSession()
        let ambiguous = try promotedSession.query(symbols: ["Duplicate"])
        #expect(ambiguous.results.first?.status == "ambiguous")

        let promoted = try promotedSession.query(
            symbols: ["owner()"], evidenceBudget: QueryEvidenceBudget(referenceLimit: 0, localFunctionLimit: 0)
        )
        let freshSession = try makeSession()
        let fresh = try freshSession.query(
            symbols: ["owner()"], evidenceBudget: QueryEvidenceBudget(referenceLimit: 0, localFunctionLimit: 0)
        )

        #expect(promoted == fresh)
        #expect(promotedSession.querySession?.foundFactsBuildCount == 1)
    }

    @Test("영향 준비는 입력 세대와 명시적 refresh 뒤 새 파일·이름·상속 테스트를 따른다")
    func impactPreparationRefreshesWithContextGeneration() throws {
        func snapshot(_ label: String) -> IndexSnapshot {
            var builder = SnapshotBuilder(path: "/p/\(label).swift")
            builder.symbol("Storage", kind: .function, path: "/p/\(label)Storage.swift")
            builder.symbol(label, kind: .classType, attributes: [.unitTest])
            builder.symbol("\(label)Hook", name: "setUp()", kind: .method, parent: label)
            builder.reference(from: "\(label)Hook", to: "Storage", kind: .call)
            builder.symbol("\(label)Child", kind: .classType)
            builder.reference(from: "\(label)Child", to: label, kind: .inheritance)
            var snapshot = builder.build()
            snapshot.references.append(IndexedReference(sourceUSR: label, targetUSR: "c:objc(cs)XCTestCase",
                kind: .inheritance, targetKind: .classType, origin: .compiler))
            return snapshot
        }
        let state = SessionState(snapshot: snapshot("Old"))
        let session = try makeSession(state)
        let before = try session.impact(symbols: ["Storage"], files: ["OldStorage.swift"])
        #expect(before.tests.contains { $0.usr == "OldChild" })
        #expect(try session.impact(symbols: ["Old"]).status == "found")
        #expect(try session.impact(files: ["OldStorage.swift"]).status == "found")

        state.snapshot = snapshot("New")
        state.fingerprint = "new"
        let after = try session.impact(symbols: ["Storage"], files: ["NewStorage.swift"])
        #expect(session.metadata?.generation == 2)
        #expect(state.indexLoadCount == 2)
        #expect(after.tests.contains { $0.usr == "NewChild" })
        #expect(!after.tests.contains { ($0.usr ?? "").hasPrefix("Old") })
        #expect(try session.impact(symbols: ["Old"]).status == "incomplete")
        #expect(try session.impact(symbols: ["New"]).status == "found")
        #expect(try session.impact(files: ["OldStorage.swift"]).status == "incomplete")
        #expect(try session.impact(files: ["NewStorage.swift"]).status == "found")

        let metadata = try session.refresh()
        #expect(metadata.generation == 3)
        #expect(state.indexLoadCount == 3)
        #expect(try session.impact(symbols: ["Storage"], files: ["NewStorage.swift"]) == after)
        let fresh = try makeSession(state)
        #expect(try fresh.impact(symbols: ["Storage"], files: ["NewStorage.swift"]) == after)
        #expect(try session.affected(symbols: ["Storage"]) == fresh.affected(symbols: ["Storage"]))
    }

    @Test("영향 준비가 채워진 뒤 새로고침에 실패하면 이전 결과를 돌려주지 않는다")
    func failedImpactRefreshDiscardsPreparedValues() throws {
        let state = SessionState(snapshot: makeSnapshot())
        let session = try makeSession(state)
        _ = try session.impact(symbols: ["Service"], files: ["Service.swift"])
        state.fingerprint = "changed"
        state.factoryShouldFail = true
        #expect(throws: SessionFactoryError.self) {
            _ = try session.impact(symbols: ["Service"], files: ["Service.swift"])
        }
        #expect(session.metadata == nil)

        state.factoryShouldFail = false
        state.snapshot = makeSnapshot(extra: "Reloaded")
        let after = try session.impact(symbols: ["Reloaded"], files: ["Extra.swift"])
        #expect(after.status == "found")
        #expect(after.selected.contains { $0.usr == "Reloaded" })
        #expect(session.metadata?.generation == 2)
    }

    @Test("지문이 바뀌면 새 서비스와 문맥으로 교체한다")
    func reloadsWhenFingerprintChanges() throws {
        let state = SessionState(snapshot: makeSnapshot())
        let session = try makeSession(state)
        state.snapshot = makeSnapshot(extra: "NewService")
        state.fingerprint = "second"

        let batch = try session.query(symbols: ["NewService"])

        #expect(batch.results.first?.status == "found")
        #expect(state.factoryCount == 2)
        #expect(state.indexLoadCount == 2)
        #expect(session.metadata?.generation == 2)
        #expect(session.metadata?.fingerprint == "second")
    }

    @Test("명시적 refresh 는 같은 지문이어도 세대를 새로 만든다")
    func explicitRefreshCreatesNewGeneration() throws {
        let state = SessionState(snapshot: makeSnapshot())
        let session = try makeSession(state)

        let metadata = try session.refresh()

        #expect(metadata.generation == 2)
        #expect(metadata.fingerprint == "first")
        #expect(state.factoryCount == 2)
        #expect(state.indexLoadCount == 2)
    }

    @Test("재검증 창 안에서는 입력 지문을 다시 읽지 않고 이전 세대를 쓴다")
    func skipsFingerprintReadsWithinFreshnessWindow() throws {
        let state = SessionState(snapshot: makeSnapshot())
        var fingerprintReads = 0
        let session = try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: {
                fingerprintReads += 1
                return try state.nextFingerprint()
            },
            freshnessCheckInterval: .seconds(3600)
        )
        let readsDuringPrepare = fingerprintReads
        #expect(readsDuringPrepare > 0)

        _ = try session.query(symbols: ["App"])
        _ = try session.query(symbols: ["Service"])
        _ = try session.status()
        // 준비 때 읽은 지문이 창 안에서는 다시 검증되지 않으므로 읽기 수가 그대로다.
        #expect(fingerprintReads == readsDuringPrepare)

        // 창 안에서는 입력이 바뀌어도 아직 이전 세대를 쓴다 — 유보 상한이 명시된 계약이다.
        state.fingerprint = "changed"
        state.snapshot = makeSnapshot(extra: "NewService")
        _ = try session.query(symbols: ["App"])
        #expect(session.metadata?.generation == 1)
    }

    @Test("재검증 창이 지나면 다음 요청에서 입력을 다시 읽는다")
    func reverifiesAfterFreshnessWindowElapses() throws {
        let state = SessionState(snapshot: makeSnapshot())
        var virtualNow = ContinuousClock().now
        let session = try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: { try state.nextFingerprint() },
            freshnessCheckInterval: .milliseconds(50),
            now: { virtualNow }
        )
        _ = try session.query(symbols: ["App"])
        #expect(session.metadata?.generation == 1)

        state.fingerprint = "second"
        state.snapshot = makeSnapshot(extra: "Reloaded")
        // 창 경과는 수면 대신 주입한 시각을 진행해 결정적으로 확인한다.
        virtualNow = virtualNow.advanced(by: .milliseconds(100))

        let batch = try session.query(symbols: ["Reloaded"])
        #expect(batch.results.first?.status == "found")
        #expect(session.metadata?.generation == 2)
        #expect(session.metadata?.fingerprint == "second")
    }

    @Test("명시적 refresh는 재검증 창 안에서도 항상 입력을 다시 읽는다")
    func explicitRefreshIgnoresFreshnessWindow() throws {
        let state = SessionState(snapshot: makeSnapshot())
        var fingerprintReads = 0
        let session = try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: {
                fingerprintReads += 1
                return try state.nextFingerprint()
            },
            freshnessCheckInterval: .seconds(3600)
        )
        state.fingerprint = "second"
        state.snapshot = makeSnapshot(extra: "Reloaded")

        let metadata = try session.refresh()

        #expect(metadata.generation == 2)
        #expect(metadata.fingerprint == "second")

        // refresh 가 찍은 검증 시각부터 창이 다시 시작되므로 직후 요청은
        // 새 세대를 그대로 쓰고 지문을 다시 읽지 않는다.
        let readsAfterRefresh = fingerprintReads
        _ = try session.query(symbols: ["Reloaded"])
        #expect(fingerprintReads == readsAfterRefresh)
        #expect(session.metadata?.generation == 2)
    }

    @Test("기본 재검증 창 .zero 는 요청마다 입력 지문을 다시 읽는다")
    func defaultFreshnessIntervalChecksEveryRequest() throws {
        let state = SessionState(snapshot: makeSnapshot())
        var fingerprintReads = 0
        let session = try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: {
                fingerprintReads += 1
                return try state.nextFingerprint()
            }
        )
        let readsDuringPrepare = fingerprintReads

        _ = try session.status()
        _ = try session.status()

        #expect(fingerprintReads >= readsDuringPrepare + 2)
    }

    @Test("음수 재검증 창도 .zero 와 같이 요청마다 입력 지문을 다시 읽는다")
    func negativeFreshnessIntervalChecksEveryRequest() throws {
        let state = SessionState(snapshot: makeSnapshot())
        var fingerprintReads = 0
        let session = try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: {
                fingerprintReads += 1
                return try state.nextFingerprint()
            },
            freshnessCheckInterval: .seconds(-1)
        )
        let readsDuringPrepare = fingerprintReads

        _ = try session.status()
        _ = try session.status()

        #expect(fingerprintReads >= readsDuringPrepare + 2)
    }

    @Test("변경 없는 재검증은 창을 다시 시작해 직후의 변경도 다음 창까지 유보한다")
    func unchangedReverificationRestartsFreshnessWindow() throws {
        let state = SessionState(snapshot: makeSnapshot())
        var virtualNow = ContinuousClock().now
        let session = try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: { try state.nextFingerprint() },
            freshnessCheckInterval: .milliseconds(500),
            now: { virtualNow }
        )
        // 창이 지난 뒤의 요청은 지문을 다시 읽고 그 시각부터 창이 다시 시작된다.
        // 주입한 시각을 진행하면 호출 소요와 무관하게 경계가 결정적이다.
        virtualNow = virtualNow.advanced(by: .milliseconds(600))
        _ = try session.status()
        #expect(session.metadata?.generation == 1)

        // 재검증 직후의 입력 변경은 다시 시작된 창 안이라 이전 세대로 응답한다.
        state.fingerprint = "second"
        state.snapshot = makeSnapshot(extra: "Reloaded")
        _ = try session.status()
        #expect(session.metadata?.generation == 1)

        virtualNow = virtualNow.advanced(by: .milliseconds(600))
        _ = try session.status()
        #expect(session.metadata?.generation == 2)
        #expect(session.metadata?.fingerprint == "second")
    }

    @Test("창이 켜진 세션에서도 명시적 refresh 실패는 문맥을 폐기해 다음 요청이 다시 읽게 한다")
    func failedRefreshDiscardsWindowedSession() throws {
        let state = SessionState(snapshot: makeSnapshot())
        var fingerprintReads = 0
        let session = try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: {
                fingerprintReads += 1
                return try state.nextFingerprint()
            },
            freshnessCheckInterval: .seconds(3600)
        )
        state.fingerprintShouldFail = true
        #expect(throws: SessionFingerprintError.self) {
            _ = try session.refresh()
        }
        #expect(session.metadata == nil)

        // 실패로 폐기된 세션은 창과 무관하게 다음 요청에서 지문을 다시 읽는다.
        state.fingerprintShouldFail = false
        let readsBeforeRecovery = fingerprintReads
        _ = try session.status()
        #expect(fingerprintReads > readsBeforeRecovery)
        #expect(session.metadata?.generation == 2)
    }

    @Test("창이 지난 뒤 지문 읽기가 실패해도 세션을 폐기해 다음 요청이 다시 읽게 한다")
    func expiredWindowFingerprintFailureDiscardsSession() throws {
        let state = SessionState(snapshot: makeSnapshot())
        var virtualNow = ContinuousClock().now
        let session = try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: { try state.nextFingerprint() },
            freshnessCheckInterval: .milliseconds(50),
            now: { virtualNow }
        )
        state.fingerprintShouldFail = true
        virtualNow = virtualNow.advanced(by: .milliseconds(100))

        #expect(throws: SessionFingerprintError.self) {
            _ = try session.status()
        }
        #expect(session.metadata == nil)

        // 폐기된 세션은 복구된 입력으로 다음 요청에서 새 세대를 만든다.
        state.fingerprintShouldFail = false
        state.fingerprint = "recovered"
        state.snapshot = makeSnapshot(extra: "Recovered")
        _ = try session.status()
        #expect(session.metadata?.generation == 2)
        #expect(session.metadata?.fingerprint == "recovered")
    }

    @Test("serviceFactory 초기화는 새 서비스의 설정과 문맥을 다시 읽는다")
    func factoryConvenienceReloadsFreshService() throws {
        let fileSystem = InMemoryFileSystem(
            currentDirectoryPath: "/p",
            files: [
                "/p/App.swift": "struct App {}",
                "/p/Service.swift": "func service() {}",
                "/p/.cartograph.yml": "level: module\n",
            ]
        )
        let state = FactoryReloadState(fileSystem: fileSystem, snapshot: makeSnapshot())
        let session = try AnalysisSession(serviceFactory: { state.makeService() })
        try fileSystem.write(text: "struct Reloaded {}", to: "/p/Reloaded.swift")
        try fileSystem.write(text: "level: symbol\n", to: "/p/.cartograph.yml")
        state.snapshot = makeSnapshot(extra: "Reloaded")

        let result = try session.query(symbols: ["Reloaded"])

        #expect(result.results.first?.status == "found")
        #expect(session.metadata?.generation == 2)
        #expect(state.factoryCount == 6)
        #expect(state.indexLoadCount == 2)
    }

    @Test("로드 중 입력이 바뀌면 안정된 지문을 얻을 때까지 다시 읽는다")
    func retriesUntilFingerprintIsStable() throws {
        let state = SessionState(snapshot: makeSnapshot())
        let session = try makeSession(state)
        state.snapshot = makeSnapshot(extra: "Reloaded")
        state.fingerprint = "stable"
        state.fingerprintValues = ["second", "changed-during-load", "stable"]

        let batch = try session.query(symbols: ["Reloaded"])

        #expect(batch.results.first?.status == "found")
        // 초기 문맥 한 번 뒤, 두 번 바뀐 입력이 세 번째 읽기에서 안정된다.
        #expect(state.factoryCount == 4)
        #expect(state.indexLoadCount == 4)
        #expect(session.metadata?.fingerprint == "stable")
    }

    @Test("새로고침이 실패하면 이전 문맥과 메타데이터를 남기지 않는다")
    func discardsStateAfterRefreshFailure() throws {
        let state = SessionState(snapshot: makeSnapshot())
        let session = try makeSession(state)
        state.fingerprintValues = ["second", "changed-1", "changed-2", "changed-3"]

        #expect(throws: AnalysisSessionError.self) {
            _ = try session.query(symbols: ["App"])
        }
        #expect(session.metadata == nil)

        state.fingerprintValues = ["recovered", "recovered"]
        state.snapshot = makeSnapshot(extra: "Recovered")
        let recovered = try session.query(symbols: ["Recovered"])
        #expect(recovered.results.first?.status == "found")
        #expect(session.metadata?.fingerprint == "recovered")
    }

    @Test("서비스 공장 실패도 이전 문맥을 사용할 수 없게 만든다")
    func discardsStateAfterFactoryFailure() throws {
        let state = SessionState(snapshot: makeSnapshot())
        let session = try makeSession(state)
        state.fingerprint = "second"
        state.factoryShouldFail = true

        #expect(throws: SessionFactoryError.self) {
            _ = try session.query(symbols: ["App"])
        }
        #expect(session.metadata == nil)
    }

    @Test("입력 지문을 읽지 못해도 이전 문맥을 사용할 수 없게 만든다")
    func discardsStateAfterFingerprintFailure() throws {
        let state = SessionState(snapshot: makeSnapshot())
        let session = try makeSession(state)
        state.fingerprintShouldFail = true

        #expect(throws: SessionFingerprintError.self) {
            _ = try session.query(symbols: ["App"])
        }
        #expect(session.metadata == nil)
    }

    @Test("소스 내용은 수정 시각이 같아도 지문을 바꾼다")
    func sourceContentInvalidatesWithUnchangedModificationDate() throws {
        let firstFileSystem = fingerprintFileSystem(source: "struct App {}", indexUnit: "one")
        let secondFileSystem = fingerprintFileSystem(source: "struct App { let value: Int }", indexUnit: "one")
        let touchedFileSystem = fingerprintFileSystem(source: "struct App {}", indexUnit: "one")
        let date = Date(timeIntervalSinceReferenceDate: 123)
        firstFileSystem.setModificationDate(date, for: "/p/App.swift")
        secondFileSystem.setModificationDate(date, for: "/p/App.swift")
        touchedFileSystem.setModificationDate(date.addingTimeInterval(60), for: "/p/App.swift")
        let first = try fingerprintService(fileSystem: firstFileSystem).sessionInputFingerprint()
        let second = try fingerprintService(fileSystem: secondFileSystem).sessionInputFingerprint()
        let touched = try fingerprintService(fileSystem: touchedFileSystem).sessionInputFingerprint()

        #expect(first != second)
        // 수정 시각은 내용 외에 인덱스 신선도 보고에도 쓰이므로 지문의 일부다.
        #expect(first != touched)
    }

    @Test("Core Data 모델 추가 수정 삭제는 세션과 trace 지문을 바꾸고 일반 contents는 무시한다")
    func coreDataResourcesInvalidateFingerprintsAndSessions() throws {
        let withoutModel = fingerprintFileSystem(source: "struct App {}", indexUnit: "one")
        let firstModel = fingerprintFileSystem(source: "struct App {}", indexUnit: "one")
        let secondModel = fingerprintFileSystem(source: "struct App {}", indexUnit: "one")
        let unrelated = fingerprintFileSystem(source: "struct App {}", indexUnit: "one")
        let modelPath = "/p/Model.xcdatamodel/contents"
        try firstModel.write(text: "<model><entity name=\"A\" representedClassName=\"App.A\"/></model>", to: modelPath)
        try secondModel.write(text: "<model><entity name=\"B\" representedClassName=\"App.B\"/></model>", to: modelPath)
        try unrelated.write(text: "not a model", to: "/p/Documentation/contents")

        let without = fingerprintService(fileSystem: withoutModel)
        let first = fingerprintService(fileSystem: firstModel)
        let second = fingerprintService(fileSystem: secondModel)
        #expect(try without.sessionInputFingerprint() != first.sessionInputFingerprint())
        #expect(try first.sessionInputFingerprint() != second.sessionInputFingerprint())
        #expect(try without.sessionInputFingerprint()
            == fingerprintService(fileSystem: unrelated).sessionInputFingerprint())
        #expect(try first.runtimeTraceInputFingerprint() != second.runtimeTraceInputFingerprint())

        let session = try AnalysisSession(service: first)
        let generation = try #require(session.metadata?.generation)
        try firstModel.write(
            text: "<model><entity name=\"C\" representedClassName=\"App.C\"/></model>",
            to: modelPath
        )
        _ = try session.status()
        #expect(session.metadata?.generation == generation + 1)
    }

    @Test("모델 내용이 같아도 현재 버전 포인터 변경은 세션과 trace를 무효화한다")
    func coreDataVersionSelectionInvalidatesEvidence() throws {
        let fileSystem = fingerprintFileSystem(source: "struct App {}", indexUnit: "one")
        let marker = "/p/Store.xcdatamodeld/.xccurrentversion"
        let service = fingerprintService(fileSystem: fileSystem)
        let before = try service.sessionInputFingerprint()
        try fileSystem.write(text: "{ _XCCurrentVersionName = V1.xcdatamodel; }", to: marker)
        let first = try service.sessionInputFingerprint()
        #expect(before != first)
        let firstTrace = try service.runtimeTraceInputFingerprint()
        let session = try AnalysisSession(service: service)
        let generation = try #require(session.metadata?.generation)
        try fileSystem.write(text: "{ _XCCurrentVersionName = V2.xcdatamodel; }", to: marker)
        #expect(try service.sessionInputFingerprint() != first)
        #expect(try service.runtimeTraceInputFingerprint() != firstTrace)
        _ = try session.status()
        #expect(session.metadata?.generation == generation + 1)
    }

    @Test("SecretStore.swift 같은 정상 소스는 이름 때문에 fingerprint에서 빠지지 않는다")
    func fingerprintsSourceWhoseNameLooksSensitive() throws {
        let firstFileSystem = fingerprintFileSystem(
            source: "struct SecretStore {}", sourcePath: "/p/SecretStore.swift", indexUnit: "one"
        )
        let secondFileSystem = fingerprintFileSystem(
            source: "struct SecretStore { let value: Int }",
            sourcePath: "/p/SecretStore.swift",
            indexUnit: "one"
        )
        let first = try fingerprintService(fileSystem: firstFileSystem).sessionInputFingerprint()
        let second = try fingerprintService(fileSystem: secondFileSystem).sessionInputFingerprint()

        #expect(first != second)
    }

    @Test("index 라이브러리를 같은 수정 시각으로 교체해도 입력 지문이 바뀐다")
    func indexLibraryContentInvalidates() throws {
        let path = "/developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/libIndexStore.dylib"
        let fileSystem = InMemoryFileSystem(files: [path: "old-library"])
        let date = Date(timeIntervalSinceReferenceDate: 123)
        fileSystem.setModificationDate(date, for: path)
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        let service = CartographService(configuration: configuration,
            environment: .init(fileSystem: fileSystem, developerDirectory: "/developer"))
        let first = try service.sessionInputFingerprint()
        try fileSystem.write(text: "new-library", to: path)
        fileSystem.setModificationDate(date, for: path)
        #expect(try service.sessionInputFingerprint() != first)
    }

    @Test("실제 서비스 세션도 같은 시각의 소스 변경을 다시 읽는다")
    func sessionReloadsAfterSourceContentChange() throws {
        let fileSystem = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", includeBaseline: true, baseline: Self.emptyBaseline
        )
        let service = fingerprintService(fileSystem: fileSystem)
        let session = try AnalysisSession(service: service)
        let initialGeneration = try #require(session.metadata?.generation)
        try fileSystem.write(text: "struct App { let value: Int }", to: "/p/App.swift")

        _ = try session.query(symbols: ["App"])

        #expect(session.metadata?.generation == initialGeneration + 1)
    }

    @Test("실제 index unit 변경도 준비된 세대를 무효화한다")
    func sessionReloadsAfterIndexUnitChange() throws {
        let fileSystem = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", includeBaseline: true, baseline: Self.emptyBaseline
        )
        let session = try AnalysisSession(service: fingerprintService(fileSystem: fileSystem))
        let initialGeneration = try #require(session.metadata?.generation)
        try fileSystem.write(text: "two", to: "/p/index-store/v5/units/unit-1")

        _ = try session.query(symbols: ["App"])

        #expect(session.metadata?.generation == initialGeneration + 1)
    }

    @Test("설정·베이스라인·외부 근거·소스 삭제·index unit 변경을 지문에 반영한다")
    func fingerprintsKnownInputsAndDeletions() throws {
        let base = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", includeBaseline: true
        )
        let changedConfiguration = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", includeBaseline: true,
            configuration: "level: type\n"
        )
        let changedExternal = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", includeBaseline: true,
            externalRetentions: "{\"format\":\"changed\"}"
        )
        let changedBaseline = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", includeBaseline: true,
            baseline: "{\"fingerprints\":[\"new\"]}"
        )
        let removedSource = fingerprintFileSystem(source: nil, indexUnit: "one", includeBaseline: true)
        let changedIndex = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "two", includeBaseline: true
        )
        let touchedIndex = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", includeBaseline: true
        )
        touchedIndex.setModificationDate(
            Date(timeIntervalSinceReferenceDate: 456),
            for: "/p/index-store/v5/units"
        )

        let first = try fingerprintService(fileSystem: base).sessionInputFingerprint()
        let config = try fingerprintService(fileSystem: changedConfiguration).sessionInputFingerprint()
        let external = try fingerprintService(fileSystem: changedExternal).sessionInputFingerprint()
        let baseline = try fingerprintService(fileSystem: changedBaseline).sessionInputFingerprint()
        let source = try fingerprintService(fileSystem: removedSource).sessionInputFingerprint()
        let index = try fingerprintService(fileSystem: changedIndex).sessionInputFingerprint()
        let touched = try fingerprintService(fileSystem: touchedIndex).sessionInputFingerprint()

        #expect(first != config)
        #expect(first != external)
        #expect(first != baseline)
        #expect(first != source)
        #expect(first != index)
        #expect(first != touched)
    }

    @Test("비밀 파일은 세션 지문 입력으로 읽지 않는다")
    func excludesSensitiveFilesFromFingerprint() throws {
        let firstFileSystem = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", sensitiveContents: ("one", "one", "one")
        )
        let secondFileSystem = fingerprintFileSystem(
            source: "struct App {}", indexUnit: "one", sensitiveContents: ("two", "two", "two")
        )

        let first = try fingerprintService(fileSystem: firstFileSystem).sessionInputFingerprint()
        let second = try fingerprintService(fileSystem: secondFileSystem).sessionInputFingerprint()

        #expect(first == second)
    }

    @Test("credential 파일을 실제 분석 입력으로 지정하면 조용히 누락하지 않는다")
    func rejectsSensitiveConfiguredInput() throws {
        let fileSystem = fingerprintFileSystem(source: "struct App {}", indexUnit: "one")
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        configuration.baselinePath = "auth.json"
        let service = CartographService(
            configuration: configuration,
            environment: CartographEnvironment(
                fileSystem: fileSystem,
                indexProviderOverride: StaticIndexProvider(makeSnapshot())
            )
        )

        do {
            _ = try service.sessionInputFingerprint()
            Issue.record("민감한 분석 입력은 거부되어야 한다")
        } catch let error as AnalysisSessionError {
            #expect(error == .sensitiveInput)
        } catch {
            Issue.record("예상하지 못한 오류: \(error)")
        }
    }

    @Test("이름이 .env. 로 시작하는 탐색 소스는 지문을 막지 않고 내용 대신 파일 상태로 편집을 잡는다")
    func discoveredSensitiveSourceIsFingerprintedByStamp() throws {
        let root = try LocalFileSystem().realPath(at: makeTemporaryProject())
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = ReadPathRecordingFileSystem()
        let source = root + "/App.swift"
        let secret = root + "/Config/.env.swift"
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "let token = \"one\"", to: secret)
        let service = makeLocalService(fileSystem: fileSystem, project: root, source: source)

        let first = try service.sessionInputFingerprint()
        #expect(!fileSystem.readPaths.contains(secret))

        // 같은 inode·크기에 수정 시각을 나노초까지 되돌린 제자리 편집도 ctime 으로 드러나야 한다.
        var original = stat()
        #expect(stat(secret, &original) == 0)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: secret))
        try handle.write(contentsOf: Data("let token = \"two\"".utf8))
        try handle.close()
        let times = [original.st_atimespec, original.st_mtimespec]
        #expect(times.withUnsafeBufferPointer { utimensat(AT_FDCWD, secret, $0.baseAddress, 0) } == 0)
        #expect(try service.sessionInputFingerprint() != first)
        #expect(!fileSystem.readPaths.contains(secret))
    }

    @Test("비밀 이름 파일을 가리키는 소스 링크도 지문을 막지 않고 대상 편집을 잡는다")
    func linkedSensitiveSourceIsFingerprintedByStamp() throws {
        let root = try LocalFileSystem().realPath(at: makeTemporaryProject())
        let outside = try LocalFileSystem().realPath(at: makeTemporaryProject())
        defer {
            try? FileManager.default.removeItem(atPath: root)
            try? FileManager.default.removeItem(atPath: outside)
        }
        let fileSystem = ReadPathRecordingFileSystem()
        let source = root + "/App.swift"
        let link = root + "/Pinned.swift"
        let target = outside + "/secret.pem"
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "-----BEGIN PRIVATE KEY-----", to: target)
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
        let service = makeLocalService(fileSystem: fileSystem, project: root, source: source)

        let first = try service.sessionInputFingerprint()
        #expect(fileSystem.readPaths.allSatisfy { $0 != link && $0 != target })

        try fileSystem.write(text: "-----BEGIN PRIVATE KEY----- changed", to: target)
        #expect(try service.sessionInputFingerprint() != first)
        #expect(fileSystem.readPaths.allSatisfy { $0 != link && $0 != target })
    }

    @Test("비밀 이름 소스에서 컴파일러가 지은 인덱스 유닛도 지문을 막지 않고 내용 대신 파일 상태로 편집을 잡는다")
    func sensitiveNamedIndexUnitIsFingerprintedByStamp() throws {
        let root = try LocalFileSystem().realPath(at: makeTemporaryProject())
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = ReadPathRecordingFileSystem()
        let source = root + "/App.swift"
        // 파일별(non-WMO) 컴파일은 `Config/.env.swift` 의 유닛 이름을 출력 오브젝트 `.env.o` 에서 짓는다.
        let unit = root + "/index-store/v5/units/.env.o-1LETMVWRBK6GM"
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "unit-one", to: unit)
        let service = makeLocalService(fileSystem: fileSystem, project: root, source: source)

        let first = try service.sessionInputFingerprint()
        try fileSystem.write(text: "unit-two", to: unit)

        #expect(try service.sessionInputFingerprint() != first)
        #expect(!fileSystem.readPaths.contains(unit))
    }

    @Test("비밀 이름 탐색 소스가 있어도 세션을 만들고 그 파일을 고치면 새 세대를 준비한다")
    func sessionStartsWithDiscoveredSensitiveSource() throws {
        let root = try LocalFileSystem().realPath(at: makeTemporaryProject())
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = ReadPathRecordingFileSystem()
        let source = root + "/App.swift"
        let secret = root + "/Config/.env.swift"
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "let token = \"one\"", to: secret)

        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: source)
        )
        let generation = try session.status().generation
        try fileSystem.write(text: "let token = \"two\"", to: secret)

        #expect(try session.status().generation == generation + 1)
    }

    @Test("실제 파일 읽기 계측은 모든 Clang 확장자를 기록한다", arguments: ["m", "mm", "h"])
    func contentReadCounterCoversClangSources(extensionName: String) throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App." + extensionName
        try fileSystem.write(text: "int value;", to: source)

        _ = try fileSystem.readData(at: source)

        #expect(fileSystem.contentReadBytes == "int value;".utf8.count)
        #expect(fileSystem.contentReadPaths == [source])
        fileSystem.resetContentReads()
        #expect(fileSystem.contentReadBytes == 0)
        #expect(fileSystem.contentReadPaths.isEmpty)
    }

    @Test("같은 stamp의 상태 조회는 읽기를 건너뛰고 명시적 refresh만 Clang 소스를 다시 확인한다",
        arguments: ["m", "mm", "h"])
    func cachedFingerprintSkipsWarmContentReads(extensionName: String) throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App." + extensionName
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: source)
        )

        fileSystem.resetContentReads()
        _ = try session.status()
        #expect(fileSystem.contentReadBytes == 0)
        #expect(fileSystem.contentReadPaths.isEmpty)

        fileSystem.resetContentReads()
        _ = try session.refresh()
        // 지문 캐시는 재사용해도 명시적 새로고침은 소스 접근 가능성을 다시 검증한다.
        // Clang 파일을 건너뛰면 읽을 수 없는 인덱스를 완전한 것으로 오인할 수 있다.
        #expect(fileSystem.contentReadBytes == "struct App {}".utf8.count)
        #expect(fileSystem.contentReadPaths == [source])
    }

    @Test("mtime를 복원한 내용 변경은 ctime stamp를 바꿔 다시 읽는다", arguments: ["m", "h"])
    func sameModificationDateStillInvalidatesCachedDigest(extensionName: String) throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App." + extensionName
        try fileSystem.write(text: "struct App {}", to: source)
        let service = makeLocalService(fileSystem: fileSystem, project: root, source: source)
        let session = try AnalysisSession(service: service)
        let before = try session.status()
        let originalDate = fileSystem.modificationDate(at: source)

        try fileSystem.write(text: "struct App { let value: Int }", to: source)
        if let originalDate {
            try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: source)
        }
        fileSystem.resetContentReads()
        let after = try session.status()

        #expect(after.generation == before.generation + 1)
        #expect(after.fingerprint != before.fingerprint)
        #expect(fileSystem.contentReadBytes > 0)
    }

    @Test("내용이 같아도 소스 수정 시각이 바뀌면 신선도 메타데이터를 다시 계산한다")
    func sourceTimestampChangeInvalidatesFreshness() throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App.m"
        try fileSystem.write(text: "struct App {}", to: source)
        let session = try AnalysisSession(service: makeLocalService(
            fileSystem: fileSystem, project: root, source: source
        ))
        let before = try session.status()
        let date = try #require(fileSystem.modificationDate(at: source))
        try FileManager.default.setAttributes([.modificationDate: date.addingTimeInterval(10)],
            ofItemAtPath: source)
        let after = try session.status()
        #expect(after.generation == before.generation + 1)
        #expect(after.fingerprint != before.fingerprint)
    }

    @Test("파일 이름 변경·삭제·추가는 캐시 항목과 지문을 갱신한다")
    func fileSetChangesInvalidateCachedDigest() throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App.m"
        let renamed = root + "/Renamed.m"
        try fileSystem.write(text: "struct App {}", to: source)
        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: source)
        )
        var generation = try session.status().generation

        try FileManager.default.moveItem(atPath: source, toPath: renamed)
        fileSystem.resetContentReads()
        generation += 1
        #expect(try session.status().generation == generation)
        #expect(fileSystem.contentReadBytes > 0)

        try FileManager.default.removeItem(atPath: renamed)
        fileSystem.resetContentReads()
        generation += 1
        #expect(try session.status().generation == generation)
        #expect(fileSystem.contentReadBytes == 0)

        try fileSystem.write(text: "struct NewApp {}", to: root + "/New.m")
        fileSystem.resetContentReads()
        generation += 1
        #expect(try session.status().generation == generation)
        #expect(fileSystem.contentReadBytes > 0)
    }

    @Test("권한 stamp가 바뀌면 같은 내용이어도 cache digest를 재검증한다")
    func permissionStampInvalidatesCachedDigest() throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App.m"
        try fileSystem.write(text: "struct App {}", to: source)
        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: source)
        )

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source)
        fileSystem.resetContentReads()
        _ = try session.refresh()
        #expect(fileSystem.contentReadBytes > 0)
    }

    @Test("stamp를 제공하지 않는 파일 시스템은 warm refresh에서도 내용을 확인한다")
    func unstampedFileSystemStillHashesContent() throws {
        let root = "/p"
        let backing = InMemoryFileSystem(currentDirectoryPath: root, files: [
            "/p/App.m": "struct App {}",
            "/p/index-store/v5/units/App-unit": "unit",
        ])
        let fileSystem = CountingUnstampedFileSystem(backing: backing)
        let session = try AnalysisSession(service: makeLocalService(
            fileSystem: fileSystem, project: root, source: "/p/App.m"
        ))

        fileSystem.resetContentReads()
        _ = try session.refresh()
        #expect(fileSystem.contentReadBytes > 0)

        let before = try session.status()
        try backing.write(text: "struct App { let value: Int }", to: "/p/App.m")
        fileSystem.resetContentReads()
        let after = try session.status()
        #expect(after.generation == before.generation + 1)
        #expect(after.fingerprint != before.fingerprint)
        #expect(fileSystem.contentReadBytes > 0)
    }

    @Test("중첩 저장소 경계만 바뀌어도 세대가 갱신되고 그대로인 warm 조회는 재열거하지 않는다")
    func nestedRepositoryBoundaryInvalidatesCachedWalk() throws {
        let root = try makeTemporaryProject()
        defer {
            do { try FileManager.default.removeItem(atPath: root) }
            catch { Issue.record("임시 프로젝트 정리 실패: \(error)") }
        }
        let fs = CountingLocalFileSystem()
        let source = root + "/App.m"
        let nested = root + "/Nested/Other.m"
        try fs.write(text: "struct App {}", to: source)
        try fs.write(text: "struct Other {}", to: nested)
        let service = makeLocalService(fileSystem: fs, project: root, source: source)
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        let firstSnapshot = try service.sessionInputFingerprint()
        let stamp = fs.fingerprintStamp(at: nested)

        try fs.write(text: "gitdir: /nonexistent", to: root + "/Nested/.git")
        let nestedRepository = try session.status()
        #expect(nestedRepository.generation == first.generation + 1)
        #expect(nestedRepository.fingerprint != first.fingerprint)
        #expect(try service.sessionInputFingerprint() != firstSnapshot)
        #expect(fs.fingerprintStamp(at: nested) == stamp)
        let enumerations = fs.directoryEnumerations
        #expect(try session.status().generation == nestedRepository.generation)
        #expect(fs.directoryEnumerations == enumerations)

        try FileManager.default.removeItem(atPath: root + "/Nested/.git")
        #expect(try session.status().generation == nestedRepository.generation + 1)
    }

    @Test("끊어진 중첩 .git 링크의 대상 생성도 부모 디렉터리 변경 없이 새 경계로 인식한다")
    func brokenRepositoryMarkerLinkCannotHideNewBoundary() throws {
        let parent = try makeTemporaryProject()
        defer {
            do { try FileManager.default.removeItem(atPath: parent) }
            catch { Issue.record("임시 프로젝트 정리 실패: \(error)") }
        }
        let root = parent + "/project"
        let fs = CountingLocalFileSystem()
        try fs.write(text: "struct App {}", to: root + "/App.m")
        try fs.write(text: "struct Other {}", to: root + "/Nested/Other.m")
        let target = parent + "/git-marker"
        try FileManager.default.createSymbolicLink(atPath: root + "/Nested/.git", withDestinationPath: target)
        let service = makeLocalService(fileSystem: fs, project: root, source: root + "/App.m")
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        let directory = fs.directoryListingStamp(at: root + "/Nested")

        try fs.write(text: "gitdir: /nonexistent", to: target)
        #expect(fs.directoryListingStamp(at: root + "/Nested") == directory)
        #expect(try session.status().generation == first.generation + 1)
    }

    @Test("디렉터리 구조가 그대로면 warm 갱신은 열거를 반복하지 않고 항목이 생기면 다시 훑는다")
    func unchangedStructureSkipsEnumerationOnWarmStatus() throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App.m"
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: source)
        )

        _ = try session.status()
        let settled = fileSystem.directoryEnumerations
        _ = try session.status()
        // 디렉터리 지문이 전부 그대로면 목록·글롭 대조·열거를 재사용한다.
        #expect(fileSystem.directoryEnumerations == settled)

        try fileSystem.write(text: "struct New {}", to: root + "/New.m")
        _ = try session.status()
        // 상위 디렉터리 지문이 바뀌었으므로 탐색을 다시 수행해 새 파일을 본다.
        #expect(fileSystem.directoryEnumerations > settled)
    }

    @Test("열거에 실패한 디렉터리의 지문도 감시해 읽을 수 있게 되면 다시 탐색한다")
    func unwalkableDirectoryIsWatchedForChanges() throws {
        let root = try makeTemporaryProject()
        let locked = root + "/Locked"
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
            try? FileManager.default.removeItem(atPath: root)
        }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App.m"
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "struct Hidden {}", to: locked + "/Hidden.m")
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        // 소유자에게도 읽기·진입이 없으면 opendir 이 실패해 디렉터리가 탐색에서 빠진다.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)

        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: source)
        )
        let first = try session.status()

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
        let second = try session.status()
        // 권한 회복은 디렉터리의 mode·ctime 을 바꾼다 — 실패한 디렉터리도 지문을
        // 남겨 두었으므로 이 변경이 세대를 움직이고 새 탐색이 Hidden.m 을 본다.
        #expect(second.generation == first.generation + 1)
    }

    @Test("같은 파일을 가리켜 버려진 심볼릭 링크도 지문으로 감시해 재지정을 잡는다")
    func discardedLinkRetargetInvalidatesWalk() throws {
        let parent = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        let root = parent + "/root"
        let other = parent + "/other"
        let mid = parent + "/mid"
        let fileSystem = CountingLocalFileSystem()
        try fileSystem.write(text: "struct App {}", to: root + "/F.m")
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        try fileSystem.write(text: "struct Other {}", to: other + "/F.m")
        // mid 는 root 를 가리키는 링크다 — l.m 은 mid 를 경유해 F.m 과 같은 파일을
        // 가리키므로 탐색 결과에는 들어가지 않고 버려진다.
        try FileManager.default.createSymbolicLink(atPath: mid, withDestinationPath: root)
        try FileManager.default.createSymbolicLink(atPath: root + "/l.m", withDestinationPath: mid + "/F.m")
        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: root + "/F.m")
        )
        let first = try session.status()

        // mid 를 other 로 옮기면 l.m 은 다른 파일을 가리킨다. l.m 의 항목 자체와
        // root 의 구성은 그대로이므로, 버려진 링크의 지문이 없으면 이 변화가
        // 어떤 디렉터리 지문에도 드러나지 않는다.
        try FileManager.default.removeItem(atPath: mid)
        try FileManager.default.createSymbolicLink(atPath: mid, withDestinationPath: other)
        let second = try session.status()
        #expect(second.generation == first.generation + 1)
    }

    @Test("따라가지 않은 루트 밖 디렉터리 링크도 감시해 루트 안으로 재지정하면 새 세대와 한계를 만든다")
    func externalDirectoryLinkRetargetInvalidatesWalk() throws {
        let parent = try makeTemporaryProject()
        defer {
            do { try FileManager.default.removeItem(atPath: parent) } catch {
                Issue.record("임시 디렉터리를 지우지 못했다: \(error)")
            }
        }
        let root = parent + "/root"
        let outside = parent + "/outside"
        let mid = parent + "/mid"
        let fileSystem = CountingLocalFileSystem()
        try fileSystem.write(text: "struct App {}", to: root + "/F.m")
        try fileSystem.write(text: "struct Inner {}", to: root + "/Inner/G.m")
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        try fileSystem.write(text: "struct Outside {}", to: outside + "/X.m")
        // vendor 는 mid 를 거쳐 루트 밖을 가리킨다. mid 만 바꾸면 루트의 디렉터리 구성은 그대로다.
        try FileManager.default.createSymbolicLink(atPath: mid, withDestinationPath: outside)
        try FileManager.default.createSymbolicLink(atPath: root + "/vendor", withDestinationPath: mid)
        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: root + "/F.m")
        )
        let first = try session.status()
        #expect(first.limitations.contains { $0.hasPrefix("symlinked-directories-outside-root: 1 ") })
        // 구조가 그대로면 링크 지문만 확인하고 탐색 결과를 재사용한다.
        let settled = fileSystem.directoryEnumerations
        #expect(try session.status().generation == first.generation)
        #expect(fileSystem.directoryEnumerations == settled)

        // mid 를 루트 안 Inner 로 옮기면 vendor 는 이미 본 디렉터리를 가리킨다. 탐색한 소스 목록은 같아도
        // 따라가지 않은 링크가 사라졌으므로 세대가 바뀌어야 낡은 한계를 다시 싣지 않는다.
        try FileManager.default.removeItem(atPath: mid)
        try FileManager.default.createSymbolicLink(atPath: mid, withDestinationPath: root + "/Inner")
        let second = try session.status()
        #expect(second.generation == first.generation + 1)
        #expect(!second.limitations.contains { $0.hasPrefix("symlinked-directories-outside-root:") })
    }

    @Test("이미 걸은 디렉터리를 가리키는 링크가 바깥 홉의 재지정으로 루트 밖을 가리키면 새 세대와 한계를 만든다")
    func revisitedLinkRetargetThroughOutsideHopInvalidatesWalk() throws {
        let parent = try makeTemporaryProject()
        defer {
            do { try FileManager.default.removeItem(atPath: parent) } catch {
                Issue.record("임시 디렉터리를 지우지 못했다: \(error)")
            }
        }
        let root = parent + "/root"
        let outside = parent + "/outside"
        let mid = parent + "/mid"
        let fileSystem = CountingLocalFileSystem()
        try fileSystem.write(text: "struct App {}", to: root + "/F.m")
        try fileSystem.write(text: "struct Shared {}", to: root + "/Shared/S.m")
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        try fileSystem.write(text: "struct Outside {}", to: outside + "/X.m")
        // 탐색은 `Shared` 를 `Alias` 보다 먼저 걷는다. `Alias` 는 루트 밖 홉 mid 를 거쳐 이미 걸은 `Shared` 를 가리키므로
        // 걷지 않는다. mid 만 바꾸면 루트의 디렉터리 구성도, `Alias` 아래 `.git` 유무도 그대로다.
        try FileManager.default.createSymbolicLink(atPath: mid, withDestinationPath: root + "/Shared")
        try FileManager.default.createSymbolicLink(atPath: root + "/Alias", withDestinationPath: mid)
        let service = makeLocalService(fileSystem: fileSystem, project: root, source: root + "/F.m")
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        #expect(!first.limitations.contains { $0.hasPrefix("symlinked-directories-outside-root:") })

        try FileManager.default.removeItem(atPath: mid)
        try FileManager.default.createSymbolicLink(atPath: mid, withDestinationPath: outside)
        let second = try session.status()
        #expect(second.generation == first.generation + 1)
        #expect(second.limitations.contains { $0.hasPrefix("symlinked-directories-outside-root: 1 ") })
        #expect(second.limitations == (try AnalysisSession(service: service).status().limitations))
    }

    @Test("목록에 든 링크의 종류가 바뀌거나 걸은 디렉터리 링크가 대상을 잃으면 다시 걷고 낡은 경계를 남기지 않으며 그 뒤로는 탐색을 재사용한다")
    func linkKindChangesRefreshWalkWithoutStaleBoundaryOrRewalkLoop() throws {
        let root = try makeTemporaryProject()
        defer {
            do { try FileManager.default.removeItem(atPath: root) } catch {
                Issue.record("임시 디렉터리를 지우지 못했다: \(error)")
            }
        }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App.m"
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        // `.swiftpm` 은 탐색이 걷지 않지만 제외 글롭에는 없다. 아래 두 링크로만 그 안에 닿는다. `Dep` 의 대상은 소스 없이
        // `.git` 만 있는 저장소 루트라, 대상이 사라져도 지문에서 바뀌는 것은 경계뿐이다.
        try fileSystem.write(text: "data", to: root + "/.swiftpm/out")
        try fileSystem.write(text: "gitdir: /nonexistent", to: root + "/.swiftpm/dep/.git")
        try FileManager.default.createSymbolicLink(atPath: root + "/Out", withDestinationPath: ".swiftpm/out")
        try FileManager.default.createSymbolicLink(atPath: root + "/Dep", withDestinationPath: ".swiftpm/dep")
        let service = makeLocalService(fileSystem: fileSystem, project: root, source: source)
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        #expect(first.limitations.contains { $0.hasPrefix("source-discovery-exclusions: 1 ") })

        // 파일을 가리키던 링크의 대상이 소스가 든 디렉터리로 바뀐다. 루트 목록과 걸은 디렉터리의 지문은 그대로다.
        try fileSystem.removeItem(at: root + "/.swiftpm/out")
        try fileSystem.write(text: "struct X {}", to: root + "/.swiftpm/out/X.m")
        let directoryTarget = try session.status()
        let freshDirectoryTarget = try AnalysisSession(service: service).status()
        #expect(directoryTarget.generation == first.generation + 1)
        #expect(directoryTarget.fingerprint == freshDirectoryTarget.fingerprint)
        #expect(directoryTarget.limitations == freshDirectoryTarget.limitations)

        // 걸은 디렉터리 링크가 대상을 잃는다. 열거할 수 없게 된 그 디렉터리의 이전 목록에서 `.git` 을 다시 읽으면 안 된다.
        try fileSystem.removeItem(at: root + "/.swiftpm/dep")
        let lostTarget = try session.status()
        let freshLostTarget = try AnalysisSession(service: service).status()
        #expect(lostTarget.generation == directoryTarget.generation + 1)
        #expect(lostTarget.fingerprint == freshLostTarget.fingerprint)
        #expect(lostTarget.limitations == freshLostTarget.limitations)
        #expect(!lostTarget.limitations.contains { $0.hasPrefix("source-discovery-exclusions:") })

        // 그 뒤 구조가 그대로면 탐색 결과를 재사용한다. 대상을 잃은 링크를 걸은 결과를 낡은 지문으로 저장하면 매번 다시 걷는다.
        let settled = fileSystem.directoryEnumerations
        #expect(try session.status().generation == lostTarget.generation)
        #expect(fileSystem.directoryEnumerations == settled)
    }

    @Test("지문을 얻지 못하게 된 디렉터리의 이전 목록에서 경계를 다시 읽지 않는다")
    func directoryWithoutStampDoesNotReuseItsOldListing() throws {
        let root = try makeTemporaryProject()
        defer {
            do { try FileManager.default.removeItem(atPath: root) } catch {
                Issue.record("임시 디렉터리를 지우지 못했다: \(error)")
            }
        }
        let fileSystem = StamplessDirectoryFileSystem()
        try fileSystem.write(text: "struct App {}", to: root + "/App.m")
        try fileSystem.write(text: "struct Other {}", to: root + "/Nested/Other.m")
        try fileSystem.write(text: "gitdir: /nonexistent", to: root + "/Nested/.git")
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        let service = makeLocalService(fileSystem: fileSystem, project: root, source: root + "/App.m")
        let session = try AnalysisSession(service: service)
        let first = try session.status()
        #expect(first.limitations.contains { $0.hasPrefix("source-discovery-exclusions: 1 ") })

        // 대상을 잃은 링크처럼 그 디렉터리의 지문을 더는 얻지 못한다. 캐시는 이전 목록을 남겨 두면 안 된다.
        fileSystem.hideStamps(ofComponent: "Nested")
        try fileSystem.removeItem(at: root + "/Nested/.git")
        let second = try session.status()
        let fresh = try AnalysisSession(service: service).status()
        #expect(second.generation == first.generation + 1)
        #expect(second.fingerprint == fresh.fingerprint)
        #expect(second.limitations == fresh.limitations)
    }

    @Test("일시적으로 열거에 실패한 디렉터리가 낀 탐색 결과는 캐시하지 않는다")
    func transientEnumerationFailureIsNotCached() throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        // 지문은 정상으로 두고 열거만 실패한다 — 스탬프가 안 바뀌는 일시 오류를
        // 캐시하면 다음 지문이 다시 시도할 기회를 잃는다. 탐색이 realpath 철자로
        // 열거하므로 실패 대상은 마지막 경로 성분으로 맞춘다.
        let locked = root + "/Locked"
        let fileSystem = BlockedEnumerationFileSystem(blockedComponents: ["Locked"])
        try fileSystem.write(text: "struct App {}", to: root + "/App.m")
        try fileSystem.write(text: "struct Hidden {}", to: locked + "/Hidden.m")
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        let session = try AnalysisSession(
            service: makeLocalService(fileSystem: fileSystem, project: root, source: root + "/App.m")
        )
        let first = try session.status()

        // 스탬프는 그대로인 채 열거만 회복된다 — 실패한 탐색이 캐시돼 있으면
        // Hidden.m 이 영구히 빠진 지문이 재생된다.
        fileSystem.unblock()
        let second = try session.status()
        #expect(second.generation == first.generation + 1)
    }

    @Test("경로 필터가 바뀌면 이전 탐색 결과를 재사용하지 않는다")
    func pathFilterChangeInvalidatesWalkedSourceList() throws {
        let root = try makeTemporaryProject()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let fileSystem = CountingLocalFileSystem()
        let source = root + "/App.m"
        let gated = root + "/Gated/Gated.m"
        try fileSystem.write(text: "struct App {}", to: source)
        try fileSystem.write(text: "struct Gated {}", to: gated)
        try fileSystem.write(text: "unit", to: root + "/index-store/v5/units/App-unit")
        let state = FilterSwitchState(fileSystem: fileSystem, project: root, source: source)
        let session = try AnalysisSession(serviceFactory: { state.makeService() })
        let first = try session.status()

        state.excludeGated = false
        let second = try session.status()
        #expect(second.generation == first.generation + 1)

        // 포함으로 전환된 뒤의 지문이 Gated.m 을 추적하고 있어야 한다 — 이전
        // 필터의 탐색 결과를 그대로 돌려주면 이 변경을 지문이 보지 못한다.
        // 제자리 쓰기라 부모 디렉터리 지문은 그대로이고 파일 지문만 바뀐다.
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: gated))
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("struct Gated { let value: Int }".utf8))
        try handle.close()
        let third = try session.status()
        #expect(third.generation == second.generation + 1)
    }

    @Test("같은 세대의 영향·테스트·점검·런타임·질의 응답은 세대를 준비할 때 센 분석 한계를 다시 세지 않는다")
    func sameGenerationReusesPreparedLimitations() throws {
        // 한계 수집은 한 번에 루트 매니페스트를 한 번 읽는다(라이브러리 제품 수). 그 수로 몇 번 셌는지 본다.
        let fileSystem = ReadCountingFileSystem(files: [
            "/p/Package.swift": #"let package = Package(products: [.library(name: "Kit", targets: ["Kit"])])"#,
        ])
        var fingerprint = "first"
        let service = readCountingService(fileSystem, snapshot: makeSnapshot())
        let session = try AnalysisSession(serviceFactory: { service }, inputFingerprintProvider: { fingerprint })
        let prepared = try #require(session.metadata?.limitations)
        #expect(prepared.contains { $0.hasPrefix("public-api-not-retained:") })
        let perGeneration = fileSystem.reads(of: "/p/Package.swift")
        #expect(perGeneration >= 1)

        let impact = try session.impact(symbols: ["Service"])
        let affected = try session.affected(symbols: ["Service"])
        let check = try session.check()
        let runtime = try session.runtimeDiscovery()
        let query = try session.query(symbols: ["App"])
        #expect(fileSystem.reads(of: "/p/Package.swift") == perGeneration)
        for limitations in [impact.limitations, affected.limitations, check.limitations, query.results[0].limitations] {
            #expect(Array(limitations.prefix(prepared.count)) == prepared)
        }
        #expect(Set(prepared).isSubset(of: runtime.limitations))

        // 같은 세대의 답은 캐시 전후로 같고, 세션 밖에서 새로 읽은 문맥의 답과도 같다.
        let fresh = try service.loadContext()
        #expect(try session.check() == service.checkDocument(in: fresh))
        #expect(try session.impact(symbols: ["Service"]) == service.impactDocument(symbols: ["Service"], in: fresh))
        #expect(try session.affected(symbols: ["Service"]) == service.affectedDocument(symbols: ["Service"], in: fresh))
        let afterFresh = fileSystem.reads(of: "/p/Package.swift")

        fingerprint = "second"
        let reloaded = try session.impact(symbols: ["Service"])
        #expect(session.metadata?.generation == 2)
        #expect(reloaded == impact)
        _ = try session.check()
        _ = try session.affected(symbols: ["Service"])
        #expect(fileSystem.reads(of: "/p/Package.swift") == afterFresh + perGeneration)
    }

    @Test("같은 세대의 답은 그 세대가 센 한계를 싣고, 소스를 고쳐 새 세대가 되면 index-staleness 를 다시 센다")
    func newGenerationRecountsStaleness() throws {
        let built = Date(timeIntervalSince1970: 1_000)
        let fileSystem = ReadCountingFileSystem(files: ["/p/App.swift": "", "/p/Service.swift": ""])
        fileSystem.base.setModificationDate(built.addingTimeInterval(-10), for: "/p/App.swift")
        fileSystem.base.setModificationDate(built.addingTimeInterval(-10), for: "/p/Service.swift")
        var snapshot = makeSnapshot()
        snapshot.indexedFileDates = ["/p/App.swift": built, "/p/Service.swift": built]
        var fingerprint = "built"
        let service = readCountingService(fileSystem, snapshot: snapshot)
        let session = try AnalysisSession(serviceFactory: { service }, inputFingerprintProvider: { fingerprint })
        func isStale(_ limitations: [String]) -> Bool { limitations.contains { $0.hasPrefix("index-staleness:") } }
        #expect(!isStale(try session.impact(symbols: ["Service"]).limitations))

        // 편집했지만 세대 지문이 그대로인 동안(재검증 창 안)은 검증한 세대가 답한다. 응답과 세션 봉투가 같은
        // 한계를 싣는다 — 응답만 현재 파일을 다시 세면 한 답 안에 두 세대가 섞인다.
        fileSystem.base.setModificationDate(built.addingTimeInterval(10), for: "/p/Service.swift")
        #expect(!isStale(try session.affected(symbols: ["Service"]).limitations))
        #expect(!isStale(try session.check().limitations))
        #expect(!isStale(try #require(session.metadata).limitations))

        fingerprint = "edited"
        #expect(isStale(try session.impact(symbols: ["Service"]).limitations))
        #expect(session.metadata?.generation == 2)
        #expect(isStale(try #require(session.metadata).limitations))
        #expect(isStale(try session.affected(symbols: ["Service"]).limitations))
        #expect(isStale(try session.check().limitations))
        #expect(isStale(try session.query(symbols: ["App"]).results[0].limitations))
    }

    @Test("같은 세대의 점검은 베이스라인 적용까지 한 번만 하고, 이름 붙인 베이스라인이 없어 실패한 결과는 담지 않는다")
    func sameGenerationCheckIsBuiltOnceWithoutCachingFailures() throws {
        let baselinePath = "/p/team-baseline.json"
        let fileSystem = ReadCountingFileSystem(files: [:])
        let service = readCountingService(fileSystem, snapshot: makeSnapshot(), baselinePath: "team-baseline.json")
        let session = try AnalysisSession(serviceFactory: { service }, inputFingerprintProvider: { "fixed" })
        #expect(throws: CartographError.self) { _ = try session.check() }
        #expect(throws: CartographError.self) { _ = try session.check() }

        // 파일이 생기면 같은 세대에서도 지난 실패가 아니라 그 파일을 읽은 답이 돌아온다.
        try fileSystem.write(text: Self.emptyBaseline, to: baselinePath)
        let first = try session.check()
        #expect(fileSystem.reads(of: baselinePath) == 1)
        #expect(try session.check() == first)
        #expect(try session.check() == first)
        #expect(fileSystem.reads(of: baselinePath) == 1)
        #expect(first == (try service.checkDocument(in: service.loadContext())))
    }

    @Test("세션 밖에서 직접 만든 문맥은 지금처럼 요청마다 현재 파일 상태로 한계와 점검을 센다")
    func directContextKeepsCountingPerRequest() throws {
        let built = Date(timeIntervalSince1970: 1_000)
        let fileSystem = ReadCountingFileSystem(files: [
            "/p/Package.swift": "", "/p/App.swift": "", "/p/Service.swift": "",
            "/p/.cartograph-baseline.json": Self.emptyBaseline,
        ])
        fileSystem.base.setModificationDate(built.addingTimeInterval(-10), for: "/p/Service.swift")
        var snapshot = makeSnapshot()
        snapshot.indexedFileDates = ["/p/App.swift": built, "/p/Service.swift": built]
        let service = readCountingService(fileSystem, snapshot: snapshot)
        let context = try service.loadContext()
        let manifestReads = fileSystem.reads(of: "/p/Package.swift")
        _ = try service.impactDocument(symbols: ["Service"], in: context)
        _ = try service.affectedDocument(symbols: ["Service"], in: context)
        _ = try service.checkDocument(in: context)
        _ = try service.checkDocument(in: context)
        #expect(fileSystem.reads(of: "/p/Package.swift") == manifestReads + 4)
        #expect(fileSystem.reads(of: "/p/.cartograph-baseline.json") == 2)

        fileSystem.base.setModificationDate(built.addingTimeInterval(10), for: "/p/Service.swift")
        #expect(try service.impactDocument(symbols: ["Service"], in: context).limitations
            .contains { $0.hasPrefix("index-staleness:") })
    }

    @Test("세대 캐시는 값 복사만 공유하고, Core Data 보강처럼 새로 만든 문맥은 기본 세대의 한계를 쓰지 않는다")
    func generationCacheStaysWithItsContext() throws {
        let built = Date(timeIntervalSince1970: 1_000)
        let fileSystem = ReadCountingFileSystem(files: ["/p/Package.swift": "", "/p/Service.swift": ""])
        fileSystem.base.setModificationDate(built.addingTimeInterval(10), for: "/p/Service.swift")
        var snapshot = makeSnapshot()
        snapshot.indexedFileDates = ["/p/Service.swift": built]
        let service = readCountingService(fileSystem, snapshot: snapshot)
        let generation = try service.loadContext().bindingGenerationCache()
        let before = fileSystem.reads(of: "/p/Package.swift")
        let base = try service.impactDocument(symbols: ["Service"], in: generation)
        _ = try service.impactDocument(symbols: ["Service"], in: generation.bindingRuntimeInputFingerprint("captured"))
        #expect(fileSystem.reads(of: "/p/Package.swift") == before + 1)
        #expect(base.limitations.contains { $0.hasPrefix("index-staleness:") })

        // 보강 문맥은 기본 문맥의 값을 바탕으로 새로 만든다(`augmentedCoreDataContext`). 신선한 보충 파일의
        // 시각을 싣게 해, 기본 세대 값을 빌려 쓰면 낡았다고 말하는 것으로 드러나게 한다.
        var augmentedSnapshot = generation.snapshot
        augmentedSnapshot.indexedFileDates = ["/p/Service.swift": built.addingTimeInterval(20)]
        let augmented = AnalysisContext(snapshot: augmentedSnapshot, runtimeFiles: generation.runtimeFiles,
            supplementalRuntimeSourcePaths: ["/p/Service.swift"])
        let supplemented = try service.impactDocument(symbols: ["Service"], in: augmented)
        _ = try service.impactDocument(symbols: ["Service"], in: augmented)
        #expect(!supplemented.limitations.contains { $0.hasPrefix("index-staleness:") })
        #expect(fileSystem.reads(of: "/p/Package.swift") == before + 3)
        #expect(try service.impactDocument(symbols: ["Service"], in: generation) == base)
    }

    @Test("세대 한계는 스토어 시각과 그래프 전달 여부가 같을 때만 재사용하고, 세대 캐시가 없는 문맥은 매번 센다")
    func generationLimitationsKeyOnStoreDateAndGraph() {
        // 스토어 루트 시각은 세대 지문 밖이다. 세대 안에서 그것이 바뀌면 다시 세야 신선도 비교 기준이 맞는다.
        let generation = AnalysisContext(snapshot: makeSnapshot()).bindingGenerationCache()
        let direct = AnalysisContext(snapshot: makeSnapshot())
        var made = 0
        func limitations(_ context: AnalysisContext, _ seconds: Double?, graph: Bool = true) -> [String] {
            context.generationLimitations(
                storeDate: seconds.map(Date.init(timeIntervalSince1970:)), hasSymbolGraph: graph
            ) {
                made += 1
                return ["made-\(made)"]
            }
        }
        #expect(limitations(generation, 1) == ["made-1"])
        #expect(limitations(generation, 1) == ["made-1"])
        #expect(limitations(generation, 2) == ["made-2"])
        #expect(limitations(generation, 2, graph: false) == ["made-3"])
        #expect(limitations(generation, nil, graph: false) == ["made-4"])
        #expect(limitations(generation, nil, graph: false) == ["made-4"])
        #expect(limitations(direct, 1) == ["made-5"])
        #expect(limitations(direct, 1) == ["made-6"])
    }

    private func readCountingService(
        _ fileSystem: ReadCountingFileSystem, snapshot: IndexSnapshot, baselinePath: String? = nil
    ) -> CartographService {
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        configuration.baselinePath = baselinePath
        return CartographService(
            configuration: configuration,
            environment: CartographEnvironment(
                fileSystem: fileSystem, indexProviderOverride: StaticIndexProvider(snapshot)
            )
        )
    }

    private func makeSession(_ state: SessionState) throws -> AnalysisSession {
        try AnalysisSession(
            serviceFactory: { try state.makeService() },
            inputFingerprintProvider: { try state.nextFingerprint() }
        )
    }

    private func makeTemporaryProject() throws -> String {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cartograph-session-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return root
    }

    private func makeLocalService(fileSystem: any FileSystem, project: String, source: String) -> CartographService {
        var configuration = CartographConfiguration.default
        configuration.projectPath = project
        configuration.indexStorePath = project + "/index-store"
        var builder = SnapshotBuilder(path: source)
        builder.symbol("App", kind: .structType, path: source)
        return CartographService(
            configuration: configuration,
            environment: CartographEnvironment(
                fileSystem: fileSystem,
                indexProviderOverride: StaticIndexProvider(builder.build())
            )
        )
    }

    private func makeSnapshot(extra: String? = nil) -> IndexSnapshot {
        var builder = SnapshotBuilder(path: "/p/App.swift")
        builder.symbol("App", kind: .structType, attributes: [.entryPoint])
        builder.symbol("Service", kind: .function, path: "/p/Service.swift")
        builder.reference(from: "App", to: "Service", kind: .call)
        if let extra {
            builder.symbol(extra, kind: .function, path: "/p/Extra.swift")
            builder.reference(from: "App", to: extra, kind: .call)
        }
        return builder.build()
    }

    /// 읽을 수 있는 빈 베이스라인. `fingerprintService` 는 베이스라인에 이름을 붙이므로 질의까지 하는 테스트는
    /// 이 파일을 둔다 — 이름 붙인 베이스라인은 없으면 읽는 자리가 실패한다. `fingerprintFileSystem` 의 기본 내용은
    /// 지문 바이트만 바꾸려는 값이라 베이스라인으로 읽히지 않는다.
    private static let emptyBaseline = #"{"fingerprints":[],"generatedBy":"cartograph","version":1}"#

    private func fingerprintService(fileSystem: InMemoryFileSystem) -> CartographService {
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        configuration.indexStorePath = "/p/index-store"
        configuration.baselinePath = ".cartograph-baseline.json"
        configuration.externalRetentionsPath = ".isthmus/retentions.json"
        return CartographService(
            configuration: configuration,
            environment: CartographEnvironment(
                fileSystem: fileSystem,
                indexProviderOverride: StaticIndexProvider(makeSnapshot())
            )
        )
    }

    private func fingerprintFileSystem(
        source: String?,
        sourcePath: String = "/p/App.swift",
        indexUnit: String,
        includeBaseline: Bool = false,
        baseline: String = "{\"fingerprints\":[]}",
        configuration: String = "level: symbol\n",
        externalRetentions: String = "{\"format\":\"external-retentions\",\"version\":0,\"retentions\":[]}",
        sensitiveContents: (env: String, auth: String, secrets: String)? = nil
    ) -> InMemoryFileSystem {
        var files: [String: String] = [
            "/p/.cartograph.yml": configuration,
            "/p/.isthmus/retentions.json": externalRetentions,
            "/p/index-store/v5/units/unit-1": indexUnit,
        ]
        if let source { files[sourcePath] = source }
        if includeBaseline { files["/p/.cartograph-baseline.json"] = baseline }
        if let sensitiveContents {
            files["/p/.env"] = sensitiveContents.env
            files["/p/auth.json"] = sensitiveContents.auth
            files["/p/secrets.json"] = sensitiveContents.secrets
        }
        return InMemoryFileSystem(currentDirectoryPath: "/p", files: files)
    }
}

private final class SessionState: @unchecked Sendable {
    private let lock = NSLock()
    var fingerprint: String = "first"
    var fingerprintValues: [String] = []
    var snapshot: IndexSnapshot
    var factoryShouldFail = false
    var fingerprintShouldFail = false
    private(set) var factoryCount = 0
    private(set) var indexLoadCount = 0

    init(snapshot: IndexSnapshot) {
        self.snapshot = snapshot
    }

    func nextFingerprint() throws -> String {
        try lock.withLock {
            if fingerprintShouldFail { throw SessionFingerprintError.failed }
            if !fingerprintValues.isEmpty { return fingerprintValues.removeFirst() }
            return fingerprint
        }
    }

    func makeService() throws -> CartographService {
        try lock.withLock {
            factoryCount += 1
            if factoryShouldFail { throw SessionFactoryError.failed }
            let provider = CountingSessionIndexProvider(snapshot: snapshot) { [weak self] in
                self?.incrementIndexLoad()
            }
            var configuration = CartographConfiguration.default
            configuration.projectPath = "/p"
            return CartographService(
                configuration: configuration,
                environment: CartographEnvironment(
                    fileSystem: InMemoryFileSystem(), indexProviderOverride: provider
                )
            )
        }
    }

    private func incrementIndexLoad() {
        lock.withLock { indexLoadCount += 1 }
    }
}

private enum SessionFactoryError: Error {
    case failed
}

private enum SessionFingerprintError: Error {
    case failed
}

/// 서비스 공장이 내놓는 설정의 경로 필터를 세션 도중 바꾼다.
private final class FilterSwitchState: @unchecked Sendable {
    private let lock = NSLock()
    let fileSystem: CountingLocalFileSystem
    let project: String
    let source: String
    let snapshot: IndexSnapshot
    var excludeGated = true

    init(fileSystem: CountingLocalFileSystem, project: String, source: String) {
        self.fileSystem = fileSystem
        self.project = project
        self.source = source
        var builder = SnapshotBuilder(path: source)
        builder.symbol("App", kind: .structType, path: source)
        snapshot = builder.build()
    }

    func makeService() -> CartographService {
        lock.withLock {
            var configuration = CartographConfiguration.default
            configuration.projectPath = project
            configuration.indexStorePath = project + "/index-store"
            if excludeGated {
                configuration.exclude = [GlobPattern("Gated/**")]
            }
            return CartographService(
                configuration: configuration,
                environment: CartographEnvironment(
                    fileSystem: fileSystem,
                    indexProviderOverride: StaticIndexProvider(snapshot)
                )
            )
        }
    }
}

private final class FactoryReloadState: @unchecked Sendable {
    private let lock = NSLock()
    let fileSystem: InMemoryFileSystem
    var snapshot: IndexSnapshot
    private(set) var factoryCount = 0
    private(set) var indexLoadCount = 0

    init(fileSystem: InMemoryFileSystem, snapshot: IndexSnapshot) {
        self.fileSystem = fileSystem
        self.snapshot = snapshot
    }

    func makeService() -> CartographService {
        lock.withLock {
            factoryCount += 1
            var configuration = CartographConfiguration.default
            configuration.projectPath = "/p"
            return CartographService(
                configuration: configuration,
                environment: CartographEnvironment(
                    fileSystem: fileSystem,
                    indexProviderOverride: DynamicSessionIndexProvider(owner: self)
                )
            )
        }
    }

    func currentSnapshot() -> IndexSnapshot {
        lock.withLock { snapshot }
    }

    func recordIndexLoad() {
        lock.withLock { indexLoadCount += 1 }
    }
}

private final class DynamicSessionIndexProvider: IndexProviding, @unchecked Sendable {
    private weak var owner: FactoryReloadState?

    init(owner: FactoryReloadState) {
        self.owner = owner
    }

    func loadSnapshot() throws -> IndexSnapshot {
        guard let owner else { return IndexSnapshot() }
        owner.recordIndexLoad()
        return owner.currentSnapshot()
    }
}

private final class CountingSessionIndexProvider: IndexProviding, @unchecked Sendable {
    private let snapshot: IndexSnapshot
    private let onLoad: @Sendable () -> Void

    init(snapshot: IndexSnapshot, onLoad: @escaping @Sendable () -> Void) {
        self.snapshot = snapshot
        self.onLoad = onLoad
    }

    func loadSnapshot() throws -> IndexSnapshot {
        onLoad()
        return snapshot
    }
}

private final class CountingLocalFileSystem: FileSystem, @unchecked Sendable {
    private let base = LocalFileSystem()
    private let lock = NSLock()
    private(set) var contentReadBytes = 0
    private(set) var contentReadPaths: [String] = []
    private(set) var directoryEnumerations = 0

    func realPath(at path: String) throws -> String { try base.realPath(at: path) }
    func fileExists(at path: String) -> Bool { base.fileExists(at: path) }
    func directoryExists(at path: String) -> Bool { base.directoryExists(at: path) }

    func readData(at path: String) throws -> Data {
        let data = try base.readData(at: path)
        guard [".m", ".mm", ".h"].contains(where: path.hasSuffix)
            || path.contains("/index-store/") else { return data }
        lock.withLock {
            contentReadBytes += data.count
            contentReadPaths.append(path)
        }
        return data
    }

    func write(_ data: Data, to path: String) throws { try base.write(data, to: path) }
    func removeItem(at path: String) throws { try base.removeItem(at: path) }
    func contentsOfDirectory(at path: String) throws -> [String] { try base.contentsOfDirectory(at: path) }
    func directoryEntries(at path: String) throws -> [DirectoryEntry] {
        lock.withLock { directoryEnumerations += 1 }
        return try base.directoryEntries(at: path)
    }
    func modificationDate(at path: String) -> Date? { base.modificationDate(at: path) }
    func fingerprintStamp(at path: String) -> FileFingerprintStamp? { base.fingerprintStamp(at: path) }
    var currentDirectoryPath: String { base.currentDirectoryPath }

    func resetContentReads() {
        lock.withLock {
            contentReadBytes = 0
            contentReadPaths = []
        }
    }
}

/// 실제 디스크를 그대로 쓰면서 내용을 읽은 경로를 통째 읽기·조각 읽기 구분 없이 기록한다.
private final class ReadPathRecordingFileSystem: FileSystem, ChunkedFileReading, @unchecked Sendable {
    private let base = LocalFileSystem()
    private let lock = NSLock()
    private var paths: [String] = []

    var readPaths: [String] { lock.withLock { paths } }

    func readData(at path: String) throws -> Data {
        lock.withLock { paths.append(path) }
        return try base.readData(at: path)
    }

    func readData(at path: String, maximumBytes: Int) throws -> Data {
        lock.withLock { paths.append(path) }
        return try base.readData(at: path, maximumBytes: maximumBytes)
    }

    func readChunks(at path: String, chunkSize: Int, _ consume: (Data) throws -> Void) throws {
        lock.withLock { paths.append(path) }
        try base.readChunks(at: path, chunkSize: chunkSize, consume)
    }

    func realPath(at path: String) throws -> String { try base.realPath(at: path) }
    func fileExists(at path: String) -> Bool { base.fileExists(at: path) }
    func directoryExists(at path: String) -> Bool { base.directoryExists(at: path) }
    func write(_ data: Data, to path: String) throws { try base.write(data, to: path) }
    func removeItem(at path: String) throws { try base.removeItem(at: path) }
    func contentsOfDirectory(at path: String) throws -> [String] { try base.contentsOfDirectory(at: path) }
    func directoryEntries(at path: String) throws -> [DirectoryEntry] { try base.directoryEntries(at: path) }
    func modificationDate(at path: String) -> Date? { base.modificationDate(at: path) }
    func fingerprintStamp(at path: String) -> FileFingerprintStamp? { base.fingerprintStamp(at: path) }
    func directoryListingStamp(at path: String) -> DirectoryListingStamp? { base.directoryListingStamp(at: path) }
    var currentDirectoryPath: String { base.currentDirectoryPath }
}

/// 지정한 마지막 경로 성분의 디렉터리 열거를 `unblock` 전까지 실패시키는 래퍼.
/// 지문은 실제 파일 상태를 그대로 돌려주므로, 실패한 탐색 결과가 스탬프 변화
/// 없이 고정되는지를 검증한다. `status()` 가 지문을 여러 번 읽어 한 번의 실패는
/// 같은 호출 안에서 회복되므로, 명시적으로 풀 때까지 실패해야 한다. 탐색은
/// realpath 철자로 열거하므로 성분으로 맞춘다.
private final class BlockedEnumerationFileSystem: FileSystem, @unchecked Sendable {
    private let base = LocalFileSystem()
    private let lock = NSLock()
    private var blockedComponents: Set<String>

    init(blockedComponents: Set<String>) { self.blockedComponents = blockedComponents }

    func unblock() { lock.withLock { blockedComponents.removeAll() } }

    func realPath(at path: String) throws -> String { try base.realPath(at: path) }
    func fileExists(at path: String) -> Bool { base.fileExists(at: path) }
    func directoryExists(at path: String) -> Bool { base.directoryExists(at: path) }
    func readData(at path: String) throws -> Data { try base.readData(at: path) }
    func write(_ data: Data, to path: String) throws { try base.write(data, to: path) }
    func removeItem(at path: String) throws { try base.removeItem(at: path) }
    func contentsOfDirectory(at path: String) throws -> [String] { try base.contentsOfDirectory(at: path) }
    func directoryEntries(at path: String) throws -> [DirectoryEntry] {
        let component = (path as NSString).lastPathComponent
        if lock.withLock({ blockedComponents.contains(component) }) {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        }
        return try base.directoryEntries(at: path)
    }
    func modificationDate(at path: String) -> Date? { base.modificationDate(at: path) }
    func fingerprintStamp(at path: String) -> FileFingerprintStamp? { base.fingerprintStamp(at: path) }
    var currentDirectoryPath: String { base.currentDirectoryPath }
}

/// 마지막 경로 성분이 숨긴 이름인 경로의 운영체제 지문을 주지 않는 로컬 파일 시스템.
///
/// 목록은 그대로 읽히는데 지문만 없는 디렉터리를 만든다. 지문 없는 목록을 캐시가 어떻게 다루는지 고정하는 데 쓴다.
private final class StamplessDirectoryFileSystem: FileSystem, @unchecked Sendable {
    private let base = LocalFileSystem()
    private let lock = NSLock()
    private var hiddenComponents: Set<String> = []

    /// 이 이름으로 끝나는 경로의 지문을 이후로 주지 않는다.
    func hideStamps(ofComponent component: String) { lock.withLock { _ = hiddenComponents.insert(component) } }

    func realPath(at path: String) throws -> String { try base.realPath(at: path) }
    func fileExists(at path: String) -> Bool { base.fileExists(at: path) }
    func directoryExists(at path: String) -> Bool { base.directoryExists(at: path) }
    func readData(at path: String) throws -> Data { try base.readData(at: path) }
    func write(_ data: Data, to path: String) throws { try base.write(data, to: path) }
    func removeItem(at path: String) throws { try base.removeItem(at: path) }
    func contentsOfDirectory(at path: String) throws -> [String] { try base.contentsOfDirectory(at: path) }
    func directoryEntries(at path: String) throws -> [DirectoryEntry] { try base.directoryEntries(at: path) }
    func modificationDate(at path: String) -> Date? { base.modificationDate(at: path) }
    func fingerprintStamp(at path: String) -> FileFingerprintStamp? {
        let component = (path as NSString).lastPathComponent
        return lock.withLock { hiddenComponents.contains(component) } ? nil : base.fingerprintStamp(at: path)
    }
    var currentDirectoryPath: String { base.currentDirectoryPath }
}

/// 메모리 파일 시스템을 감싸 경로별 내용 읽기 횟수를 센다.
///
/// 분석 한계 수집은 한 번에 루트 `Package.swift` 를 한 번 읽고(라이브러리 제품 수), 통합 점검은 한 번에
/// 베이스라인을 한 번 읽는다. 그래서 이 수가 제품 코드에 관찰 지점을 두지 않고 계산 횟수를 드러낸다.
private final class ReadCountingFileSystem: FileSystem, @unchecked Sendable {
    let base: InMemoryFileSystem
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    init(files: [String: String]) {
        base = InMemoryFileSystem(currentDirectoryPath: "/p", files: files)
    }

    func reads(of path: String) -> Int { lock.withLock { counts[path] ?? 0 } }

    func readData(at path: String) throws -> Data {
        lock.withLock { counts[path, default: 0] += 1 }
        return try base.readData(at: path)
    }

    func realPath(at path: String) throws -> String { try base.realPath(at: path) }
    func fileExists(at path: String) -> Bool { base.fileExists(at: path) }
    func directoryExists(at path: String) -> Bool { base.directoryExists(at: path) }
    func write(_ data: Data, to path: String) throws { try base.write(data, to: path) }
    func removeItem(at path: String) throws { try base.removeItem(at: path) }
    func contentsOfDirectory(at path: String) throws -> [String] { try base.contentsOfDirectory(at: path) }
    func directoryEntries(at path: String) throws -> [DirectoryEntry] { try base.directoryEntries(at: path) }
    func modificationDate(at path: String) -> Date? { base.modificationDate(at: path) }
    var currentDirectoryPath: String { base.currentDirectoryPath }
}

private final class CountingUnstampedFileSystem: FileSystem, @unchecked Sendable {
    private let backing: InMemoryFileSystem
    private let lock = NSLock()
    private(set) var contentReadBytes = 0

    init(backing: InMemoryFileSystem) { self.backing = backing }

    func realPath(at path: String) throws -> String { try backing.realPath(at: path) }
    func fileExists(at path: String) -> Bool { backing.fileExists(at: path) }
    func directoryExists(at path: String) -> Bool { backing.directoryExists(at: path) }

    func readData(at path: String) throws -> Data {
        let data = try backing.readData(at: path)
        guard path.hasSuffix(".m") || path.contains("/index-store/") else { return data }
        lock.withLock { contentReadBytes += data.count }
        return data
    }

    func write(_ data: Data, to path: String) throws { try backing.write(data, to: path) }
    func removeItem(at path: String) throws { try backing.removeItem(at: path) }
    func contentsOfDirectory(at path: String) throws -> [String] { try backing.contentsOfDirectory(at: path) }
    func directoryEntries(at path: String) throws -> [DirectoryEntry] { try backing.directoryEntries(at: path) }
    func modificationDate(at path: String) -> Date? { backing.modificationDate(at: path) }
    var currentDirectoryPath: String { backing.currentDirectoryPath }

    func resetContentReads() { lock.withLock { contentReadBytes = 0 } }
}
