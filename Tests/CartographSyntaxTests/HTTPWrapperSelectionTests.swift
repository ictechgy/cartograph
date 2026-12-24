import CartographCore
@testable import CartographSyntax
import Testing

/// 선언이 여럿이거나 시그니처를 다 보지 못했을 때, 실제로 불릴 오버로드와 다른 경로를 확정하지 않는지.
@Suite("HTTP 래퍼 선언 선택과 시그니처")
struct HTTPWrapperSelectionTests {
    private typealias Suffix = HTTPWrapperDeclaration.PathSuffix

    private static let scalar: [Suffix] = [.argument(.init(label: "suffix"), shape: .scalar)]
    private static let array: [Suffix] = [.argument(.init(label: "suffix"), shape: .array)]

    private static func constructor(_ suffix: [Suffix] = [], path: String = "path") -> HTTPWrapperDeclaration {
        HTTPWrapperArgumentTests.wrapper(suffix, path: path)
    }

    private static func function(
        _ suffix: [Suffix] = [], path: String = "path", method: String = "GET", owner: String = "Endpoint"
    ) -> HTTPWrapperDeclaration {
        HTTPWrapperDeclaration(
            language: "swift", kind: .function, owner: owner, name: "send", methodArg: nil,
            pathArg: .init(label: path), defaultMethod: method, pathAnchor: .root, pathSuffix: suffix
        )
    }

    private static func scan(_ source: String, _ wrappers: [HTTPWrapperDeclaration]) -> RouteCallScanResult {
        HTTPWrapperArgumentTests.scan(source, wrappers: wrappers, types: "")
    }

    private static func routes(_ result: RouteCallScanResult) -> [String] { HTTPWrapperArgumentTests.routes(result) }

    /// 선언 순서를 뒤집어도 같은 결과인지 보고 그 결과를 돌려준다.
    private static func inBothOrders(
        _ source: String, _ wrappers: [HTTPWrapperDeclaration], _ comment: Comment? = nil,
        location: Testing.SourceLocation = #_sourceLocation
    ) -> RouteCallScanResult {
        let result = scan(source, wrappers)
        let reversed = scan(source, wrappers.reversed())
        #expect(routes(result) == routes(reversed), comment, sourceLocation: location)
        #expect(result.counts == reversed.counts, comment, sourceLocation: location)
        return result
    }

    // MARK: 선언 선택

    @Test("호출할 수 있는 시그니처가 기본값을 붙이면 그 조각을 모르는 선언으로 읽지 않는다")
    func declarationsThatDropADefaultAreExcluded() {
        let source = """
            final class Endpoint {
                init(path: String) {}
                init(path: String, secure: Bool, suffix: String = "details") {}
            }
            func load(id: String) {
                _ = Endpoint(path: "/items", secure: true)
                _ = Endpoint(path: "/items")
                _ = Endpoint(path: "/items", secure: true, suffix: id)
            }
            """
        let result = Self.inBothOrders(source, [Self.constructor(), Self.constructor(Self.scalar)])
        #expect(Self.routes(result) == ["GET /items/details", "GET /items", "GET /items/{}"])
        #expect(result.counts == RouteCallScanCounts())
    }

    @Test("기본값을 붙이는 오버로드와 붙이지 않는 오버로드가 모두 맞으면 Swift 가 고르는 쪽을 따르고, 모르면 확정하지 않는다")
    func overloadsWithoutDefaultsArePreferred() {
        // 기본값을 쓰지 않는 오버로드가 우선한다.
        let exact = """
            final class Endpoint {
                init(path: String) {}
                init(path: String, suffix: String = "details") {}
            }
            func load() { _ = Endpoint(path: "/items") }
            """
        let preferred = Self.inBothOrders(exact, [Self.constructor(), Self.constructor(Self.scalar)])
        #expect(Self.routes(preferred) == ["GET /items"])
        // 타입이 다르면 어느 쪽이 불리는지 모른다.
        let typed = """
            final class Endpoint {
                init(path: Int) {}
                init(path: String, suffix: String = "details") {}
            }
            func load() { _ = Endpoint(path: "/items") }
            """
        let unknown = Self.inBothOrders(typed, [Self.constructor(), Self.constructor(Self.scalar)])
        #expect(Self.routes(unknown) == ["GET ?/items"])
        #expect(unknown.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]])
    }

    @Test("함수 래퍼는 호출이 실제로 넘긴 pathArg 의 선언을 고른다")
    func functionDeclarationsBindTheSuppliedPath() {
        for (suffix, value, expected) in [
            (Self.scalar, "String = \"details\"", "GET /items/details"), (Self.scalar, "String? = nil", "GET /items"),
            ([], "String? = nil", "GET /items"),
        ] {
            let source = """
                final class Endpoint {
                    func send(path: String, suffix: \(value)) {}
                    func send(url: String) {}
                    func load() {
                        send(path: "/items")
                        send(url: "/orders")
                    }
                }
                """
            let result = Self.inBothOrders(source, [Self.function(suffix), Self.function(path: "url", method: "POST")], "\(value)")
            #expect(Self.routes(result) == [expected, "POST /orders"], "\(value)")
            #expect(result.counts == RouteCallScanCounts(), "\(value)")
        }
    }

    @Test("경로 인자가 어느 선언과도 맞지 않는 함수 호출은 첫 선언의 dynamic 사실로 남는다")
    func functionCallsWithoutAPathArgumentStayDynamic() {
        let source = """
            final class Endpoint {
                func send(kind: Int) {}
                func load() { send(kind: 1) }
            }
            """
        let first = Self.scan(source, [Self.function(), Self.function(path: "url", method: "POST")])
        #expect(Self.routes(first) == ["GET ?"])
        #expect(first.callsByWrapper == [0: 1])
    }

    @Test("같은 인자를 scalar 와 array 로 적은 선언은 타입으로 가르고, 타입을 모르면 확정하지 않는다")
    func conflictingShapesFollowTheArgumentType() {
        let source = """
            final class Endpoint {
                init(path: String, suffix: String) {}
                init(path: String, suffix: [String]) {}
            }
            func load(ids: [String]) {
                _ = Endpoint(path: "/items", suffix: ids)
                _ = Endpoint(path: "/items", suffix: "x")
                _ = Endpoint(path: "/items", suffix: ["x", "y"])
            }
            """
        let result = Self.inBothOrders(source, [Self.constructor(Self.scalar), Self.constructor(Self.array)])
        #expect(Self.routes(result) == ["GET ?/items", "GET /items/x", "GET /items/x/y"])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.location.line) == [6])

        // 시그니처가 하나면 그 타입이 답이다.
        for (type, expected) in [("String", "GET /items/{}"), ("String?", "GET /items/{}"), ("[String]", "GET ?/items")] {
            let single = """
                final class Endpoint { init(path: String, suffix: \(type)) {} }
                func load(value: \(type)) { _ = Endpoint(path: "/items", suffix: value) }
                """
            let typed = Self.inBothOrders(single, [Self.constructor(Self.scalar), Self.constructor(Self.array)])
            #expect(Self.routes(typed) == [expected], "\(type)")
        }
    }

    @Test("생략한 인자의 모양이 갈리는 선언은 기본값의 모양으로 가른다")
    func conflictingShapesFollowTheDefault() {
        for (parameter, expected) in [
            ("suffix: String = \"x\"", "GET /items/x"), ("suffix: [String] = [\"x\", \"y\"]", "GET /items/x/y"),
            ("suffix: String? = nil", "GET /items"),
        ] {
            let source = """
                final class Endpoint { init(path: String, \(parameter)) {} }
                func load() { _ = Endpoint(path: "/items") }
                """
            let result = Self.inBothOrders(source, [Self.constructor(Self.scalar), Self.constructor(Self.array)])
            #expect(Self.routes(result) == [expected], "\(parameter)")
        }
    }

    // MARK: 보지 못한 후보

    @Test("상속하거나 프로토콜 확장이 더한 같은 이름의 함수가 있으면 자식 함수의 기본값을 확정하지 않는다")
    func inheritedFunctionsTakePartInTheDefault() {
        let child = "func send(path: Int, suffix: String = \"other\") {}\n    func load() { send(path: \"/items\") }"
        for types in [
            "class Base { func send(path: String, suffix: String = \"details\") {} }\nfinal class Endpoint: Base {\n    \(child)\n}",
            "protocol Base {}\nextension Base { func send(path: String, suffix: String = \"details\") {} }\n"
                + "final class Endpoint: Base {\n    \(child)\n}",
            "class Root { func send(path: String, suffix: String = \"details\") {} }\nclass Base: Root {}\n"
                + "final class Endpoint: Base {\n    \(child)\n}",
            "final class Endpoint {\n    \(child)\n}\nprotocol Base {}\nextension Endpoint: Base {}\n"
                + "extension Base { func send(path: String, suffix: String = \"details\") {} }",
            // 소스 밖의 상위 타입은 무엇을 더하는지 모른다.
            "import Kit\nfinal class Endpoint: KitClient {\n    \(child)\n}",
        ] {
            let result = Self.scan(types, [Self.function(Self.scalar)])
            #expect(Self.routes(result) == ["GET ?/items"], "\(types)")
            #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]], "\(types)")
        }
    }

    @Test("상위 타입이 함수를 더하지 않거나 같은 기본값을 더하면 기본값을 확정한다")
    func inertSupertypesKeepTheDefault() {
        let child = "func send(path: String, suffix: String = \"details\") {}\n    func load() { send(path: \"/items\") }"
        for types in [
            "final class Endpoint {\n    \(child)\n}", "final class Endpoint: NSObject, Sendable {\n    \(child)\n}",
            "protocol Base { var name: String { get } }\nfinal class Endpoint: Base {\n    \(child)\n}",
            "class Base { func send(path: String, suffix: String = \"details\") {} }\nfinal class Endpoint: Base {\n"
                + "    override \(child)\n}",
        ] {
            let result = Self.scan(types, [Self.function(Self.scalar)])
            #expect(Self.routes(result) == ["GET /items/details"], "\(types)")
        }
    }

    @Test("모듈 함수의 기본값은 호출하는 타입이 같은 이름의 메서드를 상속하면 확정하지 않는다")
    func inheritedMethodsHideModuleFunctions() {
        let module = Self.function(Self.scalar, owner: "App")
        let source = """
            func send(path: String, suffix: String = "details") {}
            class Base { func send(path: String, suffix: String = "other") {} }
            final class Screen: Base { func load() { send(path: "/items") } }
            final class Plain { func load() { send(path: "/items") } }
            """
        let result = Self.scan(source, [module])
        #expect(Self.routes(result) == ["GET ?/items", "GET /items/details"])
    }

    @Test("프로토콜 확장이 더한 이니셜라이저도 후보라 자기 이니셜라이저의 기본값을 확정하지 않고, 호출을 버리지도 않는다")
    func protocolExtensionInitializersTakePart() {
        let supplied = """
            protocol Request { init(raw: String) }
            extension Request {
                init(path: String, suffix: String = "details") { self.init(raw: path + "/" + suffix) }
                init(kind: String) { self.init(raw: kind) }
            }
            struct Endpoint: Request {
                init(raw: String) {}
                init(path: Int, suffix: String = "other") {}
            }
            func load() {
                _ = Endpoint(path: "/items")
                _ = Endpoint(kind: "/orders")
            }
            """
        let result = Self.scan(supplied, [Self.constructor(Self.scalar)])
        #expect(Self.routes(result) == ["GET ?/items"])
        #expect(result.counts.unmatchedConstructorSites.map(\.names) == [["kind"]])
    }

    @Test("위치로만 선언한 suffix 를 호출이 다른 위치에 넘겼으면 기본값으로 읽지 않는다")
    func suppliedPositionalSuffixIsNotOmitted() {
        let source = """
            final class Endpoint { init(path: String, retry: Bool = true, _ tail: String = "details") {} }
            func load(id: String) {
                _ = Endpoint(path: "/items")
                _ = Endpoint(path: "/items", id)
            }
            """
        let result = Self.scan(source, [Self.constructor([.argument(.init(index: 2), shape: .scalar)])])
        #expect(Self.routes(result) == ["GET /items/details", "GET ?/items"])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["argument 2"]])
    }

    // MARK: 가변 인자

    @Test("가변 매개변수를 생략한 호출도 그 오버로드의 기본값을 붙이고 정수 오버로드로 읽지 않는다")
    func omittedVariadicsKeepTheOverload() {
        let source = """
            final class Endpoint {
                init(path: String, suffix: String = "details", flags: Int...) {}
                init(path: Int) {}
            }
            func load() {
                _ = Endpoint(path: "/items")
                _ = Endpoint(path: "/items", flags: 1)
                _ = Endpoint(path: "/items", flags: 1, 2)
            }
            """
        let result = Self.scan(source, [Self.constructor(Self.scalar)])
        #expect(Self.routes(result) == ["GET ?/items", "GET /items/details", "GET /items/details"])
        let base = Self.inBothOrders(source, [Self.constructor(), Self.constructor(Self.scalar)])
        #expect(!Self.routes(base).contains("GET /items"))
    }

    @Test("가변 인자에 0·1·2개를 넘기고 뒤에 필수 레이블이 와도 호출을 버리지 않는다")
    func variadicCallsAreNeverDropped() {
        let source = """
            final class Endpoint {
                init(path: String) {}
                init(kind: String, extras: Int...) {}
                init(path: String, suffixes: String...) {}
                init(path: String, tags: Int..., retry: Bool) {}
            }
            func load() {
                _ = Endpoint(path: "/plain")
                _ = Endpoint(kind: "/orders")
                _ = Endpoint(kind: "/orders", extras: 1, 2)
                _ = Endpoint(path: "/items", suffixes: "123")
                _ = Endpoint(path: "/items", suffixes: "123", "details")
                _ = Endpoint(path: "/items", retry: true)
                _ = Endpoint(path: "/items", tags: 1, retry: true)
                _ = Endpoint(path: "/items", tags: 1, 2, retry: true)
            }
            """
        let result = Self.scan(source, [Self.constructor()])
        #expect(Self.routes(result) == [
            "GET /plain", "GET ?/items", "GET ?/items", "GET /items", "GET /items", "GET /items",
        ])
        #expect(result.counts.unmatchedConstructorSites.map(\.names) == [["kind"], ["kind", "extras", "argument 2"]])
        #expect(result.counts.undeclaredPathArgumentSites.map(\.names) == [["suffixes"], ["suffixes"]])
    }

    @Test("suffix 로 선언한 가변 매개변수는 값이 하나일 때만 읽고 여럿이면 확정하지 않는다")
    func variadicSuffixes() {
        let suffixes: [Suffix] = [.argument(.init(label: "suffixes"), shape: .scalar)]
        let source = """
            final class Endpoint { init(path: String, suffixes: String...) {} }
            func load(id: String) {
                _ = Endpoint(path: "/items")
                _ = Endpoint(path: "/items", suffixes: "a")
                _ = Endpoint(path: "/items", suffixes: "a", id)
            }
            """
        let result = Self.scan(source, [Self.constructor(suffixes)])
        #expect(Self.routes(result) == ["GET /items", "GET /items/a", "GET ?/items"])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffixes"]])
    }

    @Test("경로 자체가 가변 매개변수면 값을 여럿 넘긴 호출을 첫 값만으로 확정하지 않는다")
    func variadicPaths() {
        let source = """
            final class Endpoint { init(route: String..., body: String = "") {} }
            func load() {
                _ = Endpoint(route: "/items")
                _ = Endpoint(route: "/items", "details", body: "x")
            }
            """
        let result = Self.scan(source, [Self.constructor(path: "route")])
        #expect(Self.routes(result) == ["GET /items", "GET ?/items"])
        #expect(result.counts.undeclaredPathArgumentSites.map(\.names) == [["route"]])
    }

    // MARK: 문자열을 받을 수 있는 타입

    @Test("문자열과 배열을 받을 수 있는 프로토콜 매개변수는 이름과 인자로 다시 본다")
    func protocolTypedSuffixesAreSuspected() {
        for type in [
            "any Encodable", "Encodable", "some Encodable", "any Codable", "any CustomStringConvertible", "AnyHashable", "any Hashable",
            "Any", "Any?", "any Sendable", "any Equatable", "any Decodable & Encodable", "any LosslessStringConvertible",
        ] {
            let source = """
                final class Endpoint { init(path: String, suffix: \(type)) {} }
                func load() { _ = Endpoint(path: "/items", suffix: "details") }
                """
            let result = Self.scan(source, [Self.constructor()])
            #expect(Self.routes(result) == ["GET ?/items"], "\(type)")
            #expect(result.counts.undeclaredPathArgumentSites.map(\.names) == [["suffix"]], "\(type)")
        }
        // 이름이 경로 조각이 아니면 경로를 유지하고, 문자열을 넘겼을 때만 알린다.
        let source = """
            final class Endpoint { init(path: String, body: any Encodable, headers: [String: String], timeout: TimeInterval) {} }
            func load(value: Item) {
                _ = Endpoint(path: "/items", body: value, headers: [:], timeout: 3)
                _ = Endpoint(path: "/items", body: "raw", headers: [:], timeout: 3)
            }
            """
        let result = Self.scan(source, [Self.constructor()])
        #expect(Self.routes(result) == ["GET /items", "GET /items"])
        #expect(result.counts.unmodelledArgumentSites.map(\.names) == [["body"]])
        #expect(result.counts.undeclaredPathArgumentSites.isEmpty)
    }
}
