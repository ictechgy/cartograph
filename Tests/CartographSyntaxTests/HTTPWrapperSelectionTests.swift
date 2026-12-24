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

    @Test("기본값 없는 오버로드를 부를 수 있다고 증명하지 못하면 우선하지 않는다")
    func preferenceNeedsBothOverloadsToBeCallable() {
        let long = "init(path: String, suffix: String = \"details\")"
        for (members, arguments) in [
            // 후행 클로저의 타입이 다르다.
            ("init(path: String, completion: (Int) -> Void) {}\n"
                + "init(path: String, suffix: String = \"details\", completion: (String) -> Void) {}", " { (text: String) in }"),
            // 둘째 후행 클로저의 레이블이 다르다.
            ("init(path: String, ok: () -> Void, fail: () -> Void) {}\n"
                + "init(path: String, suffix: String = \"details\", ok: () -> Void, bad: () -> Void) {}", " { } bad: { }"),
            // 접근 수준이 좁다.
            ("private init(path: String) {}\n\(long) {}", ""), ("fileprivate init(path: String) {}\n\(long) {}", ""),
            ("init(path: String) {}\npublic \(long) {}", ""),
            // 부를 수 없거나 덜 우선하게 하는 속성, 조건부 컴파일.
            ("@available(*, unavailable) init(path: String) {}\n\(long) {}", ""),
            ("@_disfavoredOverload init(path: String) {}\n\(long) {}", ""),
            ("#if DEBUG\ninit(path: String) {}\n#endif\n\(long) {}", ""),
            // 결과 타입, 동시성, 제네릭 조건이 다르다.
            ("init?(path: String) {}\n\(long) {}", ""), ("init(path: String) async {}\n\(long) {}", ""),
            ("init<T>(path: String) where T == Int {}\n\(long) {}", ""),
        ] {
            let source = "struct Endpoint {\n\(members)\n}\nfunc load() {\n    _ = Endpoint(path: \"/items\")\(arguments)\n}"
            let result = Self.inBothOrders(source, [Self.constructor(), Self.constructor(Self.scalar)], "\(members)")
            #expect(Self.routes(result) == ["GET ?/items"], "\(members)")
            #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]], "\(members)")
        }
    }

    @Test("함수의 종류·결과·접근 수준이 갈리면 기본값 없는 오버로드를 우선하지 않는다")
    func preferenceComparesFunctionTraits() {
        let long = "func send(path: String, suffix: String = \"details\")"
        for (types, expected) in [
            ("struct Endpoint {\nstatic func send(path: String) {}\n\(long) {}\nCALL}", "GET ?/items"),
            ("struct Endpoint {\nmutating func send(path: String) {}\n\(long) {}\nCALL}", "GET ?/items"),
            ("struct Endpoint {\nfunc send(path: String) -> Int { 0 }\n\(long) -> String { \"\" }\nCALL}", "GET ?/items"),
            ("struct Endpoint<T> {\n\(long) {}\nCALL}\nextension Endpoint where T == Int { func send(path: String) {} }", "GET ?/items"),
            ("struct Endpoint {\n\(long) {}\nCALL}\nprivate extension Endpoint { func send(path: String) {} }", "GET ?/items"),
            ("struct Endpoint {\n\(long) {}\nCALL}\n@available(macOS 26, *) extension Endpoint { func send(path: String) {} }", "GET ?/items"),
            // 같은 이름의 타입이 둘이면 한 타입의 오버로드가 아닐 수 있다.
            ("struct Endpoint { func send(path: String) {} }\nstruct Endpoint {\n\(long) {}\nCALL}", "GET ?/items"),
            // 조건이 모두 같으면 기본값 없는 쪽이다.
            ("struct Endpoint {\nfunc send<T: Decodable>(path: String) async throws -> T { fatalError() }\n"
                + "func send<T: Decodable>(path: String, suffix: String = \"details\") async throws -> T { fatalError() }\nCALL}", "GET /items"),
            ("struct Endpoint {\nprivate func send(path: String) {}\nprivate \(long) {}\nCALL}", "GET /items"),
            ("struct Endpoint {\n@MainActor @discardableResult func send(path: String) -> Int { 0 }\n\(long) -> Int { 0 }\nCALL}", "GET /items"),
            ("#if os(iOS)\nstruct Endpoint {\nfunc send(path: String) {}\n\(long) {}\nCALL}\n#endif", "GET /items"),
            ("public struct Endpoint {\n\(long) {}\nCALL}\npublic extension Endpoint { func send(path: String) {} }", "GET /items"),
        ] {
            let source = types.replacing("CALL", with: "func load() { send(path: \"/items\") }\n")
            let result = Self.inBothOrders(source, [Self.function(), Self.function(Self.scalar)], "\(types)")
            #expect(Self.routes(result) == [expected], "\(types)")
        }
    }

    @Test("다른 파일에 나뉜 오버로드는 한 타입의 것이고 접근할 수 있을 때만 우선한다")
    func preferenceAcrossFiles() {
        let long = "func send(path: String, suffix: String = \"details\") {}"
        let call = "func load() { send(path: \"/items\") }"
        for (main, other, owner, expected) in [
            ("struct Endpoint { \(long)\n\(call) }", "extension Endpoint { func send(path: String) {} }", "Endpoint", "GET /items"),
            ("struct Endpoint { private \(long)\n\(call) }", "extension Endpoint { private func send(path: String) {} }", "Endpoint", "GET ?/items"),
            ("struct Endpoint { private \(long)\n\(call) }", "extension Endpoint { fileprivate func send(path: String) {} }", "Endpoint", "GET ?/items"),
            // 타깃마다 따로 둔 동명 타입과 동명 최상위 함수.
            ("struct Endpoint { \(long)\n\(call) }", "struct Endpoint { func send(path: String) {} }", "Endpoint", "GET ?/items"),
            ("\(long)\n\(call)", "func send(path: String) {}", "App", "GET ?/items"),
            ("func send(path: String) {}\n\(long)\n\(call)", "", "App", "GET /items"),
        ] {
            var surface = HTTPRouteCallScanner.declarations(source: main, path: "/p/Main.swift")
            surface.merge(HTTPRouteCallScanner.declarations(source: other, path: "/p/Other.swift"))
            let wrappers = [Self.function(owner: owner), Self.function(Self.scalar, owner: owner)]
            for order in [wrappers, wrappers.reversed()] {
                let result = HTTPRouteCallScanner(wrappers: order, surface: surface).scan(source: main, path: "/p/Main.swift")
                #expect(Self.routes(result) == [expected], "\(main)\n\(other)")
            }
        }
    }

    @Test("후행 클로저를 받을 매개변수가 없는 오버로드는 후보가 아니고, 같은 클로저를 받으면 기본값 없는 쪽을 고른다")
    func trailingClosuresNarrowTheOverload() {
        for (members, expected) in [
            ("init(path: String) {}\ninit(path: String, suffix: String = \"details\", completion: (() -> Void)? = nil) {}", "GET /items/details"),
            ("init(path: String, retry: Bool) {}\ninit(path: String, suffix: String = \"details\", completion: () -> Void) {}", "GET /items/details"),
            ("init(path: String, retry: Bool, completion: (() -> Void)? = nil) {}\n"
                + "init(path: String, suffix: String = \"details\", completion: () -> Void) {}", "GET /items/details"),
            ("init(path: String, done: Completion) {}\ninit(path: String, suffix: String = \"details\", completion: Completion) {}", "GET /items"),
        ] {
            let source = """
                typealias Completion = () -> Void
                struct Endpoint {
                \(members)
                }
                func load() { _ = Endpoint(path: "/items") { } }
                """
            let result = Self.inBothOrders(source, [Self.constructor(), Self.constructor(Self.scalar)], "\(members)")
            #expect(Self.routes(result) == [expected], "\(members)")
            #expect(result.counts == RouteCallScanCounts(), "\(members)")
        }
    }

    @Test("빈 문자열 기본값도 버려지는 조각이라 그것을 모르는 선언으로 확정하지 않는다")
    func emptyDefaultsAreNotDiscarded() {
        let source = """
            struct Endpoint {
                init(path: String) {}
                init(path: String, auth: Bool, suffix: String = "") {}
            }
            func load() {
                _ = Endpoint(path: "/items", auth: true)
                _ = Endpoint(path: "/items")
            }
            """
        let result = Self.inBothOrders(source, [Self.constructor(), Self.constructor(Self.scalar)])
        #expect(Self.routes(result) == ["GET ?/items", "GET /items"])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.location.line) == [6])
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

    @Test("상속하거나 프로토콜 확장이 더한 생성자가 배열을 받으면 자식 생성자의 타입으로 조각 하나라고 하지 않는다")
    func inheritedInitializersTakePartInTheShape() {
        let child = "init(path: String, suffix: String) {}"
        for types in [
            "class Base { init(path: String, suffix: [String]) {} }\nfinal class Endpoint: Base { convenience \(child) }",
            "class Root { init(path: String, suffix: [String]) {} }\nclass Base: Root {}\nfinal class Endpoint: Base { convenience \(child) }",
            "class Base {}\nextension Base { convenience init(path: String, suffix: [String]) { self.init() } }\n"
                + "final class Endpoint: Base { convenience \(child) }",
            "protocol Request { init() }\nextension Request { init(path: String, suffix: [String]) { self.init() } }\n"
                + "struct Endpoint: Request { init() {}\n\(child) }",
            "protocol Request { init() }\nextension Request { init(path: String, suffix: [String]) { self.init() } }\n"
                + "struct Endpoint { init() {}\n\(child) }\nextension Endpoint: Request {}",
            // 소스 밖의 상위 타입과, 읽지 않는 멤버와이즈 이니셜라이저.
            "import Kit\nfinal class Endpoint: KitRequest { \(child) }", "import Kit\nstruct Endpoint: KitRequest { \(child) }",
            "struct Endpoint { var path: String; var suffix: [String] }\nextension Endpoint { \(child) }",
            "import Kit\nextension Endpoint { \(child) }",
        ] {
            let source = types + """

                func load(ids: [String]) {
                    _ = Endpoint(path: "/items", suffix: ids)
                    _ = Endpoint(path: "/orders", suffix: "one")
                    _ = Endpoint(path: "/users", suffix: ["a", "b"])
                }
                """
            let result = Self.inBothOrders(source, [Self.constructor(Self.scalar), Self.constructor(Self.array)], "\(types)")
            #expect(Self.routes(result) == ["GET ?/items", "GET /orders/one", "GET /users/a/b"], "\(types)")
            #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]], "\(types)")
        }
    }

    @Test("상속한 생성자까지 모두 봤고 같은 타입을 받으면 그 타입으로 확정한다")
    func inheritedInitializersOfTheSameShapeStayStatic() {
        let source = """
            class Base { init(path: String, suffix: String, retry: Bool = true) {} }
            final class Endpoint: Base, URLSessionDelegate { convenience init(path: String, suffix: String) {} }
            func load(id: String) { _ = Endpoint(path: "/items", suffix: id) }
            """
        let result = Self.inBothOrders(source, [Self.constructor(Self.scalar), Self.constructor(Self.array)])
        #expect(Self.routes(result) == ["GET /items/{}"])
        #expect(result.counts == RouteCallScanCounts())
    }

    @Test("보지 못한 생성자가 기본값을 붙일 수 있으면 suffix 를 모르는 선언으로 확정하지 않는다")
    func unseenInitializersMayAppendDefaults() {
        for (types, expected) in [
            // 자식의 `init(path: Int)` 도 레이블은 맞아 어느 쪽인지 모른다.
            ("class Base { init(path: String, suffix: String = \"details\") {} }\n"
                + "final class Endpoint: Base { convenience init(path: Int) {} }", "GET ?/items"),
            ("import Kit\nfinal class Endpoint: KitRequest { init(path: String) {} }", "GET ?/items"),
            ("struct Endpoint { var path: String; var suffix = \"details\" }", "GET ?/items"),
            // 소유 타입이 소스에 없으면 선언 파일이 유일한 근거다.
            ("import Kit", "GET /items"), ("import Kit\nextension Endpoint { var name: String { \"\" } }", "GET /items"),
        ] {
            let source = types + "\nfunc load() {\n    _ = Endpoint(path: \"/items\")\n    _ = Endpoint(path: \"/orders\", suffix: \"one\")\n}"
            let result = Self.inBothOrders(source, [Self.constructor(), Self.constructor(Self.scalar)], "\(types)")
            #expect(Self.routes(result) == [expected, "GET /orders/one"], "\(types)")
        }
    }

    @Test("보지 못한 후보가 있어도 호출이 넘긴 suffix 를 모르는 선언은 근거로 삼지 않는다")
    func unseenCandidatesOnlyFollowMatchingDeclarations() {
        let suffixes: [Suffix] = [.argument(.init(label: "suffixes"), shape: .array)]
        let source = """
            import Kit
            final class Endpoint: KitRequest {
                init(path: String) {}
                init(path: String, suffix: String) {}
                init(path: String, suffixes: [String]) {}
            }
            func load() {
                _ = Endpoint(path: "/items", suffix: "one")
                _ = Endpoint(path: "/items", suffixes: ["a", "b"])
                _ = Endpoint(path: "/items")
            }
            """
        let result = Self.scan(source, [Self.constructor(), Self.constructor(Self.scalar), Self.constructor(suffixes)])
        #expect(Self.routes(result) == ["GET /items/one", "GET /items/a/b", "GET ?/items"])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix", "suffixes"]])
    }

    @Test("부모나 프로토콜 확장에만 있는 레이블로 불러도 호출을 버리지 않고 그 시그니처의 기본값을 붙인다")
    func labelsOfInheritedFunctionsAreAccepted() {
        let parent = "func send(path: String, suffix: String = \"details\", secure: Bool) {}"
        let child = """
            {
                func send(path: String, suffix: String) {}
                func load() {
                    send(path: "/items", secure: true)
                    send(path: "/users", suffix: "more")
                }
            }
            """
        for types in [
            "class Base { \(parent) }\nfinal class Endpoint: Base \(child)",
            "class Root { \(parent) }\nclass Base: Root {}\nfinal class Endpoint: Base \(child)",
            "protocol Base {}\nextension Base { \(parent) }\nstruct Endpoint: Base \(child)",
        ] {
            let result = Self.scan(types, [Self.function(Self.scalar)])
            #expect(Self.routes(result) == ["GET /items/details", "GET /users/more"], "\(types)")
            #expect(result.counts == RouteCallScanCounts(), "\(types)")
            #expect(result.callsByWrapper == [0: 2], "\(types)")
        }
        // 무엇을 물려받는지 모르면 dynamic 사실과 진단으로 남긴다.
        for types in ["import Kit\nfinal class Endpoint: KitClient \(child)", "import Kit\nextension Endpoint \(child)"] {
            let result = Self.scan(types, [Self.function(Self.scalar)])
            #expect(Self.routes(result) == ["GET ?/items", "GET /users/more"], "\(types)")
            #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]], "\(types)")
        }
        // 후보를 모두 봤으면 레이블이 맞지 않는 호출은 같은 이름의 다른 함수다.
        let known = Self.scan("final class Endpoint \(child)", [Self.function(Self.scalar)])
        #expect(Self.routes(known) == ["GET /users/more"])
    }

    @Test("suffix 인자가 상속한 시그니처에만 있으면 레이블을 잘못 적은 선언이 아니다")
    func inheritedParametersAreDeclared() {
        let function = """
            class Base { func send(path: String, suffix: String, secure: Bool) {} }
            final class Endpoint: Base {
                func send(path: String) {}
                func load() { send(path: "/items") }
            }
            """
        let initializer = """
            class Base { init(path: String, suffix: String) {} }
            final class Endpoint: Base { convenience init(path: String) { self.init(path: path, suffix: "") } }
            func load() { _ = Endpoint(path: "/items") }
            """
        for (source, wrapper) in [(function, Self.function(Self.scalar)), (initializer, Self.constructor(Self.scalar))] {
            let result = Self.scan(source, [wrapper])
            #expect(Self.routes(result) == ["GET /items"], "\(source)")
            #expect(result.counts == RouteCallScanCounts(), "\(source)")
        }
    }

    @Test("부모에만 있는 레이블의 생성자 호출도 사실로 남고, 보지 못한 가변 인자의 나머지 값을 버리지 않는다")
    func labelsOfInheritedInitializersAreAccepted() {
        let child = "convenience init(path: String) {}"
        let known = """
            class Base { init(path: String, suffix: String = "details", secure: Bool) {} }
            final class Endpoint: Base { \(child) }
            func load() {
                _ = Endpoint(path: "/items", secure: true)
                _ = Endpoint(kind: "a")
            }
            """
        let complete = Self.scan(known, [Self.constructor(Self.scalar)])
        #expect(Self.routes(complete) == ["GET /items/details"])
        #expect(complete.counts == RouteCallScanCounts())
        let unseen = """
            import Kit
            final class Endpoint: KitRequest { \(child) }
            func load() {
                _ = Endpoint(path: "/items", suffix: "a", "b")
                _ = Endpoint(path: "/items", "b")
                _ = Endpoint(path: "/items", suffix: "a")
                _ = Endpoint(kind: "a")
            }
            """
        let result = Self.scan(unseen, [Self.constructor(Self.scalar)])
        #expect(Self.routes(result) == ["GET ?/items", "GET ?/items", "GET /items/a"])
        // 모두 봤으면 이름만 같은 다른 타입이고, 아니면 물려받은 생성자일 수 있어 센다.
        #expect(result.counts.unmatchedConstructorSites.map(\.names) == [["kind"]])
    }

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
