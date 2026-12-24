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

    private func document(_ configure: (inout SnapshotBuilder) -> Void) throws -> RouteCallsDocument {
        var builder = SnapshotBuilder(module: "App", path: Self.path)
        configure(&builder)
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        return try CartographService(configuration: configuration, environment: CartographEnvironment(
            fileSystem: InMemoryFileSystem(files: [Self.path: Self.source]),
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
        let first = ("App", SymbolKind.method, 2, 10)
        for second in [
            ("App", SymbolKind.method, 2, 10), ("AppDev", .function, 2, 10), ("AppDev", .method, 2, 30),
        ] {
            let result = try document { builder in
                for (index, candidate) in [first, second].enumerated() {
                    builder.symbol("s:\(index)", name: "load()", kind: candidate.1, module: candidate.0,
                                   line: candidate.2, column: candidate.3)
                }
            }
            #expect(try symbol(result)?.usr == nil, "\(second)")
            #expect(try symbol(result)?.qualifiedName == "Api.load", "\(second)")
            #expect(result.limitations == [
                "missing-route-usrs: 1 route-call fact(s) lack indexed identities; 1 matched several indexed declarations",
            ], "\(second)")
        }
        // 선언 줄에서 거리가 같은 위아래 두 선언.
        let equidistant = try document { builder in
            builder.symbol("s:0", name: "load()", kind: .method, module: "App", line: 1)
            builder.symbol("s:1", name: "load()", kind: .method, module: "AppDev", line: 3)
        }
        #expect(try symbol(equidistant)?.usr == nil)
    }

    @Test("레이블이 다른 후보만 있으면 기본 이름으로 물러나되 같은 선언의 모듈 중복만 푼다")
    func baseNameFallbackAcceptsModuleDuplicates() throws {
        let duplicated = try document { builder in
            builder.symbol("s:b", name: "load(id:)", kind: .method, module: "Beta", line: 2)
            builder.symbol("s:a", name: "load(id:)", kind: .method, module: "Alpha", line: 2)
        }
        #expect(try symbol(duplicated)?.usr == "s:a")
        let overloads = try document { builder in
            builder.symbol("s:b", name: "load(id:)", kind: .method, module: "Beta", line: 2)
            builder.symbol("s:a", name: "load(name:)", kind: .method, module: "Alpha", line: 2)
        }
        #expect(try symbol(overloads)?.usr == nil)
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
        let declaration = EnclosingDeclaration(name: "install", indexName: "install()", qualifiedName: "P.install", line: 2)
        let resolver = BridgeSymbolResolver(snapshot: builder.build(), freshPaths: [Self.path])
        let fact = BridgeFact(kind: .methodHandle, target: .flutter, channel: "c", method: "m", location: location)
        #expect(resolver.resolve([ScannedBridgeFact(fact: fact, declaration: declaration)]).first?.symbol?.usr == nil)
        #expect(resolver.symbol(for: declaration, at: location).symbol?.usr == "s:App")
    }
}
