import CartographCore
@testable import CartographSyntax
import Testing

/// 선언과 호출의 인자가 어긋날 때의 판정. 앞부분만 읽은 경로를 확정 경로로 내지 않는 것이 핵심이다.
@Suite("HTTP 래퍼 인자 판정")
struct HTTPWrapperArgumentTests {
    /// 합성 `Endpoint`. 오버로드마다 suffix 인자가 다르다.
    static let overloads = """
        enum Verb { case get, post }
        enum PathKind: String { case items = "/a/b", users = "/users" }
        final class Endpoint {
            init(pathKind: PathKind, method: Verb) {}
            init(pathKind: PathKind, method: Verb, suffix: String) {}
            init(pathKind: PathKind, method: Verb, suffixes: [String]) {}
        }

        """

    static func wrapper(
        _ suffix: [HTTPWrapperDeclaration.PathSuffix] = [], path: String = "pathKind"
    ) -> HTTPWrapperDeclaration {
        HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init",
            methodArg: .init(label: "method"), pathArg: .init(label: path), defaultMethod: "GET",
            methodEnum: ["get": "GET", "post": "POST"], pathAnchor: .root, pathSuffix: suffix
        )
    }

    static let scalar = wrapper([.argument(.init(label: "suffix"), shape: .scalar)])
    static let array = wrapper([.argument(.init(label: "suffixes"), shape: .array)])

    static func scan(
        _ body: String, wrappers: [HTTPWrapperDeclaration], types: String = overloads
    ) -> RouteCallScanResult {
        HTTPRouteCallScanner(wrappers: wrappers).scan(source: types + body, path: "/p/App.swift")
    }

    /// `GET /a/b` 또는 `GET ?/a/b`(dynamic, 뒤는 증명된 접두사).
    static func routes(_ result: RouteCallScanResult) -> [String] {
        result.calls.map(\.fact).map { fact in
            (fact.method ?? "?") + " " + (fact.isDynamic ? "?" + (fact.channelPrefix ?? "") : fact.channel ?? "nil")
        }
    }

    // MARK: 선언 선택

    @Test("오버로드마다 나눈 선언은 어떤 순서로 적어도 호출이 넘긴 suffix 인자의 선언을 고른다")
    func overloadDeclarationsAreOrderIndependent() {
        let body = """
            func load(id: String) {
                _ = Endpoint(pathKind: .items, method: .get)
                _ = Endpoint(pathKind: .items, method: .post, suffix: id)
                _ = Endpoint(pathKind: .items, method: .get, suffixes: [id, "x"])
            }
            """
        let base = Self.wrapper()
        for order in [
            [base, Self.scalar, Self.array], [base, Self.array, Self.scalar], [Self.scalar, base, Self.array],
            [Self.scalar, Self.array, base], [Self.array, base, Self.scalar], [Self.array, Self.scalar, base],
        ] {
            let result = Self.scan(body, wrappers: order)
            #expect(Self.routes(result) == ["GET /a/b", "POST /a/b/{}", "GET /a/b/{}/x"])
            #expect(result.callsByWrapper == [0: 1, 1: 1, 2: 1])
        }
    }

    @Test("suffix 가 없는 같은 선언이 여럿이면 지금처럼 첫 선언을 쓴다")
    func repeatedVersionOneDeclarationsKeepTheFirst() {
        let second = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init",
            methodArg: nil, pathArg: .init(label: "pathKind"), defaultMethod: "DELETE", pathAnchor: .root
        )
        let body = "func load() { _ = Endpoint(pathKind: .items, method: .get) }"
        #expect(Self.routes(Self.scan(body, wrappers: [Self.wrapper(), second])) == ["GET /a/b"])
        #expect(Self.routes(Self.scan(body, wrappers: [second, Self.wrapper()])) == ["DELETE /a/b"])
    }

    // MARK: 생략한 suffix 인자

    /// 문자열 경로를 받는 생성자 하나를 가진 타입으로 스캔한다.
    private static func omitted(
        _ initializers: String, call: String = "Endpoint(path: \"/v1/items\")",
        suffix: [HTTPWrapperDeclaration.PathSuffix] = [.argument(.init(label: "suffix"), shape: .scalar)],
        owner: String = "final class Endpoint"
    ) -> RouteCallScanResult {
        scan("func load() { _ = \(call) }", wrappers: [wrapper(suffix, path: "path")],
             types: "\(owner) {\n\(initializers)\n}\n")
    }

    @Test("그 suffix 인자가 없는 오버로드를 부르면 아무것도 붙지 않은 경로를 확정한다")
    func overloadWithoutTheSuffixArgumentAddsNothing() {
        let body = """
            func load(id: String) {
                _ = Endpoint(pathKind: .items, method: .get)
                _ = Endpoint(pathKind: .items, method: .post, suffix: id)
            }
            """
        let result = Self.scan(body, wrappers: [Self.scalar])
        #expect(Self.routes(result) == ["GET /a/b", "POST /a/b/{}"])
        #expect(result.counts.wrapperSuffixUnresolved == 0)
        #expect(result.counts.undeclaredSuffixSites.isEmpty)
    }

    @Test("기본값이 nil 이나 빈 배열이면 붙지 않고, 비어 있지 않은 리터럴이면 그 값을 붙인다")
    func literalDefaultsDecideTheOmittedSuffix() {
        let array: [HTTPWrapperDeclaration.PathSuffix] = [.argument(.init(label: "suffixes"), shape: .array)]
        for (initializer, suffix, expected) in [
            ("init(path: String, suffix: String? = nil) {}", nil, "GET /v1/items"),
            ("init(path: String, suffixes: [String] = []) {}", array, "GET /v1/items"),
            ("init(path: String, suffixes: [String]? = nil) {}", array, "GET /v1/items"),
            ("init(path: String, suffix: String = \"details\") {}", nil, "GET /v1/items/details"),
            ("init(path: String, suffix: String = (\"a/b\")) {}", nil, "GET /v1/items/a%2Fb"),
            ("init(path: String, suffixes: [String] = [\"x\", \"y\"]) {}", array, "GET /v1/items/x/y"),
        ] as [(String, [HTTPWrapperDeclaration.PathSuffix]?, String)] {
            let result = suffix.map { Self.omitted(initializer, suffix: $0) } ?? Self.omitted(initializer)
            #expect(Self.routes(result) == [expected], "\(initializer)")
            #expect(result.counts.wrapperSuffixUnresolved == 0, "\(initializer)")
        }
    }

    @Test("기본값이 빈 문자열·비리터럴이거나 선언한 모양과 다르면 dynamic 으로 두고 그 인자를 적는다")
    func unreadableDefaultsStayDynamic() {
        let array: [HTTPWrapperDeclaration.PathSuffix] = [.argument(.init(label: "suffix"), shape: .array)]
        for (initializer, suffix) in [
            ("init(path: String, suffix: String = \"\") {}", nil),
            ("init(path: String, suffix: String = Defaults.suffix) {}", nil),
            ("init(path: String, suffix: String = \"v\\(1)\") {}", nil),
            ("init(path: String, suffix: String = \"..\") {}", nil),
            ("init(path: String, suffix: String = \"x\") {}", array),
            ("init(path: String, suffix: [String] = [\"x\"]) {}", nil),
            ("init(path: String, suffix: [String] = [\"x\", \"\"]) {}", array),
            ("init(path: String, suffix: [String] = [\"x\", Defaults.y]) {}", array),
        ] as [(String, [HTTPWrapperDeclaration.PathSuffix]?)] {
            let result = suffix.map { Self.omitted(initializer, suffix: $0) } ?? Self.omitted(initializer)
            #expect(Self.routes(result) == ["GET ?/v1/items"], "\(initializer)")
            #expect(result.counts.wrapperSuffixUnresolved == 1, "\(initializer)")
        }
        let named = Self.omitted("init(path: String, suffix: String = Defaults.suffix) {}")
        #expect(named.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]])
        #expect(named.counts.wrapperSuffixUnresolvedSites.map(\.declaration) == ["load()"])
    }

    @Test("시그니처를 다 알 수 없거나 맞는 오버로드끼리 답이 다르면 생략한 인자를 확정하지 않는다")
    func uncertainSignaturesStayDynamic() {
        // 소유 타입이 스캔 범위 밖이다.
        let outside = Self.scan("func load() { _ = Endpoint(path: \"/v1/items\") }", wrappers: [
            Self.wrapper([.argument(.init(label: "suffix"), shape: .scalar)], path: "path"),
        ], types: "")
        #expect(Self.routes(outside) == ["GET ?/v1/items"])
        // 상속한 이니셜라이저가 더 있을 수 있다.
        let inherited = Self.omitted("init(path: String) {}", owner: "final class Endpoint: Base")
        #expect(Self.routes(inherited) == ["GET ?/v1/items"])
        let disagreeing = Self.omitted("""
            init(path: String, suffix: String = "a") {}
            init(path: String, suffix: String = "b", retry: Bool = true) {}
            """)
        #expect(Self.routes(disagreeing) == ["GET ?/v1/items"])
        #expect([outside, inherited, disagreeing].allSatisfy { $0.counts.wrapperSuffixUnresolved == 1 })
    }

    @Test("알려진 어느 시그니처에도 없는 suffix 인자는 선언의 오타로 따로 센다")
    func misspelledSuffixArgumentIsReportedSeparately() {
        let result = Self.omitted(
            "init(path: String, suffixes: [String] = []) {}",
            suffix: [.argument(.init(label: "sufixes"), shape: .array)]
        )
        #expect(Self.routes(result) == ["GET ?/v1/items"])
        #expect(result.counts.undeclaredSuffixSites.map(\.names) == [["sufixes"]])
        #expect(result.counts.wrapperSuffixUnresolved == 0)
    }

    @Test("함수 래퍼의 생략한 suffix 인자도 후행 클로저를 뺀 시그니처로 읽는다")
    func functionWrappersReadOmittedDefaults() {
        let client = HTTPWrapperDeclaration(
            language: "swift", kind: .function, owner: "Client", name: "send", methodArg: nil,
            pathArg: .init(label: "path"), defaultMethod: "GET", pathAnchor: .root,
            pathSuffix: [.argument(.init(label: "id"), shape: .scalar)]
        )
        let result = Self.scan("""
            final class Client {
                func send(path: String, id: String? = nil, completion: () -> Void) {}
                func load() {
                    send(path: "/v1/items") {}
                    send(path: "/v1/items", id: "x") {}
                    send(path: "/v1/items", id: nil) {}
                }
            }
            """, wrappers: [client], types: "")
        #expect(Self.routes(result) == ["GET /v1/items", "GET /v1/items/x", "GET ?/v1/items"])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.location.line) == [6])
    }
}
