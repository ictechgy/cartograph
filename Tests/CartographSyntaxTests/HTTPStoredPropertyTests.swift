import CartographCore
@testable import CartographSyntax
import Testing

/// 생성한 값의 속성을 뒤에서 바꿀 때, 그 속성이 경로 인자를 담은 것인지 이니셜라이저의 본문으로 가리는 판정.
@Suite("HTTP 래퍼 인자를 담은 속성")
struct HTTPStoredPropertyTests {
    private typealias Suffix = HTTPWrapperDeclaration.PathSuffix

    /// 경로를 레이블 없이 위치로 받는 래퍼. 선언은 경로를 담는 속성 이름을 말하지 않는다.
    private static func scan(
        _ members: String, _ body: String, suffix: [Suffix] = [], types: String? = nil
    ) -> RouteCallScanResult {
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root, pathSuffix: suffix
        )
        let types = types ?? """
            struct Endpoint {
                var kind: Kind
                var route: Kind
                var backup: Kind
                var extras: [String] = []
                var retries = 0
                \(members)
            }
            """
        return HTTPWrapperArgumentTests.scan(
            "func load(id: String) {\n\(body)\n}", wrappers: [wrapper],
            types: "enum Kind: String { case items = \"/items\", users = \"/users\" }\n\(types)\n"
        )
    }

    private static func routes(_ result: RouteCallScanResult) -> [String] { HTTPWrapperArgumentTests.routes(result) }

    private static func mutatedNames(_ result: RouteCallScanResult) -> [[String]] {
        result.counts.mutatedWrapperSites.map(\.names)
    }

    // MARK: 생략한 인자

    @Test(
        "생략한 suffix 인자의 기본값을 담은 속성을 바꾸면 기본 경로만 접두사로 남긴다",
        arguments: [
            ("_ segments: [String] = [\"a\", \"b\"]", HTTPWrapperDeclaration.ArgumentBinding(index: 1), "[\"a\", \"b\"]"),
            ("segments: [String] = [\"a\", \"b\"]", .init(label: "segments"), "segments: [\"a\", \"b\"]"),
        ]
    )
    func mutatedDefaultOfAnOmittedSuffix(
        parameter: String, binding: HTTPWrapperDeclaration.ArgumentBinding, argument: String
    ) {
        let members = "init(_ kind: Kind, \(parameter)) { self.kind = kind; route = kind; backup = kind; extras = segments }"
        let suffix: [Suffix] = [.argument(binding, shape: .array)]
        // 인자를 적은 호출과 생략한 호출이 같은 답이다.
        for construction in ["Endpoint(.items)", "Endpoint(.items, \(argument))"] {
            let partitioned = "var e = \(construction)\n_ = e.extras.partition(by: { $0 == \"a\" })"
            let result = Self.scan(members, partitioned, suffix: suffix)
            #expect(Self.routes(result) == ["GET ?/items"], "\(construction)")
            #expect(Self.mutatedNames(result) == [["extras"]], "\(construction)")
            #expect(result.counts.mutatedWrapperSites.map(\.location.line) == [12], "\(construction)")

            // 바꾸지 않으면, 또 suffix 를 담지 않은 속성을 바꾸면 기본값까지 읽은 경로 그대로다.
            for untouched in ["_ = e.extras.sorted()", "e.retries = 3"] {
                let result = Self.scan(members, "var e = \(construction)\n\(untouched)", suffix: suffix)
                #expect(Self.routes(result) == ["GET /items/a/b"], "\(construction) \(untouched)")
                #expect(Self.mutatedNames(result).isEmpty, "\(construction) \(untouched)")
            }
        }
    }

    // MARK: 오버로드

    @Test("Swift 가 고르지 않는 오버로드의 본문이 담은 속성은 경로 속성이 아니다")
    func beatenOverloadDoesNotNameThePathProperty() {
        let overloads = """
            init(_ input: Kind) { kind = input; route = input; backup = .items }
            init(_ input: Kind, mode: Int = 1) { kind = .users; route = .users; backup = input }
            """
        // `Endpoint(.items)` 는 기본값을 쓰지 않는 `init(_:)` 을 부른다. `backup` 은 그 경로를 담지 않는다.
        let kept = Self.scan(overloads, "var e = Endpoint(.items)\ne.backup = .users")
        #expect(Self.routes(kept) == ["GET /items"])
        #expect(Self.mutatedNames(kept).isEmpty)

        let chosen = Self.scan(overloads, "var e = Endpoint(.items)\ne.kind = .users")
        #expect(Self.routes(chosen) == ["GET ?"])
        #expect(Self.mutatedNames(chosen) == [["kind"]])

        // `mode` 를 넘긴 호출은 `init(_:mode:)` 뿐이다.
        let other = Self.scan(overloads, "var e = Endpoint(.items, mode: 2)\ne.backup = .users")
        #expect(Self.routes(other) == ["GET ?"])
        #expect(Self.mutatedNames(other) == [["backup"]])
    }

    @Test("어느 오버로드를 부르는지 가릴 수 없으면 두 본문이 담은 속성을 모두 경로 속성으로 본다")
    func undecidedOverloadsNameEveryProperty() {
        // 인자의 타입이 고른다. 타입 표기가 다르면 기본값을 쓰지 않는 쪽이 이긴다고 말할 수 없다.
        let overloads = """
            init(_ input: Kind) { kind = input; route = input; backup = .items }
            init(_ input: Kind?, mode: Int = 1) { kind = .users; route = .users; backup = input ?? .items }
            """
        for property in ["kind", "backup"] {
            let result = Self.scan(overloads, "var e = Endpoint(.items)\ne.\(property) = .users")
            #expect(Self.routes(result) == ["GET ?"], "\(property)")
            #expect(Self.mutatedNames(result) == [[property]], "\(property)")
        }
    }

    // MARK: 위임

    @Test(
        "다른 이니셜라이저로 넘긴 경로 인자는 그 본문이 담은 속성까지 따라간다",
        arguments: [
            // 넘긴 레이블(`value`)도 매개변수 이름(`raw`)도 속성 이름이 아니다.
            ("init(_ raw: Kind) { self.init(value: raw) }\ninit(value: Kind) { kind = value; route = .items; backup = .items }", "kind"),
            // 레이블 없이 위치로 넘긴다.
            (
                "init(_ raw: Kind) { self.init(raw, retries: 1) }\n"
                    + "init(_ value: Kind, retries: Int) { route = value; kind = .items; backup = .items }",
                "route"
            ),
            // 넘긴 자리가 대상의 첫 매개변수가 아니다.
            (
                "init(_ raw: Kind) { self.init(retries: 1, value: raw) }\n"
                    + "init(retries: Int, value: Kind) { backup = value; kind = .items; route = .items }",
                "backup"
            ),
            // 두 번 넘긴다.
            (
                "init(_ raw: Kind) { self.init(first: raw) }\ninit(first: Kind) { self.init(second: first) }\n"
                    + "init(second: Kind) { route = second; kind = .items; backup = .items }",
                "route"
            ),
        ]
    )
    func delegatedPathIsFollowedToItsProperty(members: String, property: String) {
        let result = Self.scan(members, "var e = Endpoint(.items)\ne.\(property) = .users")
        #expect(Self.routes(result) == ["GET ?"])
        #expect(Self.mutatedNames(result) == [[property]])

        // 대상의 본문이 그 값을 담지 않은 속성은 경로가 아니다.
        for other in ["kind", "route", "backup", "retries"] where other != property {
            let value = other == "retries" ? "3" : ".users"
            let result = Self.scan(members, "var e = Endpoint(.items)\ne.\(other) = \(value)")
            #expect(Self.routes(result) == ["GET /items"], "\(other)")
            #expect(Self.mutatedNames(result).isEmpty, "\(other)")
        }
    }

    /// 위임 대상의 본문이 경로 값을 담는 여러 모양. 어느 것이든 `kind` 를 바꾸면 경로가 바뀐다.
    private static let delegationTargets: [String] = [
        // 대상이 지역 상수로 옮겨 담는다. 대상의 매개변수 이름 `value` 는 속성이 아니다.
        "init(_ kind: Kind) { self.init(value: kind) }\ninit(value: Kind) { let copy = value; self.kind = copy }",
        // 속성 이름을 말하는 것이 넘긴 레이블뿐이다.
        "init(_ raw: Kind) { self.init(kind: raw) }\ninit(kind value: Kind) { let copy = value; self.kind = copy }",
        // 한 번 더 넘겨도 처음 이름이 남는다.
        "init(_ kind: Kind) { self.init(first: kind) }\ninit(first: Kind) { self.init(value: first) }\n"
            + "init(value: Kind) { let copy = value; self.kind = copy }",
        // 본문이 증명하는 직접 대입.
        "init(_ kind: Kind) { self.init(value: kind) }\ninit(value: Kind) { self.kind = value }",
        // 따라갈 수 없는 식으로 담는다. 남는 것은 넘긴 쪽의 이름뿐이다.
        "init(_ kind: Kind) { self.init(value: kind) }\ninit(value: Kind) { self.kind = Kind(rawValue: value.rawValue)! }",
        // 지역 상수의 선언과 초기화를 나눈다. `copy` 는 속성이 아니다.
        "init(_ kind: Kind) { self.init(value: kind) }\ninit(value: Kind) { let copy: Kind; copy = value; self.kind = copy }",
        // 넘긴 레이블도 매개변수 이름도 속성 이름이 아니다. 지역 상수를 따라가야 `kind` 를 안다.
        "init(_ raw: Kind) { self.init(value: raw) }\ninit(value: Kind) { let copy = value; self.kind = copy }",
        "init(_ raw: Kind) { self.init(value: raw) }\ninit(value: Kind) { let copy: Kind; copy = value; self.kind = copy }",
        // 한 속성은 증명되고 다른 속성은 지역 상수를 거친다.
        "init(_ kind: Kind) { self.init(value: kind) }\n"
            + "init(value: Kind) { let copy = value; self.previous = value; self.kind = copy }",
        // 증명된 속성이 있어도, 지역 상수에서 따라가지 못한 값이 있으면 넘긴 쪽의 이름을 버리지 않는다.
        "init(_ kind: Kind) { self.init(value: kind) }\n"
            + "init(value: Kind) { let copy = value; self.previous = value; self.kind = Kind(rawValue: copy.rawValue)! }",
        // 조건·반복·case 가 묶은 `kind` 는 그 본문에서 끝난다. 뒤의 `kind = value` 는 속성에 담는다.
        "init(_ raw: Kind) { self.init(value: raw) }\n"
            + "init(value: Kind) { if let kind = Kind(rawValue: value.rawValue) { _ = kind }; kind = value }",
        "init(_ raw: Kind) { self.init(value: raw) }\n"
            + "init(value: Kind) { for kind in [Kind.items] { _ = kind }; kind = value }",
        "init(_ raw: Kind) { self.init(value: raw) }\n"
            + "init(value: Kind) { switch value { case let kind: _ = kind }; kind = value }",
        // `#if` 가 case 를 감싸도, case 안에 있어도 `case let` 이 묶은 이름은 switch 가 가르는 값을 받는다.
        "init(_ raw: Kind) { self.init(value: raw) }\ninit(value: Kind) {\nswitch value {\n#if os(macOS)\n"
            + "case let value: self.kind = value\n#else\ncase let value: self.kind = value\n#endif\n}\n}",
        "init(_ raw: Kind) { self.init(value: raw) }\ninit(value: Kind) {\nswitch value {\n#if os(macOS)\n"
            + "case let copy: self.kind = copy\n#else\ncase let copy: self.kind = copy\n#endif\n}\n}",
        "init(_ raw: Kind) { self.init(value: raw) }\ninit(value: Kind) {\nswitch value {\ncase let value:\n"
            + "#if os(macOS)\nself.kind = value\n#else\nself.kind = value\n#endif\n}\n}",
        // 같은 이름으로 다시 묶은 값이 매개변수를 인자로 받은 호출에서 왔다. 무관한 값이 아니다.
        "init(_ raw: Kind) { self.init(value: raw) }\ninit(value: Kind) {\n"
            + "guard let value = Kind(rawValue: value.rawValue) else { self.kind = .items; return }\nself.kind = value\n}",
        "init(_ raw: Kind) { self.init(value: raw) }\n"
            + "init(value: Kind) { guard let value = Optional(value) else { self.kind = .items; return }; self.kind = value }",
        // 본문이 상수만 대입해 경로 속성을 증명하지 못한다. 값을 인자로 받은 호출의 결과를 담은 `log` 가 있어도
        // 매개변수 이름과 넘긴 레이블을 버리지 않는다.
        "init(_ kind: Kind) {\nswitch kind {\ncase .items: self.kind = .items\ncase .users: self.kind = .users\n}\n"
            + "self.log = String(describing: kind)\n}",
        "init(_ kind: Kind) { self.init(value: kind) }\ninit(value: Kind) {\nswitch value {\n"
            + "case .items: self.kind = .items\ncase .users: self.kind = .users\n}\nself.log = String(describing: value)\n}",
        "static let routes: [Kind: Kind] = [.items: .items, .users: .users]\n"
            + "init(_ kind: Kind) { self.kind = Self.routes[kind]!; self.log = String(describing: kind) }",
        "init(_ raw: Kind) { self.init(value: raw) }\n"
            + "init(value: Kind) { if let value = Kind(rawValue: value.rawValue) { self.kind = value } else { self.kind = .items } }",
        "init(_ raw: Kind) { self.init(value: raw) }\n"
            + "init(value: Kind) { let value = Kind(rawValue: value.rawValue)!; self.kind = value }",
    ]

    @Test(
        "대상의 본문이 담는 곳을 증명하지 못하면 넘긴 레이블과 제 매개변수 이름을 버리지 않는다",
        arguments: delegationTargets
    )
    func unprovenDelegationTargetKeepsTheCallersNames(members: String) {
        // 경로 값이 host 까지 말한다. 바뀐 요청은 다른 host 로 간다.
        func scan(_ body: String) -> RouteCallScanResult {
            let wrapper = HTTPWrapperDeclaration(
                language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
                pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
            )
            return HTTPWrapperArgumentTests.scan("func load() {\n\(body)\n}", wrappers: [wrapper], types: """
                enum Kind: String {
                    case items = "https://api.example.com/items"
                    case users = "https://accounts.example.org/users"
                }
                struct Endpoint {
                    var kind: Kind
                    var previous = Kind.items
                    var retries = 0
                    var log = ""
                    \(members)
                }

                """)
        }
        let changed = scan("var e = Endpoint(.items)\ne.kind = .users\nprint(e.kind.rawValue)")
        #expect(Self.routes(changed) == ["GET ?"])
        #expect(changed.calls.first?.fact.authority == nil)
        #expect(changed.calls.first?.fact.channelPrefix == nil)
        #expect(Self.mutatedNames(changed) == [["kind"]])

        // 바꾸지 않은 값과, 경로와 무관한 속성만 바꾼 값은 host 와 경로를 그대로 확정한다.
        for body in ["let e = Endpoint(.items)\nprint(e.kind.rawValue)", "var e = Endpoint(.items)\ne.retries = 3"] {
            let kept = scan(body)
            #expect(Self.routes(kept) == ["GET /items"], "\(body)")
            #expect(kept.calls.first?.fact.authority == "api.example.com", "\(body)")
            #expect(Self.mutatedNames(kept).isEmpty, "\(body)")
        }
    }

    @Test("지역 변수는 저장 속성이 아니고, 거기에 옮겨 담은 값은 그 이름으로 따라간다")
    func localVariablesAreNotStoredProperties() {
        let surface = HTTPRouteCallScanner.declarations(source: """
            struct Endpoint {
                var kind: Kind
                var route: Kind
                var backup: Kind
                init(split value: Kind) { let copy: Kind; copy = value; kind = copy; route = .items; backup = .items }
                init(both value: Kind) { let copy = value; backup = value; kind = copy; route = .items }
                init(shadowed value: Kind) {
                    do { let route = value; kind = route }
                    route = .items
                    backup = .items
                }
                init(closure value: Kind) {
                    kind = .items; route = .items; backup = .items
                    run { copy in copy = value }
                }
            }
            """)
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
        let stored = { (label: String) in
            surface.candidates(of: wrapper).viable([label], trailingClosures: 0).map { surface.storedProperties(of: $0, at: 0) }
        }
        #expect(stored("split").map(\.proven) == [["kind"]])
        #expect(stored("both").map(\.proven) == [["backup", "kind"]])
        // 안쪽 블록의 지역 `route` 는 그 블록 안에서만 속성을 가린다. 바깥의 `route = .items` 는 값을 담지 않는다.
        #expect(stored("shadowed").map(\.proven) == [["kind"]])
        #expect(stored("closure").map(\.proven) == [[]])
        // 지역 변수를 거친 값은 끝까지 따라갔다고 말하지 못하므로 매개변수 이름도 남긴다.
        for label in ["split", "both", "shadowed", "closure"] {
            #expect(stored(label).map(\.guessed) == [["value"]], "\(label)")
        }
    }

    @Test("조건·반복·case 가 묶은 이름은 그 본문에서 끝나고 guard 가 묶은 이름만 뒤에 남는다")
    func patternBindingsAreScopedToTheirBodies() {
        let surface = HTTPRouteCallScanner.declarations(source: """
            struct Endpoint {
                var kind: Kind
                var route: Kind
                var backup: Kind
                init(conditional value: Kind) { if let kind = Kind(rawValue: "x") { _ = kind }; kind = value }
                init(otherwise value: Kind) { if let kind = Kind(rawValue: "x") { _ = kind } else { kind = value } }
                init(loop value: Kind) { for kind in [Kind.items] { _ = kind }; kind = value }
                init(repeated value: Kind) { while let kind = Kind(rawValue: "x") { _ = kind }; kind = value }
                init(matched value: Kind) { switch Kind.items { case let kind: _ = kind }; kind = value }
                init(caught value: Kind) { do { try run() } catch let kind { _ = kind }; kind = value }
                init(guarded value: Kind) { guard var kind = Kind(rawValue: "x") else { return }; kind = value }
                init(refused value: Kind) { guard let route = Kind(rawValue: "x") else { kind = value; return }; _ = route }
                init(unwrapped value: Kind?) { if let value { kind = value } }
                init(bound value: Kind?) { guard let copy = value else { return nil }; kind = copy }
                init(cased value: Kind?) { if case let .some(copy) = value { kind = copy } }
                init(switched value: Kind) { switch value { case let copy: kind = copy } }
                init(shadowing value: Kind) { for value in [Kind.items] { backup = value }; kind = value }
            }
            """)
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
        let proven = { (label: String) in
            surface.candidates(of: wrapper).viable([label], trailingClosures: 0)
                .map { surface.storedProperties(of: $0, at: 0).proven }
        }
        // 본문에서 끝난 이름은 뒤의 대입을 가리지 않는다. `else` 본문도 `if let` 의 이름을 보지 못한다.
        for label in ["conditional", "otherwise", "loop", "repeated", "matched", "caught"] {
            #expect(proven(label) == [["kind"]], "\(label)")
        }
        // `guard` 가 묶은 이름은 뒤의 문장에서 지역 변수다. `else` 본문에서는 아직 속성이다.
        #expect(proven("guarded") == [[]])
        #expect(proven("refused") == [["kind"]])
        // 묶은 이름이 매개변수의 값을 받았으면 그 이름으로 따라간다.
        for label in ["unwrapped", "bound", "cased", "switched"] {
            #expect(proven(label) == [["kind"]], "\(label)")
        }
        // 매개변수와 이름이 같은 반복 변수는 본문에서 매개변수를 가린다.
        #expect(proven("shadowing") == [["kind"]])
    }

    @Test("매개변수를 인자로 받은 호출의 결과를 담은 속성은 짐작이고, 무관한 값은 같은 이름으로 묶어도 아니다")
    func callArgumentsCarryTheParameter() {
        let surface = HTTPRouteCallScanner.declarations(source: """
            struct Endpoint {
                var kind: Kind
                var route: Kind
                var backup: Kind
                init(rebound value: Kind) { let value = Kind(rawValue: value.rawValue)!; kind = value; backup = .items }
                init(wrapped value: Kind) { guard let value = Optional(value) else { kind = .items; return }; kind = value }
                init(direct value: Kind) { kind = make(value); backup = make(Kind.items) }
                init(labelled value: Kind) { kind = Kind.make(from: value, fallback: .items) }
                init(constant value: Kind) { let value = Kind.items; backup = value; kind = .users }
                init(remade value: Kind) { let value = make(Kind.items); backup = value; kind = .users }
            }
            """)
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
        let stored = { (label: String) in
            surface.candidates(of: wrapper).viable([label], trailingClosures: 0)
                .map { surface.storedProperties(of: $0, at: 0) }
        }
        // 호출이 무엇을 돌려주는지 모르므로 증명은 아니다. 값이 담겼을 수 있는 `kind` 와 매개변수 이름을 함께 남긴다.
        for label in ["rebound", "wrapped", "direct", "labelled"] {
            #expect(stored(label).map(\.proven) == [[]], "\(label)")
            #expect(stored(label).map(\.guessed) == [["kind", "value"]], "\(label)")
        }
        // 매개변수와 무관한 값을 같은 이름으로 묶으면 그 이름은 매개변수를 가린다. `backup` 은 경로를 담지 않는다.
        for label in ["constant", "remade"] {
            #expect(stored(label).map(\.proven) == [[]], "\(label)")
            #expect(stored(label).map(\.guessed) == [["value"]], "\(label)")
        }
    }

    @Test("호출의 인자로 넘긴 값이 담긴 속성을 찾아도 경로를 담는 속성을 다 찾았다고 보지 않는다")
    func callResultsDoNotProveWhereThePathIsStored() {
        let surface = HTTPRouteCallScanner.declarations(source: """
            struct Endpoint {
                var kind: Kind
                var log = ""
                static let routes: [Kind: Kind] = [.items: .items, .users: .users]
                init(logged kind: Kind) {
                    switch kind {
                    case .items: self.kind = .items
                    case .users: self.kind = .users
                    }
                    self.log = String(describing: kind)
                }
                init(looked kind: Kind) { self.kind = Self.routes[kind]! }
                init(both kind: Kind) { self.kind = kind; self.log = String(describing: kind) }
                init(member kind: Kind) { self.kind = kind; self.log = kind.rawValue.uppercased() }
                init(either kind: Kind) { self.kind = Self.routes[kind] ?? kind }
            }
            """)
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
        let stored = { (label: String) in
            surface.candidates(of: wrapper).viable([label], trailingClosures: 0)
                .map { surface.storedProperties(of: $0, at: 0) }
        }
        // `log` 가 값을 받았을 수 있다는 것만으로 매개변수 이름 `kind` 를 버리지 않는다.
        #expect(stored("logged").map(\.proven) == [[]])
        #expect(stored("logged").map(\.guessed) == [["kind", "log"]])
        // 첨자의 인자도 호출의 인자와 같다.
        #expect(stored("looked").map(\.proven) == [[]])
        #expect(stored("looked").map(\.guessed) == [["kind"]])
        // 직접 대입은 증명이고, 호출의 결과는 그 옆의 짐작이다.
        #expect(stored("both").map(\.proven) == [["kind"]])
        #expect(stored("both").map(\.guessed) == [["kind", "log"]])
        // 가지마다 길이 다르면 둘 다다. 값 그대로인 가지가 호출을 거친 가지를 덮지 않는다.
        #expect(stored("either").map(\.proven) == [["kind"]])
        #expect(stored("either").map(\.guessed) == [["kind"]])
        // 값의 멤버와 메서드는 그 값 그대로다.
        #expect(stored("member").map(\.proven) == [["kind", "log"]])
        #expect(stored("member").map(\.guessed) == [[]])
    }

    @Test("호출이나 첨자를 거쳐 위임한 값을 대상이 담은 속성은 증명이 아니고, 직접 대입이 증명한 속성은 남는다")
    func delegatedCallResultsDoNotProveWhereThePathIsStored() {
        let surface = HTTPRouteCallScanner.declarations(source: """
            struct Endpoint {
                static let labels: [Kind: String] = [.items: "items", .users: "users"]
                var kind: Kind
                let log: String
                init(looked kind: Kind) { self.init(log: Self.labels[kind]!) }
                init(described kind: Kind) { self.init(log: String(describing: kind)) }
                init(copied kind: Kind) { let label = Self.labels[kind]!; self.init(log: label) }
                init(both kind: Kind) { self.init(log: String(describing: kind)); self.kind = kind }
                init(member kind: Kind) { self.init(log: kind.rawValue) }
                init(coalesced kind: Kind) { self.init(log: Self.labels[kind] ?? kind.rawValue) }
                init(chosen kind: Kind) { self.init(log: kind == .items ? String(describing: kind) : kind.rawValue) }
                init(held kind: Kind) { let label = Self.labels[kind] ?? kind.rawValue; self.init(log: label) }
                init(keyed kind: Kind) { self.init(log: kind.labels[kind] ?? kind.rawValue) }
                init(asked kind: Kind) { self.init(log: kind.label(for: kind) ?? kind.rawValue) }
                init(named kind: Kind) { self.init(log: kind.names[kind.rawValue] ?? kind.rawValue) }
                init(own kind: Kind) { self.init(log: kind.labels[kind]!) }
                init(log: String) { self.log = log; self.kind = .items }
            }
            """)
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
        let stored = { (label: String) in
            surface.candidates(of: wrapper).viable([label], trailingClosures: 0)
                .map { surface.storedProperties(of: $0, at: 0) }
        }
        // 대상의 `self.log = log` 는 호출의 결과를 담았다. 넘긴 레이블 `log` 와 제 매개변수 이름 `kind` 를 함께 남긴다.
        for label in ["looked", "described", "copied"] {
            #expect(stored(label).map(\.proven) == [[]], "\(label)")
            #expect(stored(label).map(\.guessed) == [["kind", "log"]], "\(label)")
        }
        // 제 본문의 직접 대입은 그대로 증명이다.
        #expect(stored("both").map(\.proven) == [["kind"]])
        #expect(stored("both").map(\.guessed) == [["kind", "log"]])
        // 값의 멤버를 그대로 넘기면 대상이 담은 곳이 증명이다.
        #expect(stored("member").map(\.proven) == [["log"]])
        #expect(stored("member").map(\.guessed) == [[]])
        // `??` 나 삼항식의 한 가지만 호출을 거쳐도 그 길을 버리지 않는다. 값 그대로인 가지는 그대로 증명이다.
        // 값의 멤버를 부르거나 첨자로 읽으면서 그 값을 인자로도 넘기면 두 길 모두다. 수신자가 인자를 가리지 않는다.
        for label in ["coalesced", "chosen", "held", "keyed", "asked", "named", "own"] {
            #expect(stored(label).map(\.proven) == [["log"]], "\(label)")
            #expect(stored(label).map(\.guessed) == [["kind", "log"]], "\(label)")
        }
    }

    @Test(
        "호출·첨자·지역 상수를 거쳐 self.init 이나 super.init 으로 넘겨도 제 매개변수 이름을 버리지 않는다",
        arguments: [false, true],
        [
            "self.init(log: Self.labels[kind]!)", "self.init(log: String(describing: kind))",
            "let label = Self.labels[kind]!\nself.init(log: label)", "self.init(log: \"constant\")",
            // 가지 하나는 값 그대로고 다른 가지는 호출이나 첨자를 거친다.
            "self.init(log: Self.labels[kind] ?? kind.rawValue)",
            "self.init(log: kind == .items ? String(describing: kind) : kind.rawValue)",
            // 매개변수가 첨자와 메서드의 수신자면서 인자다.
            "self.init(log: kind.labels[kind] ?? kind.rawValue)",
            "self.init(log: kind.label(for: kind) ?? kind.rawValue)",
        ]
    )
    func indirectlyDelegatedPathKeepsTheCallersName(isSuper: Bool, delegation: String) {
        let assignment = "switch kind {\ncase .items: self.kind = .items\ncase .users: self.kind = .users\n}"
        let members = """
            static let labels: [Kind: String] = [.items: "items", .users: "users"]
            var kind: Kind
            var retries = 0
            """
        // 구조체는 위임한 뒤에, 클래스는 상위 이니셜라이저를 부르기 전에 제 속성을 채운다.
        let endpoint = isSuper
            ? """
            class Base {
                let log: String
                init(log: String) { self.log = log }
            }
            final class Endpoint: Base {
                \(members)
                init(_ kind: Kind) {
                    \(assignment)
                    \(delegation.replacingOccurrences(of: "self.init", with: "super.init"))
                }
            }
            """
            : """
            struct Endpoint {
                \(members)
                let log: String
                init(_ kind: Kind) {
                    \(delegation)
                    \(assignment)
                }
                init(log: String) {
                    self.log = log
                    self.kind = .items
                }
            }
            """
        func scan(_ body: String) -> RouteCallScanResult {
            let wrapper = HTTPWrapperDeclaration(
                language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
                pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
            )
            return HTTPWrapperArgumentTests.scan("func load() {\n\(body)\n}", wrappers: [wrapper], types: """
                enum Kind: String {
                    case items = "https://api.example.com/items"
                    case users = "https://accounts.example.org/users"
                    var labels: [Kind: String] { [.items: "items", .users: "users"] }
                    func label(for kind: Kind) -> String? { labels[kind] }
                }
                \(endpoint)

                """)
        }
        // 클래스의 속성은 `let` 으로 묶은 값에서도 바뀐다.
        let binding = isSuper ? "let" : "var"
        let changed = scan("\(binding) e = Endpoint(.items)\ne.kind = .users\nprint(e.kind.rawValue)")
        #expect(Self.routes(changed) == ["GET ?"])
        #expect(changed.calls.first?.fact.authority == nil)
        #expect(changed.calls.first?.fact.channelPrefix == nil)
        #expect(Self.mutatedNames(changed) == [["kind"]])

        // 바꾸지 않은 값과, 경로와 무관한 속성만 바꾼 값은 host 와 경로를 그대로 확정한다.
        for body in ["let e = Endpoint(.items)\nprint(e.kind.rawValue)", "\(binding) e = Endpoint(.items)\ne.retries = 3"] {
            let kept = scan(body)
            #expect(Self.routes(kept) == ["GET /items"], "\(body)")
            #expect(kept.calls.first?.fact.authority == "api.example.com", "\(body)")
            #expect(Self.mutatedNames(kept).isEmpty, "\(body)")
        }
    }

    @Test(
        "상속 절의 경로는 선언한 자리에서 푼다. 끝이 같은 무관한 타입의 이니셜라이저로 좁히지 않는다",
        arguments: ["class Network: Actual {}", "typealias Network = Actual"]
    )
    func inheritancePathIsResolvedFromItsDeclaration(network: String) {
        // `Network.Provider` 는 `Actual.Provider` 다. `Zeta.Network.Provider` 는 이름의 끝만 같다.
        let types = """
            enum Zeta {
                enum Network {
                    class Provider {
                        var backup: String
                        init(_ input: String) { backup = input }
                    }
                }
            }
            class Actual {
                class Provider {
                    var route: String
                    init(_ input: String) { route = input }
                }
            }
            \(network)
            final class Endpoint: Network.Provider {}
            """
        let construction = "let e = Endpoint(\"https://api.example.com/items\")"
        let changed = Self.scan("", construction + "\ne.route = \"https://accounts.example.org/users\"", types: types)
        #expect(Self.routes(changed) == ["GET ?"])
        #expect(changed.calls.first?.fact.authority == nil)
        #expect(Self.mutatedNames(changed) == [["route"]])
        let kept = Self.scan("", construction + "\nprint(e.route)", types: types)
        #expect(Self.routes(kept) == ["GET /items"])
        #expect(kept.calls.first?.fact.authority == "api.example.com")
    }

    /// 여러 파일의 표면을 합친 뒤 파일마다 훑은 결과. `Endpoint` 의 첫 인자가 경로다.
    private static func scan(
        files: [String], pathArg: HTTPWrapperDeclaration.ArgumentBinding = .init(index: 0)
    ) -> [RouteCallScanResult] {
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: pathArg, defaultMethod: "GET", pathAnchor: .root
        )
        let paths = files.indices.map { "/p/File\($0).swift" }
        var surface = HTTPDeclarationSurface()
        for (source, path) in zip(files, paths) { surface.merge(HTTPRouteCallScanner.declarations(source: source, path: path)) }
        let scanner = HTTPRouteCallScanner(wrappers: [wrapper], surface: surface)
        return zip(files, paths).map { scanner.scan(source: $0, path: $1) }
    }

    @Test(
        "상속 절의 경로는 그 절이 있는 파일에서 보이는 타입이다. 다른 파일의 비공개 중첩 타입은 건너뛴다",
        arguments: ["private", "fileprivate", ""]
    )
    func inheritancePathSkipsTypesItsFileCannotSee(access: String) {
        let hidden = """
            struct Outer {
                \(access) enum Network {
                    class Provider {
                        var backup: String
                        init(_ input: String) { backup = input }
                    }
                }
            }

            """
        let visible = """
            enum Network {
                class Provider {
                    var route: String
                    init(_ input: String) { route = input }
                }
            }

            """
        // 비공개 타입을 물려받는 클래스도 비공개여야 Swift 가 받는다. 그래서 `Outer` 안에서 만든다.
        let uses = { (statement: String) in
            """
            extension Outer {
                private final class Endpoint: Network.Provider {}
                static func load() {
                    let e = Endpoint("https://api.example.com/items")
                    \(statement)
                }
            }

            """
        }
        func expectChange(of property: String, in files: (String) -> [String], _ comment: Comment) {
            let changed = Self.scan(files: files(uses("e.\(property) = \"https://accounts.example.org/users\"")))
            #expect(changed.flatMap(Self.routes) == ["GET ?"], comment)
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil, comment)
            #expect(changed.flatMap(Self.mutatedNames) == [[property]], comment)
            let kept = Self.scan(files: files(uses("print(e.\(property))")))
            #expect(kept.flatMap(Self.routes) == ["GET /items"], comment)
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", comment)
        }
        // 다른 파일의 익스텐션은 `private`·`fileprivate` 인 `Outer.Network` 를 보지 못하고 최상위 `Network` 를 본다.
        let seen = access.isEmpty ? "backup" : "route"
        expectChange(of: seen, in: { [hidden, visible + $0] }, "두 파일")
        expectChange(of: seen, in: { [visible + $0, hidden] }, "두 파일, 반대 순서")
        // 같은 파일이면 어느 접근 수준이든 안쪽 `Outer.Network` 가 먼저다.
        expectChange(of: "backup", in: { [hidden + visible + $0] }, "한 파일")
    }

    @Test("상속 절이 있는 파일을 모르면 비공개 타입이 보이는지 정하지 않고 이름이 같은 후보를 모두 남긴다")
    func unknownFileKeepsEveryInheritanceCandidate() {
        let source = """
            struct Outer {
                fileprivate enum Network { class Provider {} }
            }
            enum Network { class Provider {} }
            extension Outer {
                fileprivate final class Endpoint: Network.Provider {}
            }
            """
        let unknown = HTTPRouteCallScanner.declarations(source: source, path: "").supertypes(of: "Outer.Endpoint")
        #expect(unknown.chains.map(\.chain) == ["Network.Provider", "Outer.Network.Provider"])
        #expect(!unknown.isComplete)
        #expect(unknown.hasAmbiguousName)
        let known = HTTPRouteCallScanner.declarations(source: source, path: "/p/App.swift").supertypes(of: "Outer.Endpoint")
        #expect(known.chains.map(\.chain) == ["Outer.Network.Provider"])
        #expect(known.isComplete)
        #expect(!known.hasAmbiguousName)
    }

    @Test(
        "익스텐션에만 적힌 이름은 상속한 주 선언을 가리지 않고, 그 익스텐션의 이니셜라이저는 주 선언의 것이다",
        arguments: [true, false]
    )
    func extensionNameDoesNotHideTheInheritedDeclaration(isSeparateFile: Bool) {
        // `Network.Provider` 는 `Actual.Provider` 다. `extension Network.Provider` 는 그 타입을 확장할 뿐이다.
        let types = """
            class Actual {
                class Provider {
                    var route: String
                    var retries = 0
                    init(_ input: String) { route = input }
                }
            }
            class Network: Actual {}
            final class Endpoint: Network.Provider {}

            """
        let extended = """
            extension Network.Provider {
                convenience init(_ input: String, retries: Int) {
                    self.init(input)
                    self.retries = retries
                }
            }

            """
        func scan(_ body: String) -> [RouteCallScanResult] {
            let use = "func load() {\n\(body)\n}\n"
            return Self.scan(files: isSeparateFile ? [types + use, extended] : [types + extended + use])
        }
        let path = "\"https://api.example.com/items\""
        for construction in ["Endpoint(\(path))", "Endpoint(\(path), retries: 2)"] {
            let changed = scan("let e = \(construction)\ne.route = \"https://accounts.example.org/users\"")
            #expect(changed.flatMap(Self.routes) == ["GET ?"], "\(construction)")
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil, "\(construction)")
            #expect(changed.flatMap(Self.mutatedNames) == [["route"]], "\(construction)")
            for untouched in ["print(e.route)", "e.retries = 3"] {
                let kept = scan("let e = \(construction)\n\(untouched)")
                #expect(kept.flatMap(Self.routes) == ["GET /items"], "\(construction) \(untouched)")
                #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", "\(construction) \(untouched)")
            }
        }
    }

    @Test(
        "익스텐션 안에서 선언한 중첩 타입은 그 타입을 어느 경로로 적어도 찾는다",
        arguments: ["Network.Provider.Env", "Actual.Provider.Env"], [true, false]
    )
    func nestedTypeDeclaredInAnExtensionUnderAnotherPath(supertype: String, isSeparateFile: Bool) {
        // `extension Network.Provider` 는 `Actual.Provider` 를 확장한다. 거기서 선언한 `Env` 의 주 선언은
        // `Network.Provider.Env` 에 기록되고, `extension Actual.Provider.Env {}` 는 그 타입을 확장할 뿐이다.
        let types = """
            class Actual { class Provider {} }
            class Network: Actual {}
            extension Network.Provider {
                class Env {
                    var route: String
                    var retries = 0
                    init(_ value: String) { route = value }
                }
            }

            """
        let extended = "extension Actual.Provider.Env {}\n"
        func scan(_ body: String) -> [RouteCallScanResult] {
            let use = "final class Endpoint: \(supertype) {}\nfunc load() {\n\(body)\n}\n"
            return Self.scan(files: isSeparateFile ? [use, extended, types] : [types + extended + use])
        }
        let construction = "let e = Endpoint(\"https://api.example.com/items\")"
        let changed = scan(construction + "\ne.route = \"https://accounts.example.org/users\"")
        #expect(changed.flatMap(Self.routes) == ["GET ?"])
        #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
        #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
        for untouched in ["print(e.route)", "e.retries = 3"] {
            let kept = scan(construction + "\n" + untouched)
            #expect(kept.flatMap(Self.routes) == ["GET /items"], "\(untouched)")
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", "\(untouched)")
        }
    }

    @Test(
        "익스텐션이 무엇을 확장하는지는 그 익스텐션의 파일이 정한다. 다른 파일에서 볼 수 없는 이름을 거쳐도 같다",
        arguments: ["private", "fileprivate", ""]
    )
    func extensionTargetIsResolvedInItsOwnFile(access: String) {
        // `Network` 는 이 파일에서만 보이지만 `extension Network.Provider` 가 더한 이니셜라이저는
        // `Actual.Provider` 의 것이라 다른 파일의 `Endpoint` 도 물려받는다.
        let declarations = """
            class Actual {
                class Provider {
                    var route: String
                    var retries = 0
                    init(_ input: String) { route = input }
                }
            }
            \(access) class Network: Actual {}
            extension Network.Provider {
                convenience init(_ input: String, retries: Int) {
                    self.init(input)
                    self.retries = retries
                }
            }

            """
        let construction = "let e = Endpoint(\"https://api.example.com/items\", retries: 2)"
        let uses = { (statement: String) in
            "final class Endpoint: Actual.Provider {}\nfunc load() {\n\(construction)\n\(statement)\n}\n"
        }
        for files in [{ [declarations, $0] }, { [$0, declarations] }, { [declarations + $0] }] as [(String) -> [String]] {
            let changed = Self.scan(files: files(uses("e.route = \"https://accounts.example.org/users\"")))
            #expect(changed.flatMap(Self.routes) == ["GET ?"])
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
            #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
            let kept = Self.scan(files: files(uses("print(e.route)")))
            #expect(kept.flatMap(Self.routes) == ["GET /items"])
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
        }
    }

    @Test(
        "비공개 중첩 타입은 같은 파일에서 같은 타입을 다른 경로로 확장한 익스텐션에서도 보인다",
        arguments: ["private", "fileprivate", ""]
    )
    func privateNestedTypeIsSeenThroughAnotherPathOfItsOwner(access: String) {
        // `extension Network.Provider` 와 `extension Actual.Provider` 는 같은 타입이다. 안쪽 `Env` 가 보이면 그것이
        // 바깥 `Env` 를 가린다.
        let types = """
            class Actual { class Provider {} }
            class Network: Actual {}
            enum Env {
                class Base {
                    var backup: String
                    init(_ input: String) { backup = input }
                }
            }
            extension Network.Provider {
                \(access) enum Env {
                    class Base {
                        var route: String
                        init(_ input: String) { route = input }
                    }
                }
            }

            """
        let uses = { (property: String) in
            """
            extension Actual.Provider {
                private final class Endpoint: Env.Base {}
                static func request() {
                    let e = Endpoint("https://api.example.com/items")
                    e.\(property) = "https://accounts.example.org/users"
                }
            }

            """
        }
        let same = Self.scan(files: [types + uses("route")])
        #expect(same.flatMap(Self.routes) == ["GET ?"])
        #expect(same.flatMap(\.calls).first?.fact.authority == nil)
        #expect(same.flatMap(Self.mutatedNames) == [["route"]])
        // 다른 파일에서는 파일에 한정된 안쪽 `Env` 가 보이지 않아 바깥 `Env.Base` 를 물려받는다.
        let seen = access.isEmpty ? "route" : "backup"
        for files in [[types, uses(seen)], [uses(seen), types]] {
            let other = Self.scan(files: files)
            #expect(other.flatMap(Self.routes) == ["GET ?"])
            #expect(other.flatMap(\.calls).first?.fact.authority == nil)
            #expect(other.flatMap(Self.mutatedNames) == [[seen]])
        }
    }

    @Test("다른 파일이 같은 이름의 비공개 타입을 따로 선언해도 익스텐션은 제 파일의 선언으로 잇는다", arguments: ["private", "fileprivate"])
    func extensionTargetIgnoresAnotherFilesPrivateTypeOfTheSameName(access: String) {
        let declarations = """
            class Actual {
                class Provider {
                    var route: String
                    var retries = 0
                    init(_ input: String) { route = input }
                }
            }
            \(access) class Network: Actual {}
            extension Network.Provider {
                convenience init(_ input: String, retries: Int) {
                    self.init(input)
                    self.retries = retries
                }
            }

            """
        let uses = { (statement: String) in
            """
            class Other { class Provider {} }
            \(access) class Network: Other {}
            final class Endpoint: Actual.Provider {}
            func load() {
                let e = Endpoint("https://api.example.com/items", retries: 2)
                \(statement)
            }

            """
        }
        for files in [{ [declarations, $0] }, { [$0, declarations] }] as [(String) -> [String]] {
            let changed = Self.scan(files: files(uses("e.route = \"https://accounts.example.org/users\"")))
            #expect(changed.flatMap(Self.routes) == ["GET ?"])
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
            #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
            let kept = Self.scan(files: files(uses("print(e.route)")))
            #expect(kept.flatMap(Self.routes) == ["GET /items"])
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
        }
    }

    @Test(
        "위임하는 이니셜라이저는 제 파일에서 확장한 타입의 이니셜라이저만 부른다",
        arguments: ["private", "fileprivate"], [
            // 같은 표기로 다른 타입을 확장한 익스텐션.
            "class Other { class Provider {} }\nACCESS class Network: Other {}\nextension Network.Provider {}\n",
            "class Other { class Provider {} }\nACCESS class Network: Other {}\n"
                + "extension Network.Provider {\n    convenience init(_ input: String) { self.init() }\n}\n",
            // 같은 표기의 주 선언을 중첩한 비공개 타입.
            "ACCESS class Network { class Provider {} }\n",
            "ACCESS class Network { fileprivate class Provider {} }\n",
        ]
    )
    func delegationFollowsTheTypeItsFileExtends(access: String, other: String) {
        // `extension Network.Provider` 의 `self.init(input)` 은 `Actual.Provider.init(_:)` 을 부른다. 다른 파일의
        // `Network.Provider` 가 무엇이든 경로는 `route` 에 담긴다.
        let declarations = """
            class Actual {
                class Provider {
                    var route: String
                    var retries = 0
                    init(_ input: String) { route = input }
                }
            }
            \(access) class Network: Actual {}
            extension Network.Provider {
                convenience init(_ input: String, retries: Int) {
                    self.init(input)
                    self.retries = retries
                }
            }

            """
        let uses = { (statement: String) in
            """
            \(other.replacingOccurrences(of: "ACCESS", with: access))
            final class Endpoint: Actual.Provider {}
            func load() {
                let e = Endpoint("https://api.example.com/items", retries: 2)
                \(statement)
            }

            """
        }
        for files in [{ [declarations, $0] }, { [$0, declarations] }] as [(String) -> [String]] {
            let changed = Self.scan(files: files(uses("e.route = \"https://accounts.example.org/users\"")))
            #expect(changed.flatMap(Self.routes) == ["GET ?"])
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
            #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
            for statement in ["print(e.route)", "e.retries = 3"] {
                let kept = Self.scan(files: files(uses(statement)))
                #expect(kept.flatMap(Self.routes) == ["GET /items"], "\(statement)")
                #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", "\(statement)")
            }
        }
    }

    @Test(
        "익스텐션에 중첩한 상위 클래스의 이니셜라이저는 다른 파일이 바깥 이름을 따로 선언해도 그 클래스의 것이다",
        arguments: ["private", "fileprivate"], [
            // 바깥 이름만 따로 선언했다.
            "ACCESS class Network {}\n",
            // 같은 표기로 다른 타입에 중첩한 클래스. 그 이니셜라이저는 경로를 `backup` 에 담는다.
            "class Other { class Provider {} }\nACCESS class Network: Other {}\nextension Network.Provider {\n"
                + "    class Env {\n        var route = \"\"\n        var backup: String\n"
                + "        init(_ input: String) { backup = input }\n    }\n}\n",
        ]
    )
    func initializerOfASuperclassNestedInAnExtensionComesFromItsFile(access: String, other: String) {
        // `Endpoint` 의 상위 클래스 `Actual.Provider.Env` 는 앞 파일의 익스텐션이 선언했다. 상속 절이 있는 파일의
        // `Network` 로 다시 풀면 그 이니셜라이저를 놓치거나 다른 타입의 것을 읽는다.
        let initializers = [
            "init(_ input: String) { route = input }",
            "init(text: String) { route = text }\n        convenience init(_ input: String) { self.init(text: input) }",
        ]
        for initializer in initializers {
            let declarations = """
                class Actual { class Provider {} }
                \(access) class Network: Actual {}
                extension Network.Provider {
                    class Env {
                        var route: String
                        var backup = ""
                        var retries = 0
                        \(initializer)
                    }
                }

                """
            let uses = { (statement: String) in
                """
                \(other.replacingOccurrences(of: "ACCESS", with: access))
                final class Endpoint: Actual.Provider.Env {}
                func load() {
                    let e = Endpoint("https://api.example.com/items")
                    \(statement)
                }

                """
            }
            for files in [{ [declarations, $0] }, { [$0, declarations] }] as [(String) -> [String]] {
                let changed = Self.scan(files: files(uses("e.route = \"https://accounts.example.org/users\"")))
                #expect(changed.flatMap(Self.routes) == ["GET ?"], "\(initializer)")
                #expect(changed.flatMap(\.calls).first?.fact.authority == nil, "\(initializer)")
                #expect(changed.flatMap(Self.mutatedNames) == [["route"]], "\(initializer)")
                for statement in ["print(e.route)", "e.retries = 3", "e.backup = \"https://accounts.example.org\""] {
                    let kept = Self.scan(files: files(uses(statement)))
                    #expect(kept.flatMap(Self.routes) == ["GET /items"], "\(initializer) \(statement)")
                    #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", "\(statement)")
                }
            }
        }
    }

    @Test(
        "같은 타입을 확장한 다른 파일의 익스텐션이 적은 이니셜라이저와 위임 대상도 그 타입의 것이다",
        arguments: ["private", "fileprivate"], ["Network.Provider.Env", "Actual.Provider.Env"]
    )
    func initializerInAnotherFilesExtensionOfTheSameType(access: String, extended: String) {
        // 두 파일의 `Network` 는 다른 타입이지만 둘 다 `Actual.Provider` 를 물려받는다. 뒤 파일의 익스텐션은 앞 파일이
        // 선언한 `Env` 를 확장한다. 그 이니셜라이저를 빼면 경로를 담은 `route` 를 바꿔도 이전 URL 을 확정한다.
        let variants = [
            // 호출이 부르는 이니셜라이저가 다른 파일의 익스텐션에 있다.
            (own: "", added: "convenience init(_ input: String) {\n        self.init()\n        route = input\n    }"),
            // 주 선언의 이니셜라이저가 다른 파일의 익스텐션에 있는 것에 위임한다.
            (
                own: "convenience init(_ input: String) { self.init(label: input) }",
                added: "convenience init(label: String) {\n        self.init()\n        route = label\n    }"
            ),
        ]
        for variant in variants {
            let declarations = """
                class Actual { class Provider {} }
                \(access) class Network: Actual {}
                extension Network.Provider {
                    class Env {
                        var route = ""
                        var retries = 0
                        \(variant.own)
                    }
                }

                """
            let uses = { (statement: String) in
                """
                \(access) class Network: Actual {}
                extension \(extended) {
                    \(variant.added)
                }
                final class Endpoint: Actual.Provider.Env {}
                func load() {
                    let e = Endpoint("https://api.example.com/items")
                    \(statement)
                }

                """
            }
            for files in [{ [declarations, $0] }, { [$0, declarations] }] as [(String) -> [String]] {
                let changed = Self.scan(files: files(uses("e.route = \"https://accounts.example.org/users\"")))
                #expect(changed.flatMap(Self.routes) == ["GET ?"], "\(variant.own)")
                #expect(changed.flatMap(\.calls).first?.fact.authority == nil, "\(variant.own)")
                #expect(changed.flatMap(Self.mutatedNames) == [["route"]], "\(variant.own)")
                for statement in ["print(e.route)", "e.retries = 3"] {
                    let kept = Self.scan(files: files(uses(statement)))
                    #expect(kept.flatMap(Self.routes) == ["GET /items"], "\(variant.own) \(statement)")
                    #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", "\(statement)")
                }
            }
        }
    }

    @Test(
        "상위 클래스를 다른 경로로 확장한 익스텐션의 이니셜라이저도 열거형 인자의 타입을 다투는 후보다",
        arguments: ["Network.Base", "Actual.Base"], [false, true]
    )
    func initializerInAnExtensionOfTheSuperclassUnderAnotherPath(extended: String, hasMiddleClass: Bool) {
        // Swift 는 `Endpoint(.users)` 로 물려받은 `init(_: Live)` 를 부른다. `Endpoint` 가 적은 오버로드는 기본값을 써야
        // 해서 밀린다. `extension Network.Base` 가 적은 이니셜라이저는 `Actual.Base` 사슬에 없어, 그 사슬만 보면
        // `Old.users` 의 URL 을 확정한다.
        let types = { (label: String) in
            """
            enum Live: String { case users = "https://accounts.example.org/users" }
            enum Old: String { case users = "https://api.example.com/items" }
            class Actual { class Base { var route = "" } }
            class Network: Actual {}
            extension \(extended) {
                convenience init(\(label) value: Live) {
                    self.init()
                    route = value.rawValue
                }
            }
            \(hasMiddleClass ? "class Middle: Network.Base {}" : "")
            final class Endpoint: \(hasMiddleClass ? "Middle" : "Network.Base") {
                convenience init(_ value: Old, retries: Int = 0) {
                    self.init()
                    route = value.rawValue
                }
            }

            """
        }
        let uses = "func load() {\n    let e = Endpoint(.users)\n    print(e.route)\n}\n"
        for files in [[types("_") + uses], [types("_"), uses], [uses, types("_")]] {
            let calls = Self.scan(files: files).flatMap(\.calls)
            #expect(calls.map(\.fact.isDynamic) == [true])
            #expect(calls.first?.fact.authority == nil)
        }
        // 이 호출의 레이블로 부를 수 없는 이니셜라이저는 후보가 아니다.
        let kept = Self.scan(files: [types("live") + uses])
        #expect(kept.flatMap(Self.routes) == ["GET /items"])
        #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
    }

    private static let liveAndOld = """
        enum Live: String { case users = "https://accounts.example.org/users" }
        enum Old: String { case users = "https://api.example.com/items" }

        """

    @Test(
        "별칭으로 적은 익스텐션의 이니셜라이저도 상위 클래스의 것이라 열거형 인자의 타입을 다툰다",
        arguments: ["private struct Base {}\n", ""]
    )
    func initializerInAnAliasedExtensionOfTheSuperclass(unrelated: String) {
        // Swift 는 `Endpoint(.users)` 로 `extension Backend` 가 적은 `init(_: Live)` 를 부른다. 그 사슬의 끝은
        // `Base` 가 아니라 이름만으로는 `Base` 의 익스텐션으로 모이지 않는다. 다른 파일의 `Base` 는 다른 타입이다.
        let types = { (alias: String, extended: String, label: String) in
            Self.liveAndOld + """
                private class Base { var route = "" }
                private class Unrelated { var route = "" }
                \(alias)
                extension \(extended) {
                    convenience init(\(label) value: Live) {
                        self.init()
                        route = value.rawValue
                    }
                }
                private final class Endpoint: Base {
                    convenience init(_ value: Old, retries: Int = 0) {
                        self.init()
                        route = value.rawValue
                    }
                }
                func load() {
                    let e = Endpoint(.users)
                    print(e.route)
                }

                """
        }
        let alias = "private typealias Backend = Base"
        // `#if` 안의 별칭은 하나로 정해지지 않고, 별칭의 별칭은 따라가지 않는다. 그래도 `Base` 의 것일 수 있다.
        let conditional = "#if DEBUG\n\(alias)\n#else\n\(alias)\n#endif"
        let chained = "\(alias)\nprivate typealias Deep = Backend"
        let supplied = [(alias, "Backend"), (alias, "Base"), (conditional, "Backend"), (chained, "Deep")]
        for (alias, extended) in supplied {
            for files in [[unrelated, types(alias, extended, "_")], [types(alias, extended, "_"), unrelated]] {
                let calls = Self.scan(files: files).flatMap(\.calls)
                #expect(calls.map(\.fact.isDynamic) == [true], "\(alias) \(extended)")
                #expect(calls.first?.fact.authority == nil, "\(alias) \(extended)")
            }
        }
        // 이 호출의 레이블로 부를 수 없는 이니셜라이저와 무관한 타입을 가리키는 별칭의 것은 후보가 아니다.
        let unrelatedAlias = "private typealias Backend = Unrelated"
        for (alias, extended, label) in [(alias, "Backend", "live"), (unrelatedAlias, "Backend", "_")] {
            let kept = Self.scan(files: [unrelated, types(alias, extended, label)])
            #expect(kept.flatMap(Self.routes) == ["GET /items"], "\(alias) \(label)")
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", "\(alias) \(label)")
        }
    }

    @Test(
        "별칭으로 적은 익스텐션의 이니셜라이저가 담은 속성을 바꾸면 이전 URL 을 확정하지 않는다",
        arguments: ["Backend", "Base"]
    )
    func storedPropertyOfAnInitializerInAnAliasedExtension(extended: String) {
        let types = { (alias: String, statement: String) in
            """
            class Base {
                var route = ""
                var retries = 0
            }
            \(alias)
            extension \(extended) {
                convenience init(_ input: String) {
                    self.init()
                    self.route = input
                }
            }
            final class Endpoint: Base {}
            func load() {
                let e = Endpoint("https://api.example.com/items")
                \(statement)
            }

            """
        }
        let alias = "typealias Backend = Base"
        let conditional = "#if DEBUG\n\(alias)\n#else\n\(alias)\n#endif"
        for alias in [alias, conditional] {
            let changed = Self.scan(files: [types(alias, "e.route = \"https://accounts.example.org/users\"")])
            #expect(changed.flatMap(Self.routes) == ["GET ?"], "\(alias)")
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil, "\(alias)")
            #expect(changed.flatMap(Self.mutatedNames) == [["route"]], "\(alias)")
        }
        for statement in ["print(e.route)", "e.retries = 3"] {
            let kept = Self.scan(files: [types(alias, statement)])
            #expect(kept.flatMap(Self.routes) == ["GET /items"], "\(statement)")
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", "\(statement)")
        }
    }

    @Test(
        "호출하는 자리에서 부를 수 없는 이니셜라이저는 열거형 인자의 타입을 정하지 않는다",
        arguments: ["private ", "fileprivate ", ""], [true, false]
    )
    func initializerTheCallCannotReach(access: String, isClass: Bool) {
        // 바깥에서 부른 `Endpoint(.users)` 는 `private init(_: Old)` 를 부를 수 없어 프로토콜 익스텐션의
        // `init(_: Live)` 를 부른다. 부를 수 있으면 타입이 직접 적은 쪽이 프로토콜 익스텐션보다 먼저다.
        let service = Self.liveAndOld + """
            protocol Service\(isClass ? ": AnyObject" : "") {
                init()
                var route: String { get set }
            }
            extension Service {
                init(_ value: Live) {
                    self.init()
                    route = value.rawValue
                }
            }

            """
        let endpoint = isClass ? """
            private class Base: Service {
                required init() {}
                var route = ""
            }
            private final class Endpoint: Base {
                \(access)convenience init(_ value: Old) {
                    self.init()
                    route = value.rawValue
                }
            }

            """ : """
            private struct Endpoint: Service {
                init() {}
                var route = ""
                \(access)init(_ value: Old) {
                    self.init()
                    route = value.rawValue
                }
            }

            """
        let outside = "func load() {\n    let e = Endpoint(.users)\n    print(e.route)\n}\n"
        let inside = "extension Endpoint {\n    static func make() -> Endpoint { Endpoint(.users) }\n}\n"
        let unrelated = "private struct Base {}\n"
        for files in [[unrelated, service + endpoint + outside], [service + endpoint + outside, unrelated]] {
            let calls = Self.scan(files: files).flatMap(\.calls)
            if access == "private " {
                #expect(calls.map(\.fact.isDynamic) == [true])
                #expect(calls.first?.fact.authority == nil)
            } else {
                #expect(calls.map(\.fact.channel) == ["/items"])
                #expect(calls.first?.fact.authority == "api.example.com")
            }
        }
        // 타입의 익스텐션 안에서는 `private` 도 부를 수 있다.
        let calls = Self.scan(files: [unrelated, service + endpoint + inside]).flatMap(\.calls)
        #expect(calls.map(\.fact.channel) == ["/items"])
        #expect(calls.first?.fact.authority == "api.example.com")
    }

    @Test(
        "다른 파일이 같은 표기로 선언한 다른 타입이 있어도 Swift 가 고르지 않는 오버로드의 본문은 따르지 않는다",
        arguments: [true, false]
    )
    func beatenOverloadOfATypeAnotherFileDeclaresUnderTheSameSpelling(hasNamesake: Bool) {
        // `Endpoint(_:)` 는 `A` 의 `init(_:)` 를 부른다. `B` 의 `init(_:retries:)` 는 기본값을 써야 해서 밀린다.
        // 세 번째 파일의 `Network.Provider.Env` 는 `Other.Provider` 에 중첩한 다른 타입이다. 사슬만으로 세어 `Env` 를
        // 여러 번 선언했다고 보면 밀린 오버로드가 담은 `backup` 까지 경로를 담은 속성이 된다.
        let declarations = """
            class Actual { class Provider {} }
            private class Network: Actual {}
            extension Network.Provider {
                class Env {
                    var route = ""
                    convenience init(_ input: String) {
                        self.init()
                        route = input
                    }
                    var backup = ""
                }
            }

            """
        let overload = """
            private class Network: Actual {}
            extension Network.Provider.Env {
                convenience init(_ input: String, retries: Int = 0) {
                    self.init()
                    backup = input
                }
            }

            """
        let namesake = """
            class Other { class Provider {} }
            private class Network: Other {}
            extension Network.Provider { struct Env {} }

            """
        let uses = { (statement: String) in
            (hasNamesake ? namesake : "") + """
                final class Endpoint: Actual.Provider.Env {}
                func load() {
                    let e = Endpoint("https://api.example.com/items")
                    \(statement)
                    print(e.route)
                }

                """
        }
        for files in [{ [declarations, overload, $0] }, { [$0, overload, declarations] }] as [(String) -> [String]] {
            let kept = Self.scan(files: files(uses("e.backup = \"https://accounts.example.org/users\"")))
            #expect(kept.flatMap(Self.routes) == ["GET /items"])
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
            #expect(kept.flatMap(Self.mutatedNames).isEmpty)
            let changed = Self.scan(files: files(uses("e.route = \"https://accounts.example.org/users\"")))
            #expect(changed.flatMap(Self.routes) == ["GET ?"])
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
            #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
        }
    }

    @Test(
        "이름 하나로 적은 상위 클래스도 그 타입을 확장한 다른 파일의 익스텐션이 적은 이니셜라이저를 물려받는다",
        arguments: ["private", "fileprivate"], ["Env", "Actual.Provider.Env"]
    )
    func initializerInAnotherFilesExtensionOfASuperclassWrittenByOneName(access: String, superclass: String) {
        // `extension Actual.Provider` 안에서 적은 `Env` 는 앞 파일의 `extension Network.Provider` 가 선언한 타입이다.
        // 이름으로만 모으면 뒤 파일의 `extension Network.Provider.Env` 가 같은 타입을 확장한다는 것을 놓친다.
        let variants = [
            (own: "", added: "convenience init(_ input: String) {\n        self.init()\n        route = input\n    }"),
            (
                own: "convenience init(_ input: String) { self.init(label: input) }",
                added: "convenience init(label: String) {\n        self.init()\n        route = label\n    }"
            ),
        ]
        let endpoint = "extension Actual.Provider { final class Endpoint: \(superclass) {} }\n"
        for variant in variants {
            let declarations = """
                class Actual { class Provider {} }
                \(access) class Network: Actual {}
                extension Network.Provider {
                    class Env {
                        var route = ""
                        var retries = 0
                        \(variant.own)
                    }
                }

                """
            let uses = { (statement: String) in
                """
                \(access) class Network: Actual {}
                extension Network.Provider.Env {
                    \(variant.added)
                }
                func load() {
                    let e = Actual.Provider.Endpoint("https://api.example.com/items")
                    \(statement)
                }

                """
            }
            // `Endpoint` 는 주 선언의 파일에도, 익스텐션의 파일에도 둘 수 있다.
            let layouts: [(String) -> [String]] = [
                { [declarations + endpoint, $0] }, { [$0, declarations + endpoint] }, { [declarations, $0 + endpoint] },
            ]
            for files in layouts {
                let changed = Self.scan(files: files(uses("e.route = \"https://accounts.example.org/users\"")))
                #expect(changed.flatMap(Self.routes) == ["GET ?"], "\(variant.own)")
                #expect(changed.flatMap(\.calls).first?.fact.authority == nil, "\(variant.own)")
                #expect(changed.flatMap(Self.mutatedNames) == [["route"]], "\(variant.own)")
                for statement in ["print(e.route)", "e.retries = 3"] {
                    let kept = Self.scan(files: files(uses(statement)))
                    #expect(kept.flatMap(Self.routes) == ["GET /items"], "\(variant.own) \(statement)")
                    #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com", "\(statement)")
                }
            }
        }
    }

    @Test(
        "위임하는 이니셜라이저가 어느 타입의 것인지 풀지 못하면 경로를 담은 속성을 정하지 않는다",
        arguments: [("typealias Alias = Outer", true), ("typealias Link = Outer\ntypealias Alias = Link", false)]
    )
    func delegationFromAnUnresolvedOwnerIsIncomplete(alias: String, isResolved: Bool) {
        // 별칭 하나는 따라가 `Alias.Endpoint` 를 `Outer.Endpoint` 로 읽는다. 별칭의 별칭은 따라가지 않는다. 어느
        // 타입인지 모르면 `self.init(input)` 이 어디로 가는지도 모른다. 매개변수의 이름만 보고 `route` 를 빼면 바꾼
        // 뒤에도 이전 URL 을 확정한다.
        let types = """
            struct Outer {
                struct Endpoint {
                    var route: String
                    var retries = 0
                    init(_ input: String) { route = input }
                }
            }
            \(alias)
            extension Alias.Endpoint {
                init(_ input: String, retries: Int) {
                    self.init(input)
                    self.retries = retries
                }
            }

            """
        let uses = { (binding: String, statement: String) in
            "func load() {\n\(binding) e = Outer.Endpoint(\"https://api.example.com/items\", retries: 2)\n\(statement)\n}\n"
        }
        let changed = Self.scan(files: [types + uses("var", "e.route = \"https://accounts.example.org/users\"")])
        #expect(changed.flatMap(Self.routes) == ["GET ?"])
        #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
        #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
        let kept = Self.scan(files: [types + uses("let", "print(e.route)")])
        #expect(kept.flatMap(Self.routes) == ["GET /items"])
        #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
        // 어디로 위임하는지 알면 `retries` 는 경로를 담은 속성이 아니다. 모르면 어느 속성이든 그럴 수 있다.
        let other = Self.scan(files: [types + uses("var", "e.retries = 3")])
        #expect(other.flatMap(Self.routes) == [isResolved ? "GET /items" : "GET ?"])
    }

    @Test(
        "제네릭 인자를 적은 별칭의 익스텐션이 적은 오버로드는 그 인자일 때만 있어 원래 이니셜라이저를 밀어내지 않는다",
        arguments: ["Endpoint<String>", "Endpoint<Int>"], ["Endpoint<Int>", "Endpoint"]
    )
    func overloadInAnExtensionOfASpecializingAlias(call: String, target: String) {
        // `extension Backend` 의 `init(_:)` 는 `T == Int` 일 때만 있다. `Endpoint<String>(_:)` 는 `init(_:retries:)` 를
        // 불러 `route` 에 담는다. 별칭이 적은 인자를 버리고 `init(_:)` 가 먼저라고 하면 `route` 를 바꾼 뒤에도 이전
        // URL 을 확정한다. 호출이 적은 인자와는 견주지 않으므로 두 본문을 모두 따른다.
        let types = """
            class Endpoint<T> {
                var route = ""
                var backup = ""
                convenience init(_ input: String, retries: Int = 0) {
                    self.init()
                    route = input
                }
            }
            typealias Backend = \(target)
            extension Backend {
                convenience init(_ input: String) {
                    self.init()
                    backup = input
                }
            }

            """
        let uses = { (statement: String) in
            "func load() {\n    let e = \(call)(\"https://api.example.com/items\")\n    \(statement)\n"
                + "    print(e.route)\n}\n"
        }
        for property in ["route", "backup"] {
            let changed = Self.scan(files: [types + uses("e.\(property) = \"https://accounts.example.org/users\"")])
            // 인자를 적지 않은 별칭이면 `init(_:)` 가 언제나 먼저고, 그것은 `backup` 에만 담는다.
            let isKept = target == "Endpoint" && property == "route"
            #expect(changed.flatMap(Self.routes) == [isKept ? "GET /items" : "GET ?"], "\(property)")
            #expect(changed.flatMap(\.calls).first?.fact.authority == (isKept ? "api.example.com" : nil), "\(property)")
            #expect(changed.flatMap(Self.mutatedNames) == (isKept ? [] : [[property]]), "\(property)")
        }
        let kept = Self.scan(files: [types + uses("")])
        #expect(kept.flatMap(Self.routes) == ["GET /items"])
        #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
    }

    @Test(
        "위임한 호출을 받을 수 있는 익스텐션이 무엇을 확장하는지 풀지 못하면 경로를 담은 속성을 정하지 않는다",
        arguments: [
            ("typealias Backend = Outer.Endpoint", true),
            ("typealias Link = Outer.Endpoint\ntypealias Backend = Link", false),
            ("#if DEBUG\ntypealias Backend = Outer.Endpoint\n#else\ntypealias Backend = Outer.Endpoint\n#endif", false),
        ]
    )
    func delegationAnUnresolvedExtensionMayReceive(alias: String, isResolved: Bool) {
        // `Outer.Endpoint(_:)` 는 `self.init(label:)` 로 위임하고, 그것은 `extension Backend` 가 적었다. 별칭의 별칭과
        // `#if` 안의 별칭은 따라가지 않는다. 처음 호출의 레이블(`_`)만 풀지 못한 익스텐션과 견주면 위임이 닿는
        // `init(label:)` 을 놓쳐 `route` 를 바꾼 뒤에도 이전 URL 을 확정한다.
        let types = """
            struct Outer {
                class Endpoint {
                    var route = ""
                    var retries = 0
                }
            }
            typealias Alias = Outer
            extension Alias.Endpoint {
                convenience init(_ input: String) { self.init(label: input) }
            }
            \(alias)
            extension Backend {
                convenience init(label: String) {
                    self.init()
                    route = label
                }
            }

            """
        let uses = { (statement: String) in
            "func load() {\n    let e = Outer.Endpoint(\"https://api.example.com/items\")\n    \(statement)\n}\n"
        }
        let changed = Self.scan(files: [types + uses("e.route = \"https://accounts.example.org/users\"")])
        #expect(changed.flatMap(Self.routes) == ["GET ?"])
        #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
        #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
        let kept = Self.scan(files: [types + uses("print(e.route)")])
        #expect(kept.flatMap(Self.routes) == ["GET /items"])
        #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
        // 위임이 닿는 곳을 알면 `retries` 는 경로를 담은 속성이 아니다. 모르면 어느 속성이든 그럴 수 있다.
        let other = Self.scan(files: [types + uses("e.retries = 3")])
        #expect(other.flatMap(Self.routes) == [isResolved ? "GET /items" : "GET ?"])
    }

    @Test(
        "상위 클래스를 별칭으로 적어 물려받은 이니셜라이저를 찾지 못하면 경로를 담은 속성을 정하지 않는다",
        arguments: [("Backend", "Base"), ("Base", "Base"), ("Backend", "Backend")]
    )
    func initializerInheritedThroughAnAliasedSuperclass(superclass: String, extended: String) {
        // 상속 절의 별칭은 따라가지 않는다. `Endpoint: Backend` 가 `extension Base` 의 `init(_:)` 를 물려받는다는 것을
        // 모르면 호출과 맞는 시그니처가 없다. 그때 레이블만 견줘 `route` 를 경로와 무관하다고 하면 바꾼 뒤에도 이전
        // URL 을 확정한다.
        let types = """
            class Base {
                var route = ""
                var retries = 0
            }
            typealias Backend = Base
            extension \(extended) {
                convenience init(_ input: String) {
                    self.init()
                    route = input
                }
            }
            final class Endpoint: \(superclass) {}

            """
        let uses = { (statement: String) in
            "func load() {\n    let e = Endpoint(\"https://api.example.com/items\")\n    \(statement)\n}\n"
        }
        let changed = Self.scan(files: [types + uses("e.route = \"https://accounts.example.org/users\"")])
        #expect(changed.flatMap(Self.routes) == ["GET ?"])
        #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
        #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
        let kept = Self.scan(files: [types + uses("print(e.route)")])
        #expect(kept.flatMap(Self.routes) == ["GET /items"])
        #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
        // 이니셜라이저를 찾았으면 `retries` 는 경로를 담은 속성이 아니다. 못 찾았으면 어느 속성이든 그럴 수 있다.
        let isFound = superclass == extended
        let other = Self.scan(files: [types + uses("e.retries = 3")])
        #expect(other.flatMap(Self.routes) == [isFound ? "GET /items" : "GET ?"])
    }

    /// `Endpoint` 가 준수하는 프로토콜과, 그 익스텐션이 주는 `init(_: Live)`.
    private static func service(extending extended: String = "Service") -> String {
        liveAndOld + """
            protocol Service {
                init()
                var route: String { get set }
            }
            typealias Serving = Service
            extension \(extended) {
                init(_ value: Live) {
                    self.init()
                    route = value.rawValue
                }
            }

            """
    }

    private static let implicitUse = "func load() {\n    let e = Endpoint(.users)\n    print(e.route)\n}\n"

    @Test(
        "다른 파일의 비공개 타입이 적은 이니셜라이저는 이 파일의 호출이 부르는 것이 아니다",
        arguments: ["private", "fileprivate"], ["private ", ""]
    )
    func initializerOfAnotherFilesPrivateNamesake(access: String, own: String) {
        // 다른 파일의 `Endpoint` 는 이 파일에서 보이지 않는다. 그 `init(_: Extra)` 는 접근 수준을 적지 않았어도
        // `Endpoint(.users)` 가 부르는 것이 아니다. 이니셜라이저의 접근 수준만 보면 엉뚱한 URL 을 확정한다.
        let other = """
            enum Extra: String { case users = "https://other.example.net/test" }
            \(access) struct Endpoint { init(_ value: Extra) {} }

            """
        let calls = Self.service() + """
            private struct Endpoint: Service {
                var route = ""
                init() {}
                \(own)init(_ value: Old) { route = value.rawValue }
            }

            """ + Self.implicitUse
        for files in [[other, calls], [calls, other]] {
            let facts = Self.scan(files: files).flatMap(\.calls).map(\.fact)
            if own.isEmpty {
                #expect(facts.map(\.channel) == ["/items"])
                #expect(facts.first?.authority == "api.example.com")
            } else {
                // 이 파일의 `private init` 도 바깥에서 부르지 못한다. 남는 것은 프로토콜 익스텐션의 것이다.
                #expect(facts.map(\.isDynamic) == [true])
                #expect(facts.first?.authority == nil)
            }
        }
    }

    @Test(
        "이 호출이 쓰지 못할 수 있는 이니셜라이저만 직접 적었으면 프로토콜 익스텐션의 것보다 먼저라고 하지 않는다",
        arguments: [
            ("#if DEBUG\n    init(_ value: Old) { route = value.rawValue }\n    #endif", false),
            ("@available(*, unavailable) init(_ value: Old) { route = value.rawValue }", false),
            ("init(_ value: Old) async { route = value.rawValue }", false),
            ("init(_ value: Old) { route = value.rawValue }", true),
        ]
    )
    func restrictedInitializerBesideAProtocolExtension(own: String, isUsable: Bool) {
        // `#if` 가 빼거나 쓸 수 없다고 표시했거나 `async` 인 `init(_: Old)` 는 동기 호출 `Endpoint(.users)` 가 부르지
        // 않는다. Swift 는 프로토콜 익스텐션의 `init(_: Live)` 를 부른다. 직접 적었다는 것만으로 먼저라고 하면 이전
        // URL 을 확정한다.
        let endpoint = """
            private struct Endpoint: Service {
                var route = ""
                init() {}
                private init(_ value: Extra) { route = value.rawValue }
                \(own)
            }
            enum Extra: String { case users = "https://other.example.net/test" }

            """
        let facts = Self.scan(files: [Self.service() + endpoint + Self.implicitUse]).flatMap(\.calls).map(\.fact)
        if isUsable {
            #expect(facts.map(\.channel) == ["/items"])
            #expect(facts.first?.authority == "api.example.com")
        } else {
            #expect(facts.map(\.isDynamic) == [true])
            #expect(facts.first?.authority == nil)
        }
    }

    @Test("별칭으로 적은 프로토콜 익스텐션의 이니셜라이저도 타입이 직접 적은 것보다 뒤다", arguments: ["Serving", "Service"])
    func initializerInAProtocolExtensionWrittenThroughAnAlias(extended: String) {
        // `extension Serving` 은 `Service` 의 익스텐션이다. Swift 는 `Endpoint` 가 직접 적은 `init(_: Old)` 를 부른다.
        // 사슬의 이름(`Serving`)이 프로토콜인지만 물으면 어느 쪽인지 가리지 못한다.
        let endpoint = """
            private struct Endpoint: Service {
                var route = ""
                init() {}
                init(_ value: Old) { route = value.rawValue }
            }

            """ + Self.implicitUse
        let service = Self.service(extending: extended)
        for files in [[service + endpoint], [service, endpoint], [endpoint, service]] {
            let facts = Self.scan(files: files).flatMap(\.calls).map(\.fact)
            #expect(facts.map(\.channel) == ["/items"])
            #expect(facts.first?.authority == "api.example.com")
        }
    }

    private static let delegatingToOld = "init(_ value: Old) { self.init(); route = value.rawValue }"

    private static func implicitUse(of call: String) -> String {
        "func load() {\n    let e = \(call)(.users)\n    print(e.route)\n}\n"
    }

    @Test(
        "제네릭 조건이 걸린 이니셜라이저만 직접 적었으면 프로토콜 익스텐션의 것보다 먼저라고 하지 않는다",
        arguments: [
            (inside: "init(_ value: Old) where T == Int { route = value.rawValue }", outside: ""),
            (inside: "", outside: "extension Endpoint<Int> {\n    \(delegatingToOld)\n}\n"),
            (inside: "", outside: "extension Endpoint where T == Int {\n    \(delegatingToOld)\n}\n"),
            (inside: "init(_ value: Old) { route = value.rawValue }", outside: ""),
        ],
        ["Serving", "Service"]
    )
    func constrainedInitializerBesideAProtocolExtension(own: (inside: String, outside: String), extended: String) {
        // `T == Int` 일 때만 있는 `init(_: Old)` 는 `Endpoint<String>(.users)` 가 부르지 못한다. Swift 는 프로토콜
        // 익스텐션의 `init(_: Live)` 를 부른다. 호출이 적은 인자와 조건을 견주지 않으므로 `Endpoint<Int>` 도 정하지
        // 않는다. 조건 없는 것은 전처럼 먼저다.
        let endpoint = """
            private struct Endpoint<T>: Service {
                var route = ""
                init() {}
                \(own.inside)
            }
            \(own.outside)
            """
        let isConstrained = !own.inside.hasSuffix("Old) { route = value.rawValue }")
        for call in ["Endpoint<String>", "Endpoint<Int>"] {
            let source = Self.service(extending: extended) + endpoint + Self.implicitUse(of: call)
            let facts = Self.scan(files: [source]).flatMap(\.calls).map(\.fact)
            if isConstrained {
                #expect(facts.map(\.isDynamic) == [true], "\(call)")
                #expect(facts.first?.authority == nil, "\(call)")
            } else {
                #expect(facts.map(\.channel) == ["/items"], "\(call)")
                #expect(facts.first?.authority == "api.example.com", "\(call)")
            }
        }
    }

    @Test(
        "다른 타입에 중첩한 같은 이름의 타입이 적은 이니셜라이저는 그 타입을 만드는 호출의 것이다",
        arguments: ["private", "fileprivate"], [
            "enum Other { struct Endpoint { init(_ value: Extra) {} } }",
            "enum Other {}\nextension Other { struct Endpoint { init(_ value: Extra) {} } }",
        ]
    )
    func initializerOfANamesakeNestedInAnotherType(access: String, nested: String) {
        // `Endpoint(.users)` 는 이 파일의 최상위 `Endpoint` 를 만든다. 선언의 이름과 맞는 사슬을 모두 모아 부를 수
        // 있는 것만 남기면 `Other.Endpoint` 의 `init(_: Extra)` 가 혼자 남아 엉뚱한 URL 을 확정한다.
        let other = """
            enum Extra: String { case users = "https://other.example.net/test" }
            \(access) struct Endpoint { init(_ value: Old) {} }
            \(nested)

            """
        let calls = { (own: String, call: String) in
            Self.service() + """
                private struct Endpoint: Service {
                    var route = ""
                    init() {}
                    \(own)init(_ value: Old) { route = value.rawValue }
                }
                func load() {
                    _ = \(call)(.users)
                }

                """
        }
        for files in [{ [other, $0] }, { [$0, other] }] as [(String) -> [String]] {
            // 이 파일의 `private init` 은 바깥에서 부르지 못한다. 남는 것은 프로토콜 익스텐션의 것이다.
            let hidden = Self.scan(files: files(calls("private ", "Endpoint"))).flatMap(\.calls).map(\.fact)
            #expect(hidden.map(\.isDynamic) == [true])
            #expect(hidden.first?.authority == nil)
            let own = Self.scan(files: files(calls("", "Endpoint"))).flatMap(\.calls).map(\.fact)
            #expect(own.map(\.channel) == ["/items"])
            #expect(own.first?.authority == "api.example.com")
            let qualified = Self.scan(files: files(calls("private ", "Other.Endpoint"))).flatMap(\.calls).map(\.fact)
            #expect(qualified.map(\.channel) == ["/test"])
            #expect(qualified.first?.authority == "other.example.net")
        }
    }

    @Test(
        "읽지 못한 상위 타입이 있으면 이 호출이 쓰지 못할 수 있는 이니셜라이저로 열거형 인자의 타입을 정하지 않는다",
        arguments: [
            (own: "#if DEBUG\n    init(_ value: Old) { route = value.rawValue }\n    #endif", isGeneric: false),
            (own: "@available(*, unavailable) init(_ value: Old) { route = value.rawValue }", isGeneric: false),
            (own: "init(_ value: Old) async { route = value.rawValue }", isGeneric: false),
            (own: "init(_ value: Old) where T == Int { route = value.rawValue }", isGeneric: true),
            (own: "init(_ value: Old) { route = value.rawValue }", isGeneric: false),
        ],
        ["Serving", "Service"]
    )
    func restrictedInitializerOfATypeWithAnUnreadSupertype(variant: (own: String, isGeneric: Bool), adopted: String) {
        // 상속 절의 별칭은 따라가지 않는다. `Endpoint: Serving` 이 `Service` 의 익스텐션에서 `init(_: Live)` 를 받는
        // 것을 못 봤다고 겨루는 후보가 없다고 하면, 이 빌드가 쓰지 못하는 `init(_: Old)` 로 이전 URL 을 확정한다.
        let endpoint = """
            private struct Endpoint\(variant.isGeneric ? "<T>" : ""): \(adopted) {
                var route = ""
                init() {}
                \(variant.own)
            }

            """
        let use = Self.implicitUse(of: variant.isGeneric ? "Endpoint<String>" : "Endpoint")
        let facts = Self.scan(files: [Self.service() + endpoint + use]).flatMap(\.calls).map(\.fact)
        if variant.own == "init(_ value: Old) { route = value.rawValue }" {
            #expect(facts.map(\.channel) == ["/items"])
            #expect(facts.first?.authority == "api.example.com")
        } else {
            #expect(facts.map(\.isDynamic) == [true])
            #expect(facts.first?.authority == nil)
        }
    }

    @Test(
        "파일마다 다른 타입을 같은 표기의 제네릭 인자로 적은 익스텐션의 오버로드는 서로를 밀어내지 않는다",
        arguments: ["private", "fileprivate"], [true, false]
    )
    func overloadsUnderTheSameSpellingOfDifferentGenericArguments(access: String, isAliased: Bool) {
        // 두 파일의 `Marker` 는 다른 타입이다. `Endpoint<Marker>(_:)` 는 이 파일의 `init(_:retries:)` 를 불러 `route`
        // 에 담는다. 표기만 견줘 다른 파일의 `init(_:)` 가 먼저라고 하면 `route` 를 바꾼 뒤에도 이전 URL 을 확정한다.
        let head = { (alias: String) in
            isAliased
                ? "\(access) typealias \(alias) = Endpoint<Marker>\nextension \(alias)" : "extension Endpoint<Marker>"
        }
        let other = """
            \(access) struct Marker {}
            \(head("Backend")) {
                convenience init(_ input: String) {
                    self.init()
                    backup = input
                }
            }

            """
        let uses = { (statement: String) in
            """
            \(access) struct Marker {}
            class Endpoint<T> {
                var route = ""
                var backup = ""
            }
            \(head("Active")) {
                convenience init(_ input: String, retries: Int = 0) {
                    self.init()
                    route = input
                }
            }
            func load() {
                let e = Endpoint<Marker>("https://api.example.com/items")
                \(statement)
            }

            """
        }
        for files in [{ [other, $0] }, { [$0, other] }] as [(String) -> [String]] {
            for property in ["route", "backup"] {
                let changed = Self.scan(files: files(uses("e.\(property) = \"https://accounts.example.org/users\"")))
                #expect(changed.flatMap(Self.routes) == ["GET ?"], "\(property)")
                #expect(changed.flatMap(\.calls).first?.fact.authority == nil, "\(property)")
            }
            let kept = Self.scan(files: files(uses("print(e.route)")))
            #expect(kept.flatMap(Self.routes) == ["GET /items"])
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
        }
    }

    @Test("같은 별칭 선언을 거친 익스텐션끼리는 다른 파일에 적어도 Swift 가 고르지 않는 오버로드를 가린다")
    func overloadsThroughOneSpecializingAlias() {
        // 두 익스텐션 모두 `A.swift` 의 `Backend` 를 거쳤다. `Endpoint<Marker>(_:)` 는 기본값을 쓰지 않는 `init(_:)` 를
        // 부르고, 그것은 `backup` 에만 담는다.
        let other = """
            struct Marker {}
            typealias Backend = Endpoint<Marker>
            extension Backend {
                convenience init(_ input: String) {
                    self.init()
                    backup = input
                }
            }

            """
        let uses = { (property: String) in
            """
            class Endpoint<T> {
                var route = ""
                var backup = ""
            }
            extension Backend {
                convenience init(_ input: String, retries: Int = 0) {
                    self.init()
                    route = input
                }
            }
            func load() {
                let e = Endpoint<Marker>("https://api.example.com/items")
                e.\(property) = "https://accounts.example.org/users"
            }

            """
        }
        for files in [{ [other, $0] }, { [$0, other] }] as [(String) -> [String]] {
            let kept = Self.scan(files: files(uses("route")))
            #expect(kept.flatMap(Self.routes) == ["GET /items"])
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
            let changed = Self.scan(files: files(uses("backup")))
            #expect(changed.flatMap(Self.routes) == ["GET ?"])
            #expect(changed.flatMap(Self.mutatedNames) == [["backup"]])
        }
    }

    @Test(
        "읽지 못한 상위 타입이 있으면 위임이 닿는 이니셜라이저를 찾지 못했을 때 레이블로 짐작하지 않는다",
        arguments: [
            "init(_ input: String) { super.init(label: input) }",
            "convenience init(_ input: String) { self.init(label: input) }",
        ],
        ["Backend", "Base"]
    )
    func delegationIntoAnUnreadSuperclass(initializer: String, superclass: String) {
        // 상속 절의 별칭은 따라가지 않는다. `Endpoint: Backend` 의 `init(label:)` 이 `Base` 의 것임을 모르면 위임이
        // 닿는 본문이 없다. 그때 레이블 `label` 과 매개변수 이름 `input` 으로 짐작하면 `Base` 가 담은 `route` 를 바꾼
        // 뒤에도 이전 URL 을 확정한다.
        let types = """
            class Base {
                var route: String
                var retries = 0
                init(label: String) { route = label }
            }
            typealias Backend = Base
            final class Endpoint: \(superclass) {
                \(initializer)
            }

            """
        let uses = { (statement: String) in
            "func load() {\n    let e = Endpoint(\"https://api.example.com/items\")\n    \(statement)\n}\n"
        }
        let changed = Self.scan(files: [types + uses("e.route = \"https://accounts.example.org/users\"")])
        #expect(changed.flatMap(Self.routes) == ["GET ?"])
        #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
        #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
        let kept = Self.scan(files: [types + uses("print(e.route)")])
        #expect(kept.flatMap(Self.routes) == ["GET /items"])
        #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
        // 위임이 닿는 곳을 알면 `retries` 는 경로를 담은 속성이 아니다. 모르면 어느 속성이든 그럴 수 있다.
        let other = Self.scan(files: [types + uses("e.retries = 3")])
        #expect(other.flatMap(Self.routes) == [superclass == "Base" ? "GET /items" : "GET ?"])
    }

    @Test(
        "이 호출이 부를 수 없는 이니셜라이저나 다른 파일의 구조체는 읽지 못한 상위 타입에서 물려받는 것을 가리지 않는다",
        arguments: [
            (
                subclass: "final class Endpoint: %@ {\n    private convenience init(_ input: Int) { self.init() }\n}",
                other: ""
            ),
            (subclass: "private final class Endpoint: %@ {}", other: "private struct Endpoint { var age = 1 }\n"),
            (subclass: "private final class Endpoint: %@ {}", other: "fileprivate struct Endpoint { var age = 1 }\n"),
        ],
        ["Backend", "Base"]
    )
    func inheritedInitializerBesideCandidatesTheCallCannotUse(
        variant: (subclass: String, other: String), superclass: String
    ) {
        // `Endpoint("…")` 는 `extension Base` 의 `init(_:)` 를 물려받아 부른다. 상속 절의 별칭은 따라가지 않아 그것을
        // 못 본다. 레이블만 맞는 `private init(_: Int)` 가 있거나 다른 파일의 `Endpoint` 가 멤버와이즈 이니셜라이저를
        // 가진 구조체라고 못 본 것이 없다고 하면 `route` 를 바꾼 뒤에도 이전 URL 을 확정한다.
        let types = """
            class Base {
                var route = ""
                var retries = 0
            }
            typealias Backend = Base
            extension Base {
                convenience init(_ input: String) {
                    self.init()
                    route = input
                }
            }
            \(variant.subclass.replacingOccurrences(of: "%@", with: superclass))

            """
        let uses = { (statement: String) in
            "func load() {\n    let e = Endpoint(\"https://api.example.com/items\")\n    \(statement)\n}\n"
        }
        let layouts: [(String) -> [String]] = variant.other.isEmpty ? [{ [$0] }] : [
            { [variant.other, $0] }, { [$0, variant.other] },
        ]
        for files in layouts {
            let changed = Self.scan(files: files(types + uses("e.route = \"https://accounts.example.org/users\"")))
            #expect(changed.flatMap(Self.routes) == ["GET ?"])
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
            #expect(changed.flatMap(Self.mutatedNames) == [["route"]])
            let kept = Self.scan(files: files(types + uses("print(e.route)")))
            #expect(kept.flatMap(Self.routes) == ["GET /items"])
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
            // 물려받은 이니셜라이저를 찾았으면 `retries` 는 경로를 담은 속성이 아니다.
            let other = Self.scan(files: files(types + uses("e.retries = 3")))
            #expect(other.flatMap(Self.routes) == [superclass == "Base" ? "GET /items" : "GET ?"])
        }
    }

    /// 사실마다 확정한 호스트. 확정하지 않았으면 nil 이다.
    private static func authorities(_ results: [RouteCallScanResult]) -> [String?] {
        results.flatMap(\.calls).map { $0.fact.isDynamic ? nil : $0.fact.authority }
    }

    /// 최상위 `Endpoint` 는 `Old` 를, `Other.Endpoint` 는 `Live` 를 받는다.
    private static func namesakes(label: String) -> String {
        """
        enum Old: String { case users = "https://api.example.com/items" }
        enum Live: String { case users = "https://accounts.example.org/users" }
        enum Other {
            struct Endpoint {
                let route: String
                init(\(label) value: Live) { route = value.rawValue }
            }
        }
        struct Endpoint {
            let route: String
            init(\(label) value: Old) { route = value.rawValue }
        }

        """
    }

    @Test(
        "호출한 자리의 지역 선언이 가린 이름으로 만든 타입은 모듈의 같은 이름으로 읽지 않는다",
        arguments: [
            (parameters: "", body: "typealias Endpoint = Other.Endpoint\n    _ = Endpoint(.users)", hosts: [nil]),
            (
                parameters: "",
                body: "struct Endpoint {\n        init(_ value: Live) {}\n    }\n    _ = Endpoint(.users)", hosts: [nil]
            ),
            (parameters: "", body: "let Endpoint = Other.Endpoint.self\n    _ = Endpoint.init(.users)", hosts: [nil]),
            (parameters: "Endpoint: Other.Endpoint.Type", body: "_ = Endpoint.init(.users)", hosts: [nil]),
            (parameters: "", body: "typealias `Endpoint` = Other.Endpoint\n    _ = Endpoint(.users)", hosts: [nil]),
            (
                parameters: "",
                body: "struct `Endpoint` {\n        init(_ value: Live) {}\n    }\n    _ = Endpoint(.users)",
                hosts: [nil]
            ),
            (
                parameters: "",
                body: "do {\n        typealias Endpoint = Other.Endpoint\n        _ = Endpoint(.users)\n    }\n"
                    + "    _ = Endpoint(.users)",
                hosts: [nil, "api.example.com"]
            ),
            (parameters: "", body: "_ = Endpoint(.users)", hosts: ["api.example.com"]),
            (parameters: "", body: "_ = Other.Endpoint(.users)", hosts: ["accounts.example.org"]),
        ] as [(parameters: String, body: String, hosts: [String?])]
    )
    func constructorNameHiddenByALocalDeclaration(variant: (parameters: String, body: String, hosts: [String?])) {
        // 함수 안의 별칭·타입·값·매개변수는 선언 표면에 없다. `Endpoint(.users)` 의 이름을 감싸는 타입과 모듈에서만
        // 찾으면 `Other.Endpoint` 를 만드는 호출을 최상위 `Endpoint` 의 `init(_: Old)` 로 읽어 엉뚱한 URL 을 확정한다.
        // 이미 끝난 `do` 블록의 별칭은 그 뒤의 호출을 가리지 않는다.
        let use = "func load(\(variant.parameters)) {\n    \(variant.body)\n}\n"
        let types = Self.namesakes(label: "_")
        for files in [[types + use], [types, use], [use, types]] {
            #expect(Self.authorities(Self.scan(files: files)) == variant.hosts)
        }
    }

    @Test(
        "생성자 이름을 가리는 지역 값은 호출한 자리에서 보이는 것뿐이다",
        arguments: [
            (
                parameters: "",
                body: "do { let Endpoint = Other.Endpoint.self; _ = Endpoint }\n    _ = Endpoint(.users)",
                hosts: ["api.example.com"]
            ),
            (
                parameters: "maybe: Other.Endpoint.Type?",
                body: "if let Endpoint = maybe { _ = Endpoint }\n    _ = Endpoint(.users)", hosts: ["api.example.com"]
            ),
            (
                parameters: "",
                body: "for Endpoint in [Other.Endpoint.self] { _ = Endpoint }\n    _ = Endpoint(.users)",
                hosts: ["api.example.com"]
            ),
            (
                parameters: "maybe: Other.Endpoint.Type?",
                body: "switch maybe {\n    case let Endpoint?: _ = Endpoint\n    case nil: break\n    }\n"
                    + "    _ = Endpoint(.users)",
                hosts: ["api.example.com"]
            ),
            (
                parameters: "",
                body: "do { _ = Endpoint(.users) }\n    let Endpoint = Other.Endpoint.self\n    _ = Endpoint",
                hosts: ["api.example.com"]
            ),
            (
                parameters: "",
                body: "do {\n        let Endpoint = Other.Endpoint.self\n        _ = Endpoint.init(.users)\n    }\n"
                    + "    _ = Endpoint.init(.users)",
                hosts: [nil, "api.example.com"]
            ),
            (
                parameters: "maybe: Other.Endpoint.Type?",
                body: "if let Endpoint = maybe { _ = Endpoint.init(.users) }\n    _ = Endpoint.init(.users)",
                hosts: [nil, "api.example.com"]
            ),
            (
                parameters: "",
                body: "let Endpoint = Other.Endpoint.self\n    do { _ = Endpoint.init(.users) }\n"
                    + "    _ = { Endpoint.init(.users) }",
                hosts: [nil, nil]
            ),
            (
                parameters: "",
                body: "func Endpoint(_ value: Live) -> String { value.rawValue }\n    _ = Endpoint(.users)",
                hosts: [nil]
            ),
            (
                parameters: "maybe: Other.Endpoint.Type?",
                body: "if let Endpoint = maybe { _ = Endpoint }\n    _ = Endpoint(.users)\n    #if os(macOS)\n"
                    + "    func Endpoint(_ value: Live) -> String { value.rawValue }\n    #endif",
                hosts: [nil]
            ),
            (
                parameters: "",
                body: "_ = Endpoint(.users)\n    #if os(macOS)\n    #if !RELEASE\n"
                    + "    func `Endpoint`(_ value: Live) -> String { value.rawValue }\n    #endif\n    #endif",
                hosts: [nil]
            ),
            (
                parameters: "",
                body: "_ = Endpoint(.users)\n    #if os(macOS)\n    let Endpoint = Other.Endpoint.self\n"
                    + "    _ = Endpoint\n    #endif",
                hosts: ["api.example.com"]
            ),
            (
                parameters: "",
                body: "#if DEBUG\n    func Endpoint(_ value: Live) -> String { value.rawValue }\n"
                    + "    _ = Endpoint(.users)\n    #else\n    _ = Endpoint(.users)\n    #endif",
                hosts: [nil, "api.example.com"]
            ),
            (
                parameters: "",
                body: "_ = Endpoint(.users)\n    #if DEBUG\n"
                    + "    func Endpoint(_ value: Live) -> String { value.rawValue }\n"
                    + "    #else\n    _ = Endpoint(.users)\n    #endif",
                hosts: [nil, "api.example.com"]
            ),
            (
                parameters: "",
                body: "#if os(macOS)\n    #if DEBUG\n    func `Endpoint`(_ value: Live) -> String { value.rawValue }\n"
                    + "    #else\n    _ = Endpoint(.users)\n    #endif\n    _ = Endpoint(.users)\n    #endif",
                hosts: ["api.example.com", nil]
            ),
            (
                parameters: "",
                body: "#if DEBUG\n    func Endpoint(_ value: Live) -> String { value.rawValue }\n"
                    + "    _ = Endpoint(.users)\n    #else\n    func make() { _ = Endpoint(.users) }\n"
                    + "    make()\n    #endif",
                hosts: [nil, "api.example.com"]
            ),
            (
                parameters: "",
                body: "func make() { _ = Endpoint(.users) }\n    make()\n    #if DEBUG\n"
                    + "    func Endpoint(_ value: Live) -> String { value.rawValue }\n    #endif",
                hosts: [nil]
            ),
        ] as [(parameters: String, body: String, hosts: [String?])]
    )
    func constructorNameHiddenOnlyWhereTheLocalValueIsVisible(
        variant: (parameters: String, body: String, hosts: [String?])
    ) {
        // `do`·`if let`·`for`·`case let` 이 묶은 `Endpoint` 는 그 블록이 끝나면 없다. 뒤에 선언한 값도 앞의 호출에서는
        // 보이지 않는다. 함수 어디든 같은 이름의 값이 있다고 가리면 최상위 `Endpoint` 를 만드는 평범한 호출이 경로를
        // 잃는다. 값이 보이는 자리(블록 안, 안쪽 블록과 클로저)와 지역 함수가 가린 호출은 계속 정하지 않는다.
        // 지역 함수는 `#if` 가지 안에 선언했어도 블록 어디서나 보여, 호출보다 아래에 있어도 그 호출이 부르는 이름이다.
        // `#if` 안의 값은 선언한 뒤에야 보인다. `#if DEBUG` 가지의 지역 함수는 같은 `#if` 의 `#else` 가지와 함께
        // 컴파일되지 않아 거기서 부른 호출을 가리지 않는다. `#if` 밖의 호출은 그 가지를 고른 빌드가 있어 계속 가린다.
        // `#else` 가지의 지역 함수 안에서 부른 호출도 같다. 그 `#if` 가 끝난 뒤의 이름을 뒤에 선언한 것으로 고르지 않는다.
        let use = "func load(\(variant.parameters)) {\n    \(variant.body)\n}\n"
        let types = Self.namesakes(label: "_")
        for files in [[types + use], [types, use], [use, types]] {
            #expect(Self.authorities(Self.scan(files: files)) == variant.hosts)
        }
    }

    @Test(
        "`.init(…)` 은 옵셔널 문맥에서 감싼 타입의 이니셜라이저로 읽지 않는다",
        arguments: [
            "static func build() -> Other.Endpoint? { .init(path: .users) }",
            "static func build() -> Other.Endpoint? { return .init(path: .users) }",
            "static func build() -> Other.Endpoint! { .init(path: .users) }",
            "static func build() -> Other.Endpoint? {\n"
                + "        let result: Other.Endpoint? = .init(path: .users)\n        return result\n    }",
        ]
    )
    func implicitInitializerInAnOptionalContext(build: String) {
        // `Other.Endpoint?` 의 `.init(path:)` 는 `Optional` 의 이니셜라이저다. `?` 를 벗겨 `Other.Endpoint` 의
        // `init(path: Live)` 로 읽으면 `Old.users` 를 받은 호출에 `Live.users` 의 URL 을 확정한다.
        let source = Self.namesakes(label: "path") + """
            extension Optional where Wrapped == Other.Endpoint {
                init(path: Old) { self = nil }
            }
            extension Endpoint {
                \(build)
            }

            """
        for files in [[source], [source, "let unrelated = 0\n"]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [nil])
        }
    }

    @Test(
        "`.init(…)` 은 한정자에 옵셔널이 낀 문맥 타입에서도 감싼 타입의 이니셜라이저로 읽지 않는다",
        arguments: [("Other?.Endpoint", nil), ("Other.Endpoint", "accounts.example.org")] as [(String, String?)],
        [
            "static func build() -> TYPE { .init(path: .users) }",
            "static func build() -> String { let e: TYPE = .init(path: .users); return e.route }",
        ]
    )
    func implicitInitializerUnderAnOptionalQualifier(type: (name: String, host: String?), build: String) {
        // `Other?.Endpoint` 는 `Optional` 의 익스텐션이 선언한 타입이다. 안쪽 `?` 를 벗겨 `Other.Endpoint` 로 읽으면
        // `Old.users` 를 받은 호출에 `Live.users` 의 URL 을 확정한다.
        let source = Self.namesakes(label: "path") + """
            extension Optional where Wrapped == Other {
                struct Endpoint {
                    let route: String
                    init(path: Old) { route = path.rawValue }
                }
            }
            extension Endpoint {
                \(build.replacingOccurrences(of: "TYPE", with: type.name))
            }

            """
        #expect(Self.authorities(Self.scan(files: [source], pathArg: .init(label: "path"))) == [type.host])
    }

    @Test(
        "익스텐션 안의 이름이 확장한 타입의 제네릭 매개변수면 모듈의 같은 이름으로 읽지 않는다",
        arguments: [("Other", nil), ("`Other`", nil), ("T", "api.example.com")] as [(String, String?)],
        [
            "static func build() -> Other.Endpoint {\n        func Other() {}\n"
                + "        return .init(path: .users)\n    }",
            "static func build() -> Other.Endpoint { .init(path: .users) }",
            "static func build() -> String {\n        let value: Other.Endpoint = .init(path: .users)\n"
                + "        return value.route\n    }",
            "static func build() -> String { Other.Endpoint(path: .users).route }",
        ]
    )
    func nameOfAGenericParameterOfTheExtendedType(generic: (name: String, host: String?), build: String) {
        // `struct Endpoint<Other: Namespace>` 의 익스텐션이 적은 `Other.Endpoint` 는 제네릭 인자의 연관 타입이다.
        // 제네릭 매개변수는 주 선언에만 적혀 익스텐션의 구문에는 없다. 구문 조상만 보면 모듈의 `Other.Endpoint` 로 읽어
        // `init(path: Old)` 의 URL 을 확정한다. 매개변수 이름이 `T` 면 `Other.Endpoint` 는 모듈의 그 타입이다.
        let types = """
            enum Old: String { case users = "https://api.example.com/items" }
            enum Live: String { case users = "https://accounts.example.org/users" }
            protocol Maker { init(path: Live); var route: String { get } }
            protocol Namespace { associatedtype Endpoint: Maker }
            enum Other {
                struct Endpoint {
                    let route: String
                    init(path: Old) { route = path.rawValue }
                }
            }
            struct Endpoint<\(generic.name): Namespace> {
                init(_ unused: Int) {}
            }

            """
        let use = "extension Endpoint {\n    \(build)\n}\n"
        for files in [[types + use], [types, use], [use, types]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [generic.host])
        }
    }

    @Test("다른 파일의 같은 이름 타입이 적은 제네릭 매개변수는 이 파일의 익스텐션이 적은 이름을 가리지 않는다")
    func genericParameterOfAnotherFilesPrivateNamesake() {
        // 이 파일의 `extension Endpoint` 는 이 파일의 `private struct Endpoint` 를 확장한다. 다른 파일의
        // `private struct Endpoint<Other: Space>` 는 다른 타입이라 `Other.Endpoint` 는 모듈의 그 타입 그대로다.
        let other = """
            protocol Space {}
            private struct Endpoint<Other: Space> {
                init(_ unused: Int) {}
            }
            private struct Solo: Space {}
            func unrelated() { _ = Endpoint<Solo>(0) }

            """
        let own = """
            enum Old: String { case users = "https://api.example.com/items" }
            enum Other {
                struct Endpoint {
                    let route: String
                    init(path: Old) { route = path.rawValue }
                }
            }
            private struct Endpoint {
                init(_ unused: Int) {}
            }
            extension Endpoint {
                static func build() -> Other.Endpoint { .init(path: .users) }
            }

            """
        #expect(Self.authorities(Self.scan(files: [other, own], pathArg: .init(label: "path"))) == ["api.example.com"])
        #expect(Self.authorities(Self.scan(files: [own, other], pathArg: .init(label: "path"))) == ["api.example.com"])
    }

    /// `Other.Endpoint` 는 `init(path: Old)` 를, `Namespace` 의 연관 타입 `Endpoint` 는 `init(path: Live)` 를 받는다.
    private static let associatedNamesake = """
        enum Old: String { case users = "https://api.example.com/items" }
        enum Live: String { case users = "https://accounts.example.org/users" }
        protocol Maker { init(path: Live); var route: String { get } }
        protocol Namespace { associatedtype Endpoint: Maker }
        enum Other {
            struct Endpoint {
                let route: String
                init(path: Old) { route = path.rawValue }
            }
        }

        """

    @Test(
        "별칭의 익스텐션이 선언한 중첩 타입에서도 감싸는 주 선언의 제네릭 매개변수는 모듈의 같은 이름을 가린다",
        arguments: [("Other", nil), ("`Other`", nil), ("T", "api.example.com")] as [(String, String?)],
        [
            (
                nested: "typealias Alias<U: Namespace> = Box<U>\nextension Alias { struct Inner {} }",
                extended: "Box.Inner", call: "Other.Endpoint(path: .users)"
            ),
            (
                nested: "typealias Alias = Box\nextension Alias { struct Inner {} }",
                extended: "Alias.Inner", call: "Other.Endpoint(path: .users)"
            ),
            (
                nested: "private typealias Alias<U: Namespace> = Box<U>\nextension Alias { struct Inner {} }",
                extended: "Box.Inner", call: "Other.Endpoint.init(path: .users)"
            ),
            (
                nested: "extension Box { struct Inner {} }",
                extended: "Box.Inner", call: "Other.Endpoint(path: .users)"
            ),
            (
                nested: "typealias Alias<U: Namespace> = Box<U>\nextension Alias { struct Inner {} }\n"
                    + "typealias Mid<U: Namespace> = Box<U>.Inner\nextension Mid { struct Leaf {} }",
                extended: "Box.Inner.Leaf", call: "Other.Endpoint(path: .users)"
            ),
        ] as [(nested: String, extended: String, call: String)]
    )
    func genericParameterOfTheTypeEnclosingANestedTypeOfAnAlias(
        generic: (name: String, host: String?), variant: (nested: String, extended: String, call: String)
    ) {
        // `extension Alias { struct Inner {} }` 가 선언한 타입의 사슬은 `Alias.Inner` 지만 그것을 감싸는 것은 별칭이
        // 가리키는 `Box<Other>` 다. 적힌 사슬 `Alias` 에서 주 선언을 찾으면 `Other` 를 놓쳐 `extension Box.Inner` 의
        // `Other.Endpoint` 를 모듈의 타입으로 읽고 `init(path: Old)` 의 URL 을 확정한다.
        let types = Self.associatedNamesake + "struct Box<\(generic.name): Namespace> {}\n\(variant.nested)\n"
        let use = """
            extension \(variant.extended) {
                static func build() -> Other.Endpoint {
                    \(variant.call)
                }
            }

            """
        for files in [[types + use], [types, use], [use, types]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [generic.host])
        }
    }

    @Test(
        "같은 `#if` 의 다른 가지에 든 주 선언의 제네릭 매개변수는 익스텐션이 적은 이름을 가리지 않는다",
        arguments: [
            (source: "#if DEBUG\nGENERIC#else\nPLAIN" + "EXTENSION#endif\n", hosts: ["api.example.com"]),
            (source: "#if !DEBUG\nPLAIN" + "EXTENSION#else\nGENERIC#endif\n", hosts: ["api.example.com"]),
            (
                source: "#if os(macOS)\n#if DEBUG\nGENERIC#else\nPLAIN" + "EXTENSION#endif\n#endif\n",
                hosts: ["api.example.com"]
            ),
            (
                source: "#if DEBUG\nGENERIC#else\nPLAIN#if os(macOS)\nEXTENSION#endif\n#endif\n",
                hosts: ["api.example.com"]
            ),
            (
                source: "#if DEBUG\nGENERIC" + "EXTENSION#else\nPLAIN" + "EXTENSION#endif\n",
                hosts: [nil, "api.example.com"]
            ),
            (source: "#if os(macOS)\nGENERIC" + "EXTENSION#else\nPLAIN#endif\n", hosts: [nil]),
            (source: "#if DEBUG\nGENERIC#else\nPLAIN#endif\nEXTENSION", hosts: [nil]),
            (source: "#if DEBUG\nGENERIC#else\nPLAIN#endif\n#if !DEBUG\nEXTENSION#endif\n", hosts: [nil]),
        ] as [(source: String, hosts: [String?])]
    )
    func genericParameterOfAPrimaryDeclarationInAnotherBranch(variant: (source: String, hosts: [String?])) {
        // `#if DEBUG struct Endpoint<Other: Namespace> … #else struct Endpoint … extension Endpoint { … } #endif` 의
        // 익스텐션은 `#else` 의 `Endpoint` 와만 함께 컴파일된다. 두 주 선언의 제네릭 매개변수를 합치면 `Other.Endpoint`
        // 를 반대쪽 가지의 `Other` 로 읽어 확정할 수 있는 URL 을 잃는다. 같은 `#if` 의 가지인지만 본다. `#if` 밖이나
        // 다른 `#if` 의 익스텐션은 어느 빌드의 것인지 견주지 않아 계속 정하지 않는다.
        let source = Self.associatedNamesake + variant.source
            .replacingOccurrences(of: "GENERIC", with: "struct Endpoint<Other: Namespace> {\nMEMBER")
            .replacingOccurrences(of: "PLAIN", with: "struct Endpoint {\nMEMBER")
            .replacingOccurrences(of: "MEMBER", with: "    init(_ unused: Int) {}\n}\n")
            .replacingOccurrences(
                of: "EXTENSION",
                with: "extension Endpoint {\n    static func build() -> String {\n"
                    + "        Other.Endpoint(path: .users).route\n    }\n}\n"
            )
        for files in [[source], [source, "let unrelated = 0\n"], ["let unrelated = 0\n", source]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == variant.hosts)
        }
    }

    @Test(
        "주 선언이 모두 다른 `#if` 가지에 있는 이름으로 적은 익스텐션은 그 가지에서 가리키는 타입의 제네릭 매개변수를 본다",
        arguments: [("Other", nil), ("T", "api.example.com")] as [(String, String?)],
        [
            (
                shared: "struct Base<GENERIC: Namespace> {}\n", extended: "Box",
                conditional: "#if DEBUG\nstruct Box<Other: Namespace> {}\n#else\ntypealias Box = Base\n"
                    + "EXTENSION#endif\n"
            ),
            (
                shared: "class Base { struct Inner<GENERIC: Namespace> {} }\n", extended: "Box.Inner",
                conditional: "#if DEBUG\nclass Box { struct Inner<Other: Namespace> {} }\n#else\n"
                    + "class Box: Base {}\nEXTENSION#endif\n"
            ),
            (
                shared: "struct Base<GENERIC: Namespace> {}\n", extended: "Box",
                conditional: "#if DEBUG\nstruct Box<Other: Namespace> {}\n#else\ntypealias Box = Base\n"
                    + "#endif\nEXTENSION"
            ),
        ] as [(shared: String, extended: String, conditional: String)]
    )
    func extensionOfANameDeclaredOnlyInAnotherBranch(
        generic: (name: String, host: String?), variant: (shared: String, extended: String, conditional: String)
    ) {
        // `#else typealias Box = Base` 의 `extension Box` 는 `Base` 를 확장한다. `#if DEBUG` 의 `struct Box<Other>` 를
        // 고른 뒤 그 제네릭 매개변수만 빼면 `Base<Other>` 의 `Other.Endpoint` 를 모듈의 타입으로 읽어 `init(path: Old)`
        // 의 URL 을 확정한다. 실제 타입의 매개변수 이름이 `T` 면 `Other.Endpoint` 는 모듈의 그 타입이다.
        // `#if` 밖의 익스텐션은 `struct Box<Other>` 와 함께 컴파일될 수 있어 `T` 여도 정하지 않는다.
        let shared = Self.associatedNamesake + variant.shared.replacingOccurrences(of: "GENERIC", with: generic.name)
        let conditional = variant.conditional.replacingOccurrences(
            of: "EXTENSION",
            with: "extension \(variant.extended) {\n    static func build() -> String {\n"
                + "        Other.Endpoint(path: .users).route\n    }\n}\n"
        )
        let host = variant.conditional.hasSuffix("EXTENSION") ? nil : generic.host
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [host])
        }
    }

    @Test(
        "다른 가지의 주 선언만 있는 중첩 타입의 익스텐션은 그 가지에서 직접 선언한 것과 언제나 있지는 않은 별칭도 본다",
        arguments: [
            (
                shared: "class Base { struct Inner {} }\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Other: Namespace>: Base {}\n"
                    + "typealias Alias<U: Namespace> = Box<U>\nextension Alias { struct Inner {} }\nEXTENSION#endif\n",
                host: nil
            ),
            (
                shared: "class Base { struct Inner {} }\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Other: Namespace>: Base {}\n"
                    + "EXTENSION#endif\n",
                host: "api.example.com"
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\nstruct Standin<T: Namespace> {}\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Other: Namespace>: Parent {}\n"
                    + "#if MOCK\nextension Box { typealias Inner = Standin }\n#endif\nEXTENSION#endif\n",
                host: nil
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\nstruct Standin<T: Namespace> {}\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Other: Namespace>: Parent {}\n"
                    + "extension Box { typealias Inner = Standin }\nEXTENSION#endif\n",
                host: "api.example.com"
            ),
            (
                shared: "class Near { struct Inner<T: Namespace> {} }\n"
                    + "class Far { struct Inner<Other: Namespace> {} }\nclass Mid: Far {}\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\n#if MOCK\nclass Box: Near {}\n"
                    + "#else\nclass Box: Mid {}\n#endif\nEXTENSION#endif\n",
                host: nil
            ),
            (
                shared: "class Near { struct Inner<T: Namespace> {} }\n"
                    + "class Far { struct Inner<Other: Namespace> {} }\nclass Mid: Far {}\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box: Near {}\nEXTENSION#endif\n",
                host: "api.example.com"
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\n"
                    + "class Base: Parent { private struct Inner<T: Namespace> {} }\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box: Base {}\nEXTENSION#endif\n",
                host: nil
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\n"
                    + "class Base: Parent { struct Inner<T: Namespace> {} }\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box: Base {}\nEXTENSION#endif\n",
                host: "api.example.com"
            ),
            (
                shared: "class Base { struct Inner {} }\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\nstruct Alias {}\n#else\n"
                    + "class Box<Other: Namespace>: Base {}\ntypealias Alias<U: Namespace> = Box<U>\n"
                    + "extension Alias { struct Inner {} }\nEXTENSION#endif\n",
                host: nil
            ),
        ] as [(shared: String, conditional: String, host: String?)]
    )
    func extensionOfANestedTypeDeclaredOnlyInAnotherBranch(
        variant: (shared: String, conditional: String, host: String?)
    ) {
        // `extension Alias { struct Inner {} }` 는 `Box<Other>` 에 `Inner` 를 직접 중첩해 `Base.Inner` 보다 먼저다.
        // `#if MOCK` 안의 `typealias Inner = Standin` 은 언제나 있지 않아 물려받은 `Parent.Inner<Other>` 도 남는다.
        // MOCK 에서만 물려받는 `Near.Inner` 는 다른 빌드의 `Mid` 를 거친 `Far.Inner<Other>` 를 가리지 않고, 볼 수 없는
        // `private struct Inner` 는 `Parent.Inner<Other>` 를 가리지 않는다. 반대쪽 가지의 `struct Alias {}` 는
        // `#else` 의 `extension Alias` 가 확장하는 타입이 아니다.
        // 어느 쪽이든 `Other.Endpoint` 를 모듈의 타입으로 읽으면 `init(path: Old)` 의 URL 을 확정한다.
        let shared = Self.associatedNamesake + variant.shared
        let conditional = variant.conditional.replacingOccurrences(
            of: "EXTENSION",
            with: "extension Box.Inner {\n    static func build() -> String {\n"
                + "        Other.Endpoint(path: .users).route\n    }\n}\n"
        )
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [variant.host])
        }
    }

    @Test(
        "중첩 타입의 익스텐션은 그 머리에서 언제나 보이는 선언과 별칭만 그 이름이 가리키는 것으로 읽는다",
        arguments: [
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\n",
                use: "#if DEBUG\nclass Box { struct Inner {} }\n"
                    + "class Base: Parent { private struct Inner<T: Namespace> {} }\n#else\n"
                    + "class Base: Parent { struct Inner<T: Namespace> {} }\nclass Box: Base {}\nEXTENSION#endif\n",
                host: "api.example.com"
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\n",
                use: "#if DEBUG\nclass Box { struct Inner {} }\n"
                    + "class Base: Parent { struct Inner<T: Namespace> {} }\n#else\n"
                    + "class Base: Parent { private struct Inner<T: Namespace> {} }\nclass Box: Base {}\n"
                    + "EXTENSION#endif\n",
                host: nil
            ),
            (
                shared: "class Base { struct Inner {} }\n",
                use: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Other: Namespace>: Base {}\n"
                    + "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Namespace> = Box<U>\n"
                    + "extension Alias { struct Inner {} }\n#endif\nEXTENSION#endif\n",
                host: nil
            ),
            (
                shared: "class Base { struct Inner {} }\n",
                use: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Other: Namespace>: Base {}\n"
                    + "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Namespace> = Box<U>\n#endif\n"
                    + "EXTENSION#endif\n",
                host: "api.example.com"
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\nstruct Standin<T: Namespace> {}\n",
                use: "#if DEBUG\nclass Box { struct Inner {} }\n#else\n"
                    + "class Box: Parent { private typealias Inner = Standin }\nEXTENSION#endif\n",
                host: nil
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\nstruct Standin<T: Namespace> {}\n",
                use: "#if DEBUG\nclass Box { struct Inner {} }\n#else\n"
                    + "class Box: Parent { fileprivate typealias Inner = Standin }\nEXTENSION#endif\n",
                host: "api.example.com"
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\n",
                use: "class Box: Parent {}\n#if MOCK\nextension Box { struct Inner<T: Namespace> {} }\n#endif\n"
                    + "EXTENSION",
                host: nil
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\n",
                use: "class Box: Parent { private struct Inner<T: Namespace> {} }\nEXTENSION", host: nil
            ),
            (
                shared: "class Parent { struct Inner<Other: Namespace> {} }\n",
                use: "class Box: Parent { struct Inner<T: Namespace> {} }\nEXTENSION", host: "api.example.com"
            ),
        ] as [(shared: String, use: String, host: String?)]
    )
    func extensionOfANestedTypeThatIsNotAlwaysVisible(variant: (shared: String, use: String, host: String?)) {
        // 접근 수준은 이 가지의 선언에 적힌 것으로 본다. 다른 가지의 `private struct Inner` 는 이 가지의
        // `Base.Inner<T>` 를 가리지 않는다. `struct Alias {}` 와 함께 컴파일되지 않는 `extension Alias` 는 별칭을 거쳐
        // `Box<Other>` 에 `Inner` 를 직접 중첩한다. `private typealias Inner` 와 `private struct Inner` 는 파일
        // 최상위의 익스텐션에서 보이지 않고, `#if MOCK` 안의 직접 선언은 다른 빌드에 없어 `Parent.Inner<Other>` 가
        // 남는다. 어느 쪽이든 `Other.Endpoint` 를 모듈의 타입으로 읽으면 `init(path: Old)` 의 URL 을 확정한다.
        let shared = Self.associatedNamesake + variant.shared
        let use = variant.use.replacingOccurrences(
            of: "EXTENSION",
            with: "extension Box.Inner {\n    static func build() -> String {\n"
                + "        Other.Endpoint(path: .users).route\n    }\n}\n"
        )
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [variant.host])
        }
    }

    @Test(
        "중첩 타입의 익스텐션은 머리에 적힌 경로를 첫 이름부터 따라가 그 이름이 가리킬 수 있는 타입을 모두 본다",
        arguments: [
            (
                shared: "class Parent { struct Inner { struct Leaf<Other: Namespace> {} } }\n",
                use: "class Box: Parent { private struct Inner<Other: Namespace> { struct Leaf {} } }\nEXTENSION",
                extended: "Box.Inner.Leaf", host: nil
            ),
            (
                shared: "class Parent { struct Inner { struct Leaf<T: Namespace> {} } }\n",
                use: "class Box: Parent { private struct Inner<Other: Namespace> { struct Leaf {} } }\nEXTENSION",
                extended: "Box.Inner.Leaf", host: "api.example.com"
            ),
            (
                shared: "class Parent { struct Inner { struct Leaf<Other: Namespace> {} } }\n",
                use: "class Box: Parent {}\n#if MOCK\nextension Box { struct Inner { struct Leaf {} } }\n#endif\n"
                    + "EXTENSION",
                extended: "Box.Inner.Leaf", host: nil
            ),
            (
                shared: "class Base { struct Inner {} }\n",
                use: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Other: Namespace>: Base {}\n"
                    + "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Namespace> = Box<U>\n#endif\n"
                    + "extension Alias { struct Inner {} }\nEXTENSION#endif\n",
                extended: "Box.Inner", host: nil
            ),
            (
                shared: "class Base { struct Inner {} }\n",
                use: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Other: Namespace>: Base {}\n"
                    + "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Namespace> = Box<U>\n#endif\n"
                    + "extension Alias { struct Unused {} }\nEXTENSION#endif\n",
                extended: "Box.Inner", host: "api.example.com"
            ),
            (
                shared: "class Base { struct Inner {} }\n",
                use: "class Box<Other: Namespace>: Base {}\n#if MOCK\nstruct Alias {}\n#else\n"
                    + "typealias Alias<U: Namespace> = Box<U>\nextension Alias { struct Inner {} }\n#endif\n"
                    + "EXTENSION",
                extended: "Box.Inner", host: nil
            ),
            (
                shared: "class Base { struct Inner {} }\n",
                use: "class Box<Other: Namespace>: Base {}\n#if MOCK\nstruct Alias {}\n#else\n"
                    + "typealias Alias<U: Namespace> = Box<U>\n#endif\nEXTENSION",
                extended: "Box.Inner", host: "api.example.com"
            ),
        ] as [(shared: String, use: String, extended: String, host: String?)]
    )
    func extensionOfAWrittenPathWithSeveralCandidates(
        variant: (shared: String, use: String, extended: String, host: String?)
    ) {
        // `private struct Inner` 나 `#if MOCK` 안의 `Inner` 아래에 적은 `Leaf` 는 `Parent.Inner.Leaf<Other>` 일 수 있다.
        // `#if MOCK struct Alias {} #else typealias Alias<U> = Box<U> #endif` 의 `extension Alias { struct Inner {} }`
        // 는 `Box<Other>` 에 `Inner` 를 직접 중첩했을 수 있다. 다른 가지에 `Box.Inner` 의 선언이 없어도 같다.
        // 어느 쪽이든 `Other.Endpoint` 를 모듈의 타입으로 읽으면 `init(path: Old)` 의 URL 을 확정한다.
        let shared = Self.associatedNamesake + variant.shared
        let use = variant.use.replacingOccurrences(
            of: "EXTENSION",
            with: "extension \(variant.extended) {\n    static func build() -> String {\n"
                + "        Other.Endpoint(path: .users).route\n    }\n}\n"
        )
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [variant.host])
        }
    }

    @Test(
        "익스텐션의 첫 이름이 빌드에 따라 주 선언이거나 별칭이면 별칭이 가리키는 타입의 제네릭 매개변수도 본다",
        arguments: [
            (
                shared: "struct Parent<Other: Namespace> {}\n",
                use: "#if MOCK\nstruct Alias<T: Namespace> {}\n#else\ntypealias Alias<U: Namespace> = Parent<U>\n"
                    + "#endif\nEXTENSION",
                extended: "Alias", host: nil
            ),
            (
                shared: "struct Parent<Other: Namespace> {}\n",
                use: "#if !MOCK\ntypealias Alias<U: Namespace> = Parent<U>\n#else\nstruct Alias<T: Namespace> {}\n"
                    + "#endif\nEXTENSION",
                extended: "Alias", host: nil
            ),
            (
                shared: "struct Parent<V: Namespace> {}\nstruct Unrelated<Other: Namespace> {}\n",
                use: "#if MOCK\nstruct Alias<T: Namespace> {}\n#else\ntypealias Alias<U: Namespace> = Parent<U>\n"
                    + "#endif\nEXTENSION",
                extended: "Alias", host: "api.example.com"
            ),
            (
                shared: "struct Parent<Other: Namespace> {}\n",
                use: "#if MOCK\nstruct Alias<T: Namespace> {}\n#else\nstruct Alias<W: Namespace> {}\n#endif\n"
                    + "EXTENSION",
                extended: "Alias", host: "api.example.com"
            ),
            (
                shared: "struct Parent { struct Inner<Other: Namespace> {} }\n",
                use: "#if MOCK\nstruct Alias { struct Inner<T: Namespace> {} }\n#else\ntypealias Alias = Parent\n"
                    + "#endif\nEXTENSION",
                extended: "Alias.Inner", host: nil
            ),
            (
                shared: "struct Parent { struct Inner<V: Namespace> {} }\nstruct Unrelated<Other: Namespace> {}\n",
                use: "#if MOCK\nstruct Alias { struct Inner<T: Namespace> {} }\n#else\ntypealias Alias = Parent\n"
                    + "#endif\nEXTENSION",
                extended: "Alias.Inner", host: "api.example.com"
            ),
        ] as [(shared: String, use: String, extended: String, host: String?)]
    )
    func extensionOfAFirstNameThatIsATypeOrAnAlias(
        variant: (shared: String, use: String, extended: String, host: String?)
    ) {
        // `#if MOCK struct Alias<T> {} #else typealias Alias<U> = Parent<U> #endif` 밖의 `extension Alias` 는 MOCK 이
        // 아닌 빌드에서 `Parent<Other>` 를 확장한다. `Other.Endpoint` 를 모듈의 타입으로 읽으면 MOCK 에서만 맞는
        // `init(path: Old)` 의 URL 을 확정한다. `Parent` 가 그 이름을 적지 않았거나 별칭이 없으면 모듈의 타입이다.
        let shared = Self.associatedNamesake + variant.shared
        let use = variant.use.replacingOccurrences(
            of: "EXTENSION",
            with: "extension \(variant.extended) {\n    static func build() -> String {\n"
                + "        Other.Endpoint(path: .users).route\n    }\n}\n"
        )
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [variant.host])
        }
    }

    @Test(
        "익스텐션의 첫 이름이 조건부 프로토콜이거나 별칭의 대상이 경로여도 그 익스텐션이 확장할 수 있는 타입을 모두 본다",
        arguments: [
            (
                shared: "struct Parent<Other: Namespace> {}\n",
                use: "#if MOCK\nprotocol Alias {}\n#else\ntypealias Alias<U: Namespace> = Parent<U>\n#endif\n"
                    + "EXTENSION",
                extended: "Alias", host: nil
            ),
            (
                shared: "struct Parent<V: Namespace> {}\nstruct Unrelated<Other: Namespace> {}\n",
                use: "#if MOCK\nprotocol Alias {}\n#else\ntypealias Alias<U: Namespace> = Parent<U>\n#endif\n"
                    + "EXTENSION",
                extended: "Alias", host: "api.example.com"
            ),
            (
                shared: "struct Parent<Other: Namespace> {}\n", use: "protocol Alias {}\nEXTENSION",
                extended: "Alias", host: "api.example.com"
            ),
            (
                shared: "class Root { struct Link { struct Inner<Other: Namespace> {} } }\nclass Parent: Root {}\n",
                use: "#if MOCK\nextension Parent { struct Link { struct Inner<T: Namespace> {} } }\n"
                    + "struct Alias { struct Inner<T: Namespace> {} }\n#else\ntypealias Alias = Parent.Link\n"
                    + "#endif\nEXTENSION",
                extended: "Alias.Inner", host: nil
            ),
            (
                shared: "class Root { struct Link { struct Inner<Other: Namespace> {} } }\nclass Parent: Root {}\n",
                use: "extension Parent { struct Link { struct Inner<T: Namespace> {} } }\n"
                    + "#if MOCK\nstruct Alias { struct Inner<T: Namespace> {} }\n#else\n"
                    + "typealias Alias = Parent.Link\n#endif\nEXTENSION",
                extended: "Alias.Inner", host: "api.example.com"
            ),
            (
                shared: "class Root { struct Link { struct Inner<Other: Namespace> {} } }\nclass Parent: Root {}\n",
                use: "#if ALT\nextension Parent { struct Link { struct Inner<T: Namespace> {} } }\n#endif\n"
                    + "#if MOCK\nstruct Alias { struct Inner<T: Namespace> {} }\n#else\n"
                    + "typealias Alias = Parent.Link\nEXTENSION#endif\n",
                extended: "Alias.Inner", host: nil
            ),
            (
                shared: "class Root { struct Inner { struct Leaf<Other: Namespace> {} } }\nclass Parent: Root {}\n",
                use: "#if ALT\nextension Parent { struct Inner { struct Leaf<T: Namespace> {} } }\n#endif\n"
                    + "#if MOCK\nstruct Alias<T: Namespace> {}\n#else\n"
                    + "typealias Alias<U: Namespace> = Parent.Inner.Leaf<U>\nEXTENSION#endif\n",
                extended: "Alias", host: nil
            ),
            (
                shared: "class Root { struct Link { struct Inner<Other: Namespace> {} } }\nclass Parent: Root {}\n",
                use: "extension Parent { struct Link { struct Inner<T: Namespace> {} } }\n"
                    + "#if MOCK\nstruct Alias { struct Inner<T: Namespace> {} }\n#else\n"
                    + "typealias Alias = Parent.Link\nEXTENSION#endif\n",
                extended: "Alias.Inner", host: "api.example.com"
            ),
            (
                shared: "class Root { struct Link { struct Inner<V: Namespace> {} } }\nclass Parent: Root {}\n"
                    + "struct Unrelated<Other: Namespace> {}\n",
                use: "#if MOCK\nextension Parent { struct Link { struct Inner<T: Namespace> {} } }\n"
                    + "struct Alias { struct Inner<T: Namespace> {} }\n#else\ntypealias Alias = Parent.Link\n"
                    + "#endif\nEXTENSION",
                extended: "Alias.Inner", host: "api.example.com"
            ),
        ] as [(shared: String, use: String, extended: String, host: String?)]
    )
    func extensionOfAProtocolOrAnAliasOfAPath(variant: (shared: String, use: String, extended: String, host: String?)) {
        // `#if MOCK protocol Alias {} #else typealias Alias<U> = Parent<U> #endif` 밖의 `extension Alias` 는 MOCK 이
        // 아닌 빌드에서 `Parent<Other>` 를 확장한다. `#else` 의 `typealias Alias = Parent.Link` 는 `#if MOCK` 안의
        // `Parent.Link` 가 아니라 물려받은 `Root.Link` 를 가리켜 `extension Alias.Inner` 가 `Root.Link.Inner<Other>` 를
        // 확장한다. 어느 쪽이든 `Other.Endpoint` 를 모듈의 타입으로 읽으면 MOCK 에서만 맞는 URL 을 확정한다.
        // 익스텐션이 별칭과 같은 `#else` 안에 있고 `Parent.Link` 가 무관한 `#if ALT` 안에 있어도 `Root.Link` 를 본다.
        let shared = Self.associatedNamesake + variant.shared
        let use = variant.use.replacingOccurrences(
            of: "EXTENSION",
            with: "extension \(variant.extended) {\n    static func build() -> String {\n"
                + "        Other.Endpoint(path: .users).route\n    }\n}\n"
        )
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [variant.host])
        }
    }

    @Test("다른 파일의 `#if` 가지에 든 주 선언의 제네릭 매개변수는 빌드 조건을 견주지 않고 본다")
    func genericParameterOfAConditionalPrimaryDeclarationInAnotherFile() {
        // 다른 파일의 `#if DEBUG` 와 이 파일의 `#if !DEBUG` 가 함께 컴파일되는지는 조건을 풀어야 안다. 풀지 않으므로
        // 그 파일의 `struct Endpoint<Other: Namespace>` 가 이 익스텐션의 타입일 수 있다.
        let types = Self.associatedNamesake + """
            #if DEBUG
            struct Endpoint<Other: Namespace> {
                init(_ unused: Int) {}
            }
            #else
            struct Endpoint {
                init(_ unused: Int) {}
            }
            #endif

            """
        let use = """
            #if !DEBUG
            extension Endpoint {
                static func build() -> String { Other.Endpoint(path: .users).route }
            }
            #endif

            """
        for files in [[types, use], [use, types]] {
            #expect(Self.authorities(Self.scan(files: files, pathArg: .init(label: "path"))) == [nil])
        }
    }

    @Test(
        "백틱으로 적은 제네릭 매개변수도 같은 이름의 타입을 가린다",
        arguments: [
            (use: "func make<`Endpoint`: Maker>(_ type: Endpoint.Type) { _ = Endpoint(.users) }", host: nil),
            (use: "func make<Endpoint: Maker>(_ type: Endpoint.Type) { _ = Endpoint(.users) }", host: nil),
            (use: "struct Box<`Endpoint`: Maker> {\n    func run() { _ = Endpoint(.users) }\n}", host: nil),
            (use: "func make<T: Maker>(_ type: T.Type) { _ = Endpoint(.users) }", host: "api.example.com"),
        ] as [(use: String, host: String?)]
    )
    func constructorNameHiddenByAnEscapedGenericParameter(variant: (use: String, host: String?)) {
        // ``<`Endpoint`: Maker>`` 의 `Endpoint(.users)` 는 `Maker.init(_: Live)` 를 부른다. 선언 이름의 백틱을 벗기지
        // 않고 비교하면 최상위 `Endpoint` 의 `init(_: Old)` 로 읽어 엉뚱한 URL 을 확정한다.
        let types = Self.namesakes(label: "_")
            + "protocol Maker { init(_ value: Live) }\nextension Other.Endpoint: Maker {}\n"
        for files in [[types + variant.use + "\n"], [types, variant.use + "\n"]] {
            #expect(Self.authorities(Self.scan(files: files)) == [variant.host])
        }
    }

    @Test(
        "`.init(…)` 은 문맥이 타입을 적었을 때만 그 타입을 만든다고 읽는다",
        arguments: [
            (build: "static func build() -> Other.Endpoint { .init(path: .users) }", host: "accounts.example.org"),
            (
                build: "static func build() -> Other.Endpoint { return .init(path: .users) }",
                host: "accounts.example.org"
            ),
            (
                build: "static func build() -> Other.Endpoint { Other.Endpoint.init(path: .users) }",
                host: "accounts.example.org"
            ),
            (
                build: "static func build() -> String { let e: Other.Endpoint = .init(path: .users); return e.route }",
                host: "accounts.example.org"
            ),
            (build: "static func build() -> Self { .init(path: .users) }", host: "api.example.com"),
            (build: "static func build() -> Endpoint { .init(path: .users) }", host: "api.example.com"),
            (build: "static func build() -> Endpoint { Self.init(path: .users) }", host: "api.example.com"),
            (
                build: "static func build() -> Other.Endpoint {\n        func Other() {}\n"
                    + "        return .init(path: .users)\n    }",
                host: "accounts.example.org"
            ),
            (
                build: "static func build() -> String {\n        func Other() {}\n"
                    + "        let value: Other.Endpoint = .init(path: .users)\n        return value.route\n    }",
                host: "accounts.example.org"
            ),
            (
                build: "static func build() -> Endpoint {\n        func Endpoint() {}\n"
                    + "        return .init(path: .users)\n    }",
                host: "api.example.com"
            ),
            (
                build: "static func build() -> Other.Endpoint {\n        typealias Other = Int\n"
                    + "        _ = Other.self\n        return .init(path: .users)\n    }",
                host: "accounts.example.org"
            ),
            (
                build: "static func build() -> String {\n        typealias Endpoint = Other.Endpoint\n"
                    + "        let value: Endpoint = .init(path: .users)\n        return value.route\n    }",
                host: nil
            ),
            (build: "static func build() -> String { take(.init(path: .users)) }", host: nil),
            (
                build: "static func build() -> String {\n"
                    + "        let make: () -> Other.Endpoint = { .init(path: .users) }\n"
                    + "        return make().route\n    }",
                host: nil
            ),
        ] as [(build: String, host: String?)]
    )
    func implicitInitializerTakesItsTypeFromTheContext(variant: (build: String, host: String?)) {
        // `Endpoint` 의 익스텐션 안에 적은 `.init(path:)` 도 결과 타입이 `Other.Endpoint` 인 함수가 돌려주면 그 타입을
        // 만든다. 감싸는 타입이라고 단정하면 `init(path: Old)` 로 엉뚱한 URL 을 확정한다. 인자나 클로저의 결과로 쓴
        // 것은 문맥 타입을 읽지 못해 정하지 않는다.
        // 타입 표기의 이름은 타입만 찾는다. 본문의 `func Other() {}` 나 본문 안의 별칭은 결과 타입을 가리지 않는다.
        // 표기를 적은 블록의 `typealias Endpoint = Other.Endpoint` 는 그 표기를 가린다.
        let source = Self.namesakes(label: "path") + """
            func take(_ e: Other.Endpoint) -> String { e.route }
            extension Endpoint {
                \(variant.build)
            }

            """
        #expect(Self.authorities(Self.scan(files: [source], pathArg: .init(label: "path"))) == [variant.host])
    }

    @Test(
        "주 선언을 `#if` 안에 둔 중첩 타입은 바깥의 같은 이름을 가린다고 보지 않는다",
        arguments: [("false", nil), ("DEBUG", nil), ("", "api.example.com"), (nil, "accounts.example.org")]
            as [(String?, String?)]
    )
    func conditionalNestedTypeBesideAnOuterNamesake(condition: String?, host: String?) {
        // `#if false` 의 `Client.Endpoint` 는 컴파일되지 않아 `Endpoint(.users)` 는 최상위 `Endpoint` 를 만든다. 안쪽
        // 이름을 먼저 찾았다고 그 타입으로 좁히면 `init(_: Old)` 로 엉뚱한 URL 을 확정한다.
        let nested = "struct Endpoint {\n        init(_ value: Old) {}\n    }"
        let body = condition.map { $0.isEmpty ? nested : "#if \($0)\n    \(nested)\n    #endif" } ?? ""
        let source = """
            enum Old: String { case users = "https://api.example.com/items" }
            enum Live: String { case users = "https://accounts.example.org/users" }
            struct Endpoint {
                init(_ value: Live) {}
            }
            struct Client {
                \(body)
                static func run() {
                    _ = Endpoint(.users)
                }
            }

            """
        #expect(Self.authorities(Self.scan(files: [source])) == [host])
    }

    private static func loading(_ construction: String) -> (String) -> String {
        { statement in "func load() {\n    \(construction)\n    \(statement)\n}\n" }
    }

    @Test(
        "읽지 못한 상위 타입이 있으면 이 호출이 부른다고 증명되지 않은 이니셜라이저로 물려받은 것을 가리지 않는다",
        arguments: [
            (own: "#if false\n    convenience init(_ input: Int) { self.init() }\n    #endif", other: ""),
            (own: "convenience init(_ input: Int) { self.init() }", other: ""),
            (own: "@available(*, unavailable) convenience init(_ input: Int) { self.init() }", other: ""),
            (own: "convenience init(_ input: Int) async { self.init() }", other: ""),
            (own: "", other: "enum Other { struct Endpoint { init(_ input: String) {} } }\n"),
        ],
        ["Backend", "Base"]
    )
    func inheritedInitializerBesideUnprovenCandidates(variant: (own: String, other: String), superclass: String) {
        // `Endpoint("…")` 는 `extension Base` 의 `init(_: String)` 을 물려받아 부른다. 상속 절의 별칭은 따라가지 않아
        // 그것을 못 본다. 레이블만 맞는 `#if false` 안의 것, `Int` 를 받는 것, 쓸 수 없는 것, 다른 타입
        // `Other.Endpoint` 의 것을 불렀다고 보면 `route` 를 바꾼 뒤에도 이전 URL 을 확정한다.
        let types = """
            class Base {
                var route = ""
                var retries = 0
            }
            typealias Backend = Base
            extension Base {
                convenience init(_ input: String) {
                    self.init()
                    route = input
                }
            }
            final class Endpoint: \(superclass) {
                \(variant.own)
            }

            """
        let uses = Self.loading("let e = Endpoint(\"https://api.example.com/items\")")
        let layouts: [(String) -> [String]] = variant.other.isEmpty ? [{ [$0] }] : [
            { [variant.other, $0] }, { [$0, variant.other] },
        ]
        for files in layouts {
            let changed = Self.scan(files: files(types + uses("e.route = \"https://accounts.example.org/users\"")))
            #expect(changed.flatMap(Self.routes) == ["GET ?"])
            #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
            let kept = Self.scan(files: files(types + uses("print(e.route)")))
            #expect(kept.flatMap(Self.routes) == ["GET /items"])
            #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
            // 물려받은 이니셜라이저를 찾았으면 `retries` 는 경로를 담은 속성이 아니다.
            let other = Self.scan(files: files(types + uses("e.retries = 3")))
            #expect(other.flatMap(Self.routes) == [superclass == "Base" ? "GET /items" : "GET ?"])
        }
    }

    @Test(
        "읽지 못한 상위 타입이 있어도 리터럴 인자를 받는다고 아는 제 이니셜라이저가 있으면 그것을 따른다",
        arguments: [("\"https://api.example.com/items\"", true), ("url", false)]
    )
    func ownInitializerProvenByLiteralArguments(argument: String, isProven: Bool) {
        // `init(_: String, tag: Int)` 는 문자열 리터럴과 정수 리터럴을 받는다. 그때는 못 본 상위 타입의 것이 아니라
        // 이것을 부른다. 변수로 넘기면 타입을 몰라 `Int` 를 받는 다른 것일 수 있다.
        let types = """
            class Base {
                var route = ""
                var retries = 0
            }
            typealias Backend = Base
            final class Endpoint: Backend {
                convenience init(_ input: String, tag: Int) {
                    self.init()
                    route = input
                }
            }
            let url = "https://api.example.com/items"

            """
        let uses = Self.loading("let e = Endpoint(\(argument), tag: 1)")
        let changed = Self.scan(files: [types + uses("e.route = \"https://accounts.example.org/users\"")])
        #expect(changed.flatMap(Self.routes) == ["GET ?"])
        let other = Self.scan(files: [types + uses("e.retries = 3")])
        #expect(other.flatMap(Self.routes) == [isProven ? "GET /items" : "GET ?"])
        #expect(other.flatMap(\.calls).first?.fact.authority == (isProven ? "api.example.com" : nil))
    }

    @Test(
        "읽지 못한 상위 타입이 있으면 위임을 받는다고 증명되지 않은 이니셜라이저를 위임이 닿는 곳으로 보지 않는다",
        arguments: [
            "#if false\n    convenience init(label: Int) { self.init() }\n    #endif",
            "convenience init(label: Int) { self.init() }",
            "@available(*, unavailable) convenience init(label: Int) { self.init() }",
            "convenience init(label: Int) async { self.init() }",
        ],
        ["Backend", "Base"]
    )
    func delegationBesideUnprovenTargets(competitor: String, superclass: String) {
        // `self.init(label: input)` 은 `Base` 에서 물려받은 `init(label: String)` 으로 간다. 상속 절의 별칭은 따라가지
        // 않아 그것을 못 본다. 레이블만 맞는 `init(label: Int)` 가 있다고 위임이 닿는 곳을 다 봤다고 하면 `Base` 가
        // 담은 `route` 를 바꾼 뒤에도 이전 URL 을 확정한다.
        let types = """
            class Base {
                var route = ""
                var retries = 0
                init() {}
                init(label: String) { route = label }
            }
            typealias Backend = Base
            final class Endpoint: \(superclass) {
                convenience init(_ input: String) { self.init(label: input) }
                \(competitor)
            }

            """
        let uses = Self.loading("let e = Endpoint(\"https://api.example.com/items\")")
        let changed = Self.scan(files: [types + uses("e.route = \"https://accounts.example.org/users\"")])
        #expect(changed.flatMap(Self.routes) == ["GET ?"])
        #expect(changed.flatMap(\.calls).first?.fact.authority == nil)
        let kept = Self.scan(files: [types + uses("print(e.route)")])
        #expect(kept.flatMap(Self.routes) == ["GET /items"])
        #expect(kept.flatMap(\.calls).first?.fact.authority == "api.example.com")
        let other = Self.scan(files: [types + uses("e.retries = 3")])
        #expect(other.flatMap(Self.routes) == [superclass == "Base" ? "GET /items" : "GET ?"])
    }

    @Test("읽지 못한 상위 타입이 있어도 넘긴 매개변수와 타입 표기가 같은 제 이니셜라이저로의 위임은 따라간다")
    func delegationProvenByTheParameterType() {
        // `self.init(path: input)` 은 `String` 을 받는 `init(path:)` 로 간다. 그것은 `own` 에 담는다.
        let types = """
            class Base {
                var retries = 0
            }
            typealias Backend = Base
            final class Endpoint: Backend {
                var own: String
                init(path: String) {
                    own = path
                    super.init()
                }
                convenience init(_ input: String) { self.init(path: input) }
            }

            """
        let uses = Self.loading("let e = Endpoint(\"https://api.example.com/items\")")
        let changed = Self.scan(files: [types + uses("e.own = \"https://accounts.example.org/users\"")])
        #expect(changed.flatMap(Self.routes) == ["GET ?"])
        #expect(changed.flatMap(Self.mutatedNames) == [["own"]])
        let other = Self.scan(files: [types + uses("e.retries = 3")])
        #expect(other.flatMap(Self.routes) == ["GET /items"])
        #expect(other.flatMap(\.calls).first?.fact.authority == "api.example.com")
    }

    @Test("블록이 끝나면 거기서 선언한 지역 변수가 옮겨 받은 값도 끝난다")
    func localCopiesEndWithTheirBlock() {
        let surface = HTTPRouteCallScanner.declarations(source: """
            struct Endpoint {
                var kind: Kind
                var route: Kind
                var backup: Kind
                init(blocks value: Kind) {
                    do { let tmp = value; self.kind = tmp }
                    do { let tmp = Kind.items; self.backup = tmp }
                }
                init(inner value: Kind) {
                    let tmp = value
                    do { let tmp = Kind.items; self.backup = tmp }
                    self.kind = tmp
                }
                init(outer value: Kind) {
                    let tmp: Kind
                    do { tmp = value }
                    self.kind = tmp
                    do { let tmp = Kind.items; self.backup = tmp }
                }
            }
            """)
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
        for label in ["blocks", "inner", "outer"] {
            let stored = surface.candidates(of: wrapper).viable([label], trailingClosures: 0)
                .map { surface.storedProperties(of: $0, at: 0) }
            #expect(stored.map(\.proven) == [["kind"]], "\(label)")
            #expect(stored.map(\.guessed) == [["value"]], "\(label)")
        }

        // 경로와 무관한 `backup` 만 바꾸면 경로는 그대로다.
        let members = "init(_ kind: Kind) { self.init(value: kind) }\n"
            + "init(value: Kind) { do { let tmp = value; self.kind = tmp }; do { let tmp = Kind.items; self.backup = tmp } }"
        let kept = Self.scan(members, "var e = Endpoint(.items)\ne.backup = .users")
        #expect(Self.routes(kept) == ["GET /items"])
        #expect(Self.mutatedNames(kept).isEmpty)
        let changed = Self.scan(members, "var e = Endpoint(.items)\ne.kind = .users")
        #expect(Self.routes(changed) == ["GET ?"])
        #expect(Self.mutatedNames(changed) == [["kind"]])
    }

    @Test("상위 클래스의 이니셜라이저로 넘긴 경로 인자도 그 본문이 담은 속성까지 따라간다")
    func pathDelegatedToTheSuperclass() {
        let types = """
            class Base {
                var kind: Kind
                var route = Kind.items
                init(value: Kind) { kind = value }
            }
            final class Endpoint: Base {
                init(_ raw: Kind) { super.init(value: raw) }
            }
            """
        let result = Self.scan("", "let e = Endpoint(.items)\ne.kind = .users", types: types)
        #expect(Self.routes(result) == ["GET ?"])
        #expect(Self.mutatedNames(result) == [["kind"]])
        #expect(Self.routes(Self.scan("", "let e = Endpoint(.items)\ne.route = .users", types: types)) == ["GET /items"])
    }

    @Test("대상 이니셜라이저가 소스에 없으면 넘긴 레이블과 매개변수 이름을 속성 이름으로 본다")
    func unseenDelegationTargetFallsBackToTheLabel() {
        // 멤버와이즈 이니셜라이저의 레이블은 속성 이름이다. 그 호출의 경로는 시그니처를 다 보지 못해 확정하지 않으므로
        // 속성 이름만 견준다.
        let surface = HTTPRouteCallScanner.declarations(source: """
            struct Endpoint {
                var kind: Kind
                var route = Kind.items
            }
            extension Endpoint {
                init(_ raw: Kind) { self.init(kind: raw) }
                init(plain: Kind) {}
            }
            """)
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .constructor, owner: "Endpoint", name: "init", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
        let stored = { (labels: [String?]) in
            surface.candidates(of: wrapper).viable(labels, trailingClosures: 0).map {
                surface.storedProperties(of: $0, at: 0)
            }
        }
        #expect(stored([nil]).map(\.guessed) == [["kind", "raw"]])
        #expect(stored(["plain"]).map(\.guessed) == [["plain"]])
        #expect(stored([nil]).map(\.proven) == [[]])
        #expect(stored([nil]).map(\.isComplete) == [true])
    }

    @Test("레이블이 같은 대상이 여럿이면 모든 대상이 담은 속성을 경로 속성으로 본다")
    func ambiguousDelegationTargetsNameEveryProperty() {
        let members = """
            init(_ raw: Kind) { self.init(value: raw) }
            init(value: Kind) { kind = value; route = .items; backup = .items }
            init(value: Kind?) { route = value ?? .items; kind = .items; backup = .items }
            """
        for property in ["kind", "route"] {
            let result = Self.scan(members, "var e = Endpoint(.items)\ne.\(property) = .users")
            #expect(Self.routes(result) == ["GET ?"], "\(property)")
            #expect(Self.mutatedNames(result) == [[property]], "\(property)")
        }
        #expect(Self.routes(Self.scan(members, "var e = Endpoint(.items)\ne.backup = .users")) == ["GET /items"])
    }

    @Test("서로를 부르는 이니셜라이저나 한도를 넘는 위임이면 어느 속성을 바꿔도 경로를 확정하지 않는다")
    func unfollowableDelegationBlocksEveryMutation() {
        let cycle = "init(_ raw: Kind) { self.init(value: raw) }\ninit(value: Kind) { self.init(value) }"
        // 한도는 이니셜라이저 여덟 개다. 아홉째의 본문은 읽지 않는다.
        let steps = (1 ... 8).map { "init(s\($0): Kind) { self.init(s\($0 + 1): s\($0)) }" }.joined(separator: "\n")
        let long = "init(_ raw: Kind) { self.init(s2: raw) }\n\(steps.split(separator: "\n").dropFirst().joined(separator: "\n"))\n"
            + "init(s9: Kind) { kind = s9; route = .items; backup = .items }"
        for members in [cycle, long] {
            for (property, value) in [("retries", "3"), ("backup", ".users")] {
                let result = Self.scan(members, "var e = Endpoint(.items)\ne.\(property) = \(value)")
                #expect(Self.routes(result) == ["GET ?"], "\(members) \(property)")
                #expect(Self.mutatedNames(result) == [[property]], "\(members) \(property)")
            }
            // 바꾸지 않은 값의 경로는 그대로다.
            #expect(Self.routes(Self.scan(members, "let e = Endpoint(.items)\n_ = e.retries")) == ["GET /items"])
        }
        // 한도 안의 사슬은 끝까지 따라가 담은 속성만 본다.
        let short = "init(_ raw: Kind) { self.init(s8: raw) }\ninit(s8: Kind) { self.init(s9: s8) }\n"
            + "init(s9: Kind) { kind = s9; route = .items; backup = .items }"
        #expect(Self.routes(Self.scan(short, "var e = Endpoint(.items)\ne.retries = 3")) == ["GET /items"])
    }
}
