import CartographAnalysis
import CartographCore
import CartographTestSupport
@testable import CartographKit
import Foundation
import Testing

@Suite("과거 영향 비교")
struct ImpactComparisonTests {
    private static let missingRuntimeDiscovery =
        "historical-runtime-discovery: this snapshot has no captured automatic runtime discovery input"

    @Test("과거 revision과 내용 지문은 재배치 뒤에도 보존하되 신선함으로 승격하지 않는다")
    func preservesCapturedIdentityWithoutInventingFreshness() throws {
        let current = snapshot(symbols: [("Root", "Root")])
        let before = AnalysisSnapshotDocument(projectRoot: "/current", revision: "base-label",
            inputFingerprint: "captured-input", snapshot: current)
        #expect(before.rebased(to: "/elsewhere").inputFingerprint == "captured-input")
        let (document, _) = try comparison(current: current, before: before)
        #expect(document.before.input?.mode == "historical-snapshot")
        #expect(document.before.input?.revision == "base-label")
        #expect(document.before.input?.fingerprint == "captured-input")
        #expect(document.before.input?.freshness == "unknown")
        #expect(document.current.input?.mode == "current-index")
        #expect(document.current.input?.revision == nil)
        #expect(document.current.input?.outputLimit == 200)
    }

    @Test("토폴로지가 같은 본문 편집도 캡처 입력 지문을 바꾼다")
    func bodyEditChangesCapturedFingerprint() throws {
        let fs = InMemoryFileSystem(files: ["/current/Sources/App.swift": "struct Root { let value = 1 }"])
        let service = service(snapshot: snapshot(symbols: [("Root", "Root")]), fileSystem: fs)
        let before = try service.captureSnapshot(revision: "same-label")
        try fs.write(Data("struct Root { let value = 2 }".utf8), to: "/current/Sources/App.swift")
        let after = try service.captureSnapshot(revision: "same-label")
        #expect(before.inputFingerprint != nil)
        #expect(before.inputFingerprint != after.inputFingerprint)
        #expect(before.revision == after.revision)
    }

    @Test("기존 컨텍스트에 새 인덱스와 소스의 지문을 붙이지 않는다")
    func existingContextDoesNotClaimCurrentInputIdentity() throws {
        let fs = InMemoryFileSystem(files: ["/current/Sources/App.swift": "struct Old {}"])
        let oldService = service(snapshot: snapshot(symbols: [("Old", "Old")]), fileSystem: fs)
        let context = try oldService.loadContext()
        try fs.write(Data("struct New {}".utf8), to: "/current/Sources/App.swift")
        let newService = service(snapshot: snapshot(symbols: [("New", "New")]), fileSystem: fs)
        let captured = try newService.captureSnapshot(in: context)
        #expect(captured.snapshot.symbols.map(\.usr) == ["Old"])
        #expect(captured.inputFingerprint == nil)
        #expect(captured.limitations.contains { $0.hasPrefix("snapshot-input-identity:") })
        #expect(try newService.captureSnapshot().inputFingerprint != nil)
    }

    @Test("현재 캡처는 실제 인덱스 루트 별칭을 기록된 루트로 맞춘다")
    func capturedPhysicalPathsRemainRelocatable() throws {
        let manager = FileManager.default
        let temporary = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let physical = temporary.appendingPathComponent("physical")
        let alias = temporary.appendingPathComponent("alias")
        try manager.createDirectory(at: physical, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: temporary) }
        try manager.createSymbolicLink(at: alias, withDestinationURL: physical)
        let source = physical.appendingPathComponent("App.swift")
        try Data("struct Root {}".utf8).write(to: source)
        let physicalPath = try LocalFileSystem().realPath(at: source.path)
        var builder = SnapshotBuilder(path: physicalPath)
        builder.symbol("Root", name: "Root", kind: .structType)
        var configuration = CartographConfiguration.default
        configuration.projectPath = alias.path
        let service = CartographService(configuration: configuration,
            environment: CartographEnvironment(indexProviderOverride: StaticIndexProvider(builder.build())),
            allowsEmptyIndex: true)
        let captured = try service.captureSnapshot()
        #expect(captured.projectRoot == (try LocalFileSystem().realPath(at: alias.path)))
        #expect(captured.snapshot.symbols.first?.location.path == physicalPath)
        #expect(captured.rebased(to: "/new").snapshot.symbols.first?.location.path == "/new/App.swift")
    }

    @Test("물리 루트로 캡처해도 보강된 Foundation 별칭을 과거 재배치에 맞춘다")
    func capturedNormalizedPathsRemainRelocatableFromPhysicalRoot() throws {
        let manager = FileManager.default
        let temporary = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: temporary) }
        let source = temporary.appendingPathComponent("App.swift")
        try Data("struct Root {}".utf8).write(to: source)
        let physicalRoot = try LocalFileSystem().realPath(at: temporary.path)
        let normalizedPath = ReportScope.normalized(source.path)
        var builder = SnapshotBuilder(path: normalizedPath)
        builder.symbol("Root", name: "Root", kind: .structType)
        var configuration = CartographConfiguration.default
        configuration.projectPath = physicalRoot
        let service = CartographService(configuration: configuration,
            environment: CartographEnvironment(indexProviderOverride: StaticIndexProvider(builder.build())),
            allowsEmptyIndex: true)
        let captured = try service.captureSnapshot()
        #expect(captured.projectRoot == physicalRoot)
        #expect(captured.snapshot.symbols.first?.location.path == physicalRoot + "/App.swift")
        #expect(captured.rebased(to: "/new").snapshot.symbols.first?.location.path == "/new/App.swift")
    }

    @Test("현재에 없는 과거 파일은 현재 루트의 별칭과 물리 경로 모두로 선택된다")
    func deletedHistoricalFileMatchesCurrentRootAliases() throws {
        let manager = FileManager.default
        let temporary = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let current = temporary.appendingPathComponent("current")
        let alias = temporary.appendingPathComponent("alias")
        try manager.createDirectory(at: current, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: temporary) }
        try manager.createSymbolicLink(at: alias, withDestinationURL: current)
        let physicalRoot = try LocalFileSystem().realPath(at: current.path)
        var previous = SnapshotBuilder(path: "/historical/Old.swift")
        previous.symbol("gone", name: "gone()", kind: .function)
        previous.symbol("caller", name: "caller()", kind: .function, path: "/historical/Caller.swift")
        previous.reference(from: "caller", to: "gone", kind: .call)
        let before = AnalysisSnapshotDocument(projectRoot: "/historical", snapshot: previous.build())
        let beforePath = temporary.appendingPathComponent("before.json")
        try JSONEncoder().encode(before).write(to: beforePath)
        var now = SnapshotBuilder(path: physicalRoot + "/New.swift")
        now.symbol("current", name: "current()", kind: .function)
        let context = AnalysisContext(snapshot: now.build())
        for root in [physicalRoot, ReportScope.normalized(current.path), alias.path] {
            var configuration = CartographConfiguration.default
            configuration.projectPath = root
            let service = CartographService(configuration: configuration)
            for file in ["Old.swift", root + "/Old.swift", physicalRoot + "/Old.swift"] {
                let outcome = try service.compareImpact(symbols: [], files: [file], beforePath: beforePath.path,
                    maxDepth: nil, limit: 200, format: "json", in: context)
                let document = try JSONDecoder().decode(ImpactComparisonDocument.self, from: Data(outcome.output.utf8))
                #expect(document.before.selected.map(\.usr) == ["gone"])
                #expect(document.before.affected.map { $0.symbol.usr } == ["caller"])
                #expect(document.unresolvedInputs.isEmpty)
            }
        }
    }

    @Test("비교도 하나의 타입과 그 익스텐션을 같은 의미의 선택으로 해석한다")
    func comparisonUsesSemanticTypeSelection() throws {
        var builder = SnapshotBuilder(path: "/current/Sources/App.swift")
        builder.symbol("T", name: "Thing")
        builder.symbol("E", name: "Thing", kind: .extensionDeclaration)
        builder.reference(from: "E", to: "T", kind: .extends)
        let snapshot = builder.build()
        let (document, outcome) = try comparison(current: snapshot,
            before: .init(projectRoot: "/current", snapshot: snapshot), symbols: ["Thing"])
        #expect(document.status == "found")
        #expect(!outcome.subjectNotFound)
        #expect(document.current.selected.compactMap(\.usr) == ["T"])
    }

    @Test("과거 한계를 불러와도 현재 소스의 읽기 실패 한계를 지우지 않는다")
    func retainsCurrentLimitations() throws {
        let current = snapshot(symbols: [("Root", "Root")])
        let (document, _) = try comparison(current: current,
            before: .init(projectRoot: "/current", snapshot: current, limitations: ["old-only-limit"]))
        // 빈 파일 시스템에서는 현재 인덱스의 소스를 읽지 못한다. 과거의 한계로 덮으면 이 사실이 사라진다.
        #expect(document.current.limitations.contains { $0.hasPrefix("missing-sources:") })
        #expect(document.before.limitations.contains("old-only-limit"))
        #expect(!document.current.limitations.contains("old-only-limit"))
    }

    private func service(snapshot: IndexSnapshot, fileSystem: InMemoryFileSystem = InMemoryFileSystem()) -> CartographService {
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/current"
        return CartographService(
            configuration: configuration,
            environment: CartographEnvironment(
                fileSystem: fileSystem,
                indexProviderOverride: StaticIndexProvider(snapshot)
            ),
            allowsEmptyIndex: true
        )
    }

    private func snapshot(symbols: [(String, String)], edges: [(String, String)] = []) -> IndexSnapshot {
        var builder = SnapshotBuilder(path: "/current/Sources/App.swift")
        for (usr, name) in symbols {
            builder.symbol(usr, name: name, kind: .structType)
        }
        for (source, target) in edges {
            builder.reference(from: source, to: target, kind: .call)
        }
        return builder.build()
    }

    private func writeSnapshot(
        _ document: AnalysisSnapshotDocument,
        to path: String,
        in fileSystem: InMemoryFileSystem
    ) throws {
        let data = try JSONEncoder.cartographDefault().encode(document)
        try fileSystem.write(data, to: path)
    }

    private func runtimeSnapshot(root: String) -> AnalysisSnapshotDocument {
        let sourcePath = "\(root)/Sources/App.swift"
        let declarationLocation = SourceLocation(path: sourcePath, line: 5, column: 1)
        let callLocation = SourceLocation(path: sourcePath, line: 2, column: 5)
        let symbols = [
            IndexedSymbol(usr: "caller", name: "load()", kind: .method, module: "App",
                location: .init(path: sourcePath, line: 1, column: 1)),
            IndexedSymbol(usr: "screen", name: "Screen", kind: .classType, module: "App",
                location: declarationLocation),
        ]
        let references = [
            IndexedReference(sourceUSR: "caller", targetUSR: "c:@F@NSClassFromString", kind: .call,
                location: callLocation),
        ]
        let facts = RuntimeFileFacts(
            path: sourcePath,
            declarations: [
                .init(name: "Screen", indexName: "Screen", qualifiedName: "Screen", kind: .classType,
                    location: declarationLocation,
                    endLocation: .init(path: sourcePath, line: 7, column: 2),
                    objectiveCName: "App.Screen"),
            ],
            boundaries: [
                .init(kind: .classLookup, api: "NSClassFromString", location: callLocation,
                    calleeLocation: callLocation, name: "App.Screen", nameOrigin: .literal),
            ]
        )
        return AnalysisSnapshotDocument(
            projectRoot: root,
            snapshot: .init(symbols: symbols, references: references,
                indexedFileDates: [sourcePath: Date(timeIntervalSince1970: 100)]),
            runtimeFiles: [facts],
            runtimeFreshness: [sourcePath: .fresh]
        )
    }

    private func discovery(in document: AnalysisSnapshotDocument) -> RuntimeDiscoveryReport? {
        AnalysisContext(
            snapshot: document.snapshot,
            edgeKinds: Set(document.edgeKinds),
            externalRetentions: document.externalRetentions,
            runtimeFiles: document.runtimeFiles,
            runtimeFreshness: document.runtimeFreshness
        ).runtimeDiscovery()
    }

    private func comparison(
        current: IndexSnapshot,
        before: AnalysisSnapshotDocument,
        symbols: [String] = ["Root"],
        files: [String] = [],
        fileSelectionIsDerived: Bool = false,
        limit: Int = 200,
        runtimeContracts: RuntimeContractsDocument? = nil
    ) throws -> (ImpactComparisonDocument, CommandOutcome) {
        let fileSystem = InMemoryFileSystem(files: [:])
        try writeSnapshot(before, to: "/current/before.json", in: fileSystem)
        if let runtimeContracts {
            try fileSystem.write(JSONEncoder.cartographDefault().encode(runtimeContracts),
                to: "/current/contracts.json")
        }
        let outcome = try service(snapshot: current, fileSystem: fileSystem).compareImpact(
            symbols: symbols,
            files: files,
            beforePath: "/current/before.json",
            maxDepth: nil,
            limit: limit,
            format: "json",
            fileSelectionIsDerived: fileSelectionIsDerived,
            runtimeContractsPath: runtimeContracts == nil ? nil : "/current/contracts.json"
        )
        let document = try JSONDecoder().decode(ImpactComparisonDocument.self, from: Data(outcome.output.utf8))
        return (document, outcome)
    }

    @Test("삭제 선택이 과거에서 해소되어도 현재 계약이 삭제 대상을 요구하면 불완전이다")
    func historicalSelectionDoesNotHideBrokenCurrentContract() throws {
        let contracts = RuntimeContractsDocument(contracts: [
            .init(id: "callback", target: "Root", mechanism: .callback, requiredScenarios: ["launch"])
        ])
        let before = AnalysisSnapshotDocument(projectRoot: "/current",
            snapshot: snapshot(symbols: [("Root", "Root")]), runtimeContracts: contracts)
        let (document, outcome) = try comparison(current: snapshot(symbols: []), before: before,
            runtimeContracts: contracts)
        #expect(document.status == "incomplete")
        #expect(document.unresolvedInputs.contains { $0.kind == "runtimeContract" && $0.status == "missingTarget" })
        #expect(outcome.incompleteAnalysis != nil)
        #expect(!outcome.subjectNotFound)
    }

    @Test("v2 왕복과 루트 이동 뒤에도 양쪽 클래스 조회의 외부 API 근거를 보존한다")
    func runtimeDiscoverySurvivesRoundTripAndRelocation() throws {
        let before = runtimeSnapshot(root: "/old")
        let encoded = try JSONEncoder.cartographDefault().encode(before)
        let decoded = try JSONDecoder().decode(AnalysisSnapshotDocument.self, from: encoded)
        try decoded.validate()
        let historical = decoded.rebased(to: "/current")
        let current = runtimeSnapshot(root: "/current")

        #expect(decoded.version == 2)
        #expect(decoded.runtimeFiles == before.runtimeFiles)
        #expect(decoded.snapshot.references.first?.targetUSR == "c:@F@NSClassFromString")
        #expect(discovery(in: current)?.findings.first?.status == .resolved)
        #expect(discovery(in: historical)?.findings.first?.status == .resolved)
        #expect(historical.runtimeFreshness["/current/Sources/App.swift"] == .fresh)
    }

    @Test("런타임 사실의 모든 위치를 옮기되 compiler USR과 리소스 ID는 유지한다")
    func rebasesEveryRuntimeLocationWithoutChangingIdentity() throws {
        let local = "/old/Sources/App.swift"
        let boundary = RuntimeBoundary(
            kind: .notificationObserver,
            api: "addObserver",
            location: .init(path: local, line: 10, column: 1),
            calleeLocation: .init(path: local, line: 10, column: 3),
            enclosingDeclarationLocation: .init(path: local, line: 8, column: 1),
            name: "event",
            receiverTypeName: "App.Screen",
            receiverTypeLocation: .init(path: local, line: 2, column: 1),
            referencedTargetLocation: .init(path: local, line: 10, column: 20),
            targetMemberName: "handle:",
            targetUSR: "s:exact-target",
            resourceObjectID: "ib-object",
            notificationName: "event",
            notificationNameLocation: .init(path: local, line: 10, column: 30),
            notificationCenterLocation: .init(path: local, line: 10, column: 40),
            notificationCenterOwnerLocation: .init(path: local, line: 10, column: 45),
            notificationObjectLocation: .init(path: local, line: 9, column: 5),
            notificationRemovalReferences: [
                .init(
                    registrationLocation: .init(path: local, line: 10, column: 20),
                    removalLocation: .init(path: local, line: 11, column: 3),
                    notificationCenterLocation: .init(path: local, line: 11, column: 1),
                    notificationCenterOwnerLocation: .init(path: local, line: 11, column: 2)
                ),
            ],
            notificationCancellationReferences: [
                .init(
                    registrationLocation: .init(path: local, line: 10, column: 20),
                    cancellationLocation: .init(path: local, line: 11, column: 8)
                ),
            ],
            keyPaths: ["leaf.text"],
            nameAPIReferences: [
                .init(api: "Notification.Name", location: .init(path: local, line: 4, column: 5)),
                .init(api: "External", location: .init(path: "/SDK/Foundation.swift", line: 1, column: 1)),
            ],
            subscriptionConsumer: .init(
                api: "onReceive", location: .init(path: local, line: 10, column: 50)
            )
        )
        let declaration = RuntimeDeclaration(
            name: "handle", indexName: "handle(_:)", qualifiedName: "Screen.handle", kind: .method,
            location: .init(path: local, line: 8, column: 1),
            endLocation: .init(path: local, line: 12, column: 2),
            parentLocation: .init(path: local, line: 2, column: 1),
            isFinal: true,
            valueTypeName: "App.Event",
            valueTypeLocation: .init(path: local, line: 8, column: 20)
        )
        let document = AnalysisSnapshotDocument(
            projectRoot: "/old",
            snapshot: .init(),
            runtimeFiles: [.init(path: local, declarations: [declaration], boundaries: [boundary])],
            runtimeFreshness: [local: .fresh]
        ).rebased(to: "/new")

        let facts = try #require(document.runtimeFiles?.first)
        let movedDeclaration = try #require(facts.declarations.first)
        let movedBoundary = try #require(facts.boundaries.first)
        #expect(facts.path == "/new/Sources/App.swift")
        let declarationPaths = [
            movedDeclaration.location.path,
            movedDeclaration.endLocation.path,
            movedDeclaration.parentLocation?.path,
        ]
        let boundaryPaths = [
            movedBoundary.location.path,
            movedBoundary.calleeLocation?.path,
            movedBoundary.enclosingDeclarationLocation?.path,
            movedBoundary.receiverTypeLocation?.path,
            movedBoundary.referencedTargetLocation?.path,
            movedBoundary.notificationNameLocation?.path,
            movedBoundary.notificationCenterLocation?.path,
            movedBoundary.notificationCenterOwnerLocation?.path,
            movedBoundary.notificationObjectLocation?.path,
            movedBoundary.notificationRemovalReferences?.first?.registrationLocation.path,
            movedBoundary.notificationRemovalReferences?.first?.removalLocation.path,
            movedBoundary.notificationRemovalReferences?.first?.notificationCenterLocation.path,
            movedBoundary.notificationRemovalReferences?.first?.notificationCenterOwnerLocation?.path,
            movedBoundary.notificationCancellationReferences?.first?.registrationLocation.path,
            movedBoundary.notificationCancellationReferences?.first?.cancellationLocation.path,
            movedBoundary.nameAPIReferences?.first?.location.path,
            movedBoundary.subscriptionConsumer?.location.path,
        ]
        #expect(declarationPaths.allSatisfy { $0 == "/new/Sources/App.swift" })
        #expect(boundaryPaths.allSatisfy { $0 == "/new/Sources/App.swift" })
        #expect(movedBoundary.nameAPIReferences?.last?.location.path == "/SDK/Foundation.swift")
        #expect(movedBoundary.targetUSR == "s:exact-target")
        #expect(movedBoundary.resourceObjectID == "ib-object")
        #expect(movedBoundary.keyPaths == ["leaf.text"])
        #expect(movedDeclaration.isFinal)
        #expect(movedDeclaration.valueTypeName == "App.Event")
        #expect(movedDeclaration.valueTypeLocation?.path == "/new/Sources/App.swift")
        #expect(document.runtimeFreshness == ["/new/Sources/App.swift": .fresh])
    }

    @Test("v1 스냅샷은 주입된 새 필드를 믿지 않고 런타임 발견 근거 부재를 알린다")
    func legacySnapshotReportsMissingRuntimeDiscovery() throws {
        let data = try JSONEncoder.cartographDefault().encode(runtimeSnapshot(root: "/old"))
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["version"] = 1
        let legacyData = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let legacy = try JSONDecoder().decode(AnalysisSnapshotDocument.self, from: legacyData)
        try legacy.validate()

        #expect(legacy.version == 1)
        #expect(legacy.runtimeFiles == nil)
        #expect(legacy.runtimeFreshness.isEmpty)
        #expect(legacy.limitations.contains(Self.missingRuntimeDiscovery))
    }

    @Test("초기 v2 선언에 새 보수적 Bool 키가 없어도 스냅샷을 읽는다")
    func decodesRuntimeDeclarationsBeforeFinalAndSettableEvidence() throws {
        let data = try JSONEncoder.cartographDefault().encode(runtimeSnapshot(root: "/old"))
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var files = try #require(object["runtimeFiles"] as? [[String: Any]])
        var declarations = try #require(files[0]["declarations"] as? [[String: Any]])
        declarations[0].removeValue(forKey: "isFinal")
        declarations[0].removeValue(forKey: "isSettable")
        files[0]["declarations"] = declarations
        object["runtimeFiles"] = files

        let legacyData = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let decoded = try JSONDecoder().decode(AnalysisSnapshotDocument.self, from: legacyData)
        let declaration = try #require(decoded.runtimeFiles?.first?.declarations.first)

        #expect(declaration.isFinal == false)
        #expect(declaration.isSettable == false)
    }

    @Test("논리적으로 같은 런타임 입력은 순서가 달라도 같은 JSON이다")
    func runtimeSnapshotEncodingIsDeterministic() throws {
        let a = RuntimeFileFacts(path: "/p/A.swift", limitations: ["z", "a"])
        let b = RuntimeFileFacts(path: "/p/B.swift", limitations: ["b"])
        let snapshot = snapshot(symbols: [("0", "Root"), ("1", "Root")])
        let first = AnalysisSnapshotDocument(projectRoot: "/p", snapshot: snapshot,
            limitations: ["second", "first"], runtimeFiles: [b, a],
            runtimeFreshness: ["/p/B.swift": .fresh, "/p/A.swift": .unknownIndexDate])
        let second = AnalysisSnapshotDocument(projectRoot: "/p", snapshot: snapshot,
            limitations: ["first", "second"], runtimeFiles: [a, b],
            runtimeFreshness: ["/p/A.swift": .unknownIndexDate, "/p/B.swift": .fresh])

        #expect(try JSONEncoder.cartographDefault().encode(first)
            == JSONEncoder.cartographDefault().encode(second))
    }

    @Test("선택이 모두 해소되어도 한쪽 영향 목록이 잘리면 비교 전체에 표시한다")
    func childTruncationPropagates() throws {
        let current = snapshot(symbols: [("Root", "Root"), ("A", "A"), ("B", "B")],
            edges: [("A", "Root"), ("B", "Root")])
        let (document, _) = try comparison(current: current,
            before: .init(projectRoot: "/current", snapshot: current), limit: 1)
        #expect(document.unresolvedCount == 0)
        #expect(document.current.summary.affectedSymbols == 2)
        #expect(document.current.affected.count == 1)
        #expect(document.truncated)
    }

    @Test("빈 직접 API 선택보다 미해결 런타임 계약을 먼저 불완전으로 표시한다")
    func emptySelectionWithBrokenRuntimeContractIsIncomplete() throws {
        let contracts = RuntimeContractsDocument(contracts: [
            .init(id: "callback", target: "Missing", mechanism: .callback, requiredScenarios: ["launch"])
        ])
        let snapshot = snapshot(symbols: [("Root", "Root")])
        let (document, outcome) = try comparison(current: snapshot,
            before: .init(projectRoot: "/current", snapshot: snapshot), symbols: [],
            runtimeContracts: contracts)
        #expect(document.status == "incomplete")
        #expect(!document.unresolvedInputs.isEmpty)
        #expect(outcome.incompleteAnalysis != nil)
    }

    @Test("삭제된 과거 심볼은 현재에 없어도 비교 입력으로 해소된다")
    func oldOnlyDeletedInputIsResolved() throws {
        let before = AnalysisSnapshotDocument(projectRoot: "/current", snapshot: snapshot(symbols: [("Root", "Root")]))
        let current = snapshot(symbols: [])
        let (document, outcome) = try comparison(current: current, before: before)
        #expect(document.status == "found")
        #expect(document.unresolvedInputs.isEmpty)
        #expect(document.current.selectionIssues.count == 1)
        #expect(outcome.subjectNotFound == false)
    }

    @Test("새로 추가된 현재 심볼은 과거에 없어도 비교 입력으로 해소된다")
    func newOnlyAddedInputIsResolved() throws {
        let before = AnalysisSnapshotDocument(projectRoot: "/current", snapshot: snapshot(symbols: []))
        let current = snapshot(symbols: [("Root", "Root")])
        let (document, outcome) = try comparison(current: current, before: before)
        #expect(document.status == "found")
        #expect(document.before.selectionIssues.count == 1)
        #expect(outcome.subjectNotFound == false)
    }

    @Test("이름 변경 입력은 양쪽 문서의 한쪽에서 해소되면 미해결이 아니다")
    func renamedInputResolvesFromEitherSide() throws {
        let before = AnalysisSnapshotDocument(projectRoot: "/current", snapshot: snapshot(symbols: [("old", "Old")]))
        let current = snapshot(symbols: [("new", "New")])
        let (document, outcome) = try comparison(current: current, before: before, symbols: ["Old"])
        #expect(document.status == "found")
        #expect(document.current.selectionIssues.count == 1)
        #expect(document.before.selectionIssues.isEmpty)
        #expect(outcome.subjectNotFound == false)
    }

    @Test("어느 한쪽이라도 모호한 입력이면 임의로 고르지 않는다")
    func ambiguityRemainsUnresolved() throws {
        let before = AnalysisSnapshotDocument(projectRoot: "/current", snapshot: snapshot(symbols: [("old", "Root")]))
        let current = snapshot(symbols: [("a", "Root"), ("b", "Root")])
        let (document, outcome) = try comparison(current: current, before: before)
        #expect(document.status == "incomplete")
        #expect(document.unresolvedInputs.count == 1)
        #expect(outcome.subjectNotFound)
    }

    @Test("양쪽 모두 없는 입력은 derived 선택이면 분석 불완전으로 끝난다")
    func absentBothIsIncompleteForDerivedSelection() throws {
        let before = AnalysisSnapshotDocument(projectRoot: "/current", snapshot: snapshot(symbols: []))
        let (document, outcome) = try comparison(
            current: snapshot(symbols: []), before: before, fileSelectionIsDerived: true
        )
        #expect(document.status == "incomplete")
        #expect(outcome.incompleteAnalysis != nil)
        #expect(!outcome.subjectNotFound)
    }

    @Test("기록 루트가 달라도 과거 로컬 위치를 현재 루트로 옮긴다")
    func rebasesLocalLocations() throws {
        var oldBuilder = SnapshotBuilder(path: "/old/Sources/App.swift")
        oldBuilder.symbol("Root", name: "Root", kind: .structType)
        let before = AnalysisSnapshotDocument(projectRoot: "/old", snapshot: oldBuilder.build(), limitations: ["captured-limit"])
        var currentBuilder = SnapshotBuilder(path: "/current/Sources/App.swift")
        currentBuilder.symbol("Root", name: "Root", kind: .structType)
        let (document, _) = try comparison(current: currentBuilder.build(), before: before)
        #expect(document.before.selected.first?.location?.path == "/current/Sources/App.swift")
        #expect(document.before.limitations.contains("captured-limit"))
    }

    @Test("서로 다른 시점의 간선을 합쳐 허위 경로를 만들지 않는다")
    func doesNotCreateCrossSnapshotPath() throws {
        let before = AnalysisSnapshotDocument(
            projectRoot: "/current",
            snapshot: snapshot(symbols: [("Root", "Root"), ("Middle", "Middle"), ("OldCaller", "OldCaller"),
                                         ("Before", "Before")], edges: [("OldCaller", "Middle"), ("Before", "Root")])
        )
        let current = snapshot(symbols: [("Root", "Root"), ("Middle", "Middle"), ("OldCaller", "OldCaller"),
                                         ("After", "After")], edges: [("Middle", "Root"), ("After", "Root")])
        let (document, _) = try comparison(current: current, before: before)
        #expect(document.current.affected.map { $0.symbol.name }.contains("After"))
        #expect(document.before.affected.map { $0.symbol.name }.contains("Before"))
        #expect(!document.current.affected.map { $0.symbol.name }.contains("Before"))
        #expect(!document.before.affected.map { $0.symbol.name }.contains("After"))
        #expect(!document.current.affected.map { $0.symbol.name }.contains("OldCaller"))
        #expect(!document.before.affected.map { $0.symbol.name }.contains("OldCaller"))
    }

    @Test("잘못된 스냅샷 형식은 인덱스를 읽기 전에 거부한다")
    func rejectsInvalidSnapshot() throws {
        let fileSystem = InMemoryFileSystem(files: ["/current/before.json": "{\"format\":\"wrong\"}"])
        let service = service(snapshot: snapshot(symbols: [("Root", "Root")]), fileSystem: fileSystem)
        #expect(throws: CartographError.self) {
            try service.compareImpact(
                symbols: ["Root"], files: [], beforePath: "/current/before.json",
                maxDepth: nil, limit: 200, format: "json"
            )
        }
    }

    @Test("캡처는 현재 그래프 범위 밖의 주석 심볼을 과거 스냅샷에 되살리지 않는다")
    func captureRespectsConfiguredPathScope() throws {
        var builder = SnapshotBuilder(path: "/current/Sources/App.swift")
        builder.symbol("Included", name: "Included", kind: .structType, path: "/current/Sources/App.swift")
        builder.symbol("Excluded", name: "Excluded", kind: .structType, path: "/current/Generated/Excluded.swift")
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/current"
        configuration.include = [GlobPattern("Sources/**")]
        builder.reference(from: "Included", to: "c:@F@NSClassFromString", kind: .call,
            path: "/current/Sources/App.swift", line: 1)
        builder.reference(from: "Excluded", to: "c:@F@NSClassFromString", kind: .call,
            path: "/current/Generated/Excluded.swift", line: 1)
        let fileSystem = InMemoryFileSystem(files: [
            "/current/Sources/App.swift": "let live = NSClassFromString(\"App.Included\")",
            "/current/Generated/Excluded.swift": "let hidden = NSClassFromString(\"App.Excluded\")",
            "/current/Sources/Model.xcdatamodel/contents":
                "<model><entity name=\"Included\" representedClassName=\"Included\"/></model>",
            "/current/Sources/Documentation/contents": "not a model",
        ])
        let service = CartographService(
            configuration: configuration,
            environment: CartographEnvironment(
                fileSystem: fileSystem,
                indexProviderOverride: StaticIndexProvider(builder.build())
            )
        )
        let captured = try service.captureSnapshot()
        #expect(captured.snapshot.symbols.map(\.usr) == ["Included"])
        #expect(!captured.snapshot.symbols.map(\.usr).contains("Excluded"))
        #expect(captured.snapshot.references.map(\.sourceUSR) == ["Included"])
        #expect(captured.snapshot.references.map(\.targetUSR) == ["c:@F@NSClassFromString"])
        #expect(captured.runtimeFiles?.map(\.path) == [
            "/current/Sources/App.swift", "/current/Sources/Model.xcdatamodel/contents",
        ])
        #expect(captured.runtimeFreshness.keys.sorted() == ["/current/Sources/App.swift"])
    }

    @Test("주입한 문맥의 exact supplemental 경로만 snapshot 필터 예외로 보존한다")
    func capturePreservesOnlySupplementalGeneratedRuntimeSources() throws {
        var builder = SnapshotBuilder(path: "/current/Sources/App.swift")
        builder.symbol("Included", name: "Included", path: "/current/Sources/App.swift")
        builder.symbol("Generated", name: "Generated", path: "/current/Generated/Record.swift")
        builder.symbol("Other", name: "Other", path: "/current/Generated/Other.swift")
        let runtimeFiles = [
            RuntimeFileFacts(path: "/current/Sources/App.swift"),
            RuntimeFileFacts(path: "/current/Generated/Record.swift"),
            RuntimeFileFacts(path: "/current/Generated/Other.swift"),
        ]
        let context = AnalysisContext(
            snapshot: builder.build(),
            pathFilter: .passthrough,
            runtimeFiles: runtimeFiles,
            runtimeFreshness: Dictionary(uniqueKeysWithValues: runtimeFiles.map { ($0.path, .fresh) }),
            supplementalRuntimeSourcePaths: ["/current/Generated/Record.swift"]
        )
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/current"
        configuration.include = [GlobPattern("Sources/**")]
        let service = CartographService(
            configuration: configuration,
            environment: CartographEnvironment(
                fileSystem: InMemoryFileSystem(),
                indexProviderOverride: StaticIndexProvider(.init())
            )
        )

        let captured = try service.captureSnapshot(in: context)

        #expect(captured.runtimeFiles?.map(\.path) == [
            "/current/Generated/Record.swift", "/current/Sources/App.swift",
        ])
        #expect(captured.runtimeFreshness.keys.sorted() == [
            "/current/Generated/Record.swift", "/current/Sources/App.swift",
        ])
    }

    @Test("스냅샷은 외부 심볼 경로를 보존하고 상대 프로젝트 루트를 거부한다")
    func preservesExternalPathsAndRejectsRelativeRoot() throws {
        var builder = SnapshotBuilder(path: "/old/Sources/App.swift")
        builder.symbol("Local", name: "Local", path: "/old/Sources/App.swift")
        builder.symbol("External", name: "External", path: "/old/SDK/External.swift", isExternal: true)
        let document = AnalysisSnapshotDocument(projectRoot: "/old", snapshot: builder.build())
        let moved = document.rebased(to: "/new")
        #expect(moved.snapshot.symbols.first(where: { $0.usr == "Local" })?.location.path == "/new/Sources/App.swift")
        #expect(moved.snapshot.symbols.first(where: { $0.usr == "External" })?.location.path == "/old/SDK/External.swift")

        let invalid = AnalysisSnapshotDocument(projectRoot: "relative", snapshot: builder.build())
        #expect(throws: CartographError.self) { try invalid.validate() }
    }

    @Test("선언 없는 헤더·삭제 파일의 의존 날짜도 범위 안에서 캡처·왕복·루트 이동된다")
    func dependencyCoverageSurvivesCaptureAndRebase() throws {
        let old = Date(timeIntervalSince1970: 1_000)
        let latest = old.addingTimeInterval(100)
        var builder = SnapshotBuilder(path: "/old/Sources/App.swift")
        builder.symbol("App", kind: .structType)
        var snapshot = builder.build()
        snapshot.indexedFileDates = ["/old/Sources/App.swift": latest]
        snapshot.oldestIndexedFileDates = ["/old/Sources/App.swift": old,
            "/old/Sources/API.h": old, "/old/Sources/Deleted.swift": old,
            "/old/Excluded/Private.h": old, "/private/Secret.h": old]
        snapshot.admittedHeaderPaths = ["/old/Sources/API.h", "/old/Excluded/Private.h", "/private/Secret.h"]
        let service = CartographService(configuration: .init(projectPath: "/old", include: ["Sources/**"]),
            environment: CartographEnvironment(fileSystem: InMemoryFileSystem(),
                indexProviderOverride: StaticIndexProvider(snapshot)))
        let captured = try service.captureSnapshot(in: AnalysisContext(snapshot: snapshot))
        #expect(Set(captured.snapshot.oldestIndexedFileDates?.keys.map { $0 } ?? []) == [
            "/old/Sources/App.swift", "/old/Sources/API.h", "/old/Sources/Deleted.swift",
        ])
        #expect(captured.snapshot.admittedHeaderPaths == ["/old/Sources/API.h"])
        let data = try JSONEncoder.cartographDefault().encode(captured)
        let moved = try JSONDecoder().decode(AnalysisSnapshotDocument.self, from: data).rebased(to: "/new")
        #expect(moved.snapshot.indexedFileDates?["/new/Sources/App.swift"] == latest)
        #expect(moved.snapshot.oldestIndexedFileDates?["/new/Sources/API.h"] == old)
        #expect(moved.snapshot.admittedHeaderPaths == ["/new/Sources/API.h"])
        #expect(moved.snapshot.oldestIndexedFileDates?["/new/Sources/Deleted.swift"] == old)
        #expect(!String(decoding: data, as: UTF8.self).contains("Secret.h"))
        #expect(!String(decoding: data, as: UTF8.self).contains("Private.h"))
    }

    @Test("스냅샷 캡처는 대상 종류만 다른 참조도 입력 순서와 무관하게 정렬한다")
    func captureOrdersSameKeyReferencesDeterministically() throws {
        // 옛 캡처와 새 인덱스가 섞이면 소스·대상·위치·출처는 같고 대상 종류만 다른
        // 참조가 생길 수 있다. 종류를 정렬 키에 넣지 않으면 입력 순서가 출력에 남아
        // 스냅샷 diff 가 실행마다 흔들린다.
        func capture(_ targetKinds: [SymbolKind]) throws -> [IndexedReference] {
            var builder = SnapshotBuilder(path: "/current/Sources/App.swift")
            builder.symbol("Source", name: "Source")
            for kind in targetKinds {
                builder.reference(from: "Source", to: "Target", kind: .reference,
                    targetKind: kind, origin: .compiler)
            }
            let context = AnalysisContext(snapshot: builder.build(), pathFilter: .passthrough)
            return try service(snapshot: .init()).captureSnapshot(in: context).snapshot.references
        }
        let forward = try capture([.structType, .function])
        let reversed = try capture([.function, .structType])
        #expect(forward == reversed)
        #expect(forward.map(\.targetKind) == [.function, .structType])
    }

    @Test("스냅샷 재기준화가 import 위치와 모듈 사용 근거의 경로도 옮긴다")
    func rebaseMovesImportFacts() {
        var builder = SnapshotBuilder(path: "/old/Sources/App.swift")
        builder.symbol("Local", name: "Local", path: "/old/Sources/App.swift")
        builder.importDecl("Foundation", path: "/old/Sources/App.swift", line: 1)
        builder.fileModuleUsage(path: "/old/Sources/App.swift", owningModule: "App",
            referencedModules: ["App", "Foundation"])
        // 프로젝트 밖 경로(브리징 헤더 등)의 근거는 그대로 둔다.
        builder.fileModuleUsage(path: "/sdk/Bridging.h", owningModule: "MyLib",
            referencedModules: ["MyLib"], hasUnattributedReferences: true)
        let document = AnalysisSnapshotDocument(projectRoot: "/old", snapshot: builder.build())
        let moved = document.rebased(to: "/new")
        #expect(moved.snapshot.imports.first?.location.path == "/new/Sources/App.swift")
        #expect(moved.snapshot.fileModuleUsages["/new/Sources/App.swift"]?.referencedModules
            == ["App", "Foundation"])
        #expect(moved.snapshot.fileModuleUsages["/old/Sources/App.swift"] == nil)
        #expect(moved.snapshot.fileModuleUsages["/sdk/Bridging.h"]?.hasUnattributedReferences == true)
    }

    @Test("스냅샷 재기준화는 import 의 위치만 바꾸고 판정 표식을 전부 보존한다")
    func rebaseKeepsEveryImportFlag() throws {
        // 필드를 하나씩 옮겨 적으면 빠진 필드가 조용히 기본값이 된다. `ignore:all` 출처를 잃으면 같은 소스를
        // 다른 경로에 체크아웃했다는 이유로 불필요한 무시 주석 판정이 달라진다.
        let original = IndexedImport(
            modulePath: ["Foundation", "Date"], scopedKind: "struct", isConditional: true, isReexported: true,
            isIgnored: true, isIgnoredOnlyByFileComment: true, fileHasConditionalCompilation: true,
            sourceIsNewerThanIndex: true, location: .init(path: "/old/Sources/App.swift", line: 3, column: 5)
        )
        var snapshot = IndexSnapshot()
        snapshot.imports = [original]
        let document = AnalysisSnapshotDocument(projectRoot: "/old", snapshot: snapshot)
        let moved = try #require(document.rebased(to: "/new").snapshot.imports.first)
        #expect(moved.isIgnoredOnlyByFileComment)
        #expect(moved.sourceIsNewerThanIndex == true)
        #expect(moved.location == .init(path: "/new/Sources/App.swift", line: 3, column: 5))
        #expect(moved.relocated(to: original.location) == original)
    }

    @Test("스냅샷 캡처는 잘린 파일의 import와 모듈 사용 근거를 담지 않는다")
    func captureDropsImportFactsOfExcludedFiles() throws {
        // 남은 정점이 없는 파일의 import는 판정 재료가 못 된다 — 그대로 담으면
        // --before 비교가 어느 import가 잘렸는지 모른 채 보고한다.
        var builder = SnapshotBuilder(path: "/current/Sources/App.swift")
        builder.symbol("Included", name: "Included", path: "/current/Sources/App.swift")
        builder.importDecl("Foundation", path: "/current/Sources/App.swift", line: 1)
        builder.fileModuleUsage(path: "/current/Sources/App.swift", owningModule: "App",
            referencedModules: ["App"])
        builder.importDecl("Combine", path: "/current/Generated/Record.swift", line: 1)
        builder.fileModuleUsage(path: "/current/Generated/Record.swift", owningModule: "App",
            referencedModules: ["Combine"])
        let context = AnalysisContext(snapshot: builder.build(), pathFilter: .passthrough)
        let captured = try service(snapshot: .init()).captureSnapshot(in: context)
        #expect(captured.snapshot.imports.map(\.module) == ["Foundation"])
        #expect(captured.snapshot.fileModuleUsages.keys.sorted() == ["/current/Sources/App.swift"])
    }

    // MARK: - 범위 서브그래프 비교

    /// 두 파일에 걸친 시나리오의 골격. `call` 이 있으면 caller → callee 호출이 있다.
    private func changedFiles(call: Bool, extra: (inout SnapshotBuilder) -> Void = { _ in }) -> IndexSnapshot {
        var builder = SnapshotBuilder(path: "/current/Sources/A.swift")
        builder.symbol("caller", name: "caller()", kind: .function, path: "/current/Sources/A.swift")
        builder.symbol("callee", name: "callee()", kind: .function, path: "/current/Sources/B.swift")
        if call {
            builder.reference(from: "caller", to: "callee", kind: .call, path: "/current/Sources/A.swift")
        }
        extra(&builder)
        return builder.build()
    }

    @Test("변경된 두 파일 사이에서 사라진 간선은 영향 목록에 없어도 범위 비교에 나타난다")
    func removedEdgeBetweenChangedFilesSurfacesInScopeDiff() throws {
        // 파일 시드 영향은 변경 정점의 소비자만 걷는다. 호출이 사라지면 양 끝이
        // 전부 변경 범위에 들어가므로 affected 집합만 비교하면 이 간선은 영원히
        // 보이지 않는다 — 범위 안의 서브그래프를 직접 대조해야 한다.
        let (document, _) = try comparison(
            current: changedFiles(call: false),
            before: .init(projectRoot: "/current", snapshot: changedFiles(call: true)),
            symbols: [], files: ["Sources/A.swift", "Sources/B.swift"])
        #expect(document.current.affected.isEmpty)
        #expect(document.before.affected.isEmpty)
        #expect(document.scopeDiff.removedEdgeCount == 1)
        let edge = try #require(document.scopeDiff.removedEdges.first)
        #expect(edge.source.usr == "caller")
        #expect(edge.target.usr == "callee")
        #expect(edge.kind == "call")
        #expect(document.scopeDiff.addedEdgeCount == 0)
        #expect(document.scopeDiff.addedSymbolCount == 0)
        #expect(document.scopeDiff.removedSymbolCount == 0)
    }

    @Test("범위 안에 생긴 간선과 범위 안에서만 존재하는 선언을 함께 보고한다")
    func scopeDiffReportsAddedEdgesAndSymbolMembership() throws {
        let before = changedFiles(call: false) { builder in
            builder.symbol("old", name: "old()", kind: .function, path: "/current/Sources/A.swift")
        }
        let current = changedFiles(call: true) { builder in
            builder.symbol("fresh", name: "fresh()", kind: .function, path: "/current/Sources/B.swift")
        }
        let (document, _) = try comparison(
            current: current,
            before: .init(projectRoot: "/current", snapshot: before),
            symbols: [], files: ["Sources/A.swift", "Sources/B.swift"])
        #expect(document.scopeDiff.addedEdges.map {
            "\($0.source.usr ?? "?")->\($0.target.usr ?? "?"):\($0.kind)"
        } == ["caller->callee:call"])
        #expect(document.scopeDiff.removedSymbols.map(\.usr) == ["old"])
        #expect(document.scopeDiff.addedSymbols.map(\.usr) == ["fresh"])
    }

    @Test("범위 밖 정점에 닿는 간선의 변화는 범위 비교에 섞이지 않는다")
    func scopeDiffIgnoresEdgesLeavingTheScope() throws {
        // 범위 밖 정점으로 향하는 간선의 소멸은 이 비교가 답하는 영역이 아니다.
        // "선택한 코드 사이에서 무엇이 바뀌었는가"에 다른 파일로의 의존 제거를
        // 섞으면 목록이 선택 범위를 넘어 흘러간다. 그 답은 더 넓은 선택이 준다.
        let before = changedFiles(call: false) { builder in
            builder.symbol("x", name: "x()", kind: .function, path: "/current/Sources/C.swift")
            builder.symbol("y", name: "y()", kind: .function, path: "/current/Sources/C.swift")
            builder.reference(from: "caller", to: "x", kind: .call, path: "/current/Sources/A.swift")
            builder.reference(from: "x", to: "y", kind: .call, path: "/current/Sources/C.swift")
        }
        let current = changedFiles(call: false) { builder in
            builder.symbol("x", name: "x()", kind: .function, path: "/current/Sources/C.swift")
            builder.symbol("y", name: "y()", kind: .function, path: "/current/Sources/C.swift")
        }
        let (document, _) = try comparison(
            current: current,
            before: .init(projectRoot: "/current", snapshot: before),
            symbols: [], files: ["Sources/A.swift", "Sources/B.swift"])
        #expect(document.scopeDiff.removedEdgeCount == 0)
        #expect(document.scopeDiff.removedSymbolCount == 0)
        #expect(document.scopeDiff.addedEdgeCount == 0)
        #expect(document.scopeDiff.addedSymbolCount == 0)
    }

    @Test("양쪽 그래프가 다른 간선 종류를 담면 상대가 담을 수 있던 종류만 대조하고 한계로 알린다")
    func edgeKindMismatchRestrictsDiffAndWarns() throws {
        // 과거 스냅샷이 call 간선만 기록했다면 그 그래프에는 reference 간선이
        // 원래 없다. 현재에만 보이는 reference 간선을 "생겼다"고 하면 필터가
        // 만든 허상이므로, 비교는 상대가 담을 수 있던 종류로만 제한한다.
        let before = changedFiles(call: true) { builder in
            builder.symbol("dep", name: "dep()", kind: .function, path: "/current/Sources/B.swift")
            builder.symbol("peer", name: "peer()", kind: .function, path: "/current/Sources/A.swift")
            builder.reference(from: "caller", to: "dep", kind: .call, path: "/current/Sources/A.swift")
            builder.reference(from: "caller", to: "peer", kind: .reference, path: "/current/Sources/A.swift")
        }
        let current = changedFiles(call: true) { builder in
            builder.symbol("dep", name: "dep()", kind: .function, path: "/current/Sources/B.swift")
            builder.symbol("peer", name: "peer()", kind: .function, path: "/current/Sources/A.swift")
            builder.reference(from: "caller", to: "peer", kind: .reference, path: "/current/Sources/A.swift")
        }
        let (document, _) = try comparison(
            current: current,
            before: .init(projectRoot: "/current", snapshot: before, edgeKinds: [.call]),
            symbols: [], files: ["Sources/A.swift", "Sources/B.swift"])
        #expect(document.scopeDiff.removedEdges.map {
            "\($0.source.usr ?? "?")->\($0.target.usr ?? "?"):\($0.kind)"
        } == ["caller->dep:call"])
        #expect(document.scopeDiff.addedEdgeCount == 0)
        #expect(document.limitations.contains { $0.hasPrefix("edge-kind-filter-mismatch:") })
    }

    @Test("범위 비교 목록이 한도를 넘기면 전체 개수를 남기고 잘림을 표시한다")
    func scopeDiffTruncationKeepsCounts() throws {
        let before = changedFiles(call: false) { builder in
            builder.symbol("other", name: "other()", kind: .function, path: "/current/Sources/B.swift")
            builder.reference(from: "caller", to: "callee", kind: .call, path: "/current/Sources/A.swift")
            builder.reference(from: "caller", to: "other", kind: .call, path: "/current/Sources/A.swift")
        }
        let current = changedFiles(call: false) { builder in
            builder.symbol("other", name: "other()", kind: .function, path: "/current/Sources/B.swift")
        }
        let (document, _) = try comparison(
            current: current,
            before: .init(projectRoot: "/current", snapshot: before),
            symbols: [], files: ["Sources/A.swift", "Sources/B.swift"], limit: 1)
        #expect(document.scopeDiff.removedEdgeCount == 2)
        #expect(document.scopeDiff.removedEdges.count == 1)
        #expect(document.scopeDiff.truncated)
        #expect(document.truncated)
    }
}
