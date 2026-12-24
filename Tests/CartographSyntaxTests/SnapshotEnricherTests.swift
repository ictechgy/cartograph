import CartographCore
import CartographSyntax
import CartographTestSupport
import Foundation
import Testing

@Suite("스냅샷 보강")
struct SnapshotEnricherTests {
    @Test("구문 정보가 접근 수준과 속성을 채운다")
    func fillsAccessibilityAndAttributes() {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, path: "/p/App.swift", line: 1)
        let snapshot = builder.build()

        let facts = [
            "/p/App.swift": SourceFileFacts(
                path: "/p/App.swift",
                declarations: [
                    DeclarationFacts(name: "App", line: 1, accessibility: .publicLevel, attributes: [.entryPoint])
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(snapshot, with: facts)
        #expect(enriched.symbols[0].accessibility == .publicLevel)
        #expect(enriched.symbols[0].attributes.contains(.entryPoint))
    }

    @Test("인덱스보다 새로운 소스의 import 에만 낡음 표식을 단다")
    func marksImportsOfSourcesNewerThanTheIndex() {
        let fileSystem = InMemoryFileSystem(files: [
            "/p/Fresh.swift": "import Combine\n", "/p/Stale.swift": "import Combine\n",
            "/p/Undated.swift": "import Combine\n",
        ])
        let indexed = Date(timeIntervalSince1970: 100)
        fileSystem.setModificationDate(Date(timeIntervalSince1970: 50), for: "/p/Fresh.swift")
        fileSystem.setModificationDate(Date(timeIntervalSince1970: 150), for: "/p/Stale.swift")
        fileSystem.setModificationDate(Date(timeIntervalSince1970: 150), for: "/p/Undated.swift")
        var builder = SnapshotBuilder()
        for name in ["Fresh", "Stale", "Undated"] {
            builder.symbol(name, kind: .structType, path: "/p/\(name).swift")
        }
        var snapshot = builder.build()
        snapshot.indexedFileDates = ["/p/Fresh.swift": indexed, "/p/Stale.swift": indexed]

        let enriched = SnapshotEnricher(fileSystem: fileSystem).enrich(snapshot)
        let marks = Dictionary(uniqueKeysWithValues: enriched.imports.map {
            ($0.location.path, $0.sourceIsNewerThanIndex)
        })
        #expect(marks == ["/p/Fresh.swift": nil, "/p/Stale.swift": true, "/p/Undated.swift": nil])
    }

    @Test("줄 번호가 크게 어긋나도 이름이 맞으면 찾는다")
    func fallsBackToNameMatching() {
        // 매크로 확장이나 생성 코드에서는 인덱스와 구문의 줄 번호가 어긋날 수 있다.
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, path: "/p/App.swift", line: 42)
        let facts = [
            "/p/App.swift": SourceFileFacts(
                path: "/p/App.swift",
                declarations: [
                    DeclarationFacts(name: "App", line: 1, accessibility: .publicLevel, attributes: [])
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        #expect(enriched.symbols[0].accessibility == .publicLevel)
    }

    @Test("인자 라벨이 붙은 인덱스 이름도 구문 선언과 맞춘다")
    func matchesIndexNamesCarryingArgumentLabels() {
        // 인덱스는 `emit(_:options:)` 로, 구문 분석은 `emit` 으로 부른다.
        // 이 정규화가 없으면 함수·메서드·이니셜라이저·연관값 케이스는
        // 이름으로 절대 매칭되지 않는다.
        var builder = SnapshotBuilder()
        builder.symbol("emit(_:options:)", kind: .method, path: "/p/A.swift", line: 9)
        builder.symbol("init(value:)", kind: .initializer, path: "/p/A.swift", line: 20)
        builder.symbol("found(_:)", kind: .enumCase, path: "/p/A.swift", line: 30)
        let facts = [
            "/p/A.swift": SourceFileFacts(
                path: "/p/A.swift",
                declarations: [
                    DeclarationFacts(name: "emit", line: 9, accessibility: .publicLevel, attributes: []),
                    DeclarationFacts(name: "init", line: 20, accessibility: .privateLevel, attributes: []),
                    DeclarationFacts(name: "found", line: 30, accessibility: .publicLevel, attributes: []),
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        let byName = Dictionary(uniqueKeysWithValues: enriched.symbols.map { ($0.name, $0) })
        #expect(byName["emit(_:options:)"]?.accessibility == .publicLevel)
        #expect(byName["init(value:)"]?.accessibility == .privateLevel)
        #expect(byName["found(_:)"]?.accessibility == .publicLevel)
    }

    @Test("속성이 윗줄에 있어 줄이 어긋나도 이름으로 찾는다")
    func matchesWhenAttributeShiftsTheDeclarationLine() {
        // `@discardableResult` 가 윗줄이면 구문 쪽 줄은 속성 줄, 인덱스 쪽 줄은
        // 이름 줄이라 한 줄 어긋난다. 실제 저장소에서 private 선언이 internal 로
        // 보고되던 원인이다.
        var builder = SnapshotBuilder()
        builder.symbol("record(name:)", kind: .method, path: "/p/A.swift", line: 221)
        let facts = [
            "/p/A.swift": SourceFileFacts(
                path: "/p/A.swift",
                declarations: [
                    DeclarationFacts(name: "record", line: 220, accessibility: .privateLevel, attributes: [])
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        #expect(enriched.symbols[0].accessibility == .privateLevel)
    }

    @Test("한 줄에 선언이 여럿이면 이름이 맞는 쪽을 고른다")
    func doesNotAttachAnotherDeclarationOnTheSameLine() {
        // 같은 줄의 첫 선언을 그냥 쓰면 메서드가 타입의 정보를 물려받아
        // `@objc` 를 잃는다. 실제로 쓰이는 심볼이 미사용으로 보고되는 경로다.
        var builder = SnapshotBuilder()
        builder.symbol("restorePurchases()", kind: .method, path: "/p/A.swift", line: 1)
        let facts = [
            "/p/A.swift": SourceFileFacts(
                path: "/p/A.swift",
                declarations: [
                    DeclarationFacts(name: "SettingsVC", line: 1, accessibility: .publicLevel, attributes: []),
                    DeclarationFacts(
                        name: "restorePurchases", line: 1, accessibility: .internalLevel, attributes: [.objc]
                    ),
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        #expect(enriched.symbols[0].attributes.contains(.objc))
        #expect(enriched.symbols[0].accessibility == .internalLevel)
    }

    @Test("이름이 같은 선언이 여럿이면 줄이 가장 가까운 것을 쓴다")
    func choosesTheNearestDeclarationAmongSameNames() {
        var builder = SnapshotBuilder()
        builder.symbol("run()", kind: .method, path: "/p/A.swift", line: 51)
        let facts = [
            "/p/A.swift": SourceFileFacts(
                path: "/p/A.swift",
                declarations: [
                    DeclarationFacts(name: "run", line: 10, accessibility: .publicLevel, attributes: []),
                    DeclarationFacts(name: "run", line: 50, accessibility: .privateLevel, attributes: []),
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        #expect(enriched.symbols[0].accessibility == .privateLevel)
    }

    @Test("이름이 하나도 맞지 않으면 아무 정보도 붙이지 않는다")
    func attachesNothingWhenNoNameMatches() {
        var builder = SnapshotBuilder()
        builder.symbol("Unknown", kind: .structType, path: "/p/A.swift", line: 1)
        let facts = [
            "/p/A.swift": SourceFileFacts(
                path: "/p/A.swift",
                declarations: [
                    DeclarationFacts(name: "Other", line: 1, accessibility: .publicLevel, attributes: [.entryPoint])
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        #expect(enriched.symbols[0].accessibility == .internalLevel)
        #expect(enriched.symbols[0].attributes.isEmpty)
    }

    @Test("파일 단위 무시는 그 파일의 모든 심볼에 적용된다")
    func fileLevelIgnoreAppliesToEverySymbol() {
        var builder = SnapshotBuilder()
        builder.symbol("A", kind: .structType, path: "/p/Generated.swift", line: 1)
        builder.symbol("B", kind: .structType, path: "/p/Generated.swift", line: 9)
        builder.symbol("C", kind: .structType, path: "/p/Normal.swift", line: 1)

        let facts = [
            "/p/Generated.swift": SourceFileFacts(
                path: "/p/Generated.swift", declarations: [], ignoresEntireFile: true
            )
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        let byUSR = enriched.symbolsByUSR()
        #expect(byUSR["A"]?.attributes.contains(.ignoreComment) == true)
        #expect(byUSR["B"]?.attributes.contains(.ignoreComment) == true)
        #expect(byUSR["C"]?.attributes.contains(.ignoreComment) == false)
    }

    @Test("구문 정보가 없는 파일의 심볼은 그대로 둔다")
    func symbolsWithoutFactsAreUnchanged() {
        var builder = SnapshotBuilder()
        builder.symbol("A", kind: .structType, path: "/p/Unknown.swift")
        let snapshot = builder.build()
        #expect(SnapshotEnricher.enrich(snapshot, with: [:]) == snapshot)
    }

    @Test("파일을 읽어 실제로 보강한다")
    func enrichesFromFileSystem() {
        let fileSystem = InMemoryFileSystem(files: [
            "/p/App.swift": """
                @main
                public struct App {}
                """
        ])
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, path: "/p/App.swift", line: 2)

        let enriched = SnapshotEnricher(fileSystem: fileSystem).enrich(builder.build())
        #expect(enriched.symbols[0].accessibility == .publicLevel)
        #expect(enriched.symbols[0].attributes.contains(.entryPoint))
    }

    @Test("삭제된 파일은 언어와 무관하게 누락된 경로를 함께 돌려준다", arguments: ["swift", "m", "mm", "h"])
    func missingFilesAreReported(suffix: String) {
        // 인덱스에는 남아 있지만 이미 삭제된 파일 때문에 분석 전체가 실패해서는 안 된다.
        var builder = SnapshotBuilder()
        builder.symbol("Ghost", kind: .structType, path: "/p/Deleted.\(suffix)")
        let snapshot = builder.build()
        let result = SnapshotEnricher(fileSystem: InMemoryFileSystem()).enrichWithDiagnostics(snapshot)
        #expect(result.snapshot == snapshot)
        #expect(result.missingSourcePaths == ["/p/Deleted.\(suffix)"])
        #expect(result.unreadableSourcePaths.isEmpty)
    }

    @Test("권한 오류는 언어와 무관하게 불완전한 소스 표식을 남긴다", arguments: ["swift", "m", "mm", "h"])
    func unreadableSourcesAreMarked(suffix: String) {
        let path = "/p/Service.\(suffix)"
        let fileSystem = InMemoryFileSystem(files: [path: "// cartograph:ignore\npublic struct Service {}"])
        fileSystem.setReadError(.fileReadNoPermission, for: path)
        var builder = SnapshotBuilder()
        builder.symbol("Service", kind: .structType, path: path, line: 2)
        let enricher = SnapshotEnricher(fileSystem: fileSystem)
        let result = enricher.enrichWithDiagnostics(builder.build())
        #expect(result.missingSourcePaths.isEmpty)
        #expect(result.unreadableSourcePaths == [path])
        #expect(result.snapshot.symbols[0].attributes.contains(.sourceUnavailable))

        fileSystem.setReadError(nil, for: path)
        let recovered = enricher.enrichWithDiagnostics(result.snapshot)
        #expect(recovered.unreadableSourcePaths.isEmpty)
        #expect(!recovered.snapshot.symbols[0].attributes.contains(.sourceUnavailable))
        if suffix == "swift" { #expect(recovered.snapshot.symbols[0].accessibility == .publicLevel) }
    }

    @Test("존재 여부도 확인할 수 없는 권한 오류를 삭제로 숨기지 않는다")
    func inaccessibleParentIsNotTreatedAsMissing() {
        let fileSystem = InMemoryFileSystem()
        fileSystem.setReadError(.fileReadNoPermission, for: "/p/Hidden.swift")
        var builder = SnapshotBuilder()
        builder.symbol("Hidden", kind: .structType, path: "/p/Hidden.swift")
        let result = SnapshotEnricher(fileSystem: fileSystem).enrichWithDiagnostics(builder.build())
        #expect(result.unreadableSourcePaths == ["/p/Hidden.swift"])
        #expect(result.missingSourcePaths.isEmpty)
    }

    @Test("선언이 없는 인덱스 소스도 접근 실패를 숨기지 않는다", arguments: ["swift", "m", "mm", "h"])
    func indexedFilesWithoutSymbolsAreChecked(suffix: String) {
        let path = "/p/OnlyReferences.\(suffix)"
        let fileSystem = InMemoryFileSystem(files: [path: ""])
        fileSystem.setReadError(.fileReadNoPermission, for: path)
        let snapshot = IndexSnapshot(indexedFileDates: [path: Date(timeIntervalSince1970: 1)])
        let result = SnapshotEnricher(fileSystem: fileSystem).enrichWithDiagnostics(snapshot)
        #expect(result.unreadableSourcePaths == [path])
        #expect(result.snapshot.symbols.isEmpty)
    }

    @Test("분석한 소스 바이트의 지문을 캐시를 썼는지와 무관하게 돌려준다")
    func reportsTheDigestOfTheAnalyzedBytes() throws {
        // 고치는 쪽은 이 값으로 분석한 뒤의 저장을 알아본다. 캐시에서 되살린 사실이 예전 지문을 들고 오면 안 된다.
        let path = "/p/A.swift"
        let hidden = "/p/Hidden.swift"
        let fileSystem = InMemoryFileSystem(files: [path: "struct A {}\n"])
        fileSystem.setReadError(.fileReadNoPermission, for: hidden)
        var builder = SnapshotBuilder()
        builder.symbol("A", kind: .structType, path: path)
        builder.symbol("Hidden", kind: .structType, path: hidden)
        let enricher = SnapshotEnricher(fileSystem: fileSystem, retention: .default, cachePath: "/cache.json")
        let first = enricher.enrichWithDiagnostics(builder.build()).sourceDigests
        #expect(first == [path: "5adf9d55551c894db7b263a573c7673cf99d058f9740388e01abaf94214dbad4"])
        #expect(enricher.enrichWithDiagnostics(builder.build()).sourceDigests == first)
        try fileSystem.write(text: "struct A { }\n", to: path)
        let edited = enricher.enrichWithDiagnostics(builder.build()).sourceDigests
        #expect(edited[path] != nil)
        #expect(edited[path] != first[path])
    }

    @Test("Swift 가 아닌 파일은 분석하지 않는다")
    func nonSwiftFilesAreIgnored() {
        let fileSystem = InMemoryFileSystem(files: ["/p/Legacy.m": "@implementation Legacy @end"])
        var builder = SnapshotBuilder()
        builder.symbol("Legacy", kind: .classType, path: "/p/Legacy.m")
        let snapshot = builder.build()
        #expect(SnapshotEnricher(fileSystem: fileSystem).enrich(snapshot) == snapshot)
    }
}

@Suite("파라미터 사용 근거 보강")
struct ParameterEnrichmentTests {
    private func snapshotWithParameter() -> IndexSnapshot {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, path: "/p/App.swift")
        builder.parameter("p:x", name: "x", functionUSR: "App.run",
            path: "/p/App.swift", line: 10, column: 20)
        return builder.build()
    }

    @Test("본문 스캔 결과가 파라미터의 사용 여부를 채운다")
    func joinsUsageByLocation() {
        let facts = [
            "/p/App.swift": SourceFileFacts(
                path: "/p/App.swift",
                declarations: [],
                parameterUsages: [
                    ParameterUsageFacts(
                        name: "x",
                        location: SourceLocation(path: "/p/App.swift", line: 10, column: 20),
                        isUsedInBody: true
                    )
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(snapshotWithParameter(), with: facts)
        #expect(enriched.parameters[0].isReferenced == true)
    }

    @Test("스캔 결과에 없는 위치의 파라미터는 모름으로 남는다")
    func unmatchedParameterStaysUnknown() {
        let facts = [
            "/p/App.swift": SourceFileFacts(
                path: "/p/App.swift",
                declarations: [],
                parameterUsages: [
                    ParameterUsageFacts(
                        name: "other",
                        location: SourceLocation(path: "/p/App.swift", line: 99, column: 5),
                        isUsedInBody: false
                    )
                ]
            )
        ]
        let enriched = SnapshotEnricher.enrich(snapshotWithParameter(), with: facts)
        #expect(enriched.parameters[0].isReferenced == nil)
    }

    @Test("사실이 없는 파일의 파라미터는 모름으로 남는다")
    func unscannedFileStaysUnknown() {
        let enriched = SnapshotEnricher.enrich(snapshotWithParameter(), with: [:])
        #expect(enriched.parameters[0].isReferenced == nil)
    }

    @Test("파라미터 스캔을 안 한 옛 캐시 사실은 모름으로 남는다")
    func cachedFactsWithoutUsagesStayUnknown() {
        let facts = [
            "/p/App.swift": SourceFileFacts(path: "/p/App.swift", declarations: [])
        ]
        let enriched = SnapshotEnricher.enrich(snapshotWithParameter(), with: facts)
        #expect(enriched.parameters[0].isReferenced == nil)
    }
}

@Suite("import 사실 보강")
struct ImportEnrichmentTests {
    private func importFact(_ modulePath: String, path: String, line: Int) -> IndexedImport {
        IndexedImport(
            modulePath: modulePath.components(separatedBy: "."),
            location: SourceLocation(path: path, line: line, column: 1)
        )
    }

    @Test("구문 스캔의 import 사실을 파일 순으로 스냅샷에 싣는다")
    func joinsImportsSortedByPath() {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, path: "/p/B.swift")
        let facts = [
            "/p/B.swift": SourceFileFacts(
                path: "/p/B.swift", declarations: [],
                imports: [importFact("CartographCore", path: "/p/B.swift", line: 2)]
            ),
            "/p/A.swift": SourceFileFacts(
                path: "/p/A.swift", declarations: [],
                imports: [importFact("Foundation", path: "/p/A.swift", line: 1)]
            ),
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        #expect(enriched.imports.map(\.location.path) == ["/p/A.swift", "/p/B.swift"])
        #expect(enriched.imports.map(\.module) == ["Foundation", "CartographCore"])
    }

    @Test("사실을 얻지 못한 파일의 import는 스냅샷에 남기지 않는다")
    func dropsImportsWithoutFacts() {
        // 인덱스는 import의 속성·`#if` 여부를 모른다. 구문 사실이 없는 파일의
        // import를 남기면 판정 재료가 반쪽짜리라 오탐이 되므로 통째로 뺀다.
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, path: "/p/Gone.swift")
        builder.importDecl("Foundation", path: "/p/Gone.swift", line: 1)
        let enriched = SnapshotEnricher.enrich(builder.build(), with: [:])
        #expect(enriched.imports.isEmpty)
    }

    @Test("import 스캔을 안 한 옛 캐시 사실은 그 파일의 import를 싣지 않는다")
    func cachedFactsWithoutImportsContributeNothing() {
        var builder = SnapshotBuilder()
        builder.symbol("App", kind: .structType, path: "/p/App.swift")
        builder.importDecl("Foundation", path: "/p/App.swift", line: 1)
        let facts = [
            "/p/App.swift": SourceFileFacts(path: "/p/App.swift", declarations: [])
        ]
        let enriched = SnapshotEnricher.enrich(builder.build(), with: facts)
        #expect(enriched.imports.isEmpty)
    }
}
