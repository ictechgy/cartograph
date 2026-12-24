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
}
