import CartographCore
@testable import CartographKit
@testable import CartographSyntax
import CartographTestSupport
import Foundation
import Testing

/// route-call 사실에 붙는 USR 과, 못 붙였을 때 문서가 말하는 까닭.
@Suite("HTTP 호출의 USR 결합")
struct RouteSymbolMatchTests {
    private static let path = "/p/Sources/Api.swift"
    private static let source = """
        struct Api {
            func load() { _ = URLRequest(url: URL(string: "https://api.example.com/v1/items")!) }
        }
        """

    private func document(
        source: String = source, _ configure: (inout SnapshotBuilder) -> Void
    ) throws -> RouteCallsDocument {
        var builder = SnapshotBuilder(module: "App", path: Self.path)
        configure(&builder)
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        return try CartographService(configuration: configuration, environment: CartographEnvironment(
            fileSystem: InMemoryFileSystem(files: [Self.path: source]),
            indexProviderOverride: StaticIndexProvider(builder.build())
        )).routeCalls()
    }

    private func symbol(_ document: RouteCallsDocument) throws -> BridgeFactsDocument.Fact.Symbol? {
        #expect(document.facts.count == 1)
        return try #require(document.facts.first).symbol
    }

    @Test("같은 파일을 두 모듈이 컴파일하면 USR 사전순 첫 값을 붙이고 모듈 이름을 알린다")
    func sameSourceInSeveralModules() throws {
        for order in [["AppDev", "App"], ["App", "AppDev"]] {
            let result = try document { builder in
                for module in order {
                    builder.symbol("s:\(module)4load", name: "load()", kind: .method, module: module, line: 2, column: 10)
                }
            }
            #expect(try symbol(result)?.usr == "s:App4load")
            #expect(try symbol(result)?.qualifiedName == "Api.load")
            #expect(result.limitations == [
                "route-usrs-multi-module: 1 route-call fact(s) are inside declarations that several modules compile from the "
                    + "same source, so each carries only the first of their USRs; modules: [\"App\",\"AppDev\"]",
            ])
        }
    }

    @Test("모듈만 다른 것이 아니면 동률인 후보를 고르지 않고 그 까닭을 센다")
    func differentDeclarationsStayUnresolved() throws {
        for second in [("App", SymbolKind.method), ("AppDev", .function)] {
            let result = try document { builder in
                for (index, candidate) in [("App", SymbolKind.method), second].enumerated() {
                    builder.symbol("s:\(index)", name: "load()", kind: candidate.1, module: candidate.0, line: 2, column: 10)
                }
            }
            #expect(try symbol(result)?.usr == nil, "\(second)")
            #expect(try symbol(result)?.qualifiedName == "Api.load", "\(second)")
            #expect(result.limitations == [
                "missing-route-usrs: 1 route-call fact(s) lack indexed identities; 1 matched several indexed declarations",
            ], "\(second)")
        }
    }

    @Test("이름 토큰의 위치에 있는 심볼만 그 선언이고, 같은 줄이나 가까운 줄의 동명 심볼은 아니다")
    func positionDecidesAmongNamesakes() throws {
        let sameLine = try document { builder in
            builder.symbol("s:0", name: "load()", kind: .method, module: "AppDev", line: 2, column: 30)
            builder.symbol("s:1", name: "load()", kind: .method, module: "App", line: 2, column: 10)
        }
        #expect(try symbol(sameLine)?.usr == "s:1")
        #expect(sameLine.limitations.isEmpty)
        for lines in [(1, 3), (2, 2)] {
            let elsewhere = try document { builder in
                builder.symbol("s:0", name: "load()", kind: .method, module: "App", line: lines.0, column: 30)
                builder.symbol("s:1", name: "load()", kind: .method, module: "AppDev", line: lines.1, column: 30)
            }
            #expect(try symbol(elsewhere)?.usr == nil, "\(lines)")
            #expect(elsewhere.limitations == [
                "missing-route-usrs: 1 route-call fact(s) lack indexed identities; 1 matched no indexed declaration",
            ], "\(lines)")
        }
    }

    /// 두 모듈이 함께 컴파일한 선언들. 위치는 이름 토큰이다.
    private static func shared(_ names: [(String, Int, Int)]) -> (inout SnapshotBuilder) -> Void {
        { builder in
            for module in ["AppDev", "App"] {
                for (name, line, column) in names {
                    builder.symbol("s:\(module)-\(line)", name: name, kind: .method, module: module, line: line, column: column)
                }
            }
        }
    }

    private static func usrs(_ document: RouteCallsDocument) -> [String: String?] {
        Dictionary(uniqueKeysWithValues: document.facts.map { ($0.channel ?? "?", $0.symbol?.usr) })
    }

    @Test("인덱스에 없는 선언은 두 모듈이 컴파일한 동명 선언의 USR 을 얻지 않는다")
    func excludedDeclarationsDoNotBorrowUSRs() throws {
        let conditional = try document(source: """
            struct Api {
                func load() { _ = URLRequest(url: URL(string: "https://api.example.com/real")!) }
            }
            #if STAGING
            struct Beta {
                func load() { _ = URLRequest(url: URL(string: "https://api.example.com/preview")!) }
            }
            #endif
            """, Self.shared([("load()", 2, 10)]))
        #expect(Self.usrs(conditional) == ["/real": "s:App-2", "/preview": nil])
        #expect(conditional.facts.compactMap(\.symbol?.qualifiedName).sorted() == ["Api.load", "Beta.load"])
        #expect(conditional.limitations == [
            "missing-route-usrs: 1 route-call fact(s) lack indexed identities; 1 matched no indexed declaration",
            "route-usrs-multi-module: 1 route-call fact(s) are inside declarations that several modules compile from the "
                + "same source, so each carries only the first of their USRs; modules: [\"App\",\"AppDev\"]",
        ])

        let local = try document(source: """
            struct Api {
                func send(id: String) {}
                func load() {
                    func send() { _ = URLRequest(url: URL(string: "https://api.example.com/local")!) }
                    send()
                }
            }
            """, Self.shared([("send(id:)", 2, 10), ("load()", 3, 10)]))
        #expect(Self.usrs(local) == ["/local": nil])
        #expect(local.limitations == [
            "missing-route-usrs: 1 route-call fact(s) lack indexed identities; 1 matched no indexed declaration",
        ])
    }

    @Test("한 타깃만 컴파일한 동명 선언이 하나뿐이어도 다른 선언의 USR 을 얻지 않는다")
    func namesakesOfAnAsymmetricBuildDoNotLendUSRs() throws {
        // App 만 RELEASE 를 켜고 STAGING 은 아무도 켜지 않은 빌드. `load()` 심볼은 `Api.load` 하나뿐이다.
        let source = """
            #if RELEASE
            struct Api {
                func load() { _ = URLRequest(url: URL(string: "https://api.example.com/real")!) }
            }
            #endif
            #if STAGING
            struct Beta {
                func load() { _ = URLRequest(url: URL(string: "https://api.example.com/preview")!) }
            }
            #endif
            struct Common {
                func go() { _ = URLRequest(url: URL(string: "https://api.example.com/common")!) }
            }
            """
        let result = try document(source: source) { builder in
            builder.symbol("s:App-load", name: "load()", kind: .method, module: "App", line: 3, column: 10)
            for module in ["AppDev", "App"] {
                builder.symbol("s:\(module)-go", name: "go()", kind: .method, module: module, line: 12, column: 10)
            }
        }
        #expect(Self.usrs(result) == ["/real": "s:App-load", "/preview": nil, "/common": "s:App-go"])
        #expect(result.limitations == [
            "missing-route-usrs: 1 route-call fact(s) lack indexed identities; 1 matched no indexed declaration",
            "route-usrs-multi-module: 1 route-call fact(s) are inside declarations that several modules compile from the "
                + "same source, so each carries only the first of their USRs; modules: [\"App\",\"AppDev\"]",
        ])
    }

    @Test("이름 위치를 모르는 선언만 이름으로 찾고, 위치를 알면 가까운 유일한 동명 심볼도 붙이지 않는다")
    func nameMatchingNeedsAnUnknownPosition() {
        var builder = SnapshotBuilder(module: "App", path: Self.path)
        builder.symbol("s:only", name: "load()", kind: .method, line: 3, column: 10)
        let resolver = BridgeSymbolResolver(snapshot: builder.build(), freshPaths: [Self.path])
        for (column, usr) in [(nil, "s:only"), (10, "s:only"), (11, nil)] as [(Int?, String?)] {
            let declaration = EnclosingDeclaration(
                name: "load", indexName: "load()", qualifiedName: "Api.load", line: 3,
                nameLocation: column.map { SourceLocation(path: Self.path, line: 3, column: $0) }
            )
            let match = resolver.symbol(for: declaration, at: SourceLocation(path: Self.path, line: 3, column: 1))
            #expect(match.symbol?.usr == usr, "\(String(describing: column))")
            #expect(match.outcome == (usr == nil ? .notIndexed : .matched), "\(String(describing: column))")
        }
    }

    @Test("속성과 수식어가 앞줄에 있거나 이름을 백틱으로 감싸도 이름 토큰의 위치로 같은 선언을 찾는다")
    func nameTokenPositionSkipsAttributesAndModifiers() throws {
        let result = try document(source: """
            struct Api {
                @available(macOS 15, *)
                @discardableResult
                public static
                func load() -> Bool { URLRequest(url: URL(string: "https://api.example.com/attributed")!) != nil }
                private
                func `repeat`() { _ = URLRequest(url: URL(string: "https://api.example.com/quoted")!) }
                @MainActor
                init?(id: String) { _ = URLRequest(url: URL(string: "https://api.example.com/created")!) }
            }
            """, Self.shared([("load()", 5, 10), ("repeat()", 7, 10), ("init(id:)", 9, 5)]))
        #expect(Self.usrs(result) == ["/attributed": "s:App-5", "/quoted": "s:App-7", "/created": "s:App-9"])
        #expect(result.limitations.count == 1)
        #expect(result.limitations.first?.hasPrefix("route-usrs-multi-module: 3 ") == true)
    }

    private static let relabelled = "missing-route-usrs: 1 route-call fact(s) lack indexed identities; "
        + "1 matched a declaration indexed with other argument labels (rebuild the project)"

    /// 2행 10열에 `name` 메서드 하나를 둔 `Api`.
    private static func api(_ signature: String) -> String {
        """
        struct Api {
            func \(signature) { _ = URLRequest(url: URL(string: "https://api.example.com/v1/items")!) }
        }
        """
    }

    @Test("이름 자리가 같아도 색인된 인자 레이블이 다르면 빌드 뒤 바뀐 선언으로 보고 옛 USR 을 붙이지 않는다")
    func changedLabelsAtTheSamePositionAreNotBound() throws {
        let old: (inout SnapshotBuilder) -> Void = { $0.symbol("s:old", name: "load(id:)", kind: .method, line: 2, column: 10) }
        let unchanged = try document(source: Self.api("load(id: Int)"), old)
        #expect(try symbol(unchanged)?.usr == "s:old")
        #expect(unchanged.limitations.isEmpty)
        for signature in ["load(slug: String)", "load()", "load(_ id: Int)", "load(id: Int, page: Int)"] {
            let result = try document(source: Self.api(signature), old)
            #expect(try symbol(result)?.usr == nil, "\(signature)")
            #expect(try symbol(result)?.qualifiedName == "Api.load", "\(signature)")
            #expect(result.limitations == [Self.relabelled], "\(signature)")
        }
    }

    @Test("여러 타깃이 컴파일한 옛 선언의 사본만 있어도 레이블이 다르면 대표 USR 을 고르지 않는다")
    func staleCopiesInSeveralModulesAreNotBound() throws {
        let copies: (inout SnapshotBuilder) -> Void = { builder in
            builder.symbol("s:b", name: "load(id:)", kind: .method, module: "Beta", line: 2, column: 10)
            builder.symbol("s:a", name: "load(id:)", kind: .method, module: "Alpha", line: 2, column: 10)
        }
        for signature in ["load()", "load(slug: String)"] {
            let stale = try document(source: Self.api(signature), copies)
            #expect(try symbol(stale)?.usr == nil, "\(signature)")
            #expect(stale.limitations == [Self.relabelled], "\(signature)")
        }
        // 레이블이 그대로면 지금처럼 사전순 첫 값을 붙이고 모듈을 알린다.
        let current = try document(source: Self.api("load(id: Int)"), copies)
        #expect(try symbol(current)?.usr == "s:a")
        #expect(current.limitations.count == 1)
        #expect(current.limitations.first?.hasPrefix("route-usrs-multi-module: 1 ") == true)
        // 레이블이 서로 다른 두 심볼도 어느 쪽도 이 선언이 아니다.
        let overloads = try document { builder in
            builder.symbol("s:b", name: "load(id:)", kind: .method, module: "Beta", line: 2, column: 10)
            builder.symbol("s:a", name: "load(name:)", kind: .method, module: "Alpha", line: 2, column: 10)
        }
        #expect(try symbol(overloads)?.usr == nil)
        #expect(overloads.limitations == [Self.relabelled])
    }

    @Test("표기만 다른 이름은 레이블이 어긋난 것이 아니다")
    func spellingDifferencesStillBind() throws {
        // 실패 가능 이니셜라이저의 `init?(…)`, 레이블 목록을 적지 않는 이름.
        let failable = try document(source: """
            struct Api {
                init!(id: Int) { _ = URLRequest(url: URL(string: "https://api.example.com/v1/items")!) }
            }
            """) { $0.symbol("s:init", name: "init!(id:)", kind: .initializer, line: 2, column: 5) }
        #expect(try symbol(failable)?.usr == "s:init")
        let bare = try document { $0.symbol("s:bare", name: "load", kind: .method, line: 2, column: 10) }
        #expect(try symbol(bare)?.usr == "s:bare")
        #expect(failable.limitations.isEmpty && bare.limitations.isEmpty)
    }

    @Test("인덱스에 이름이 맞는 선언이 없는 것과 프로젝트 선언이 하나도 없는 것을 가른다")
    func missingReasonsAreDistinct() throws {
        let unrelated = try document { $0.symbol("s:x", name: "other()", kind: .method, line: 2) }
        #expect(unrelated.limitations == [
            "missing-route-usrs: 1 route-call fact(s) lack indexed identities; 1 matched no indexed declaration",
        ])
        // 외부 심볼만 있는 스토어도 이 프로젝트를 모르는 스토어다.
        let external = try document { $0.symbol("s:URL", name: "URL", kind: .structType, path: "/sdk/F.swift", isExternal: true) }
        #expect(external.limitations.count == 1)
        #expect(external.limitations[0].contains("the index store has no declarations of this project"))
        #expect(external.limitations[0].contains("--index-store"))
    }

    @Test("bridges 는 두 모듈의 같은 선언 가운데 어느 쪽도 고르지 않는다")
    func bridgesKeepRejectingTies() {
        var builder = SnapshotBuilder(module: "App", path: Self.path)
        builder.symbol("s:App", name: "install()", kind: .method, module: "App", line: 2)
        builder.symbol("s:AppDev", name: "install()", kind: .method, module: "AppDev", line: 2)
        let location = SourceLocation(path: Self.path, line: 2, column: 1)
        let declaration = EnclosingDeclaration(
            name: "install", indexName: "install()", qualifiedName: "P.install", line: 2, nameLocation: location
        )
        let resolver = BridgeSymbolResolver(snapshot: builder.build(), freshPaths: [Self.path])
        let fact = BridgeFact(kind: .methodHandle, target: .flutter, channel: "c", method: "m", location: location)
        #expect(resolver.resolve([ScannedBridgeFact(fact: fact, declaration: declaration)]).first?.symbol?.usr == nil)
        #expect(resolver.symbol(for: declaration, at: location).symbol?.usr == "s:App")
    }
}
