import CartographCore
@testable import CartographKit
import CartographSyntax
import CartographTestSupport
import Foundation
import Testing

/// `routes` 한계 문구의 자리 목록과 이유. 접두사는 isthmus 가 심각도를 정하는 데 쓰므로 함께 고정한다.
@Suite("HTTP 호출 한계 문구")
struct RouteCallLimitationsTests {
    private func messages(
        projectPath: String = "/p", configure: (inout RouteCallScanCounts) -> Void
    ) -> [String] {
        var counts = RouteCallScanCounts()
        configure(&counts)
        return RouteCallLimitations(
            facts: [], counts: counts, callsByWrapper: [:], scanner: HTTPRouteCallScanner(wrappers: []),
            wrapperPositions: [], unreadable: 0, index: .loaded, identities: [], projectPath: projectPath
        ).messages()
    }

    private func site(_ path: String, _ line: Int, _ declaration: String? = nil, names: [String] = []) -> RouteCallSite {
        RouteCallSite(location: SourceLocation(path: path, line: line, column: 1), declaration: declaration, names: names)
    }

    private func sites(in message: String) throws -> [String] {
        let tail = try #require(message.components(separatedBy: "; sites: ").last)
        return try JSONDecoder().decode([String].self, from: Data(tail.components(separatedBy: "; omitted-sites: ")[0].utf8))
    }

    // MARK: 자리 목록

    @Test("한계마다 프로젝트 상대 경로·줄·감싸는 선언을 파일과 줄 순으로 싣는다")
    func sitesAreRelativeAndOrdered() throws {
        let result = messages {
            $0.undeclaredWrapperSites = [
                site("/p/Sources/B.swift", 10, "Client.send(path:)"), site("/p/Sources/B.swift", 9, "Client.get(_:)"),
                site("/p/Sources/A.swift", 40), site("/p/Sources/B.swift", 10, "Client.send(path:)"),
            ]
        }
        let message = try #require(result.first)
        #expect(message.hasPrefix("http-wrapper-undeclared: 4 request sink(s) pass a function parameter through as the path; "
            + "declare the enclosing function in http-wrappers to resolve its callers; sites: ["))
        #expect(try sites(in: message) == [
            "Sources/A.swift:40", "Sources/B.swift:9 Client.get(_:)", "Sources/B.swift:10 Client.send(path:)",
        ])
    }

    @Test("값 흐름 재스캔이 쓰는 실제 경로 표기도 프로젝트 상대 경로로 적고, 밖의 경로는 싣지 않는다")
    func sitesAcceptCanonicalSpelling() throws {
        let result = messages(projectPath: "/tmp/cartograph-routes-app") {
            $0.unreadableSinkSites = [
                site("/private/tmp/cartograph-routes-app/Sources/A.swift", 3, "a()"),
                site("/tmp/cartograph-routes-app/Sources/A.swift", 3, "a()"),
                site("/elsewhere/Secret.swift", 7, "b()"),
            ]
        }
        let message = try #require(result.first)
        #expect(message.hasPrefix("route-call-coverage: 3 direct request sink(s)"))
        #expect(try sites(in: message) == ["b()", "Sources/A.swift:3 a()"])
        #expect(!message.contains("/elsewhere"))
    }

    @Test("자리 목록은 앞 64개와 8 KiB 까지만 싣고 줄인 수를 알리며 제어 문자를 이스케이프한다")
    func sitesAreBounded() throws {
        let many = messages { counts in
            counts.unprovenReceiverSites = (1...100).map { site("/p/Sources/A.swift", $0, "a()") }
        }
        let message = try #require(many.first)
        #expect(message.hasPrefix("route-call-coverage: 100 call(s) match"))
        #expect(message.hasSuffix("; omitted-sites: 36"))
        #expect(try sites(in: message).map { $0 } == (1...64).map { "Sources/A.swift:\($0) a()" })

        let long = String(repeating: "가", count: 3_000)
        let bounded = try #require(messages {
            $0.unprovenReceiverSites = [site("/p/A.swift", 1, "a()"), site("/p/\(long).swift", 1, "a()")]
        }.first)
        #expect(bounded.hasSuffix("; omitted-sites: 1"))
        #expect(bounded.utf8.count < DiagnosticPathList.maximumBytes)

        let control = try #require(messages { $0.unprovenReceiverSites = [site("/p/A\nB\u{85}.swift", 1)] }.first)
        #expect(!control.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) })
        #expect(control.contains("\\n") && control.contains("\\u0085"))
    }

    // MARK: 래퍼 인자

    @Test("경로를 확정하지 못한 래퍼 호출은 까닭마다 따로 세고 문제가 된 인자를 적는다")
    func wrapperArgumentMessages() {
        let place = site("/p/A.swift", 3, "load()", names: ["suffix"])
        let tail = "; arguments: [\"suffix\"]; sites: [\"A.swift:3 load()\"]"
        #expect(messages { $0.wrapperSuffixUnresolvedSites = [place] } == [
            "http-wrapper-unresolved: 1 call(s) had unresolved configured suffix segments" + tail,
        ])
        #expect(messages { $0.undeclaredSuffixSites = [place] } == [
            "http-wrapper-unresolved: 1 call(s) omit a pathSuffix argument that no scanned signature of the wrapper has, "
                + "so their paths were not finalized; check its label in the wrapper declaration" + tail,
        ])
        #expect(messages { $0.undeclaredPathArgumentSites = [place] } == [
            "http-wrapper-unresolved: 1 call(s) pass path segment arguments that the wrapper declaration does not mention, "
                + "so their paths were not finalized; declare them with pathSuffix" + tail,
        ])
        #expect(messages { $0.mutatedWrapperSites = [place] } == [
            "http-wrapper-unresolved: 1 constructed wrapper value(s) have a path property changed after construction, "
                + "so their paths were not finalized" + tail.replacingOccurrences(of: "arguments", with: "properties"),
        ])
        #expect(messages { $0.unmatchedConstructorSites = [place] } == [
            "http-wrapper-unresolved: 1 constructor call(s) of a declared owner match no declared path argument, "
                + "so they were not emitted" + tail,
        ])
    }

    @Test("경로를 유지한 호출의 모르는 문자열 인자는 isthmus 가 공백으로 세지 않는 접두사로 알린다")
    func unmodelledArgumentsUseAnInformationalPrefix() {
        let result = messages {
            $0.unmodelledArgumentSites = [
                site("/p/B.swift", 1, "b()", names: ["token", "body"]), site("/p/A.swift", 1, "a()", names: ["body"]),
            ]
        }
        #expect(result == [
            "http-wrapper-arguments-unmodelled: 2 call(s) pass String or [String] arguments that the wrapper declaration "
                + "does not mention; the emitted paths assume these arguments add no path segment"
                + "; arguments: [\"body\",\"token\"]; sites: [\"A.swift:1 a()\",\"B.swift:1 b()\"]",
        ])
    }

    // MARK: 소스에서 끝까지

    @Test("개수만 더하는 공개 계수도 문구와 합계에 들어가고, 줄이면 자리도 함께 준다")
    func countersStayWritable() throws {
        var counts = RouteCallScanCounts()
        counts.undeclaredWrapperSinks += 1
        counts.unreadableSinks += 2
        counts.unprovenReceiverCalls += 3
        counts.wrapperSuffixUnresolved += 4
        let bare = messages { $0 = counts }
        #expect(bare.count == 4)
        for (prefix, count) in [("http-wrapper-undeclared: ", 1), ("route-call-coverage: ", 2), ("route-call-coverage: ", 3),
                                ("http-wrapper-unresolved: ", 4)] {
            #expect(bare.contains { $0.hasPrefix("\(prefix)\(count) ") }, "\(prefix)\(count)")
        }
        #expect(bare.allSatisfy { !$0.contains("sites:") })

        counts.unreadableSinkSites = [site("/p/Sources/A.swift", 3, "a()"), site("/p/Sources/A.swift", 9, "b()")]
        #expect(counts.unreadableSinks == 4)
        #expect((counts + counts).unreadableSinks == 8)
        #expect((counts + counts).undeclaredWrapperSinks == 2)
        #expect((counts + counts).unprovenReceiverCalls == 6)
        #expect((counts + counts).wrapperSuffixUnresolved == 8)
        counts.unreadableSinks = 1
        #expect(counts.unreadableSinkSites.map(\.declaration) == ["a()"])
        #expect(counts.unreadableSinks == 1)
        counts.unreadableSinks = 0
        #expect(counts.unreadableSinkSites.isEmpty)
        #expect(!messages { $0 = counts }.contains { $0.contains("direct request sink") })
    }

    @Test("확장한 타입 이름은 식별자만으로 적어 주석의 URL 이 자리 목록에 들어가지 않는다")
    func extensionNamesCarryOnlyIdentifiers() throws {
        let sink = "{ func send(path: String) { _ = URLRequest(url: URL(string: path)!) } }"
        for (declaration, expected) in [
            ("App /* https://example.test/sample?note=synthetic */ .Client", "Sources/A.swift:1 App.Client.send(path:)"),
            ("App // https://example.test/sample?note=synthetic\n.Client", "Sources/A.swift:2 App.Client.send(path:)"),
            ("App.`Client`", "Sources/A.swift:1 App.Client.send(path:)"),
            // 이름으로 가리킬 수 없는 타입은 파일과 줄만 남는다.
            ("[String /* https://example.test/sample?note=synthetic */]", "Sources/A.swift:1"),
            ("(App /* https://example.test/sample?note=synthetic */)", "Sources/A.swift:1"),
            ("App. // https://example.test/sample?note=synthetic\nClient", "Sources/A.swift:2"),
        ] {
            let scanned = HTTPRouteCallScanner(wrappers: []).scan(
                source: "extension \(declaration) \(sink)", path: "/p/Sources/A.swift"
            )
            #expect(scanned.counts.undeclaredWrapperSites.count == 1, "\(declaration)")
            let message = try #require(messages { $0 = scanned.counts }.first)
            #expect(message.hasPrefix("http-wrapper-undeclared: 1 "), "\(declaration)")
            #expect(try sites(in: message) == [expected], "\(declaration): \(message)")
            for leaked in ["example.test", "https", "synthetic", "/*", "//"] {
                #expect(!message.contains(leaked), "\(declaration): \(leaked)")
            }
        }
    }

    @Test("싱크 한계는 어느 함수를 선언해야 하는지 말하고 URL·식 원문은 싣지 않는다")
    func sinkSitesNameTheEnclosingDeclaration() throws {
        let source = """
            final class Client {
                var target: URL?
                func send(path: String) -> URLRequest { URLRequest(url: URL(string: path)!) }
                func load() { _ = URLRequest(url: target!.secretToken) }
            }
            """
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        let service = CartographService(configuration: configuration, environment: CartographEnvironment(
            fileSystem: InMemoryFileSystem(files: ["/p/Sources/Client.swift": source]),
            indexProviderOverride: StaticIndexProvider(IndexSnapshot())
        ))
        let limitations = try service.routeCalls().limitations
        #expect(limitations.contains {
            $0.hasPrefix("http-wrapper-undeclared: 1 ") && $0.hasSuffix("; sites: [\"Sources/Client.swift:3 Client.send(path:)\"]")
        })
        #expect(limitations.contains {
            $0.hasPrefix("route-call-coverage: 1 ") && $0.hasSuffix("; sites: [\"Sources/Client.swift:4 Client.load()\"]")
        })
        #expect(!limitations.joined().contains("secretToken"))
    }

    @Test("같은 이름의 선언이 여럿이면 선언 파일의 위치를 붙이고, 하나뿐이면 이름만 적는다")
    func repeatedWrapperNamesCarryPositions() throws {
        func wrapper(_ language: String, _ owner: String, _ label: String) -> String {
            #"{"language":"\#(language)","kind":"constructor","owner":"\#(owner)","name":"init","defaultMethod":"GET","#
                + #""pathArg":{"label":"\#(label)"},"pathAnchor":"root"}"#
        }
        let wrappers = #"{"format":"http-wrappers","version":1,"wrappers":["#
            + [wrapper("kotlin", "Endpoint", "path"), wrapper("swift", "Endpoint", "path"),
               wrapper("swift", "Endpoint", "route"), wrapper("swift", "Idle", "path")].joined(separator: ",") + "]}"
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        let service = CartographService(configuration: configuration, environment: CartographEnvironment(
            fileSystem: InMemoryFileSystem(files: [
                "/p/A.swift": "struct Endpoint { init(path: String) {} }\nfunc a() { _ = Endpoint(path: \"/a\") }",
                "/w.json": wrappers,
            ]),
            indexProviderOverride: StaticIndexProvider(IndexSnapshot())
        ))
        #expect(try service.routeCalls(wrappersPath: "/w.json").limitations.contains(
            "http-wrapper-unresolved: 2 declared wrapper(s) matched no declaration or no call in the scanned sources: "
                + "Endpoint.init (wrappers[2]), Idle.init"
        ))
    }

    @Test("경로를 저장 속성으로 받는 기술자 타입은 그 속성의 위치를 알린다")
    func descriptorSites() throws {
        let source = """
            import Moya
            struct Target: TargetType {
                let path: String
                var baseURL: URL { URL(string: "https://api.example.com")! }
            }
            """
        let scan = HTTPRouteCallScanner(wrappers: []).scan(source: source, path: "/p/Target.swift")
        let routers = HTTPRouteCallScanner.routerRouteCalls(
            tables: scan.routerTables, recipes: scan.routerRecipes,
            surface: HTTPRouteCallScanner.declarations(source: source, path: "/p/Target.swift")
        )
        #expect(routers.counts.undeclaredWrapperSites == [
            RouteCallSite(location: SourceLocation(path: "/p/Target.swift", line: 3, column: 5), declaration: "Target"),
        ])
    }
}
