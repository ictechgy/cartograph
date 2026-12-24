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

    private static func positional(owner: String = "Endpoint") -> HTTPWrapperDeclaration {
        HTTPWrapperDeclaration(
            language: "swift", kind: .function, owner: owner, name: "send", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
    }

    /// 정적 래퍼 `Endpoint.send` 와 이름이 같은 다른 함수가 있는 소스의 `load` 본문.
    private static func loading(_ body: String) -> String {
        """
        struct Chat { static func send(_ text: String) {} }
        struct Endpoint {
            static func send(_ path: String) {}
            static func load() {
                \(body)
                Endpoint.send("/control")
            }
        }
        """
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

    @Test("확장한 타입에 직접 적은 제네릭 인자도 부를 수 있는 곳을 좁힌다")
    func preferenceComparesBoundGenericArguments() {
        let long = "(path: String, suffix: String = \"details\")"
        for (constraint, expected) in [
            ("Endpoint<Int>", "GET ?/items"), ("Endpoint where T == Int", "GET ?/items"), ("App.Endpoint<Int>", "GET ?/items"),
            // 인자를 적지 않은 익스텐션은 아무것도 좁히지 않는다.
            ("Endpoint", "GET /items"), ("App.Endpoint", "GET /items"),
        ] {
            for (name, wrappers) in [
                ("init", [Self.constructor(), Self.constructor(Self.scalar)]),
                ("func send", [Self.function(), Self.function(Self.scalar)]),
            ] {
                let primary = "enum App { struct Endpoint<T> { \(name)\(long) {} } }"
                let bound = "extension \(constraint) { \(name)(path: String) {} }"
                for types in [[primary, bound], [bound, primary]] {
                    let source = (constraint.hasPrefix("App.") ? types : types.map {
                        $0.replacing("enum App { ", with: "").replacing("} } }", with: "} }")
                    }).joined(separator: "\n") + """

                        func load(api: Endpoint<String>) {
                            CALL(path: "/items")
                            CALL(path: "/orders", suffix: "list")
                        }
                        """.replacing("CALL", with: name == "init" ? "_ = Endpoint" : "api.send")
                    let result = Self.inBothOrders(source, wrappers, "\(source)")
                    #expect(Self.routes(result) == [expected, "GET /orders/list"], "\(source)")
                }
            }
        }
        // 바깥 타입에 적은 인자도 제약이다.
        let nested = """
            enum App<T> { struct Endpoint { init\(long) {} } }
            extension App<Int>.Endpoint { init(path: String) {} }
            func load() { _ = App<String>.Endpoint(path: "/items") }
            """
        #expect(Self.routes(Self.inBothOrders(nested, [Self.constructor(), Self.constructor(Self.scalar)])) == ["GET ?/items"])
        #expect(Self.routes(Self.inBothOrders(
            nested.replacing("App<Int>.Endpoint", with: "App.Endpoint"), [Self.constructor(), Self.constructor(Self.scalar)]
        )) == ["GET /items"])
        // 같은 인자로 확장한 자리의 오버로드끼리는 그대로 우선한다.
        let source = """
            struct Endpoint<T> {}
            extension Endpoint<Int> { init(path: String) {} }
            extension Endpoint<Int> { init\(long) {} }
            func load() { let api: Endpoint<Int> = Endpoint(path: "/items") }
            """
        #expect(Self.routes(Self.inBothOrders(source, [Self.constructor(), Self.constructor(Self.scalar)])) == ["GET ?/items"])
        let explicit = source.replacing("struct Endpoint<T> {}", with: "struct Endpoint<T> { init() {} }")
        #expect(Self.routes(Self.inBothOrders(explicit, [Self.constructor(), Self.constructor(Self.scalar)])) == ["GET /items"])
    }

    @Test("제네릭 인자가 어느 단계의 타입에 붙었는지가 다르면 같은 제약이 아니다")
    func boundGenericArgumentsKeepTheirLevel() {
        let short = "(path: String)"
        let long = "(path: String, suffix: String = \"details\")"
        for (first, second, expected) in [
            ("Outer<Int>.Endpoint", "Outer.Endpoint<Int>", "GET ?/items"), ("Outer.Endpoint<Int>", "Outer<Int>.Endpoint", "GET ?/items"),
            ("Outer<Int>.Endpoint", "Outer<Int>.Endpoint<Int>", "GET ?/items"),
            ("Outer<Int>.Endpoint", "Outer<Int>.Endpoint", "GET /items"), ("Outer.Endpoint<Int>", "Outer.Endpoint<Int>", "GET /items"),
        ] {
            for (name, call, wrappers) in [
                ("init", "_ = Outer<String>.Endpoint", [Self.constructor(), Self.constructor(Self.scalar)]),
                ("func send", "api.send", [Self.function(), Self.function(Self.scalar)]),
            ] {
                let extensions = ["extension \(first) { \(name)\(short) {} }", "extension \(second) { \(name)\(long) {} }"]
                for declarations in [extensions, extensions.reversed()] {
                    let source = """
                        enum Outer<A> { struct Endpoint<B> { init() {} } }
                        \(declarations.joined(separator: "\n"))
                        func load(api: Outer<String>.Endpoint<Int>) {
                            \(call)(path: "/items")
                            \(call)(path: "/users", suffix: "more")
                        }
                        """
                    let result = Self.inBothOrders(source, wrappers, "\(source)")
                    #expect(Self.routes(result) == [expected, "GET /users/more"], "\(source)")
                }
            }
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

    @Test("표준 타입과 이름이 같은 별칭·제네릭·연관 타입은 클로저일 수 있어 후보에서 빼지 않는다")
    func redefinedTypeNamesMayBeClosures() {
        let members = """
            init(path: String, completion: (Int) -> Void) {}
            init(path: String, suffix: String = "details", completion: TYPE) {}
            """
        for (types, type, expected) in [
            ("enum Handlers { typealias Error = (Swift.Error) -> Void }\nstruct Endpoint { MEMBERS }", "Handlers.Error", "GET ?/items"),
            ("enum Handlers { typealias Failure = (Swift.Error) -> Void }\nstruct Endpoint { MEMBERS }", "Handlers.Failure", "GET ?/items"),
            ("import Kit\nstruct Endpoint { MEMBERS }", "Handlers.Data", "GET ?/items"),
            ("struct Endpoint { typealias Data = (Swift.Error) -> Void\nMEMBERS }", "Data", "GET ?/items"),
            ("struct Endpoint { typealias Data = (Swift.Error) -> Void\nMEMBERS }", "@escaping Data", "GET ?/items"),
            ("struct Endpoint { typealias Data = (Swift.Error) -> Void\nMEMBERS }", "Data?", "GET ?/items"),
            ("struct Endpoint<Data> { MEMBERS }", "Data", "GET ?/items"),
            ("protocol Request { associatedtype Data }\nstruct Endpoint: Request { MEMBERS }", "Data", "GET ?/items"),
            // 아무도 다시 정의하지 않은 표준 타입과 배열·딕셔너리·튜플은 클로저를 받지 못한다.
            ("struct Endpoint { MEMBERS }", "Data", "GET /items"), ("struct Endpoint { MEMBERS }", "Data?", "GET /items"),
            ("struct Endpoint { MEMBERS }", "[Handlers.Error]", "GET /items"),
            ("struct Endpoint { MEMBERS }", "[String: Handlers.Error]", "GET /items"),
            ("struct Endpoint { MEMBERS }", "(Int, Handlers.Error)", "GET /items"),
        ] {
            let source = types.replacing("MEMBERS", with: "\n" + members.replacing("TYPE", with: type) + "\n") + """

                func load() {
                    _ = Endpoint(path: "/items") { (error: Swift.Error) in print(error) }
                    _ = Endpoint(path: "/users", suffix: "list") { _ in }
                }
                """
            // 클로저를 받지 못하는 타입이면 둘째 호출은 성립하지 않는다. 첫 호출만 견준다.
            let result = Self.scan(source, [Self.constructor(Self.scalar)])
            #expect(Self.routes(result).first == expected, "\(source)")
            if expected == "GET ?/items" {
                #expect(Self.routes(result) == [expected, "GET /users/list"], "\(source)")
                #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]], "\(source)")
            }
        }
        // 함수 자신의 제네릭 매개변수.
        let generic = """
            struct Endpoint {
                init(path: String, completion: (Int) -> Void) {}
                init<Data>(path: String, suffix: String = "details", completion: Data) {}
            }
            func load() { _ = Endpoint(path: "/items") { (error: Swift.Error) in print(error) } }
            """
        #expect(Self.routes(Self.scan(generic, [Self.constructor(Self.scalar)])) == ["GET ?/items"])
    }

    @Test("다른 파일의 별칭이 표준 타입 이름을 다시 정의해도 클로저 후보를 빼지 않는다")
    func redefinedTypeNamesAcrossFiles() {
        let main = """
            struct Endpoint {
                init(path: String, completion: (Int) -> Void) {}
                init(path: String, suffix: String = "details", completion: Data) {}
            }
            func load() { _ = Endpoint(path: "/items") { (error: Swift.Error) in print(error) } }
            """
        for (other, expected) in [
            ("typealias Data = (Swift.Error) -> Void", "GET ?/items"), ("typealias Payload = (Swift.Error) -> Void", "GET /items"),
            ("extension Endpoint { typealias Data = (Swift.Error) -> Void }", "GET ?/items"),
            ("struct Box<Data> {}", "GET ?/items"), ("protocol Sink { associatedtype Data }", "GET ?/items"),
        ] {
            var surface = HTTPRouteCallScanner.declarations(source: main, path: "/p/Main.swift")
            surface.merge(HTTPRouteCallScanner.declarations(source: other, path: "/p/Other.swift"))
            let result = HTTPRouteCallScanner(wrappers: [Self.constructor(Self.scalar)], surface: surface)
                .scan(source: main, path: "/p/Main.swift")
            #expect(Self.routes(result) == [expected], "\(other)")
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

    @Test("조건부로만 컴파일되는 생성자는 멤버와이즈 생성자를 가리지 않는다")
    func conditionalInitializersKeepTheMemberwiseOne() {
        let request = """
            protocol Request { var path: String { get set }; var suffix: String { get set }; init() }
            extension Request {
                init(path: String, suffix: String = "details") {
                    self.init()
                    self.path = path
                    self.suffix = suffix
                }
            }

            """
        let stored = "var path = \"/\"\nvar suffix = \"actual\""
        for (type, expected) in [
            ("struct Endpoint: Request {\n\(stored)\n#if DEBUG\ninit() {}\n#endif\n}", "GET ?/items"),
            ("struct Endpoint: Request {\n\(stored)\n#if os(iOS)\n#if DEBUG\ninit() {}\n#endif\n#endif\n}", "GET ?/items"),
            ("struct Endpoint: Request {\n\(stored)\n#if DEBUG\nstatic let debug = true\n#else\ninit() {}\n#endif\n}", "GET ?/items"),
            // 익스텐션의 생성자도 멤버와이즈 생성자를 가리지 않는다.
            ("struct Endpoint: Request {\n\(stored)\n}\nextension Endpoint { init() {} }", "GET ?/items"),
            // 본문에 언제나 있거나, 타입째로 조건부면 타입이 있는 빌드에는 생성자도 있다.
            ("struct Endpoint: Request {\n\(stored)\ninit() {}\n}", "GET /items/details"),
            ("struct Endpoint: Request {\n\(stored)\ninit() {}\n#if DEBUG\ninit(debug: Bool) {}\n#endif\n}", "GET /items/details"),
            ("#if DEBUG\nstruct Endpoint: Request {\n\(stored)\ninit() {}\n}\n#endif", "GET /items/details"),
            // 멤버와이즈 생성자는 struct 에만 있다.
            ("final class Endpoint: Request {\n\(stored)\n#if DEBUG\ninit() {}\n#else\ninit() {}\n#endif\n}", "GET /items/details"),
        ] {
            let source = request + type + "\nfunc load() {\n_ = Endpoint(path: \"/items\")\n_ = Endpoint(path: \"/users\", suffix: \"list\")\n}"
            let result = Self.scan(source, [Self.constructor(Self.scalar)])
            #expect(Self.routes(result) == [expected, "GET /users/list"], "\(type)")
            let unresolved = expected == "GET ?/items" ? [["suffix"]] : []
            #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == unresolved, "\(type)")
        }
    }

    @Test("조건부 생성자만 보고 컴파일러가 만든 생성자로 부르는 호출을 다른 타입의 것이라 하지 않는다")
    func conditionalInitializersDoNotRejectCalls() {
        for (type, call, unmatched) in [
            ("struct Endpoint {\nvar id = 0\n#if DEBUG\ninit(path: String) {}\n#endif\n}", "Endpoint(id: 3)", 1),
            ("struct Endpoint {\nvar id = 0\ninit(path: String) {}\n}", "Endpoint(id: 3)", 0),
            // 생성자를 선언하지 않은 class 에는 `init()` 이 있다.
            ("final class Endpoint {\n#if DEBUG\ninit(path: String) {}\n#endif\n}", "Endpoint()", 1),
            ("final class Endpoint {\ninit(path: String) {}\n}", "Endpoint()", 0),
        ] {
            let result = Self.scan("\(type)\nfunc load() { _ = \(call) }", [Self.constructor()])
            #expect(Self.routes(result).isEmpty, "\(type)")
            #expect(result.counts.unmatchedConstructorSites.count == unmatched, "\(type)")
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

    @Test("위치로 선언한 경로도 보지 못한 시그니처가 있으면 호출을 버리지 않고, 수신자를 모르는 동명 호출은 세지 않는다")
    func positionalPathsOfUnseenFunctionsAreAccepted() {
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .function, owner: "Endpoint", name: "send", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root, pathSuffix: Self.scalar
        )
        let members = """
            func send(_ path: String, suffix: String) {}
                func load() {
                    send("/items", secure: true)
                    self.send("/orders", secure: true)
                    send("/users", suffix: "more")
                }
            """
        let base = "class Base { func send(_ path: String, suffix: String = \"details\", secure: Bool) {} }\n"
        for types in [
            base + "typealias Parent = Base\nfinal class Endpoint: Parent {\n    \(members)\n}",
            "import Kit\nfinal class Endpoint: KitClient {\n    \(members)\n}",
        ] {
            let source = types + """

                func run(api: Endpoint, subject: PassthroughSubject<String, Never>) {
                    api.send("/carts", secure: true)
                    subject.send("/unknown", secure: true)
                    makeClient().send("/unknown", secure: true)
                }
                """
            let result = Self.scan(source, [wrapper])
            #expect(Self.routes(result) == ["GET ?/items", "GET ?/orders", "GET /users/more", "GET ?/carts"], "\(types)")
            #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"], ["suffix"], ["suffix"]], "\(types)")
            #expect(result.counts.unprovenReceiverSites.isEmpty, "\(types)")
            #expect(result.callsByWrapper == [0: 4], "\(types)")
        }
        // 후보를 모두 봤으면 레이블이 맞지 않는 호출은 같은 이름의 다른 함수다.
        let known = Self.scan("final class Endpoint {\n    \(members)\n}", [wrapper])
        #expect(Self.routes(known) == ["GET /users/more"])
        #expect(known.counts == RouteCallScanCounts())
    }

    @Test("매개변수나 지역 선언이 가린 이름으로 부른 호출은 래퍼 호출이 아니다")
    func localNamesHideFunctions() {
        let wrappers = [[], Self.scalar].map { suffix in
            HTTPWrapperDeclaration(
                language: "swift", kind: .function, owner: "Endpoint", name: "send", methodArg: nil,
                pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root, pathSuffix: suffix
            )
        }
        let closure = "{ (path: String, id: Int) in print(path, id) }"
        let chat = "send(\"/chat\", 42)"
        for (parameters, body) in [
            ("send: (String, Int) -> Void", chat), ("with send: (String, Int) -> Void", chat),
            ("", "func send(_ path: String, _ id: Int) {}\n\(chat)"), ("", "\(chat)\nfunc send(_ path: String, _ id: Int) {}"),
            ("", "let send = \(closure)\n\(chat)"), ("", "let (id, send) = (1, \(closure))\n\(chat)"),
            ("", "let send = \(closure)\nif ready { queue.async { \(chat) } }"),
            ("", "run { (send: (String, Int) -> Void) in \(chat) }"), ("", "run { send in \(chat) }"),
            ("", "run { [send = chat.send] in \(chat) }"),
            ("", "if let send = chat.send { \(chat) }"), ("", "if let send = chat.send, \(chat) {}"),
            ("", "guard let send = chat.send else { return }\n\(chat)"), ("", "while let send = next() { \(chat) }"),
            ("", "for send in handlers { \(chat) }"), ("", "switch state { case let .ready(send): \(chat)\ndefault: break }"),
            ("", "do { try run() } catch let send { \(chat) }"),
            // 매개변수의 옵셔널을 벗겨 같은 이름에 묶어도 매개변수다.
            ("send: ((String, Int) -> Void)?", "guard let send else { return }\n\(chat)"),
            // 어느 빌드에서나 지역 이름이다.
            ("", "#if DEBUG\nlet send = \(closure)\n#else\nfunc send(_ path: String, _ id: Int) {}\n#endif\n\(chat)"),
            ("", "#if DEBUG\nlet send = \(closure)\n\(chat)\n#endif"),
        ] {
            // 부모를 읽지 못해 레이블로 거를 수 없을 때도, 레이블이 맞는 시그니처를 볼 때도 같다.
            for types in [
                "class Base { func send(_ path: String, secure: Bool) {} }\ntypealias Parent = Base\nfinal class Endpoint: Parent {",
                "final class Endpoint {\nfunc send(_ path: String, _ id: Int) {}\nfunc send(_ path: String, secure: Bool) {}",
            ] {
                let source = """
                    \(types)
                        func send(_ path: String, retry: Bool) {}
                        func load(\(parameters)) {
                            \(body)
                            self.send("/items", secure: true)
                            self.send("/real", retry: false)
                        }
                        func other() { send("/other", secure: true) }
                    }
                    """
                for wrapper in wrappers {
                    let result = Self.scan(source, [wrapper])
                    #expect(result.calls.map(\.fact).map { $0.channelPrefix ?? $0.channel } == ["/items", "/real", "/other"], "\(source)")
                    #expect(result.counts.unprovenReceiverSites.isEmpty, "\(source)")
                }
            }
        }
        for source in [
            "final class Endpoint {\nsubscript(send: (String) -> Void) -> Int { send(\"/chat\"); return 1 }\nfunc send(_ path: String) {}\n}",
            "final class Endpoint {\nvar hook: (String) -> Void { get { print } set(send) { send(\"/chat\") } }\nfunc send(_ path: String) {}\n}",
            "final class Endpoint {\ninit(send: (String) -> Void) { send(\"/chat\") }\nfunc send(_ path: String) {}\n}",
        ] {
            #expect(Self.routes(Self.scan(source, [wrappers[0]])).isEmpty, "\(source)")
        }
    }

    @Test("한 블록에서 가린 이름은 다른 이름의 래퍼 호출을 막지 않는다")
    func hiddenNamesAreIndependent() {
        let wrappers = ["send", "request"].map { name in
            HTTPWrapperDeclaration(
                language: "swift", kind: .function, owner: "Endpoint", name: name, methodArg: nil,
                pathArg: .init(label: "path"), defaultMethod: "GET", pathAnchor: .root
            )
        }
        for calls in [["send(path: \"/chat\")", "request(path: \"/items\")"], ["request(path: \"/items\")", "send(path: \"/chat\")"]] {
            let source = """
                final class Endpoint {
                    func send(path: String) {}
                    func request(path: String) {}
                    func load() {
                        func send(path: String) {}
                        \(calls.joined(separator: "\n"))
                    }
                }
                """
            #expect(Self.routes(Self.scan(source, wrappers)) == ["GET /items"], "\(calls)")
        }
    }

    @Test("가리지 않는 자리의 같은 이름은 한정 없는 래퍼 호출을 막지 않는다")
    func unrelatedLocalNamesDoNotHideFunctions() {
        let items = "send(\"/items\", secure: true)"
        for (parameters, body) in [
            ("sender send: Int, send id: Int", items.replacing("send(", with: "self.send(")), ("send id: Int", items),
            ("", "\(items)\nlet send = 1\nprint(send)"), ("", "do { let send = 1; print(send) }\n\(items)"),
            ("", "run { send in print(send) }\n\(items)"), ("", "let result = \(items)\nprint(result)"),
            ("", "if let send = chat.send { print(send) } else { \(items) }"), ("", "if \(items), let send = chat.send { print(send) }"),
            ("", "guard let send = chat.send else { \(items); return }\nprint(send)"),
            ("", "for send in \(items) { print(send) }"),
            // 같은 메서드를 같은 이름에 다시 묶었다.
            ("", "let send = self.send\n\(items)"), ("", "run { [weak self] in guard let send = self?.send else { return }; \(items) }"),
            ("", "run { [send = self.send] in \(items) }"),
            // 선언하지 않는 빌드에서는 메서드를 부른다.
            ("", "#if DEBUG\nlet send = mock\n#endif\n\(items)"), ("", "#if DEBUG\nlet send = mock\n#elseif TEST\nlet send = mock\n#endif\n\(items)"),
            ("", "#if DEBUG\nlet send = mock\n#else\nprint(1)\n#endif\n\(items)"),
        ] {
            let source = """
                final class Endpoint {
                    func send(_ path: String, secure: Bool) {}
                    func load(\(parameters)) {
                        \(body)
                    }
                }
                """
            #expect(Self.routes(Self.scan(source, [Self.positional()])) == ["GET /items"], "\(source)")
        }
        // 파일 최상위의 선언은 지역 이름이 아니라 래퍼로 적은 모듈 함수다.
        for source in [
            "func send(path: String) {}\nfunc load() { send(path: \"/items\") }",
            "#if os(iOS)\nfunc send(path: String) {}\nfunc load() { send(path: \"/items\") }\n#endif",
        ] {
            #expect(Self.routes(Self.scan(source, [Self.function(owner: "App")])) == ["GET /items"], "\(source)")
        }
        // 지역 타입의 메서드에서는 멤버가 바깥 매개변수보다 먼저 보인다.
        let local = """
            func run(send: Int) {
                final class Endpoint {
                    func send(path: String) {}
                    func load() { send(path: "/items") }
                }
            }
            """
        #expect(Self.routes(Self.scan(local, [Self.function()])) == ["GET /items"])
    }

    @Test("기본 인자와 캡처 초기식은 매개변수와 캡처 이름이 보이기 전의 바깥 함수를 부른다")
    func signatureNamesAreVisibleOnlyInBodies() {
        for member in [
            "static func load(send: String = send(\"/items\")) { BODY }",
            "static func load(id: String = send(\"/items\"), with send: (String) -> Void) { BODY }",
            "init(send: String = send(\"/items\")) { BODY }",
            "static subscript(send: String = send(\"/items\")) -> String { BODY }",
            "static func load() { run { [item = send(\"/items\")] (send: (String) -> Void) in BODY } }",
            "static func load() { run { [item = send(\"/items\")] send in BODY } }",
            // 캡처끼리도 서로의 초기식에서는 보이지 않는다.
            "static func load() { run { [send = chat.send, item = send(\"/items\")] in BODY } }",
        ] {
            let source = """
                struct Endpoint {
                    static func send(_ path: String) -> String { path }
                    \(member.replacing("BODY", with: "send(\"/chat\")"))
                    static func control() { _ = Endpoint.send("/control") }
                }
                """
            let result = Self.scan(source, [Self.positional()])
            #expect(Self.routes(result) == ["GET /items", "GET /control"], "\(source)")
            #expect(result.counts == RouteCallScanCounts(), "\(source)")
        }
        // 지역 함수의 기본 인자는 그 바깥 함수의 매개변수를 부른다.
        let nested = """
            struct Endpoint {
                static func send(_ path: String) -> String { path }
                static func load(send: (String) -> String) { func inner(send: String = send("/chat")) {} }
            }
            """
        #expect(Self.routes(Self.scan(nested, [Self.positional()])).isEmpty)
    }

    @Test("가장 가까운 선언이 실제 멤버를 묶었으면 더 바깥의 같은 이름과 상관없이 래퍼 호출이다")
    func nearestBindingToMemberIsWrapperCall() {
        for (parameters, body) in [
            ("send: (String) -> Void", "do { let send = self.send; send(\"/items\") }"),
            ("send: (String) -> Void", "run { [send = self.send] in send(\"/items\") }"),
            ("send: (String) -> Void", "run { [weak self] in guard let send = self?.send else { return }; send(\"/items\") }"),
            ("send: (String) -> Void", "if let send = self?.send { send(\"/items\") }"),
            ("send: (String) -> Void", "if case let send? = self?.send { send(\"/items\") }"),
            // `guard` 는 같은 블록의 이름도 다시 묶는다.
            ("send: (String) -> Void, chat: Chat?", "guard let send = chat?.send else { return }; guard let send = self?.send else { return }; send(\"/items\")"),
            ("send: (String) -> Void", "switch self.send { case let send: send(\"/items\") }"),
            // 안쪽에서 다시 풀어 묶은 이름은 그 바깥의 것을 따른다.
            ("send: (String) -> Void", "do { let send = self.send; run { [send] in send(\"/items\") } }"),
            ("send: (String) -> Void", "let run = { let send = self.send; if ready { let send = send; send(\"/items\") } }"),
            ("send: (String) -> Void", "do { let send = Self.send; send(\"/items\") }"),
            ("send: (String) -> Void", "do { let send = Endpoint.send; send(\"/items\") }"),
            ("send: (String) -> Void", "run { [send = Endpoint.send] in send(\"/items\") }"),
            ("send: (String) -> Void", "do { let send = App.Endpoint.send as (String) -> Void; send(\"/items\") }"),
            ("", "let send = Endpoint.send; send(\"/items\")"),
            // 수신자의 타입을 아는 다른 값의 멤버.
            ("send: (String) -> Void, client: Endpoint", "do { let send = client.send; send(\"/items\") }"),
            // 주입한 함수가 없으면 멤버를 부른다.
            ("send: ((String) -> Void)?", "let send = send ?? self.send; send(\"/items\")"),
            ("send: (String) -> Void", "do { let send = isMock ? send : (self.send); send(\"/items\") }"),
            ("", "let send = isMock ? chat.send : send; send(\"/items\")"),
            // 어느 한 빌드라도 멤버를 부른다.
            ("send: (String) -> Void", "do {\n#if DEBUG\nlet send = mock\n#else\nlet send = self.send\n#endif\nsend(\"/items\") }"),
            ("send: (String) -> Void", "do {\n#if DEBUG\nlet send = self.send\n#endif\nsend(\"/items\") }"),
        ] {
            let source = """
                struct Endpoint {
                    func send(_ path: String) {}
                    func load(\(parameters)) {
                        \(parameters.isEmpty ? "" : "send(\"/chat\")")
                        \(body)
                        self.send("/control")
                    }
                }
                """
            let result = Self.scan(source, [Self.positional(owner: "App.Endpoint")])
            #expect(Self.routes(result) == ["GET /items", "GET /control"], "\(source)")
            #expect(result.counts == RouteCallScanCounts(), "\(source)")
        }
    }

    @Test("가장 가까운 선언이 다른 함수를 묶었으면 더 바깥에서 멤버를 묶었어도 래퍼 호출이 아니다")
    func nearestBindingToOtherFunctionHidesMember() {
        for body in [
            "let send = self.send; do { let send = chat.send; send(\"/chat\") }",
            "let send = self.send; run { send in send(\"/chat\") }", "run { [send = self.send] (send: (String) -> Void) in send(\"/chat\") }",
            "if let send = self?.send, let send = chat.send { send(\"/chat\") }",
            "let send = self.send; guard let send = chat?.send else { return }; send(\"/chat\")",
            // 다른 타입의 같은 이름 멤버와 타입을 알 수 없는 수신자.
            "let send = Chat.send; send(\"/chat\")", "let send = Chat.Endpoint.send; send(\"/chat\")", "let send = chat.send; send(\"/chat\")",
            "let send = self.reply; send(\"/chat\")", "let send: (String) -> Void = .send; send(\"/chat\")",
            "let send = mock ?? chat.send; send(\"/chat\")", "let send = mock; do { let send = isMock ? send : chat.send; send(\"/chat\") }", "let send = isMock ? mock : self.reply; send(\"/chat\")",
            "let send = self.send\ndo {\n#if DEBUG\nlet send = mock\n#else\nlet send = chat.send\n#endif\nsend(\"/chat\") }",
        ] {
            let source = """
                struct Endpoint {
                    func send(_ path: String) {}
                    func load() {
                        \(body)
                        self.send("/control")
                    }
                }
                """
            #expect(Self.routes(Self.scan(source, [Self.positional(owner: "App.Endpoint")])) == ["GET /control"], "\(source)")
        }
        // 선언하지 않는 빌드에서 보이는 것도 바깥 매개변수다.
        let conditional = """
            struct Endpoint {
                func send(_ path: String) {}
                func load(send: (String) -> Void) {
                    do {
                        #if DEBUG
                        let send = mock
                        #endif
                        send("/chat")
                    }
                }
            }
            """
        #expect(Self.routes(Self.scan(conditional, [Self.positional()])).isEmpty)
        // 모듈 함수를 래퍼로 적었으면 멤버를 묶은 이름이 다른 함수고, 모듈로 한정한 이름이 그 함수다.
        for (value, expected) in [("self.send", []), ("App.send", ["GET /items"])] {
            let source = "struct Client: Sender { func load() { let send = \(value); send(\"/items\") } }"
            #expect(Self.routes(Self.scan(source, [Self.positional(owner: "App")])) == expected, "\(source)")
        }
    }

    @Test("한 선언에 묶은 이름은 자기 초기식에서는 보이지 않고 같은 선언의 다음 초기식부터 가린다")
    func bindingsBecomeVisibleOneByOne() {
        let closure = "{ (text: String) in print(text); return 1 }"
        for (body, expected) in [
            ("let send = \(closure), result = send(\"/chat\")\nprint(result)", []),
            ("let id = 1, send = \(closure), result = send(\"/chat\")\nprint(result)", []),
            ("let (send, id) = (\(closure), 1), result = send(\"/chat\")\nprint(result)", []),
            ("let send = \(closure)\nlet result = send(\"/chat\")\nprint(result)", []),
            ("let send = send(\"/items\")\nprint(send)", ["GET /items"]),
            ("let id = send(\"/items\"), send = \(closure), result = send(\"/chat\")\nprint(result)", ["GET /items"]),
            ("let send = self.send, result = send(\"/items\")\nprint(result)", ["GET /items"]),
            // 자기 관찰자와 게터에서는 이미 보인다.
            ("var send = \(closure) { didSet { send(\"/chat\") } }", []),
            ("var send: (String) -> Int { send(\"/chat\"); return \(closure) }", []),
        ] {
            let source = """
                struct Endpoint {
                    func send(_ path: String) -> Int { 0 }
                    func load() {
                        \(body)
                        self.send("/control")
                    }
                }
                """
            #expect(Self.routes(Self.scan(source, [Self.positional()])) == expected + ["GET /control"], "\(source)")
        }
    }

    @Test("지역 이름에 묶은 멤버의 수신자는 그 자리에서 가장 가까운 선언의 타입으로만 증명한다")
    func boundReceiversUseTheNearestDeclaration() {
        for (parameters, body, expected) in [
            ("client: Endpoint", "let client = Chat(); let send = client.send; send(\"/x\")", []),
            ("client: Chat", "let client = Endpoint(); let send = client.send; send(\"/x\")", ["GET /x"]),
            ("client: Chat", "let client: Endpoint = make(); let send = client.send; send(\"/x\")", ["GET /x"]),
            ("client: Chat", "let client = Endpoint.init(); let send = client.send; send(\"/x\")", ["GET /x"]),
            ("client: Chat", "run { (client: Endpoint) in let send = client.send; send(\"/x\") }", ["GET /x"]),
            ("client: Endpoint", "run { (client: Chat) in let send = client.send; send(\"/x\") }", []),
            ("client: Endpoint", "let send = client.send; do { let client = Chat(); send(\"/x\"); print(client) }", ["GET /x"]),
            ("client: Endpoint", "let send = client.send; send(\"/x\")", ["GET /x"]),
            ("client: Endpoint?", "guard let send = client?.send else { return }; send(\"/x\")", ["GET /x"]),
            ("client: Chat", "let send = client.send; send(\"/x\")", []),
            ("client: Endpoint", "let send: (String) -> Void\n#if DEBUG\nsend = client.send\n#else\nsend = self.send\n#endif\nfunc run() { send(\"/x\") }\nrun()", ["GET /x"]),
            // 가장 가까운 선언이 타입을 알리지 않으면 다른 선언의 타입으로 넘겨짚지 않는다.
            ("client: Endpoint", "let client = make(); let send = client.send; send(\"/x\")", []),
            ("client: Endpoint", "let (client, id) = (Chat(), 1); let send = client.send; send(\"/x\")", []),
            ("client: Endpoint", "for client in chats { let send = client.send; send(\"/x\") }", []),
            ("client: Endpoint", "run { client in let send = client.send; send(\"/x\") }", []),
            ("client: Endpoint...", "let send = client.send; send(\"/x\")", []),
            // 무관한 함수와 타입의 표기.
            ("", "let client = Chat(); let send = client.send; send(\"/x\")", []),
            ("", "let send = client.send; send(\"/x\")", []),
        ] {
            let source = """
                struct Chat { func send(_ text: String) {} }
                struct Endpoint {
                    func send(_ path: String) {}
                    func load(\(parameters)) {
                        \(body)
                        self.send("/control")
                    }
                }
                func unrelated(client: Endpoint) {}
                """
            #expect(Self.routes(Self.scan(source, [Self.positional()])) == expected + ["GET /control"], "\(source)")
        }
    }

    @Test("함수 변수에 대입한 뒤에는 새 값이 실제 멤버일 때만 래퍼 호출이다")
    func reassignmentReplacesTheBoundFunction() {
        let items = "send(\"/items\")", chat = "send(\"/chat\")"
        for (body, expected) in [
            ("var send = Endpoint.send; \(items); send = Chat.send; \(chat)", ["GET /items"]),
            ("var send = Endpoint.send; send = Chat.send; \(chat)", []),
            ("var send = Chat.send; \(chat); send = Endpoint.send; \(items)", ["GET /items"]),
            ("var send = Endpoint.send; send = Chat.send; send = Self.send; \(items)", ["GET /items"]),
            ("let send: (String) -> Void; send = Endpoint.send; \(items)", ["GET /items"]),
            ("var send = Endpoint.send; send = ready ? send : make(); \(items)", ["GET /items"]),
            ("var send = Endpoint.send; send = Chat.send; send = ready ? send : make(); \(chat)", []),
            // 무엇을 넣는지 모른다.
            ("var send = Endpoint.send; send = make(); \(chat)", []),
            ("var send = Endpoint.send; replace(&send); \(chat)", []),
            ("var send = Endpoint.send; (send, id) = (Chat.send, 1); \(chat)", []),
            ("var send = Chat.send; send = Endpoint.send; \(items); (_, (_, send)) = (1, (2, Chat.send)); \(chat)", ["GET /items"]),
            ("var send = Endpoint.send; (_, (_, other)) = (1, (2, Chat.send)); \(items)", ["GET /items"]),
            ("var send = Chat.send; (send) = Endpoint.send; \(items)", ["GET /items"]),
            // 조건·클로저·지역 함수 안에서 넣었을 수 있다.
            ("var send = Endpoint.send; \(items); if ready { send = Chat.send }; \(chat)", ["GET /items"]),
            ("var send = Endpoint.send; if ready { send = Chat.send; \(chat) }", []),
            ("var send = Endpoint.send; if ready { send = Self.send }; \(items)", ["GET /items"]),
            ("var send = Chat.send; if ready { send = Endpoint.send; \(items) }; \(chat)", ["GET /items"]),
            ("var send = Endpoint.send; \(items); run { send = Chat.send }; \(chat)", ["GET /items"]),
            ("var send = Endpoint.send; run { send = Chat.send }; send = Endpoint.send; \(chat)", []),
            ("var send = Endpoint.send; change(); \(chat); func change() { send = Chat.send }", []),
            // 적힌 자리보다 나중에 실행하는 클로저와 다시 도는 반복문.
            ("var send = Endpoint.send; let run = { \(chat) }; send = Chat.send; run()", []),
            ("var send = Endpoint.send; func run() { \(chat) }; send = Chat.send; run()", []),
            ("var send = Endpoint.send; var text: String { \(chat); return id }; send = Chat.send; print(text)", []),
            ("var send = Endpoint.send; lazy var result: Void = \(chat); send = Chat.send; print(result)", []),
            ("var send = Endpoint.send; defer { \(chat) }; \(items); send = Chat.send", ["GET /items"]),
            ("var send = Endpoint.send; for id in ids { if id > 0 { \(chat) }; send = Chat.send }", []),
            ("var send = Endpoint.send; while ready { if id > 0 { \(chat) }; send = Chat.send }", []),
            ("var send = Endpoint.send; repeat { if id > 0 { \(chat) }; send = Chat.send } while ready", []),
            ("var send = Endpoint.send; for id in ids { \(items) }; send = Chat.send; \(chat)", ["GET /items"]),
            ("var send = Endpoint.send; for id in ids { send = Endpoint.send; \(items); send = Chat.send }", ["GET /items"]),
            // 복사한 뒤의 대입과 다른 변수에 넣은 대입은 상관없다.
            ("var send = Endpoint.send; let run = { [send] in \(items) }; send = Chat.send; run()", ["GET /items"]),
            ("var send = Endpoint.send; do { var send = send; send = Chat.send; \(chat) }; \(items)", ["GET /items"]),
            ("var send = Endpoint.send; run { (send: inout (String) -> Void) in send = Chat.send }; \(items)", ["GET /items"]),
            ("var send = Endpoint.send; self.send = Chat.send; other = Chat.send; \(items)", ["GET /items"]),
            ("var send = Endpoint.send; struct Local { var send = 0; mutating func change() { send = 1 } }; \(items)", ["GET /items"]),
            ("var send = Endpoint.send; send = Chat.send; guard let send = ready ? Endpoint.send : nil else { return }; \(items)", ["GET /items"]),
            ("if var send = handler { send = Endpoint.send; \(items); send = Chat.send; \(chat) }", ["GET /items"]),
            // 자기 값으로 되돌아오는 대입은 증명하지 못한다.
            ("var send = Endpoint.send; run { send = ready ? send : Chat.send; \(chat) }", []),
        ] {
            #expect(Self.routes(Self.scan(Self.loading(body), [Self.positional()])) == expected + ["GET /control"], "\(body)")
        }
    }

    @Test("지역 함수는 선언한 자리보다 먼저 부를 수 있으므로 앞에 적힌 대입을 이미 실행했다고 보지 않는다")
    func localFunctionsMayRunBeforeEarlierAssignments() {
        let run = "func run() { send(\"/chat\") }"
        for (body, expected) in [
            ("var send = Chat.send; run(); send = Endpoint.send; send(\"/items\"); \(run)", ["GET /items"]),
            ("var send = Chat.send; \(run); run(); send = Endpoint.send; send(\"/items\")", ["GET /items"]),
            ("var send = Chat.send; run(); send = Endpoint.send; send(\"/items\"); func run() { ids.forEach { _ in send(\"/chat\") } }", ["GET /items"]),
            // 지역 계산 속성도 지역 함수를 거치면 선언하기 전에 읽을 수 있다.
            ("var send = Chat.send; run(); send = Endpoint.send; var text: String { send(\"/chat\"); return id }; func run() { print(text) }", []),
            ("var send = Endpoint.send; run(); send(\"/chat\"); var text: String { send = Chat.send; return id }; func run() { print(text) }", []),
            // 함수 안의 대입은 함수 안에서 반드시 먼저 실행한다.
            ("var send = Chat.send; run(); func run() { send = Endpoint.send; send(\"/items\") }", ["GET /items"]),
            ("let send = Endpoint.send; run(); func run() { send(\"/items\") }", ["GET /items"]),
            // 지역 함수와 계산 속성은 뒤에 선언한 변수를 본다. 앞에서 선언한 것이 있으면 그것이 먼저다.
            ("\(run); let send = Chat.send; run()", []),
            ("var text: String { send(\"/chat\"); return id }; let send = Chat.send; print(text)", []),
            ("func run() { send(\"/items\") }; let send = Endpoint.send; run()", ["GET /items"]),
            ("let send = Endpoint.send; do { func run() { send(\"/items\") }; let send = Chat.send; run() }", ["GET /items"]),
            ("do { func run() { send(\"/items\") }; let send = Endpoint.send; run() }; let send = Chat.send", ["GET /items"]),
            ("let run = { send(\"/items\") }; let send = Chat.send; run()", ["GET /items"]),
            ("func change() { send = Chat.send }; var send = Endpoint.send; change(); send(\"/chat\")", []),
        ] {
            #expect(Self.routes(Self.scan(Self.loading(body), [Self.positional()])) == expected + ["GET /control"], "\(body)")
        }
    }

    @Test("초기식 없이 선언한 변수는 대입한 값이 모두 실제 멤버일 때만 지역 함수에서도 래퍼 호출이다")
    func separatelyInitializedNamesHoldOnlyAssignedValues() {
        let declared = "let send: (String) -> Void", run = "func run() { send(\"/x\") }; run()"
        for (body, expected) in [
            ("\(declared); send = Endpoint.send; \(run)", ["GET /x"]),
            ("\(declared); send = Endpoint.send; var text: String { send(\"/x\"); return id }; print(text)", ["GET /x"]),
            ("func run() { send(\"/x\") }; \(declared); send = Endpoint.send; run()", ["GET /x"]),
            ("\(declared); if ready { send = Endpoint.send } else { send = Self.send }; \(run)", ["GET /x"]),
            ("\(declared)\n#if DEBUG\nsend = Endpoint.send\n#else\nsend = Self.send\n#endif\n\(run)", ["GET /x"]),
            ("\(declared)\n#if DEBUG\nsend = Chat.send\n#else\nsend = make()\n#endif\n\(run)", []),
            // 다른 함수가 섞이거나 무엇을 넣는지 모르거나 대입을 찾지 못했다.
            ("\(declared); send = Chat.send; \(run)", []),
            ("\(declared); send = { print($0) }; \(run)", []),
            ("\(declared); if ready { send = Endpoint.send } else { send = Chat.send }; \(run)", []),
            ("var send: (String) -> Void; send = Chat.send; run(); send = Endpoint.send; func run() { send(\"/x\") }", []),
            ("let send: (String) -> Void, id: Int; (send, id) = (Chat.send, 1); \(run)", []),
            ("\(declared); \(run)", []),
            // 초기식의 값을 모르는 변수와 계산 속성은 대입한 값만 담지 않는다.
            ("var send = make(); send = Endpoint.send; \(run)", []),
            ("var send: (String) -> Void { get { Chat.send } set {} }; send = Endpoint.send; \(run)", []),
            // 프로퍼티 래퍼는 적지 않은 초기값을 줄 수 있어, 대입하기 전에도 다른 함수를 부른다.
            ("@Handler var send: (String) -> Void; run(); send = Endpoint.send; send(\"/items\"); func run() { send(\"/x\") }", ["GET /items"]),
            ("@Handler var send: (String) -> Void; let run = { send(\"/x\") }; run(); send = Endpoint.send; send(\"/items\")", ["GET /items"]),
            ("@Handler var send: (String) -> Void; var text: String { send(\"/x\"); return id }; print(text); send = Endpoint.send; send(\"/items\")", ["GET /items"]),
        ] {
            #expect(Self.routes(Self.scan(Self.loading(body), [Self.positional()])) == expected + ["GET /control"], "\(body)")
        }
    }

    @Test("대입은 그것이 가리키는 선언의 값만 바꾼다")
    func assignmentsChangeOnlyTheirOwnVariable() {
        let value = "(ready ? Endpoint.send : nil)", again = "guard let send = \(value) else { return }"
        for (body, expected) in [
            ("var send = Endpoint.send; let reset = { send = Chat.send }; \(again); reset(); send(\"/items\")", ["GET /items"]),
            ("var send = Endpoint.send; func reset() { send = Chat.send }; \(again); reset(); send(\"/items\")", ["GET /items"]),
            ("var send = Endpoint.send; run { send = Chat.send }; \(again); let later = { send(\"/items\") }; later()", ["GET /items"]),
            ("var send = Endpoint.send; do { let change = { send = Chat.send }; let send = Endpoint.send; change(); send(\"/items\") }", ["GET /items"]),
            // 같은 변수를 바꾸는 클로저와 지역 함수.
            ("var send = Endpoint.send; let reset = { send = Chat.send }; reset(); send(\"/chat\"); \(again)", []),
            ("var send = Chat.send; guard var send = \(value) else { return }; let reset = { send = Chat.send }; reset(); send(\"/chat\")", []),
            ("var send = Chat.send; guard var send = \(value) else { return }; func reset() { send = Chat.send }; reset(); send(\"/chat\")", []),
            ("var send = Endpoint.send; let old = { send(\"/chat\") }; send = Chat.send; \(again); old()", []),
            ("if let send = handler, var send = \(value) { send(\"/items\"); send = Chat.send; send(\"/chat\") }", ["GET /items"]),
            // `else` 의 이름은 조건이 묶은 것이 아니다.
            ("var send = Chat.send; if var send = \(value) { run { send(\"/items\") }; send = Endpoint.send } else { send = Chat.send }", ["GET /items"]),
        ] {
            #expect(Self.routes(Self.scan(Self.loading(body), [Self.positional()])) == expected + ["GET /control"], "\(body)")
        }
    }

    @Test("생성자처럼 보이는 호출이 지역 함수나 변수를 부르면 수신자의 타입을 확정하지 않는다")
    func shadowedConstructorsDoNotProveTheReceiver() {
        for (parameters, body, expected) in [
            ("", "func Endpoint() -> Chat? { Chat() }; let client = Endpoint()!; let send = client.send; send(\"/x\")", []),
            ("", "let client = Endpoint()!; let send = client.send; send(\"/x\"); func Endpoint() -> Chat? { Chat() }", []),
            ("", "let Endpoint = { Chat() }; let client = Endpoint(); let send = client.send; send(\"/x\")", []),
            ("Endpoint: () -> Chat", "let client = Endpoint(); let send = client.send; send(\"/x\")", []),
            ("App: Factory", "let client = App.Endpoint(); let send = client.send; send(\"/x\")", []),
            ("", "let client = App.Endpoint<Int>(); let send = client.send; send(\"/x\")", ["GET /x"]),
            ("", "let client = Endpoint(); do { func Endpoint() -> Chat { Chat() }; let send = client.send; send(\"/x\") }", ["GET /x"]),
            ("", "do { func Endpoint() -> Chat { Chat() } }; let client = Endpoint(); let send = client.send; send(\"/x\")", ["GET /x"]),
        ] {
            let source = """
                struct Chat { func send(_ text: String) {} }
                struct Endpoint {
                    func send(_ path: String) {}
                    func load(\(parameters)) {
                        \(body)
                        self.send("/control")
                    }
                }
                """
            #expect(Self.routes(Self.scan(source, [Self.positional()])) == expected + ["GET /control"], "\(source)")
        }
    }

    @Test("다른 타입 안의 호출과 레이블로만 부르는 함수는 지역 이름으로 따라가지 않는다")
    func boundFunctionsAreFollowedOnlyWhereDocumented() {
        let labeled = HTTPWrapperDeclaration(
            language: "swift", kind: .function, owner: "Endpoint", name: "send", methodArg: nil,
            pathArg: .init(index: 0, label: "path"), defaultMethod: "GET", pathAnchor: .root
        )
        for (wrapper, source) in [
            (Self.positional(), """
                struct Endpoint { static func send(_ path: String) {} }
                struct Loader { func load() { let send = Endpoint.send; send("/items"); Endpoint.send("/control") } }
                """),
            (Self.positional(), """
                struct Endpoint { func send(_ path: String) {} }
                struct Loader { func load(client: Endpoint) { let send = client.send; send("/items"); client.send("/control") } }
                """),
            (labeled, """
                struct Endpoint {
                    func send(path: String) {}
                    func load() { let send = self.send; send("/items"); self.send(path: "/control") }
                }
                """),
        ] {
            #expect(Self.routes(Self.scan(source, [wrapper])) == ["GET /control"], "\(source)")
        }
    }

    @Test("#if 안의 대입은 그 가지를 고르는 빌드에서만 값을 바꾼다")
    func conditionalReassignmentsApplyPerBuild() {
        for (body, expected) in [
            ("#if DEBUG\nsend = Chat.send\n#endif\nsend(\"/x\")", ["GET /x"]),
            ("#if DEBUG\nsend = Chat.send\nsend(\"/x\")\n#endif", []),
            ("#if DEBUG\nsend = Chat.send\n#else\nsend(\"/x\")\n#endif", ["GET /x"]),
            ("#if DEBUG\nsend = Chat.send\n#else\nsend = make()\n#endif\nsend(\"/x\")", []),
            ("#if DEBUG\nsend = Chat.send\n#else\nif ready { send = Chat.send }\n#endif\nsend(\"/x\")", []),
            ("#if DEBUG\nsend = Chat.send\n#else\nsend = Self.send\n#endif\nsend(\"/x\")", ["GET /x"]),
            ("#if DEBUG\nsend = Chat.send\n#endif\nrun { send(\"/x\") }", ["GET /x"]),
            ("#if DEBUG\nsend = Chat.send\n#endif\nsend = Chat.send\nsend(\"/x\")", []),
            ("send = Chat.send\n#if DEBUG\nsend = Endpoint.send\n#endif\nsend(\"/x\")", ["GET /x"]),
            ("send = Chat.send\n#if DEBUG\nprint(1)\n#endif\nsend(\"/x\")", []),
            // 겹친 `#if` 와 조건 안의 `#if`.
            ("#if DEBUG\n#if TEST\nsend = Chat.send\n#else\nsend = make()\n#endif\n#else\nsend = Chat.send\n#endif\nsend(\"/x\")", []),
            ("#if DEBUG\n#if TEST\nsend = Chat.send\n#endif\n#else\nsend = Chat.send\n#endif\nsend(\"/x\")", ["GET /x"]),
            ("#if DEBUG\n#if TEST\nsend = Chat.send\n#else\nsend = make()\n#endif\n#else\n#if TEST\nsend = Chat.send\n#else\nsend = make()\n#endif\n#endif\nsend(\"/x\")", []),
            ("if ready {\n#if DEBUG\nsend = make()\n#else\nsend = Chat.send\n#endif\n}\nsend(\"/x\")", []),
        ] {
            let source = Self.loading("var send = Endpoint.send\n\(body)")
            #expect(Self.routes(Self.scan(source, [Self.positional()])) == expected + ["GET /control"], "\(source)")
        }
    }

    @Test("#if 가지 안에서 다시 푼 이름은 그 가지에서 먼저 선언한 것이다")
    func conditionalRebindingsResolveInTheirBranch() {
        let closure = "{ (text: String) in print(text) }"
        for (parameters, debug, release, expected) in [
            ("", "let send: ((String) -> Void)? = \(closure)\nguard let send else { return }", "let send = \(closure)", []),
            ("", "let send: ((String) -> Void)? = \(closure)\nguard let send = send else { return }", "let send = \(closure)", []),
            ("", "var send = self.send\nsend = chat.send", "let send = \(closure)", []),
            ("send: (String) -> Void", "let send: ((String) -> Void)? = self.send\nguard let send else { return }", "let send = \(closure)", ["GET /x"]),
            ("send: (String) -> Void", "let send: ((String) -> Void)? = self.send\nguard let send else { return }", "", ["GET /x"]),
            ("send: ((String) -> Void)?", "guard let send else { return }", "let send = \(closure)", []),
            ("", "guard let send = optional(send) else { return }", "", ["GET /x"]),
            // 겹친 `#if` 도 가지마다 안에서 푼다.
            ("", "#if TEST\nlet send: ((String) -> Void)? = \(closure)\n#else\nlet send: ((String) -> Void)? = chat.send\n#endif\nguard let send else { return }", "let send = \(closure)", []),
        ] {
            let source = """
                struct Endpoint {
                    func send(_ path: String) {}
                    func load(\(parameters)) {
                        do {
                            #if DEBUG
                            \(debug)
                            #else
                            \(release)
                            #endif
                            send("/x")
                        }
                        self.send("/control")
                    }
                }
                """
            #expect(Self.routes(Self.scan(source, [Self.positional()])) == expected + ["GET /control"], "\(source)")
        }
    }

    @Test("위치로 선언한 경로의 생성자 호출도 보지 못한 시그니처가 있으면 사실로 남긴다")
    func positionalPathsOfUnseenInitializersAreAccepted() {
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root, pathSuffix: Self.scalar
        )
        let source = """
            class Base { init(_ path: String, suffix: String = "details", secure: Bool) {} }
            typealias Parent = Base
            final class Endpoint: Parent {}
            extension Endpoint { convenience init(_ path: String, suffix: String) { self.init(path, suffix: suffix, secure: true) } }
            func load() {
                _ = Endpoint("/items", secure: true)
                _ = Endpoint("/users", suffix: "more")
                _ = Other("/unknown", secure: true)
            }
            """
        let result = Self.scan(source, [wrapper])
        #expect(Self.routes(result) == ["GET ?/items", "GET /users/more"])
        #expect(result.counts.wrapperSuffixUnresolvedSites.map(\.names) == [["suffix"]])
        #expect(result.counts.unmatchedConstructorSites.isEmpty)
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
