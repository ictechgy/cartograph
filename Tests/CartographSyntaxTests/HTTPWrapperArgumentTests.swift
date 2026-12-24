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

    // MARK: 선언에 없는 인자

    /// 문자열 경로를 받는 v1 생성자 선언으로 호출 하나를 스캔한다.
    private static func undeclared(
        _ parameters: String, _ arguments: String, wrappers: [HTTPWrapperDeclaration] = [wrapper(path: "path")]
    ) -> RouteCallScanResult {
        scan("func load(id: String, list: [String]) { _ = Endpoint(path: \"/a/b\", \(arguments)) }", wrappers: wrappers,
             types: "final class Endpoint { init(path: String, \(parameters)) {} }\n")
    }

    @Test("v1 선언이 모르는 suffix 인자를 넘기면 앞부분을 확정 경로로 내지 않고 그 인자를 적는다")
    func undeclaredSuffixArgumentsBlockTheStaticPath() {
        let body = """
            func load(id: String) {
                _ = Endpoint(pathKind: .items, method: .get)
                _ = Endpoint(pathKind: .items, method: .post, suffix: id)
                _ = Endpoint(pathKind: .items, method: .get, suffixes: [id, "x"])
            }
            """
        let result = Self.scan(body, wrappers: [Self.wrapper()])
        #expect(Self.routes(result) == ["GET /a/b", "POST ?/a/b", "GET ?/a/b"])
        #expect(result.counts.undeclaredPathArgumentSites.map(\.names) == [["suffix"], ["suffixes"]])
        #expect(result.counts.undeclaredPathArgumentSites.map(\.location.line) == [10, 11])
        #expect(result.counts.unmodelledArgumentSites.isEmpty)
        #expect(result.callsByWrapper == [0: 3])
    }

    @Test("이름이 경로 조각을 뜻하는 인자만 의심하고, 헤더·시간·불리언·디코딩 경로는 그대로 둔다")
    func onlyPathSegmentNamesAreSuspected() {
        for (parameters, arguments) in [
            ("suffix: String", "suffix: id"), ("subPath: String?", "subPath: id"), ("pathComponents: [String]", "pathComponents: list"),
            ("path_segments: [String]", "path_segments: list"), ("segment: ItemID", "segment: .first"), ("suffix: Int", "suffix: 3"),
            ("with suffix: String", "with: id"), ("_ suffix: String", "id"), ("extraURLPaths: String...", "extraURLPaths: id"),
        ] {
            let result = Self.undeclared(parameters, arguments)
            #expect(Self.routes(result) == ["GET ?/a/b"], "\(parameters)")
            #expect(result.counts.undeclaredPathArgumentSites.count == 1, "\(parameters)")
        }
        for (parameters, arguments) in [
            ("headers: [String: String]", "headers: [:]"), ("timeout: TimeInterval", "timeout: 3"), ("auth: Bool", "auth: true"),
            ("showsPath: Bool", "showsPath: flag"), ("path parameters: [String: String]", "path: [:]"), ("onSuffix: @escaping () -> Void", "onSuffix: run"),
            ("indexPath: IndexPath", "indexPath: selected"), ("retry: RetryPolicy", "retry: .never"),
        ] {
            let result = Self.undeclared(parameters, arguments)
            #expect(Self.routes(result) == ["GET /a/b"], "\(parameters)")
            #expect(result.counts == RouteCallScanCounts(), "\(parameters)")
        }
    }

    @Test("경로에 쓰이는지 모르는 문자열 인자는 경로를 유지하고 정보성 한계로만 알린다")
    func otherStringArgumentsAreInformational() {
        for (parameters, arguments, names) in [
            ("body: String", "body: id", ["body"]), ("tags: [String]?", "tags: list", ["tags"]),
            ("keyPath: String", "keyPath: \"data.items\"", ["keyPath"]), ("_ token: String", "id", ["token"]),
            ("body: String, accept: Substring", "body: id, accept: \"x\"", ["body", "accept"]),
        ] {
            let result = Self.undeclared(parameters, arguments)
            #expect(Self.routes(result) == ["GET /a/b"], "\(parameters)")
            #expect(result.counts.unmodelledArgumentSites.map(\.names) == [names], "\(parameters)")
            #expect(result.counts.undeclaredPathArgumentSites.isEmpty, "\(parameters)")
        }
    }

    @Test("앞에 붙는 조각이면 읽은 부분을 접두사로도 남기지 않는다")
    func leadingSegmentsDropThePrefix() {
        #expect(Self.routes(Self.undeclared("basePath: String", "basePath: id")) == ["GET ?"])
        #expect(Self.routes(Self.undeclared("pathPrefix: String", "pathPrefix: id")) == ["GET ?"])
    }

    @Test("같은 소유자의 다른 선언이 suffix 로 설정한 인자는 이름과 무관하게 경로 조각이다")
    func siblingDeclarationsNameTheSuffix() {
        let tail = Self.wrapper([.argument(.init(label: "tail"), shape: .scalar)], path: "route")
        let result = Self.undeclared("tail: Slug", "tail: .first", wrappers: [Self.wrapper(path: "path"), tail])
        #expect(Self.routes(result) == ["GET ?/a/b"])
        #expect(result.counts.undeclaredPathArgumentSites.map(\.names) == [["tail"]])
    }

    @Test("시그니처를 모르면 같은 이름의 저장 속성과 인자의 리터럴로 종류를 읽는다")
    func kindsFallBackToMembersAndLiterals() {
        let memberwise = Self.scan("func load(id: String) { _ = Endpoint(path: \"/a/b\", showsPath: flag, body: id) }", wrappers: [
            Self.wrapper(path: "path"),
        ], types: "struct Endpoint { let path: String; let showsPath: Bool; let body: String }\n")
        #expect(Self.routes(memberwise) == ["GET /a/b"])
        #expect(memberwise.counts.unmodelledArgumentSites.map(\.names) == [["body"]])
        let outside = Self.scan("""
            func load() {
                _ = Endpoint(path: "/a/b", hidesPath: true, body: "x")
                _ = Endpoint(path: "/a/b", tailPath: value)
            }
            """, wrappers: [Self.wrapper(path: "path")], types: "")
        #expect(Self.routes(outside) == ["GET /a/b", "GET ?/a/b"])
        #expect(outside.counts.unmodelledArgumentSites.map(\.names) == [["body"]])
    }

    @Test("함수 래퍼도 선언에 없는 인자를 같은 규칙으로 본다")
    func functionWrappersReportUndeclaredArguments() {
        let send = HTTPWrapperDeclaration(
            language: "swift", kind: .function, owner: "Client", name: "send", methodArg: nil,
            pathArg: .init(label: "path"), defaultMethod: "GET", pathAnchor: .root
        )
        let result = Self.scan("""
            final class Client {
                func send(path: String, suffix: String? = nil, body: String = "", completion: () -> Void) {}
                func load(id: String) {
                    send(path: "/a/b", suffix: id) {}
                    send(path: "/a/b", body: id) {}
                }
            }
            """, wrappers: [send], types: "")
        #expect(Self.routes(result) == ["GET ?/a/b", "GET /a/b"])
        #expect(result.counts.undeclaredPathArgumentSites.map(\.names) == [["suffix"]])
        #expect(result.counts.unmodelledArgumentSites.map(\.names) == [["body"]])
    }

    @Test("경로를 어차피 읽지 못한 호출은 선언에 없는 인자를 다시 세지 않는다")
    func dynamicPathsAreNotCountedTwice() {
        let result = Self.scan("func load(id: String) { _ = Endpoint(path: make(), suffix: id, body: id) }", wrappers: [
            Self.wrapper(path: "path"),
        ], types: "final class Endpoint { init(path: String, suffix: String, body: String) {} }\n")
        #expect(result.calls.map(\.fact.isDynamic) == [true])
        #expect(result.counts == RouteCallScanCounts())
    }

    // MARK: 생성 뒤 속성 변경

    private static func mutated(_ body: String, wrappers: [HTTPWrapperDeclaration] = [wrapper()]) -> RouteCallScanResult {
        scan(body, wrappers: wrappers, types: """
            enum Verb { case get }
            enum PathKind: String { case items = "/a/b", users = "/users" }
            final class Endpoint {
                var pathKind: PathKind
                var suffixes: [String] = []
                var note = ""
                var showsPath = false
                var headers: [String: String] = [:]
                var timeout: TimeInterval = 3
                init(pathKind: PathKind, method: Verb = .get) { self.pathKind = pathKind }
                init(pathKind: PathKind, suffixes: [String]) { self.pathKind = pathKind }
            }

            """)
    }

    @Test("생성 뒤에 경로 조각 속성을 바꾸면 대입·추가·조건문을 가리지 않고 dynamic 으로 낸다")
    func mutatedSuffixPropertiesBlockTheStaticPath() {
        for mutation in [
            "e.suffixes = [id]", "e.suffixes += [id]", "e.suffixes.append(id)", "e.suffixes.insert(id, at: 0)",
            "e.suffixes[0] = id", "if flag { e.suffixes = [id] }", "for x in list { e.suffixes.append(x) }",
            "run { e.suffixes = [id] }", "run { [weak e] in e?.suffixes = [id] }", "fill(&e.suffixes)", "(e.suffixes, other) = ([id], 1)",
        ] {
            let result = Self.mutated("func load(id: String) {\nlet e = Endpoint(pathKind: .items)\n\(mutation)\nsend(e)\n}")
            #expect(Self.routes(result) == ["GET ?/a/b"], "\(mutation)")
            #expect(result.counts.mutatedWrapperSites.map(\.names) == [["suffixes"]], "\(mutation)")
            #expect(result.counts.mutatedWrapperSites.map(\.location.line) == [15], "\(mutation)")
        }
    }

    @Test("여러 번 바꿔도 호출마다 한 번만 세고, suffix 를 선언한 호출의 뒤늦은 변경도 잡는다")
    func mutationsAreCountedOncePerCall() {
        let array = Self.wrapper([.argument(.init(label: "suffixes"), shape: .array)])
        let result = Self.mutated("""
            func load(id: String) {
                let e = Endpoint(pathKind: .items, suffixes: ["x"])
                e.suffixes.append(id)
                e.suffixes.append("y")
            }
            """, wrappers: [array])
        #expect(Self.routes(result) == ["GET ?/a/b"])
        #expect(result.counts.mutatedWrapperSites.count == 1)
        #expect(result.counts.wrapperSuffixUnresolved == 0)
    }

    @Test("경로 속성 자체를 바꾸면 앞부분도 접두사로 남기지 않는다")
    func mutatedPathDropsThePrefix() {
        let result = Self.mutated("func load() { let e = Endpoint(pathKind: .items); e.pathKind = .users }")
        #expect(Self.routes(result) == ["GET ?"])
        #expect(result.counts.mutatedWrapperSites.map(\.names) == [["pathKind"]])
    }

    /// 경로를 레이블 없이 위치로 받는 래퍼. 선언은 경로를 담는 속성 이름을 말하지 않는다.
    private static func positional(
        _ initializers: String, _ body: String, suffix: [HTTPWrapperDeclaration.PathSuffix] = []
    ) -> RouteCallScanResult {
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root, pathSuffix: suffix
        )
        return scan("func load(id: String) {\n\(body)\n}", wrappers: [wrapper], types: """
            enum Kind: String { case items = "/items", users = "/users" }
            struct Endpoint {
                var kind: Kind
                var route: Kind
                var suffixes: [String] = []
                var retries = 0
                var note = ""
                \(initializers)
            }

            """)
    }

    @Test("위치로 받은 경로 인자를 담은 속성을 뒤에서 바꾸면 이전 경로를 확정하지 않는다")
    func mutatedPositionalPathIsNotStatic() {
        let stored = "init(_ kind: Kind) { self.kind = kind; route = .items }"
        let result = Self.positional(stored, "var e = Endpoint(.items)\ne.kind = .users\nsend(e.kind.rawValue)")
        #expect(Self.routes(result) == ["GET ?"])
        #expect(result.counts.mutatedWrapperSites.map(\.names) == [["kind"]])
        #expect(result.counts.mutatedWrapperSites.map(\.location.line) == [12])

        // 매개변수와 이름이 다른 속성에 담아도, 다른 이니셜라이저에 넘겨도 본문이 말하는 속성을 따른다.
        for (initializers, property) in [
            ("init(_ kind: Kind) { route = kind; self.kind = .items }", "route"),
            ("init(_ value: Kind) { (self.kind, self.route) = (.items, value) }", "route"),
            ("init(_ value: Kind) { self.init(kind: value) }\ninit(kind: Kind) { self.kind = kind; route = .items }", "kind"),
            ("init(_ kind: Kind) { self.kind = flag ? kind : .items; route = .items }", "kind"),
        ] {
            let result = Self.positional(initializers, "var e = Endpoint(.items)\ne.\(property) = .users")
            #expect(Self.routes(result) == ["GET ?"], "\(initializers)")
            #expect(result.counts.mutatedWrapperSites.map(\.names) == [[property]], "\(initializers)")
        }
    }

    @Test("경로 인자를 담지 않은 속성의 변경은 위치로 받은 경로를 그대로 둔다")
    func unrelatedMutationsKeepThePositionalPath() {
        let stored = "init(_ kind: Kind) { self.kind = kind; route = .items; retries = kind == .items ? 1 : 2 }"
        for mutation in ["e.retries = 3", "e.route = .users", "let kind = e.kind", "other.kind = .users"] {
            let result = Self.positional(stored, "var e = Endpoint(.items)\n\(mutation)")
            #expect(Self.routes(result) == ["GET /items"], "\(mutation)")
            #expect(result.counts.mutatedWrapperSites.isEmpty, "\(mutation)")
        }
    }

    @Test("위치로 받은 suffix 인자를 담은 속성을 바꾸면 기본 경로만 접두사로 남긴다")
    func mutatedPositionalSuffixKeepsThePrefix() {
        let initializers = "init(_ kind: Kind, _ parts: [String]) { self.kind = kind; route = kind; note = parts.joined() }"
        let suffix: [HTTPWrapperDeclaration.PathSuffix] = [.argument(.init(index: 1), shape: .array)]
        let result = Self.positional(initializers, "var e = Endpoint(.items, [\"a\"])\ne.note = id", suffix: suffix)
        #expect(Self.routes(result) == ["GET ?/items"])
        #expect(result.counts.mutatedWrapperSites.map(\.names) == [["note"]])
    }

    @Test("배열 suffix 의 순서를 제자리에서 바꾸는 partition 도 경로를 dynamic 으로 낸다")
    func partitionReordersTheSuffix() {
        let array = Self.wrapper([.argument(.init(label: "suffixes"), shape: .array)])
        for mutation in [
            "_ = e.suffixes.partition(by: { $0 == \"a\" })", "let pivot = e.suffixes.partition { $0 == \"a\" }",
            "_ = e.suffixes.popFirst()",
        ] {
            let result = Self.mutated("""
                func load() {
                    var e = Endpoint(pathKind: .items, suffixes: ["a", "b"])
                    \(mutation)
                }
                """, wrappers: [array])
            #expect(Self.routes(result) == ["GET ?/a/b"], "\(mutation)")
            #expect(result.counts.mutatedWrapperSites.map(\.names) == [["suffixes"]], "\(mutation)")
        }
        // 바꾸지 않고 읽기만 하는 메서드는 그대로 확정 경로다.
        let read = Self.mutated("func load() {\nlet e = Endpoint(pathKind: .items, suffixes: [\"a\", \"b\"])\n_ = e.suffixes.sorted()\n}", wrappers: [array])
        #expect(Self.routes(read) == ["GET /a/b/a/b"])
    }

    @Test("값이 묶이는 모양이 달라도 뒤의 변경을 찾는다")
    func bindingShapes() {
        for body in [
            "var e = try await (Endpoint(pathKind: .items))\ne.suffixes = [id]",
            "let e = flag ? Endpoint(pathKind: .items) : other\ne.suffixes = [id]",
            "let e: Endpoint\ne = Endpoint(pathKind: .items)\ne.suffixes = [id]",
            "if let e = Endpoint(pathKind: .items) { e.suffixes = [id] }",
            "guard let e = Endpoint(pathKind: .items) else { return }\ne.suffixes = [id]",
            "while let e = Endpoint(pathKind: .items) { e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\n(_, (e.suffixes, _)) = (1, ([id], 2))",
            // 캡처 초기식과 기본 인자에서는 매개변수가 아직 보이지 않는다.
            "let e = Endpoint(pathKind: .items)\nrun { [done = { e.suffixes = [id] }()] (e: Item) in send(e) }",
            "let e = Endpoint(pathKind: .items)\nfunc change(e: Item = { e.suffixes = [id]; return e }()) {}",
            // 같은 선언의 다음 초기식에서는 앞의 이름이 보인다.
            "var e: Endpoint, done: Void = { e = Endpoint(pathKind: .items) }()\ne.suffixes = [id]",
        ] {
            #expect(Self.routes(Self.mutated("func load(id: String) {\n\(body)\n}")) == ["GET ?/a/b"], "\(body)")
        }
        // 스크립트의 최상위 변수.
        #expect(Self.routes(Self.mutated("let e = Endpoint(pathKind: .items)\ne.suffixes = [\"x\"]")) == ["GET ?/a/b"])
    }

    @Test("if 와 switch 식의 가지에서 만든 값도 묶인 변수의 뒤 변경을 따라간다")
    func branchExpressionsAreBindings() {
        let items = "Endpoint(pathKind: .items)"
        let users = "Endpoint(pathKind: .users)"
        for initializer in [
            "if flag { \(items) } else { \(users) }",
            "if flag { \(items) } else if other { try make(\(users).id) } else { \(users) }",
            "if flag { if other { \(items) } else { \(users) } } else { fallback }",
            "switch flag { case true: \(items)\ncase false: \(users) }",
            "switch flag {\n#if DEBUG\ncase true: \(items)\n#endif\ndefault: \(users) }",
            "try if flag { (\(items)) } else { await \(users) }",
        ] {
            for body in ["var e = \(initializer)\ne.suffixes = [id]", "var e: Endpoint\ne = \(initializer)\ne.suffixes = [id]"] {
                let result = Self.mutated("func load(id: String) throws {\n\(body)\n}")
                let routes = Self.routes(result)
                #expect(routes.first == "GET ?/a/b" && routes.last == "GET ?/users", "\(body): \(routes)")
                #expect(result.counts.mutatedWrapperSites.count >= 2, "\(body)")
                let line = 13 + body.split(separator: "\n").count
                #expect(result.counts.mutatedWrapperSites.allSatisfy { $0.names == ["suffixes"] && $0.location.line == line }, "\(body)")
            }
        }
        // 묶이지 않는 문장이나 가지의 값이 아닌 호출은 그 변수가 아니다.
        for body in [
            "var e = other\nif flag { \(items) } else { run() }\ne.suffixes = [id]",
            "var e = other\nif flag { e = make(\(items)) }\ne.suffixes = [id]",
            "var e = if flag { make(\(items)) } else { other }\ne.suffixes = [id]",
            "var e = if flag { \(items); fallback } else { other }\ne.suffixes = [id]",
            "let run = { \(items) }\nvar e = run\ne.suffixes = [id]",
        ] {
            let result = Self.mutated("func load(id: String) {\n\(body)\n}")
            #expect(Self.routes(result) == ["GET /a/b"], "\(body)")
            #expect(result.counts.mutatedWrapperSites.isEmpty, "\(body)")
        }
    }

    @Test("같은 값을 같은 이름으로 풀어 쓰는 바인딩 안의 변경도 그 값의 변경이다")
    func rebindingTheSameValueIsNotShadowing() {
        let change = "e.suffixes.append(id)"
        for rebinding in [
            "if let e { \(change) }", "if let e = e { \(change) }", "if var e { \(change) }", "if flag, let e, let x = make() { \(change) }",
            "if let e = (e as? Endpoint) { \(change) }", "if let e = e ?? other { \(change) }", "if let `e` { \(change) }",
            "if case let e? = e { \(change) }", "if case .some(let e) = e { \(change) }",
            "while let e { \(change) }", "do { guard let e else { return }; \(change) }", "do { let e = e!; \(change) }",
            "switch e { case let e?: \(change)\ndefault: break }", "run { [e = e] in \(change) }",
            "run { [weak e] in guard let e else { return }; \(change) }", "if let e { if let e { \(change) } }",
        ] {
            let result = Self.mutated("func load(id: String) {\nlet e = Endpoint(pathKind: .users)\n\(rebinding)\n}")
            #expect(Self.routes(result) == ["GET ?/users"], "\(rebinding)")
            #expect(result.counts.mutatedWrapperSites.map(\.names) == [["suffixes"]], "\(rebinding)")
        }
        for shadowing in [
            "if let e = other { \(change) }", "if let e = other, let x = e { \(change) }", "if let e = other { if let e { \(change) } }",
            "if case let e? = other { \(change) }", "if let e = e.parent { \(change) }", "if let e = make(e) { \(change) }",
            "do { guard let e = other else { return }; \(change) }", "while let e = next() { \(change) }",
            "switch other { case let e?: \(change)\ndefault: break }",
        ] {
            let result = Self.mutated("func load(id: String) {\nlet e = Endpoint(pathKind: .users)\n\(shadowing)\n}")
            #expect(Self.routes(result) == ["GET /users"], "\(shadowing)")
            #expect(result.counts.mutatedWrapperSites.isEmpty, "\(shadowing)")
        }
    }

    @Test("경로 전체를 바꾸면 옛 host 의 증명도 거두고, 뒤에 붙는 조각만 바꾸면 남긴다")
    func replacingThePathWithdrawsTheAuthority() {
        func facts(_ mutation: String, arguments: String = "") -> RouteCallScanResult {
            Self.scan("""
                func load(id: String) {
                    let e = Endpoint(path: "https://old.example.com/items?page=1"\(arguments))
                    \(mutation)
                }
                """, wrappers: [Self.wrapper(path: "path")], types: """
                final class Endpoint {
                    var path: String
                    var suffixes: [String] = []
                    init(path: String, basePath: String = "", suffix: String = "") { self.path = path }
                }

                """)
        }
        let untouched = facts("send(e)")
        #expect(Self.routes(untouched) == ["GET /items"])
        #expect(untouched.calls.first?.fact.authority == "old.example.com")

        let replaced = facts("e.path = \"https://new.example.com/orders\"")
        #expect(Self.routes(replaced) == ["GET ?"])
        #expect(replaced.calls.first?.fact.authority == nil)
        #expect(replaced.calls.first?.fact.queryTailStripped == false)
        #expect(replaced.calls.first?.fact.pathAnchor == .root)

        // 앞에 붙는 조각도 host 앞에 올 수 있다.
        let prefixed = facts("send(e)", arguments: ", basePath: id")
        #expect(Self.routes(prefixed) == ["GET ?"])
        #expect(prefixed.calls.first?.fact.authority == nil)

        for appended in [facts("e.suffixes = [id]"), facts("send(e)", arguments: ", suffix: id")] {
            #expect(Self.routes(appended) == ["GET ?/items"])
            #expect(appended.calls.first?.fact.authority == "old.example.com")
        }
    }

    @Test("경로와 무관한 속성, 읽기와 비교, 앞선 변경, 같은 이름의 다른 변수는 경로를 바꾸지 않는다")
    func unrelatedMutationsKeepTheStaticPath() {
        for body in [
            "let e = Endpoint(pathKind: .items)\ne.headers = [:]\ne.timeout = 5\ne.showsPath = true",
            "let e = Endpoint(pathKind: .items)\nif e.suffixes == [id] || e.suffixes.contains(id) { log(e.suffixes) }",
            "let e = Endpoint(pathKind: .items)\nother.suffixes = [id]\nself.e.suffixes = [id]\nsuffixes = [id]",
            "var e = other\ne.suffixes = [id]\ne = Endpoint(pathKind: .items)",
            "run { let e = Endpoint(pathKind: .items); send(e) }\nvar e = other\ne.suffixes = [id]",
            "let e = Endpoint(pathKind: .items)\nlist.forEach { e in e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nrun { (e: Item) in e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nrun { [e = other] in e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nfunc change(e: Item) { e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nfor e in items { e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nif let e = other { e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nif flag { let e = other; e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nif flag { let e = other, done: Void = { e.suffixes = [id] }() }",
            "let e = Endpoint(pathKind: .items)\nif flag { let e = self.e; e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nif flag { guard let e = other else { return }; e.suffixes = [id] }",
            "let e = Endpoint(pathKind: .items)\nswitch other { case let .some(e): e.suffixes = [id]; default: break }",
            "let e = Endpoint(pathKind: .items)\nstruct Local { var e: Item; mutating func f() { e.suffixes = [] } }",
            "_ = Endpoint(pathKind: .items)\ne.suffixes = [id]",
        ] {
            let result = Self.mutated("func load(id: String) {\n\(body)\n}")
            #expect(Self.routes(result) == ["GET /a/b"], "\(body)")
            #expect(result.counts == RouteCallScanCounts(), "\(body)")
        }
    }

    @Test("if let 의 else 가지는 바깥 변수를 가리지 않는다")
    func elseBranchKeepsTheOuterVariable() {
        let result = Self.mutated("""
            func load(id: String) {
                let e = Endpoint(pathKind: .items)
                if let e = other { send(e) } else { e.suffixes = [id] }
            }
            """)
        #expect(Self.routes(result) == ["GET ?/a/b"])
    }

    @Test("경로에 쓰이는지 모르는 문자열 속성의 변경은 정보성 한계로만 알린다")
    func otherStringPropertiesAreInformational() {
        let result = Self.mutated("func load(id: String) { let e = Endpoint(pathKind: .items); e.note = id }")
        #expect(Self.routes(result) == ["GET /a/b"])
        #expect(result.counts.unmodelledArgumentSites.map(\.names) == [["note"]])
        #expect(result.counts.mutatedWrapperSites.isEmpty)
    }

    // MARK: 경로 인자의 삼항식

    private static func ternary(
        _ path: String, _ rest: String = "", wrappers: [HTTPWrapperDeclaration] = [wrapper(), wrapper(path: "path")]
    ) -> RouteCallScanResult {
        scan("func load(id: String) { _ = Endpoint(\(path)\(rest)) }", wrappers: wrappers, types: """
            enum PathKind: String { case items = "/a/b", users = "/users", orders = "/orders" }
            final class Endpoint {
                init(pathKind: PathKind, suffix: String? = nil) {}
                init(path: String, suffix: String? = nil) {}
            }

            """)
    }

    @Test("경로 인자가 삼항식이면 괄호와 중첩을 풀어 가지마다 사실을 내고 호출은 한 번만 센다")
    func ternaryPathsEmitEveryBranch() {
        for (path, expected) in [
            ("pathKind: flag ? .items : .users", ["GET /a/b", "GET /users"]),
            ("pathKind: (flag ? (.items) : (.users))", ["GET /a/b", "GET /users"]),
            ("pathKind: a ? .items : b ? .users : .orders", ["GET /a/b", "GET /users", "GET /orders"]),
            ("pathKind: a ? (b ? .items : .users) : .orders", ["GET /a/b", "GET /users", "GET /orders"]),
            ("path: flag ? \"/v1/x\" : PathKind.users.rawValue", ["GET /v1/x", "GET /users"]),
            ("pathKind: flag ? .items : .items", ["GET /a/b"]),
        ] {
            let result = Self.ternary(path)
            #expect(Self.routes(result) == expected, "\(path)")
            #expect(result.callsByWrapper.values.reduce(0, +) == 1, "\(path)")
            #expect(result.counts == RouteCallScanCounts(), "\(path)")
        }
    }

    @Test("삼항식의 읽지 못한 가지는 숨기지 않고 dynamic 으로 남긴다")
    func unreadableBranchesStayVisible() {
        let result = Self.ternary("pathKind: flag ? .items : other.kind")
        #expect(Self.routes(result) == ["GET /a/b", "GET ?"])
        #expect(result.calls.last?.fact.channel == "other.kind")
        #expect(Self.routes(Self.ternary("path: flag ? \"/v1/x\" : \"/v2/\" + name() + \"-x\"")) == ["GET /v1/x", "GET ?/v2/"])
    }

    @Test("읽은 가지가 없거나 가지가 8개를 넘으면 식 전체를 dynamic 사실 하나로 낸다")
    func wholeTernaryStaysOneDynamicFact() {
        #expect(Self.routes(Self.ternary("pathKind: flag ? first() : second()")) == ["GET ?"])
        let names = (0..<9).map { "\"/p\($0)\"" }
        func chain(_ count: Int) -> String {
            "path: " + names.prefix(count - 1).map { "flag ? \($0) : " }.joined() + names[count - 1]
        }
        #expect(Self.routes(Self.ternary(chain(8))) == (0..<8).map { "GET /p\($0)" })
        let overflow = Self.ternary(chain(9))
        #expect(Self.routes(overflow) == ["GET ?"])
        #expect(overflow.callsByWrapper == [1: 1])
    }

    @Test("매개변수를 그대로 흘려보내는 가지는 한 번 세고 나머지 가지는 사실로 낸다")
    func passThroughBranchIsCounted() {
        let mixed = Self.ternary("path: flag ? id : \"/v1/x\"")
        #expect(Self.routes(mixed) == ["GET /v1/x"])
        #expect(mixed.counts.undeclaredWrapperSinks == 1)
        let both = Self.ternary("path: flag ? id : id")
        #expect(both.calls.isEmpty)
        #expect(both.counts.undeclaredWrapperSinks == 1)
    }

    @Test("가지가 여럿이어도 suffix 는 가지마다 붙이고 빈틈은 호출당 한 번만 센다")
    func ternaryBranchesShareSuffixAndCounts() {
        let declared = Self.wrapper([.argument(.init(label: "suffix"), shape: .scalar)])
        let flag = "pathKind: flag ? .items : .users"
        #expect(Self.routes(Self.ternary(flag, ", suffix: id", wrappers: [declared])) == ["GET /a/b/{}", "GET /users/{}"])
        #expect(Self.routes(Self.ternary(flag, wrappers: [declared])) == ["GET /a/b", "GET /users"])
        let explicitNil = Self.ternary(flag, ", suffix: nil", wrappers: [declared])
        #expect(Self.routes(explicitNil) == ["GET ?/a/b", "GET ?/users"])
        #expect(explicitNil.counts.wrapperSuffixUnresolved == 1)
        let undeclared = Self.ternary(flag, ", suffix: id")
        #expect(Self.routes(undeclared) == ["GET ?/a/b", "GET ?/users"])
        #expect(undeclared.counts.undeclaredPathArgumentSites.count == 1)
    }

    // MARK: 맞지 않는 생성자 호출

    @Test("소유 타입의 생성자를 부르지만 선언된 경로 인자가 없으면 레이블과 함께 센다")
    func unmatchedConstructorCallsAreCounted() {
        let types = """
            enum PathKind: String { case items = "/a/b" }
            enum Screen { case wrapped(PathKind) }
            final class Endpoint {
                init(pathKind: PathKind) {}
                convenience init(kind: Screen, retry: Bool) { self.init(pathKind: .items) }
                static func make() -> Endpoint { Endpoint(kind: .wrapped(.items), retry: false) }
                static func implicit() -> Endpoint { .init(kind: .wrapped(.items), retry: false) }
            }

            """
        let result = Self.scan("""
            func load() {
                _ = Endpoint(pathKind: .items)
                _ = Endpoint(kind: .wrapped(.items), retry: true)
                _ = Endpoint.init(kind: .wrapped(.items), retry: true)
            }
            """, wrappers: [Self.wrapper()], types: types)
        #expect(Self.routes(result) == ["GET /a/b"])
        #expect(result.counts.unmatchedConstructorSites.map(\.location.line) == [6, 11, 12])
        #expect(result.counts.unmatchedConstructorSites.map(\.names) == Array(repeating: ["kind", "retry"], count: 3))
    }

    @Test("다른 선언이 받은 호출과, 알려진 이니셜라이저로는 만들 수 없는 동명 타입은 세지 않는다")
    func matchedOrForeignConstructorsAreNotCounted() {
        let types = "final class Endpoint { init(pathKind: String) {}\n init(kind: String) {} }\n"
        let covered = Self.scan("func load() { _ = Endpoint(kind: \"/x\") }", wrappers: [
            Self.wrapper(), Self.wrapper(path: "kind"),
        ], types: types)
        #expect(Self.routes(covered) == ["GET /x"])
        #expect(covered.counts.unmatchedConstructorSites.isEmpty)
        let foreign = Self.scan("func load() { _ = Endpoint(url: base, port: 1) }", wrappers: [Self.wrapper()], types: types)
        #expect(foreign.calls.isEmpty)
        #expect(foreign.counts.unmatchedConstructorSites.isEmpty)
        // 멤버와이즈 이니셜라이저일 수 있으면 센다.
        let memberwise = Self.scan("func load() { _ = Endpoint(kind: \"/x\") }", wrappers: [Self.wrapper()],
                                   types: "struct Endpoint { let kind: String }\n")
        #expect(memberwise.counts.unmatchedConstructorSites.map(\.names) == [["kind"]])
    }

    @Test("이름을 소문자 단어로 나눠 경로 조각을 가른다")
    func segmentWords() {
        #expect(HTTPPathSegmentNames.words(of: "extraURLPaths") == ["extra", "url", "paths"])
        #expect(HTTPPathSegmentNames.words(of: "path_segments2x") == ["path", "segments", "x"])
        #expect(HTTPPathSegmentNames("pathSuffixes").isSegment && HTTPPathSegmentNames("pathSuffixes").isTrailing)
        #expect(HTTPPathSegmentNames("basePathComponent").isLeading && !HTTPPathSegmentNames("basePathComponent").isTrailing)
        #expect(["filePath", "keyPath", "database", "sympathy", ""].allSatisfy { !HTTPPathSegmentNames($0).isSegment })
    }
}
