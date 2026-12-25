import CartographCore
@testable import CartographSyntax
import Testing

/// 수신자 `client.send(…)`·`session.request(…)` 의 타입을 그 자리에서 보이는 선언으로만 증명하는지.
///
/// 파일의 다른 함수가 같은 이름에 붙인 타입 표기를 빌려 오면, 표기가 한 번 나온 파일의 무관한 호출이 모두
/// HTTP 호출이 된다. 반대로 스코프 안에서 증명되는 수신자는 계속 읽어야 한다.
@Suite("HTTP 수신자 타입의 어휘 스코프")
struct HTTPReceiverScopeTests {
    private static let wrapper = HTTPWrapperDeclaration(
        language: "swift", kind: .function, owner: "APIClient", name: "send", methodArg: nil,
        pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
    )

    private static let types = """
        struct APIClient {
            func send(_ path: String) {}
            static func make() -> APIClient { APIClient() }
        }
        struct LocalBus { func send(_ topic: String) {} }
        func makeBus() -> LocalBus { LocalBus() }
        func run(_ body: () -> Void) {}
        func each(_ body: (LocalBus) -> Void) {}

        """

    private static func scan(_ body: String, wrappers: [HTTPWrapperDeclaration] = [wrapper]) -> RouteCallScanResult {
        let source = types + body
        let surface = HTTPRouteCallScanner.declarations(source: source, path: "/p/App.swift")
        return HTTPRouteCallScanner(wrappers: wrappers, surface: surface).scan(source: source, path: "/p/App.swift")
    }

    /// 여러 파일의 표면을 합친 뒤 파일마다 훑은 사실의 채널. `routes` 가 프로젝트를 읽는 순서와 같다.
    private static func channels(files: [String], wrappers: [HTTPWrapperDeclaration] = [wrapper]) -> [String] {
        let paths = files.indices.map { "/p/File\($0).swift" }
        var surface = HTTPDeclarationSurface()
        for (source, path) in zip(files, paths) { surface.merge(HTTPRouteCallScanner.declarations(source: source, path: path)) }
        let scanner = HTTPRouteCallScanner(wrappers: wrappers, surface: surface)
        return zip(files, paths).flatMap { channels(scanner.scan(source: $0, path: $1)) }
    }

    private static func channels(_ result: RouteCallScanResult) -> [String] {
        result.calls.map(\.fact).map { $0.channel ?? "dynamic" }
    }

    /// 파일 어딘가에 `client: APIClient` 가 한 번 나오게 하는 함수. 예전에는 이 표기가 파일 전체의 `client` 를 증명했다.
    private static let annotatedElsewhere = """
        func annotatedElsewhere(client: APIClient) { client.send("/control") }

        """

    @Test("다른 함수의 타입 표기는 표기 없는 지역 값·클로저 인자·조건 바인딩의 타입이 아니다")
    func annotationInAnotherFunctionDoesNotTypeUnrelatedReceivers() {
        let result = Self.scan(Self.annotatedElsewhere + """
            func local() {
                let client = makeBus()
                client.send("/local")
            }
            func constructed() {
                let client = LocalBus()
                client.send("/constructed")
            }
            func closure() {
                each { client in client.send("/closure") }
            }
            func bound(bus: LocalBus?) {
                if let client = bus { client.send("/bound") }
                guard let client = bus else { return }
                client.send("/guarded")
            }
            func looped(buses: [LocalBus]) {
                for client in buses { client.send("/looped") }
            }
            struct Screen {
                func nested() {
                    let client = makeBus()
                    run { client.send("/nested") }
                }
            }
            """)
        // 대조군인 `annotatedElsewhere` 의 호출만 사실이다.
        #expect(Self.channels(result) == ["/control"])
    }

    @Test("그 자리에서 보이는 지역 선언이 타입을 증명하면 래퍼 호출로 읽는다")
    func lexicallyProvenLocalReceiversStillMatch() {
        let result = Self.scan("""
            func parameter(client: APIClient) { client.send("/parameter") }
            func annotated() {
                let client: APIClient = .make()
                client.send("/annotated")
            }
            func constructed() {
                let client = APIClient()
                client.send("/constructed")
            }
            func closure() {
                let work = { (client: APIClient) in client.send("/closure") }
                _ = work
            }
            func captured(client: APIClient) {
                run { client.send("/captured") }
            }
            func unwrapped(client: APIClient?) {
                if let client { client.send("/shorthand") }
                guard let client = client else { return }
                client.send("/guarded")
            }
            """)
        #expect(Self.channels(result) == [
            "/parameter", "/annotated", "/constructed", "/closure", "/captured", "/shorthand", "/guarded",
        ])
        #expect(result.counts.unprovenReceiverSites.isEmpty)
    }

    @Test("가장 가까운 지역 선언이 프로퍼티를 가리면 프로퍼티의 타입으로 넘어가지 않고, self 로 쓰면 프로퍼티다")
    func nearestLocalDeclarationShadowsTheMemberProperty() {
        let result = Self.scan("""
            struct Screen {
                let client: APIClient
                var optional: APIClient?
                func member() {
                    client.send("/member")
                    self.client.send("/self")
                }
                func shadowed() {
                    let client = makeBus()
                    client.send("/shadowed")
                    self.client.send("/self-beside-local")
                }
                func parameter(client: LocalBus) {
                    client.send("/parameter")
                }
                func closure() {
                    each { client in client.send("/closure") }
                    run { client.send("/captured-member") }
                }
                func unwrapped() {
                    guard let optional = self.optional else { return }
                    optional.send("/unwrapped")
                }
            }
            """)
        #expect(Self.channels(result) == ["/member", "/self", "/self-beside-local", "/captured-member", "/unwrapped"])
    }

    @Test("파일 최상위에서 표기한 모듈 값은 지역 선언과 프로퍼티가 가리지 않을 때만 그 타입이다")
    func annotatedModuleValueAppliesOnlyWhenNothingShadowsIt() {
        let result = Self.scan("""
            let shared: APIClient = .make()
            func free() { shared.send("/free") }
            func shadowed() {
                let shared = makeBus()
                shared.send("/shadowed")
            }
            struct Uses {
                func load() { shared.send("/inside-type") }
            }
            struct Redeclares {
                let shared = makeBus()
                func load() { shared.send("/redeclared") }
            }
            """)
        #expect(Self.channels(result) == ["/free", "/inside-type"])
    }

    @Test("증명하지 못한 수신자는 사실 없이 한계로 센다")
    func unprovenReceiverIsCountedNotEmitted() {
        let result = Self.scan(Self.annotatedElsewhere + """
            func closure() {
                each { client in client.send("/closure") }
            }
            """)
        #expect(Self.channels(result) == ["/control"])
        #expect(result.counts.unprovenReceiverSites.map(\.declaration) == ["closure()"])
    }

    @Test("Alamofire Session 판정도 다른 함수의 session 표기를 빌리지 않는다")
    func alamofireSessionIsProvenLexically() {
        let result = Self.scan("""
            import Alamofire
            struct Cache { func request(_ key: String) {} }
            func typed(session: Session) {
                session.request("https://api.example.com/typed")
            }
            func constructed() {
                let session = Session()
                session.request("https://api.example.com/constructed")
            }
            func unrelated() {
                let session = Cache()
                session.request("https://api.example.com/unrelated")
            }
            func closure(caches: [Cache]) {
                caches.forEach { session in session.request("https://api.example.com/closure") }
            }
            """, wrappers: [])
        #expect(Self.channels(result) == ["/typed", "/constructed"])
    }

    // MARK: 멤버와 모듈 값의 순서

    @Test("다른 파일에 선언한 프로퍼티가 이 파일의 같은 이름 모듈 값보다 먼저다")
    func memberDeclaredInAnotherFileComesBeforeTheModuleValue() {
        let declarations = """
            struct APIClient { func send(_ path: String) {} }
            struct LocalBus { func send(_ topic: String) {} }
            struct Screen { let client: LocalBus }
            struct Good { let bus: APIClient }
            """
        let calls = """
            let client = APIClient()
            let bus = LocalBus()
            extension Screen {
                func load() {
                    client.send("/bare")
                    self.client.send("/explicit")
                }
            }
            extension Good {
                func load() {
                    bus.send("/ok-bare")
                    self.bus.send("/ok-explicit")
                }
            }
            func free() {
                client.send("/module-value")
                bus.send("/module-bus")
            }
            struct Plain {
                func load() {
                    client.send("/inside-plain")
                    self.client.send("/self-is-not-a-module-value")
                }
            }
            """
        // 어느 파일을 먼저 읽어도 같다.
        #expect(Self.channels(files: [declarations, calls]) == ["/ok-bare", "/ok-explicit", "/module-value", "/inside-plain"])
        #expect(Self.channels(files: [calls, declarations]) == ["/ok-bare", "/ok-explicit", "/module-value", "/inside-plain"])
    }

    @Test("적어 둔 타입이 초기식의 하위 클래스 생성자보다 먼저다")
    func annotationWinsOverTheSubclassConstructor() {
        let result = HTTPRouteCallScanner(wrappers: [Self.wrapper]).scan(source: """
            class APIClient { func send(_ path: String) {} }
            final class MyClient: APIClient {}
            let client: APIClient = MyClient()
            let narrowed = MyClient()
            struct Screen {
                let client: APIClient = MyClient()
                func load() {
                    client.send("/member")
                    self.client.send("/self")
                }
            }
            func free() { client.send("/module-value") }
            func local() {
                let client: APIClient = MyClient()
                client.send("/local")
            }
            func subclass() { narrowed.send("/subclass") }
            """, path: "/p/App.swift")
        // 표기 없이 하위 클래스로 만든 값은 지금처럼 래퍼 소유 타입이라고 증명하지 못한다.
        #expect(Self.channels(result) == ["/member", "/self", "/module-value", "/local"])
    }

    @Test("프로토콜의 요구사항은 모듈 값의 타입 표기가 아니다")
    func protocolRequirementIsNotAModuleValue() {
        let result = Self.scan("""
            protocol HasClient { var client: APIClient { get } }
            let client = makeBus()
            func free() { client.send("/bus") }
            struct Uses {
                func load() { client.send("/bus-inside-type") }
            }
            struct Conformer: HasClient {
                let client: APIClient
                func load() { client.send("/conformer") }
            }
            extension HasClient {
                func load() { client.send("/requirement") }
            }
            """)
        #expect(Self.channels(result) == ["/conformer", "/requirement"])
    }

    @Test("안쪽 타입이 선언한 이름은 타입을 몰라도 바깥 타입의 같은 이름으로 넘어가지 않는다")
    func innerDeclarationStopsTheOutwardLookup() {
        let result = Self.scan("""
            let shared: APIClient = .make()
            struct Outer {
                let client: APIClient
                let shared = makeBus()
                func load() {
                    client.send("/outer")
                    shared.send("/member-hides-module-value")
                }
                struct Inner {
                    let client = makeBus()
                    func load() {
                        client.send("/inner-bare")
                        self.client.send("/inner")
                    }
                }
                struct Typed {
                    let client = APIClient()
                    func load() { self.client.send("/inner-constructed") }
                }
            }
            """)
        #expect(Self.channels(result) == ["/outer", "/inner-constructed"])
    }

    @Test("Alamofire Session 판정도 다른 파일의 프로퍼티를 모듈 값보다 먼저 본다")
    func alamofireSessionPrefersTheMemberDeclaredElsewhere() {
        let declarations = """
            import Alamofire
            struct Cache { func request(_ key: String) {} }
            struct Screen { let session: Cache }
            struct Good { let session: Session }
            protocol HasSession { var store: Session { get } }
            """
        let calls = """
            import Alamofire
            let session = Session()
            let store = Cache()
            extension Screen {
                func load() {
                    session.request("https://api.example.com/bare")
                    self.session.request("https://api.example.com/explicit")
                }
            }
            extension Good {
                func load() {
                    session.request("https://api.example.com/ok-bare")
                    self.session.request("https://api.example.com/ok-explicit")
                }
            }
            func free() {
                session.request("https://api.example.com/module-value")
                store.request("https://api.example.com/requirement-is-not-a-value")
            }
            """
        #expect(Self.channels(files: [declarations, calls], wrappers: []) == ["/ok-bare", "/ok-explicit", "/module-value"])
    }

    // MARK: 물려받은 멤버

    /// `APIClient` 와 `LocalBus` 는 같은 이름의 `send` 를 가진다. 래퍼는 `APIClient.send` 뿐이다.
    private static let clients = """
        struct APIClient { func send(_ path: String) {} }
        struct LocalBus { func send(_ topic: String) {} }

        """

    @Test("중첩 타입이 물려받은 프로퍼티가 바깥 타입의 같은 이름보다 먼저다", arguments: [true, false])
    func inheritedMemberComesBeforeTheOuterTypeProperty(inherits: Bool) {
        // `Screen` 의 `client` 는 `LocalBus`, `bus` 는 `APIClient` 다. 물려받았든 본문에 적었든 같다.
        let members = "let client = LocalBus()\n    let bus = APIClient()"
        let declarations = Self.clients + """
            class Base {
                \(inherits ? members : "")
            }
            struct Outer {
                let client = APIClient()
                let bus = LocalBus()
                final class Screen: Base {
                    \(inherits ? "" : members)
                }
            }
            """
        let calls = """
            extension Outer.Screen {
                func load() {
                    client.send("/bus")
                    self.client.send("/bus-self")
                    bus.send("/http")
                    self.bus.send("/http-self")
                }
            }
            """
        #expect(Self.channels(files: [declarations, calls]) == ["/http", "/http-self"])
        #expect(Self.channels(files: [calls, declarations]) == ["/http", "/http-self"])
    }

    @Test("self 로 한정한 수신자는 바깥 타입의 프로퍼티로 읽지 않는다")
    func selfQualifiedReceiverNeverReadsTheOuterType() {
        let result = Self.scan("""
            struct Outer {
                static let client = APIClient()
                final class Screen {
                    func load() {
                        client.send("/outer-static")
                        self.client.send("/self-is-this-instance")
                    }
                }
            }
            """)
        #expect(Self.channels(result) == ["/outer-static"])
    }

    @Test("상위 타입을 다 보지 못했거나 어느 것인지 모르면 바깥 타입과 모듈 값으로 넘어가지 않는다")
    func unknownSupertypesStopTheLookup() {
        let result = Self.scan("""
            let bus = APIClient()
            enum First { class Shared { let client = LocalBus() } }
            enum Second { class Shared { let client = APIClient() } }
            struct Outer {
                static let client = APIClient()
                final class Plain {
                    func load() {
                        client.send("/outer-static")
                        bus.send("/module-value")
                    }
                }
                // `RemoteBase` 는 소스에 없다. 거기서 `client` 나 `bus` 를 물려받았을 수 있다.
                final class Remote: RemoteBase {
                    func load() {
                        client.send("/maybe-inherited")
                        self.client.send("/maybe-inherited-self")
                        bus.send("/maybe-inherited-bus")
                    }
                }
                // `Shared` 라는 이름의 타입이 둘이다.
                final class Ambiguous: Shared {
                    func load() {
                        client.send("/ambiguous")
                        self.client.send("/ambiguous-self")
                    }
                }
            }
            """)
        #expect(Self.channels(result) == ["/outer-static", "/module-value"])
    }

    @Test("상위 타입에 별칭이 끼면 이름이 같은 다른 타입의 프로퍼티를 물려받았다고 읽지 않는다", arguments: [true, false])
    func aliasedSupertypeStopsBeforeInheritedCandidates(isAliased: Bool) {
        // `Outer` 안에서 `Base` 는 `LocalBase` 다. 파일 최상위의 `class Base` 는 `Screen` 과 관계없다.
        let declarations = Self.clients + """
            class Base { let client = APIClient() }
            class LocalBase { let client = LocalBus() }
            struct Outer {
                \(isAliased ? "typealias Base = LocalBase" : "")
                final class Screen: Base {}
            }
            """
        let calls = """
            extension Outer.Screen {
                func load() {
                    client.send("/event")
                    self.client.send("/event-self")
                }
            }
            """
        let expected = isAliased ? [] : ["/event", "/event-self"]
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
    }

    @Test("소스 밖의 상위 클래스가 있으면 함께 준수한 프로토콜의 프로퍼티를 믿지 않는다", arguments: [true, false])
    func externalSuperclassStopsBeforeProtocolCandidates(hasExternalSuperclass: Bool) {
        // `RemoteBase` 는 소스에 없다. 거기에 `client` 가 있으면 프로토콜 익스텐션의 것보다 먼저다.
        let declarations = Self.clients + """
            protocol ProvidesClient {}
            extension ProvidesClient { var client: APIClient { APIClient() } }
            final class Screen: \(hasExternalSuperclass ? "RemoteBase, " : "")ProvidesClient {}
            """
        let calls = """
            extension Screen {
                func load() {
                    client.send("/event")
                    self.client.send("/event-self")
                }
            }
            """
        let expected = hasExternalSuperclass ? [] : ["/event", "/event-self"]
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
    }

    // MARK: 접근 수준

    @Test(
        "쓰는 자리에서 볼 수 없는 상위 클래스의 프로퍼티는 모듈 값을 가리지 않는다",
        arguments: ["private", "fileprivate", "private(set)", ""], [true, false]
    )
    func inaccessibleInheritedMemberDoesNotShadowTheModuleValue(access: String, inheritsWrapper: Bool) {
        let (inherited, global) = inheritsWrapper ? ("APIClient", "LocalBus") : ("LocalBus", "APIClient")
        let declarations = Self.clients + """
            class Base { \(access) var client = \(inherited)() }
            final class Screen: Base {}
            """
        let calls = """
            let client = \(global)()
            extension Screen {
                func load() {
                    client.send("/event")
                    self.client.send("/event-self")
                }
            }
            """
        // 읽을 수 있으면 물려받은 것이 모듈 값을 가린다. 못 읽으면 한정 없는 이름만 모듈 값이고 `self.` 는 아니다.
        let isReadable = access.isEmpty || access == "private(set)"
        let expected: [String] = if isReadable { inheritsWrapper ? ["/event", "/event-self"] : [] } else {
            inheritsWrapper ? [] : ["/event"]
        }
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
    }

    @Test("다른 경로 표기로 다시 훑어도 같은 파일의 private 프로퍼티와 함수를 본다")
    func rescanUnderAnotherPathSpellingKeepsFileScopedAccess() {
        let source = Self.clients + """
            private func APIClient(hidden: Int) -> LocalBus { LocalBus() }
            final class Screen {
                private let client = APIClient()
                func load() {
                    client.send("/private-property")
                    let bus = APIClient(hidden: 1)
                    bus.send("/private-function")
                }
            }
            """
        // `routes` 는 값 흐름을 푼 뒤 실제 경로로 다시 훑는다. 표면은 처음 합친 경로를 적어 두었다.
        let surface = HTTPRouteCallScanner.declarations(source: source, path: "/link/App.swift")
        let scanner = HTTPRouteCallScanner(wrappers: [Self.wrapper], surface: surface)
        let rescan = scanner.scan(source: source, path: "/real/App.swift", declaredPath: "/link/App.swift")
        #expect(Self.channels(rescan) == ["/private-property"])
    }

    @Test("같은 파일의 하위 클래스는 fileprivate 프로퍼티만 물려받고, private 은 중첩 타입과 같은 파일의 익스텐션만 본다")
    func accessIsJudgedFromTheFileAndTypeOfTheUse() {
        let sameFile = Self.clients + """
            let hidden = LocalBus()
            let extended = LocalBus()
            class Base {
                fileprivate let shared = APIClient()
                private let hidden = APIClient()
                private let nested = APIClient()
                final class Inner {
                    func load() { nested.send("/private-from-nested") }
                }
            }
            final class Screen: Base {
                private let own = APIClient()
                func load() {
                    shared.send("/fileprivate-same-file")
                    hidden.send("/private-in-superclass")
                }
            }
            extension Screen {
                func more() { own.send("/private-same-file-extension") }
            }
            private extension Base {
                var extended: APIClient { APIClient() }
            }
            extension Screen {
                func viaExtension() { extended.send("/fileprivate-extension-same-file") }
            }
            """
        let otherFile = """
            let own = LocalBus()
            let extended = LocalBus()
            extension Screen {
                func elsewhere() {
                    own.send("/private-other-file")
                    extended.send("/fileprivate-extension-other-file")
                }
            }
            """
        let expected = [
            "/private-from-nested", "/fileprivate-same-file", "/private-same-file-extension",
            "/fileprivate-extension-same-file",
        ]
        #expect(Self.channels(files: [sameFile, otherFile]) == expected)
    }

    @Test("멤버에 적은 접근 수준이 비공개 익스텐션의 기본값보다 먼저다", arguments: ["internal", "package", "public", ""])
    func explicitMemberAccessComesBeforeTheExtensionDefault(access: String) {
        // `private extension` 의 멤버는 적지 않으면 파일 안에서만 보인다. `internal` 을 적으면 다른 파일에서도 보인다.
        let declarations = Self.clients + """
            class Base {}
            private extension Base {
                \(access) var client: LocalBus { LocalBus() }
            }
            final class Screen: Base {}
            """
        let calls = """
            let client = APIClient()
            extension Screen {
                func load() { client.send("/event") }
            }
            """
        let expected = access.isEmpty ? ["/event"] : []
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
    }

    // MARK: 생성자처럼 보이는 함수

    @Test("대문자로 시작하는 팩터리 함수의 이름은 프로퍼티의 타입이 아니다")
    func uppercaseFactoryFunctionIsNotAConstructor() {
        let declarations = Self.clients + """
            struct Factory {
                static func APIClient() -> LocalBus { LocalBus() }
                static func make() -> Factory { Factory() }
            }
            struct Screen { let client = Factory.APIClient() }
            struct Constructed { let client = APIClient() }
            struct Explicit { let client = APIClient.init() }
            struct Mixed {
                static func APIClient() -> LocalBus { LocalBus() }
                static let own = APIClient()
                static let qualified = Self.APIClient()
            }
            let shared = Factory.APIClient()
            """
        let calls = """
            extension Screen {
                func load() {
                    client.send("/bus")
                    self.client.send("/bus-self")
                }
            }
            extension Constructed {
                func load() { client.send("/constructed") }
            }
            extension Explicit {
                func load() { self.client.send("/explicit-init") }
            }
            extension Mixed {
                func load() {
                    own.send("/own-function-bare")
                    qualified.send("/self-function")
                }
            }
            """
        #expect(Self.channels(files: [declarations, calls]) == ["/constructed", "/explicit-init"])
        #expect(Self.channels(files: [calls, declarations]) == ["/constructed", "/explicit-init"])
        // 모듈 값도 같다. 모듈 값은 선언한 파일 안에서만 읽는다.
        let global = declarations + "\nfunc free() { shared.send(\"/global-factory\") }"
        #expect(Self.channels(files: [global]).isEmpty)
    }

    @Test("다른 네임스페이스의 같은 이름 함수는 생성자 호출을 가리지 않는다", arguments: ["_ n: Int", ""])
    func functionInAnotherNamespaceDoesNotHideTheConstructor(parameters: String) {
        // `Screen` 에서 `Env` 는 최상위의 `Env` 다. `Other.Env` 는 보이지 않는다.
        let declarations = """
            enum Env {
                struct APIClient { func send(_ path: String) {} }
            }
            struct LocalBus { func send(_ topic: String) {} }
            enum Other {
                struct Env { static func APIClient(\(parameters)) -> LocalBus { LocalBus() } }
                struct Inside { let client = Env.APIClient(\(parameters.isEmpty ? "" : "1")) }
            }
            struct Screen { let client = Env.APIClient() }
            struct Explicit { let client = Env.APIClient.init() }
            """
        let calls = """
            extension Screen {
                func load() {
                    client.send("/http")
                    self.client.send("/http-self")
                }
            }
            extension Explicit {
                func load() { client.send("/explicit-init") }
            }
            extension Other.Inside {
                func load() { client.send("/nearest-namespace-function") }
            }
            """
        #expect(Self.channels(files: [declarations, calls]) == ["/http", "/http-self", "/explicit-init"])
        #expect(Self.channels(files: [calls, declarations]) == ["/http", "/http-self", "/explicit-init"])
    }

    @Test("이 호출의 레이블과 인자 수로 부를 수 있고 부르는 자리에서 보이는 함수만 팩터리다")
    func onlyCallableVisibleFunctionsAreFactories() {
        let declarations = Self.clients + """
            func APIClient(retries: Int) -> LocalBus { LocalBus() }
            private func APIClient(hidden: Int) -> LocalBus { LocalBus() }
            struct Screen {
                let plain = APIClient()
                let retried = APIClient(retries: 2)
                let hidden = APIClient(hidden: 1)
                func load() {
                    plain.send("/constructor")
                    retried.send("/function-by-label")
                    hidden.send("/private-function-same-file")
                }
            }
            """
        // 다른 파일의 `private` 함수는 여기서 부를 수 없다. 소스의 `APIClient` 에 그 이니셜라이저가 없어도 함수는 아니다.
        let otherFile = """
            struct Elsewhere {
                let other = APIClient(hidden: 1)
                func load() { other.send("/private-function-other-file") }
            }
            """
        #expect(Self.channels(files: [declarations, otherFile]) == ["/constructor", "/private-function-other-file"])
    }

    @Test("지역 변수의 초기식도 팩터리 함수면 타입으로 읽지 않는다")
    func localInitializerCallingAFactoryIsNotAConstructor() {
        let source = Self.clients + """
            struct Factory { static func APIClient() -> LocalBus { LocalBus() } }
            func load() {
                let client = Factory.APIClient()
                client.send("/bus-local")
                let http = APIClient()
                http.send("/http")
                let explicit = APIClient.init()
                explicit.send("/http-init")
            }
            struct Mixed {
                static func APIClient() -> LocalBus { LocalBus() }
                static func run() {
                    let own = APIClient()
                    own.send("/own-function")
                    let qualified = Self.APIClient()
                    qualified.send("/self-function")
                }
            }
            """
        #expect(Self.channels(files: [source]) == ["/http", "/http-init"])
    }

    @Test("상속한 팩터리 함수도 프로퍼티·모듈 값·지역 변수에서 타입이 아니다", arguments: [true, false])
    func inheritedFactoryFunctionIsNotAConstructor(inherits: Bool) {
        let factory = "static func APIClient() -> LocalBus { LocalBus() }"
        let declarations = Self.clients + """
            class Provider { \(inherits ? factory : "") }
            final class Factory: Provider { \(inherits ? "" : factory) }
            struct Screen { let client = Factory.APIClient() }
            struct Constructed { let client = APIClient() }
            let shared = Factory.APIClient()
            func free() {
                shared.send("/global-factory")
                let local = Factory.APIClient()
                local.send("/local-factory")
            }
            final class Sub: Provider {
                static func run() {
                    let own = \(inherits ? "APIClient()" : "Factory.APIClient()")
                    own.send("/bare-in-subclass")
                    let qualified = \(inherits ? "Self.APIClient()" : "Factory.APIClient()")
                    qualified.send("/self-in-subclass")
                }
            }
            """
        let calls = """
            extension Screen {
                func load() {
                    client.send("/bus")
                    self.client.send("/bus-self")
                }
            }
            extension Constructed {
                func load() { client.send("/constructed") }
            }
            """
        #expect(Self.channels(files: [declarations, calls]) == ["/constructed"])
        #expect(Self.channels(files: [calls, declarations]) == ["/constructed"])
    }

    @Test(
        "부르는 자리에서 볼 수 없는 중첩 타입은 한정자가 아니고, 바깥의 같은 이름이 한정자다",
        arguments: ["private", "fileprivate", ""]
    )
    func inaccessibleNestedTypeIsNotTheQualifier(access: String) {
        // `Screen.Env.APIClient()` 는 생성자고 최상위의 `Env.APIClient()` 는 `LocalBus` 를 주는 함수다.
        let nested = "\(access) enum Env { struct APIClient { func send(_ path: String) {} } }"
        // 값의 타입이 비공개면 그 값을 담은 프로퍼티도 같은 수준이어야 Swift 가 받는다.
        let uses = { (clientAccess: String) in
            """
            \(clientAccess) static let client = Env.APIClient()
                static func load() {
                    client.send("/event")
                    let local = Env.APIClient()
                    local.send("/event-local")
                }
            """
        }
        let factory = "struct LocalBus { func send(_ topic: String) {} }\n"
            + "struct Env { static func APIClient() -> LocalBus { LocalBus() } }\n"
        // 다른 파일의 익스텐션은 `private`·`fileprivate` 중첩 타입을 보지 못한다.
        let declarations = factory + "struct Screen { \(nested) }"
        let calls = "extension Screen {\n    \(uses(""))\n}"
        let expected = access.isEmpty ? ["/event", "/event-local"] : []
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
        // 같은 파일이면 어느 접근 수준이든 중첩 타입이 보인다.
        let sameFile = factory + "struct Screen {\n    \(nested)\n    \(uses(access))\n}"
        #expect(Self.channels(files: [sameFile]) == ["/event", "/event-local"])
    }

    @Test(
        "상위 타입에 중첩한 타입도 한정자의 다음 이름으로 찾는다",
        arguments: ["Factory.Env", "Provider.Env"], [true, false]
    )
    func nestedTypeInheritedFromASupertypeQualifiesTheCall(qualifier: String, isFactory: Bool) {
        // `Factory.Env` 는 `Provider.Env` 다. 거기의 `APIClient` 가 함수면 타입이 아니고, 타입이면 생성자다.
        let member = isFactory
            ? "static func APIClient() -> LocalBus { LocalBus() }"
            : "struct APIClient { func send(_ path: String) {} }"
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            class Provider {
                enum Env { \(member) }
            }
            final class Factory: Provider {}
            struct Screen { let client = \(qualifier).APIClient() }
            """
        let calls = """
            extension Screen {
                func load() {
                    client.send("/event")
                    self.client.send("/event-self")
                    let local = \(qualifier).APIClient()
                    local.send("/event-local")
                }
            }
            """
        let expected = isFactory ? [] : ["/event", "/event-self", "/event-local"]
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
    }

    @Test(
        "상속 절에 적은 경로가 상위 타입을 고른다. 이름이 같은 다른 타입의 중첩 타입은 한정자가 아니다",
        arguments: ["Alpha", "Zeta"], [true, false]
    )
    func qualifiedSupertypePathSelectsTheNestedType(unrelated: String, inheritsFactory: Bool) {
        // `Factory.Env` 는 `Network.Provider.Env` 다. 무관한 `Provider` 의 이름이 앞서든 뒤서든 답은 같다.
        let factory = "static func APIClient() -> LocalBus { LocalBus() }"
        let constructor = "struct APIClient { func send(_ path: String) {} }"
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            enum \(unrelated) {
                class Provider {
                    enum Env { \(inheritsFactory ? constructor : factory) }
                }
            }
            enum Network {
                class Provider {
                    enum Env { \(inheritsFactory ? factory : constructor) }
                }
            }
            final class Factory: Network.Provider {}
            struct Screen { let client = Factory.Env.APIClient() }
            """
        let calls = """
            extension Screen {
                func load() {
                    client.send("/event")
                    self.client.send("/event-self")
                }
            }
            """
        let expected = inheritsFactory ? [] : ["/event", "/event-self"]
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
    }

    @Test(
        "이름 하나로 적은 상위 타입도 적은 자리에서 푼다. 끝이 같은 다른 타입의 중첩 타입을 고르지 않는다",
        arguments: ["Alpha", "Zeta"], [true, false]
    )
    func singleSupertypeNameIsResolvedWhereItIsWritten(unrelated: String, inheritsFactory: Bool) {
        // `Network` 안에서 적은 `Provider` 는 `Network.Provider` 다. 이름의 끝이 같은 `Alpha.Provider` 는 정렬에서
        // 앞서도 상위 타입이 아니다.
        let factory = "static func APIClient() -> LocalBus { LocalBus() }"
        let constructor = "struct APIClient { func send(_ path: String) {} }"
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            enum \(unrelated) {
                class Provider {
                    enum Env { \(inheritsFactory ? constructor : factory) }
                }
            }
            enum Network {
                class Provider {
                    enum Env {
                        \(inheritsFactory ? factory : constructor)
                    }
                }
                final class Factory: Provider {}
            }
            struct Screen { let client = Network.Factory.Env.APIClient() }
            """
        let calls = """
            extension Screen {
                func load() { client.send("/event") }
            }
            """
        let expected = inheritsFactory ? [] : ["/event"]
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
    }

    @Test(
        "상속 절의 경로는 첫 이름을 선언한 자리에서 풀고 나머지를 그 타입과 상위 타입에서 찾는다",
        arguments: ["class Network: Actual {}", "typealias Network = Actual"], [true, false]
    )
    func inheritancePathIsNotMatchedByItsSuffix(network: String, inheritsFactory: Bool) {
        // `Factory: Network.Provider` 는 `Actual.Provider` 를 물려받는다. `Zeta.Network.Provider` 는 끝만 같다.
        let factory = "static func APIClient() -> LocalBus { LocalBus() }"
        let constructor = "struct APIClient { func send(_ path: String) {} }"
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            enum Zeta {
                enum Network {
                    class Provider {
                        enum Env { \(inheritsFactory ? constructor : factory) }
                    }
                }
            }
            class Actual {
                class Provider {
                    enum Env { \(inheritsFactory ? factory : constructor) }
                }
            }
            \(network)
            final class Factory: Network.Provider {}
            struct Screen { let client = Factory.Env.APIClient() }
            """
        let calls = """
            extension Screen {
                func load() {
                    client.send("/event")
                    self.client.send("/event-self")
                }
            }
            """
        // 별칭을 거친 경로는 증명하지 못한다. 그때는 어느 `Provider` 인지 모르므로 수신자도 모른다.
        let isProven = network.hasPrefix("class")
        let expected = isProven && !inheritsFactory ? ["/event", "/event-self"] : []
        #expect(Self.channels(files: [declarations, calls]) == expected)
        #expect(Self.channels(files: [calls, declarations]) == expected)
    }

    @Test(
        "상속 절의 경로를 그 절이 있는 파일에서 풀어야 한정자가 가리키는 중첩 타입이 맞다",
        arguments: ["private", "fileprivate", ""], [true, false]
    )
    func inheritancePathIsResolvedInItsFile(access: String, hidesConstructor: Bool) {
        // `Outer.Factory.Env` 는 `Factory` 가 물려받은 `Provider` 의 `Env` 다. 다른 파일의 익스텐션이 적은
        // `Network.Provider` 는 비공개 `Outer.Network` 가 아니라 최상위 `Network` 의 것이다.
        let factory = "static func APIClient() -> LocalBus { LocalBus() }"
        let constructor = "struct APIClient { func send(_ path: String) {} }"
        let hidden = """
            struct LocalBus { func send(_ topic: String) {} }
            struct Outer {
                \(access) enum Network {
                    class Provider {
                        enum Env { \(hidesConstructor ? constructor : factory) }
                    }
                }
            }

            """
        let visible = """
            enum Network {
                class Provider {
                    enum Env { \(hidesConstructor ? factory : constructor) }
                }
            }
            extension Outer {
                private final class Factory: Network.Provider {}
                static func load() {
                    let client = Factory.Env.APIClient()
                    client.send("/event")
                }
            }

            """
        // 안쪽 `Outer.Network` 를 고르면 `hidesConstructor` 일 때 생성자고, 최상위를 고르면 그 반대다.
        let picksHidden = access.isEmpty
        let expected = picksHidden == hidesConstructor ? ["/event"] : []
        #expect(Self.channels(files: [hidden, visible]) == expected)
        #expect(Self.channels(files: [visible, hidden]) == expected)
        // 같은 파일이면 어느 접근 수준이든 안쪽이 먼저다.
        #expect(Self.channels(files: [hidden + visible]) == (hidesConstructor ? ["/event"] : []))
    }

    @Test("익스텐션에만 적힌 이름은 상속한 중첩 타입을 가리지 않는다", arguments: [true, false], [true, false])
    func extensionNameDoesNotHideTheInheritedNestedType(inheritsFactory: Bool, isSeparateFile: Bool) {
        // `extension Network.Provider {}` 가 있어도 `Factory.Env` 는 `Actual.Provider.Env` 다.
        let member = inheritsFactory
            ? "static func APIClient() -> LocalBus { LocalBus() }"
            : "struct APIClient { func send(_ path: String) {} }"
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual {
                class Provider {
                    enum Env { \(member) }
                }
            }
            class Network: Actual {}
            final class Factory: Network.Provider {}
            struct Screen {
                let client = Factory.Env.APIClient()
                func load() {
                    client.send("/event")
                    let local = Network.Provider.Env.APIClient()
                    local.send("/event-local")
                }
            }

            """
        let extended = "extension Network.Provider {}\n"
        let files = isSeparateFile ? [declarations, extended] : [declarations + extended]
        let expected = inheritsFactory ? [] : ["/event", "/event-local"]
        #expect(Self.channels(files: files) == expected)
        #expect(Self.channels(files: files.reversed()) == expected)
    }

    @Test(
        "같은 타입을 다른 경로로 확장한 익스텐션이 선언한 함수도 그 타입의 팩터리다",
        arguments: ["Actual.Provider", "Network.Provider", "Factory"]
    )
    func functionDeclaredInAnExtensionUnderAnotherPathIsAFactory(qualifier: String) {
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            struct APIClient { func send(_ path: String) {} }
            class Actual {
                class Provider {}
            }
            class Network: Actual {}
            final class Factory: Network.Provider {}

            """
        let calls = """
            func load() {
                let made = \(qualifier).APIClient()
                made.send("/event")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        let extended = "extension Network.Provider {\n    static func APIClient() -> LocalBus { LocalBus() }\n}\n"
        #expect(Self.channels(files: [declarations + extended + calls]) == ["/constructed"])
        #expect(Self.channels(files: [declarations + calls, extended]) == ["/constructed"])
        #expect(Self.channels(files: [extended, declarations + calls]) == ["/constructed"])
    }

    @Test(
        "익스텐션 안에서 선언한 타입이 함수의 소유자여도 그 타입을 어느 경로로 적든 찾는다",
        arguments: ["Network.Provider", "Actual.Provider"], [true, false]
    )
    func ownerDeclaredInAnExtensionUnderAnotherPath(qualifier: String, isFactory: Bool) {
        // `Env` 의 주 선언은 `Network.Provider.Env` 에 기록된다. `Actual.Provider.Env` 로 적어도 같은 타입이다.
        let member = isFactory
            ? "static func APIClient() -> LocalBus { LocalBus() }"
            : "struct APIClient { func send(_ path: String) {} }"
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            class Network: Actual {}

            """
        let extended = "extension Network.Provider {\n    enum Env { \(member) }\n}\n"
        let calls = """
            func load() {
                let client = \(qualifier).Env.APIClient()
                client.send("/event")
            }

            """
        let expected = isFactory ? [] : ["/event"]
        #expect(Self.channels(files: [declarations + extended + calls]) == expected)
        #expect(Self.channels(files: [declarations + calls, extended]) == expected)
        #expect(Self.channels(files: [extended, declarations + calls]) == expected)
    }

    @Test(
        "익스텐션이 다른 경로로 채택한 프로토콜의 함수도 그 타입의 팩터리다",
        arguments: ["Network.Provider", "Actual.Provider"], [true, false]
    )
    func functionOfAProtocolAdoptedInAnExtensionUnderAnotherPath(qualifier: String, isDefaultImplementation: Bool) {
        // `extension Network.Provider: Service {}` 는 `Actual.Provider` 가 `Service` 를 따르게 한다.
        let factory = "static func APIClient() -> LocalBus { LocalBus() }"
        let service = isDefaultImplementation
            ? "protocol Service {}\nextension Service {\n    \(factory)\n}\n"
            : "protocol Service {\n    static func APIClient() -> LocalBus\n}\n"
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            struct APIClient { func send(_ path: String) {} }
            class Actual { class Provider {} }
            class Network: Actual {}
            \(service)
            """
        let adoption = isDefaultImplementation
            ? "extension Network.Provider: Service {}\n"
            : "extension Network.Provider: Service {\n    \(factory)\n}\n"
        let calls = """
            func load() {
                let made = \(qualifier).APIClient()
                made.send("/event")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        #expect(Self.channels(files: [declarations + adoption + calls]) == ["/constructed"])
        #expect(Self.channels(files: [declarations + calls, adoption]) == ["/constructed"])
        #expect(Self.channels(files: [adoption, declarations + calls]) == ["/constructed"])

        // 주 선언과 익스텐션의 상속 절을 합친다. 어느 사슬로 물어도 답이 같다.
        var surface = HTTPDeclarationSurface()
        surface.merge(HTTPRouteCallScanner.declarations(source: declarations, path: "/p/File0.swift"))
        surface.merge(HTTPRouteCallScanner.declarations(source: adoption, path: "/p/File1.swift"))
        // 익스텐션에 적힌 사슬은 그 타입 자신이고 상위 타입은 `Service` 하나다.
        for chain in ["Actual.Provider", "Network.Provider"] {
            #expect(surface.supertypes(of: chain).own.map(\.chain) == ["Actual.Provider", "Network.Provider"], "\(chain)")
            #expect(surface.supertypes(of: chain).chains.map(\.chain) == ["Service"], "\(chain)")
        }
        let written = HTTPDeclaredType("Network.Provider")
        #expect(surface.spellings(of: written).map(\.chain) == ["Actual.Provider", "Network.Provider"])
    }

    @Test(
        "다른 파일에서 볼 수 없는 이름을 거친 익스텐션도 그 파일에서 확장한 타입의 것이다",
        arguments: ["private", "fileprivate", ""]
    )
    func extensionThroughANameOnlyItsFileSees(access: String) {
        // `Network` 는 선언한 파일에서만 보인다. 그 이름으로 확장한 `Actual.Provider` 의 함수는 어디서나 부른다.
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            struct APIClient { func send(_ path: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider {
                static func APIClient() -> LocalBus { LocalBus() }
            }

            """
        let calls = """
            func load() {
                let made = Actual.Provider.APIClient()
                made.send("/event")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        #expect(Self.channels(files: [declarations, calls]) == ["/constructed"])
        #expect(Self.channels(files: [calls, declarations]) == ["/constructed"])
        #expect(Self.channels(files: [declarations + calls]) == ["/constructed"])
    }

    @Test(
        "같은 타입을 다른 경로로 확장한 익스텐션의 프로퍼티는 직접 선언이라 프로토콜의 같은 이름보다 먼저다",
        arguments: ["private", "fileprivate", ""],
        [["Network.Provider", "Actual.Provider"], ["Actual.Provider", "Network.Provider"]]
    )
    func propertyOfAnExtensionUnderAnotherPathComesBeforeTheProtocol(access: String, paths: [String]) {
        // 두 익스텐션은 같은 타입을 확장한다. `private` 도 같은 파일의 같은 타입에서는 보인다.
        let declarations = """
            struct APIClient { func send(_ path: String) {} }
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            class Network: Actual {}
            protocol Service {}
            extension Service {
                var client: APIClient { APIClient() }
            }
            extension \(paths[0]): Service {
                \(access) var client: LocalBus { LocalBus() }
            }

            """
        let calls = """
            extension \(paths[1]) {
                func load() {
                    client.send("/event")
                    self.client.send("/event-self")
                }
            }

            """
        #expect(Self.channels(files: [declarations + calls]).isEmpty)
        // 다른 파일에서는 파일에 한정된 프로퍼티가 보이지 않아 프로토콜의 것을 쓴다.
        let elsewhere = access.isEmpty ? [] : ["/event", "/event-self"]
        #expect(Self.channels(files: [declarations, calls]) == elsewhere)
        #expect(Self.channels(files: [calls, declarations]) == elsewhere)
    }

    @Test(
        "프로토콜이 준 함수뿐이면 그 타입에 중첩한 같은 이름의 타입을 만드는 호출이다",
        arguments: ["Network.Provider", "Actual.Provider"],
        [
            "struct APIClient { func send(_ path: String) {} }",
            "struct APIClient { init() {}; func send(_ path: String) {} }",
            "struct APIClient { init(retries: Int = 3) {}; func send(_ path: String) {} }",
            // 그 이름의 타입이 없으면 프로토콜의 함수를 부른 것이다.
            "struct Unrelated {}",
        ]
    )
    func nestedTypeComesBeforeAProtocolFactory(qualifier: String, nested: String) {
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual {
                class Provider {
                    \(nested)
                }
            }
            class Network: Actual {}
            protocol Service {}
            extension Service {
                static func APIClient() -> LocalBus { LocalBus() }
            }

            """
        let adoption = "extension Network.Provider: Service {}\n"
        let calls = """
            func load() {
                let client = \(qualifier).APIClient()
                client.send("/event")
            }

            """
        let expected = nested.hasPrefix("struct APIClient") ? ["/event"] : []
        #expect(Self.channels(files: [declarations + adoption + calls]) == expected)
        #expect(Self.channels(files: [declarations + calls, adoption]) == expected)
        #expect(Self.channels(files: [adoption, declarations + calls]) == expected)
    }

    @Test("파일마다 따로 선언한 비공개 타입은 그 파일의 상속 절만 따른다", arguments: ["private", "fileprivate"])
    func filePrivateDeclarationsOfOneNameAreSeparateTypes(access: String) {
        // 두 파일의 `Network` 는 다른 타입이다. `extension Network.Provider` 는 제 파일의 `Network: Actual` 로 푼다.
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            struct APIClient { func send(_ path: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider {
                static func APIClient() -> LocalBus { LocalBus() }
            }

            """
        let calls = """
            class Other { class Provider {} }
            \(access) class Network: Other {}
            func load() {
                let made = Actual.Provider.APIClient()
                made.send("/event")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        #expect(Self.channels(files: [declarations, calls]) == ["/constructed"])
        #expect(Self.channels(files: [calls, declarations]) == ["/constructed"])

        var surface = HTTPDeclarationSurface()
        surface.merge(HTTPRouteCallScanner.declarations(source: declarations, path: "/p/File0.swift"))
        surface.merge(HTTPRouteCallScanner.declarations(source: calls, path: "/p/File1.swift"))
        let first = surface.type("Network", seenFrom: "/p/File0.swift")
        let second = surface.type("Network", seenFrom: "/p/File1.swift")
        #expect(surface.supertypes(of: first).chains.map(\.chain) == ["Actual"])
        #expect(surface.supertypes(of: second).chains.map(\.chain) == ["Other"])
        // 어느 파일에서 보는지 모르면 두 선언을 가르지 못한다.
        #expect(surface.supertypes(of: "Network").chains.map(\.chain) == ["Actual", "Other"])
        let (actual, other) = (HTTPDeclaredType("Actual.Provider"), HTTPDeclaredType("Other.Provider"))
        #expect(surface.spellings(of: actual).map(\.chain) == ["Actual.Provider", "Network.Provider"])
        #expect(surface.spellings(of: other).map(\.chain) == ["Other.Provider"])
    }

    @Test(
        "별칭으로 적은 익스텐션의 함수도 그 이름의 타입이 가진 팩터리일 수 있다",
        arguments: [
            "typealias Network = Actual", "typealias Link = Actual\ntypealias Network = Link",
            "#if DEBUG\ntypealias Network = Actual\n#else\ntypealias Network = Actual\n#endif",
        ]
    )
    func functionOfAnAliasedExtensionMayBeAFactory(alias: String) {
        // 별칭 하나는 따라가 `Network.Provider` 를 `Actual.Provider` 로 읽는다. 별칭의 별칭과 `#if` 안의 별칭은
        // 따라가지 않는다. 그때도 `Actual.Provider` 의 익스텐션일 수 있으므로 생성자라고 확정하지 않는다.
        let source = """
            struct LocalBus { func send(_ topic: String) {} }
            struct APIClient { func send(_ path: String) {} }
            class Actual { class Provider {} }
            \(alias)
            extension Network.Provider {
                static func APIClient() -> LocalBus { LocalBus() }
            }
            func load() {
                let made = Actual.Provider.APIClient()
                made.send("/event")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        #expect(Self.channels(files: [source]) == ["/constructed"])
    }

    @Test(
        "한정자 맨 앞의 Self 는 지금 타입이고 나머지 이름은 그 타입에서 찾는다",
        arguments: ["Self.Env", "Env", "Actual.Provider.Env"].flatMap { qualifier in
            ["Actual.Provider", "Network.Provider"].map { [qualifier, $0] }
        }, [true, false]
    )
    func leadingSelfQualifierIsTheEnclosingType(site: [String], isFactory: Bool) {
        let (qualifier, caller) = (site[0], site[1])
        let member = isFactory
            ? "static func APIClient() -> LocalBus { LocalBus() }"
            : "struct APIClient { func send(_ path: String) {} }"
        let source = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            class Network: Actual {}
            extension Network.Provider {
                enum Env { \(member) }
            }
            extension \(caller) {
                static func load() {
                    let client = \(qualifier).APIClient()
                    client.send("/event")
                }
            }

            """
        #expect(Self.channels(files: [source]) == (isFactory ? [] : ["/event"]))
    }

    @Test(
        "같은 표기의 익스텐션이 파일마다 다른 타입을 확장하면 그 멤버는 제 파일에서 확장한 타입의 것이다",
        arguments: ["private", "fileprivate"], ["client", "self.client"]
    )
    func extensionMembersBelongToTheTypeTheirFileExtends(access: String, receiver: String) {
        // 첫 파일의 `extension Network.Provider` 는 `Actual.Provider` 를, 둘째 파일의 것은 `Other.Provider` 를 확장한다.
        let declarations = """
            struct APIClient { func send(_ path: String) {} }
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider {
                var client: APIClient { APIClient() }
            }

            """
        let calls = { (adoption: String) in
            """
            class Other { class Provider {} }
            \(access) class Network: Other {}
            protocol Service {}
            extension Service { var client: LocalBus { LocalBus() } }
            \(adoption)
            extension Other.Provider {
                func load() {
                    \(receiver).send("/event")
                }
            }
            extension Actual.Provider {
                func own() {
                    \(receiver).send("/own")
                }
            }

            """
        }
        let adoptions = [
            "extension Other.Provider: Service {}\nextension Network.Provider {}",
            "extension Other.Provider: Service {}\nextension Network.Provider { func unrelated() {} }",
            // 준수 선언도 그 파일에서 확장한 타입의 것이다.
            "extension Network.Provider: Service {}",
        ]
        for adoption in adoptions {
            // `Other.Provider` 의 `client` 는 프로토콜이 준 `LocalBus` 다. 같은 타입의 `internal` 멤버는 다른
            // 파일에서도 보인다.
            #expect(Self.channels(files: [declarations, calls(adoption)]) == ["/own"], "\(adoption)")
            #expect(Self.channels(files: [calls(adoption), declarations]) == ["/own"], "\(adoption)")

            var surface = HTTPDeclarationSurface()
            surface.merge(HTTPRouteCallScanner.declarations(source: declarations, path: "/p/File0.swift"))
            surface.merge(HTTPRouteCallScanner.declarations(source: calls(adoption), path: "/p/File1.swift"))
            let (first, second) = (HTTPDeclaredType("Actual.Provider"), HTTPDeclaredType("Other.Provider"))
            #expect(surface.declaredType(writtenAs: "Network.Provider", at: "/p/File0.swift") == .declared(first))
            #expect(surface.declaredType(writtenAs: "Network.Provider", at: "/p/File1.swift") == .declared(second))
            for (type, own, other) in [("Actual.Provider", 0, 1), ("Other.Provider", 1, 0)] {
                let spellings = surface.spellings(of: HTTPDeclaredType(type))
                #expect(spellings.map(\.chain) == [type, "Network.Provider"], "\(type)")
                guard let extended = spellings.last else { continue }
                #expect(surface.holds(extended, recordedAt: "/p/File\(own).swift"), "\(type)")
                #expect(!surface.holds(extended, recordedAt: "/p/File\(other).swift"), "\(type)")
            }
            #expect(surface.supertypes(of: "Actual.Provider").chains.isEmpty, "\(adoption)")
            #expect(surface.supertypes(of: "Other.Provider").chains.map(\.chain) == ["Service"], "\(adoption)")
        }
    }

    @Test(
        "다른 파일에서 같은 표기로 다른 타입을 확장한 익스텐션의 함수는 그 타입의 팩터리가 아니다",
        arguments: ["private", "fileprivate"]
    )
    func factoryOfAnotherTypesExtensionDoesNotHideTheConstructor(access: String) {
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider {
                static func APIClient() -> LocalBus { LocalBus() }
            }

            """
        let calls = """
            class Other {
                class Provider {
                    struct APIClient { func send(_ path: String) {} }
                }
            }
            \(access) class Network: Other {}
            extension Network.Provider {}
            func load() {
                let client = Other.Provider.APIClient()
                client.send("/event")
                let made = Actual.Provider.APIClient()
                made.send("/factory")
            }

            """
        // `Other.Provider.APIClient()` 는 중첩한 구조체를 만든다. 팩터리는 `Actual.Provider` 의 것이다.
        #expect(Self.channels(files: [declarations, calls]) == ["/event"])
        #expect(Self.channels(files: [calls, declarations]) == ["/event"])
    }

    @Test(
        "다른 파일의 비공개 타입에 중첩한 같은 표기의 주 선언은 익스텐션이 확장한 타입을 가리지 않는다",
        arguments: ["private", "fileprivate"], ["", "fileprivate ", "private "]
    )
    func nestedDeclarationOfAnotherFilesPrivateTypeDoesNotCutTheExtension(access: String, nested: String) {
        let declarations = """
            struct APIClient { func send(_ path: String) {} }
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider {
                static func APIClient() -> LocalBus { LocalBus() }
            }

            """
        // 이 파일의 `Network.Provider` 는 이 파일의 `Network` 에 중첩한 다른 타입이다. 익스텐션은 없다.
        let calls = """
            \(access) class Network {
                \(nested)class Provider {}
            }
            func load() {
                let made = Actual.Provider.APIClient()
                made.send("/event")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        #expect(Self.channels(files: [declarations, calls]) == ["/constructed"])
        #expect(Self.channels(files: [calls, declarations]) == ["/constructed"])

        var surface = HTTPDeclarationSurface()
        surface.merge(HTTPRouteCallScanner.declarations(source: declarations, path: "/p/File0.swift"))
        surface.merge(HTTPRouteCallScanner.declarations(source: calls, path: "/p/File1.swift"))
        let extended = HTTPDeclaredType("Actual.Provider")
        #expect(surface.declaredType(writtenAs: "Network.Provider", at: "/p/File0.swift") == .declared(extended))
        // 이 파일의 주 선언은 이 파일의 것으로 기억한다.
        let scoped = surface.type("Network.Provider", seenFrom: "/p/File1.swift")
        #expect(scoped.path == "/p/File1.swift")
        #expect(surface.declaredType(writtenAs: "Network.Provider", at: "/p/File1.swift") == .declared(scoped))
        #expect(surface.spellings(of: extended).map(\.chain) == ["Actual.Provider", "Network.Provider"])
        // 주 선언의 사슬에 기록됐어도 다른 파일의 익스텐션이 적은 것은 그 타입의 것이 아니다.
        let own = surface.spellings(of: HTTPDeclaredType("Network.Provider"))
        #expect(own.map(\.chain) == ["Network.Provider"])
        #expect(own.first.map { surface.holds($0, recordedAt: "/p/File1.swift") } == true)
        #expect(own.first.map { surface.holds($0, recordedAt: "/p/File0.swift") } == false)
    }

    @Test(
        "프로토콜 팩터리와 이름이 같은 중첩 타입은 컴파일러가 준 이니셜라이저와 물려받은 이니셜라이저로도 만든다",
        arguments: [
            ["struct APIClient { let host: String; func send(_ path: String) {} }", "APIClient(host: \"foo\")", ""],
            ["struct APIClient { var host = \"foo\"; func send(_ path: String) {} }", "APIClient(host: \"foo\")", ""],
            ["struct APIClient { var host = \"foo\"; func send(_ path: String) {} }", "APIClient()", ""],
            [
                "class APIClient: Base { func send(_ path: String) {} }", "APIClient(host: \"foo\")",
                "class Base { init(host: String) {} }",
            ],
            // 익스텐션의 `init` 은 인자 없는 이니셜라이저를 없애지 않는다.
            [
                "struct APIClient { func send(_ path: String) {} }", "APIClient()",
                "extension Actual.Provider.APIClient { init(host: String) {} }",
            ],
            ["struct APIClient { init(host: String) {}; func send(_ path: String) {} }", "APIClient(host: \"foo\")", ""],
            // 쉼표로 묶은 `var x, y: String?` 는 둘 다 `nil` 로 시작한다.
            ["struct APIClient { var x, y: String?; func send(_ path: String) {} }", "APIClient()", ""],
            ["struct APIClient { var x, y: String!; func send(_ path: String) {} }", "APIClient(y: \"foo\")", ""],
            // 값을 담는 방식을 바꾸지 않는 특성은 속성 래퍼가 아니다.
            [
                "struct APIClient { @usableFromInline var host: String?; func send(_ path: String) {} }",
                "APIClient()", "",
            ],
            // `lazy` 속성도 레이블로 받고 생략할 수 있다.
            [
                "struct APIClient { lazy var host = \"foo\"; func send(_ path: String) {} }",
                "APIClient(host: \"foo\")", "",
            ],
            ["struct APIClient { lazy var host = \"foo\"; func send(_ path: String) {} }", "APIClient()", ""],
            // `nil` 로 시작하는 비공개 속성을 뺀 이니셜라이저는 어디서나 부른다.
            [
                "struct APIClient { private var cache: Int?; let host: String; func send(_ path: String) {} }",
                "APIClient(host: \"foo\")", "",
            ],
            [
                "struct APIClient { fileprivate var cache: Int?; let host: String; func send(_ path: String) {} }",
                "APIClient(host: \"foo\")", "",
            ],
            // 그 이름의 타입이 없으면 프로토콜의 함수를 부른 것이다.
            ["struct Renamed { let host: String; func send(_ path: String) {} }", "APIClient(host: \"foo\")", ""],
            ["struct Renamed { func send(_ path: String) {} }", "APIClient()", ""],
        ], ["Network.Provider", "Actual.Provider"]
    )
    func nestedTypeIsMadeByImplicitAndInheritedInitializers(variant: [String], qualifier: String) {
        let (nested, call, extra) = (variant[0], variant[1], variant[2])
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            \(extra)
            class Actual {
                class Provider {
                    \(nested)
                }
            }
            class Network: Actual {}
            protocol Service {}
            extension Service {
                static func APIClient(host: String) -> LocalBus { LocalBus() }
                static func APIClient(y: String) -> LocalBus { LocalBus() }
                static func APIClient() -> LocalBus { LocalBus() }
            }

            """
        let adoption = "extension Network.Provider: Service {}\n"
        let calls = """
            func load() {
                let client = \(qualifier).\(call)
                client.send("/event")
            }

            """
        let expected = nested.hasPrefix("struct Renamed") ? [] : ["/event"]
        #expect(Self.channels(files: [declarations + adoption + calls]) == expected)
        #expect(Self.channels(files: [declarations + calls, adoption]) == expected)
        #expect(Self.channels(files: [adoption, declarations + calls]) == expected)
        // 호출이 다른 파일에 있으면 `fileprivate` 속성까지 받는 이니셜라이저는 보이지 않는다.
        #expect(Self.channels(files: [declarations + adoption, calls]) == expected)
    }

    @Test(
        "상위 클래스를 상속 경로로 적어도 물려받은 이니셜라이저로 중첩 타입을 만든다",
        arguments: ["Network.Base", "Actual.Base", "Base"], ["Network.Provider", "Actual.Provider"]
    )
    func superclassWrittenThroughAnInheritedPathSuppliesTheInitializer(superclass: String, qualifier: String) {
        // `class Network: Actual {}` 의 `Network.Base` 는 `Actual.Base` 다. 사슬을 이어 붙인 이름으로는 찾지 못한다.
        let source = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual {
                class Base { init(host: String) {} }
                class Provider {
                    class APIClient: \(superclass) { func send(_ path: String) {} }
                }
            }
            class Network: Actual {}
            protocol Service {}
            extension Service { static func APIClient(host: String) -> LocalBus { LocalBus() } }
            extension Network.Provider: Service {}
            func load() {
                let client = \(qualifier).APIClient(host: "foo")
                client.send("/event")
            }

            """
        #expect(Self.channels(files: [source]) == ["/event"])
    }

    @Test("파일마다 따로 선언한 비공개 타입의 멤버는 그 파일의 선언에 적은 것만 본다", arguments: ["private", "fileprivate"])
    func membersOfFilePrivateDeclarationsOfOneNameAreSeparate(access: String) {
        let bus = """
            struct LocalBus { func send(_ topic: String) {} }
            \(access) class Network {
                let client = LocalBus()
                func load() { client.send("/bus") }
            }

            """
        let api = """
            struct APIClient { func send(_ path: String) {} }
            \(access) class Network {
                let client = APIClient()
                func load() { client.send("/api") }
            }

            """
        #expect(Self.channels(files: [bus, api]) == ["/api"])
        #expect(Self.channels(files: [api, bus]) == ["/api"])
    }

    @Test("파일마다 다른 타입을 확장한 익스텐션 안에 중첩한 타입도 그 파일의 것만 본다", arguments: ["private", "fileprivate"])
    func typesNestedInExtensionsOfDifferentTypesAreSeparate(access: String) {
        // 두 `Env` 는 `Network.Provider.Env` 로 함께 기록되지만 `Actual.Provider.Env` 와 `Other.Provider.Env` 다.
        let declarations = """
            struct APIClient { func send(_ path: String) {} }
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider {
                struct Env {
                    var client: APIClient { APIClient() }
                    func own() { client.send("/own") }
                }
            }

            """
        let calls = """
            class Other { class Provider {} }
            \(access) class Network: Other {}
            protocol Service {}
            extension Service { var client: LocalBus { LocalBus() } }
            extension Network.Provider {
                struct Env: Service {
                    func load() { client.send("/event") }
                }
            }

            """
        #expect(Self.channels(files: [declarations, calls]) == ["/own"])
        #expect(Self.channels(files: [calls, declarations]) == ["/own"])
    }

    @Test(
        "익스텐션에 중첩한 타입의 팩터리는 부르는 파일이 바깥 이름을 따로 선언해도 그 타입의 것이다",
        arguments: ["private", "fileprivate"], ["", ": Actual"]
    )
    func factoryOfATypeNestedInAnExtensionComesFromItsFile(access: String, inheritance: String) {
        let declarations = """
            struct APIClient { func send(_ path: String) {} }
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider {
                struct Env { static func APIClient() -> LocalBus { LocalBus() } }
            }

            """
        // 이 파일의 `Network` 는 다른 타입이다. `Actual.Provider.Env` 는 앞 파일의 익스텐션이 선언했고, 그 멤버를
        // 이 파일의 `Network` 에 적은 것에서 찾으면 팩터리를 놓친다.
        let calls = """
            \(access) class Network\(inheritance) {}
            func load() {
                let made = Actual.Provider.Env.APIClient()
                made.send("/factory")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        #expect(Self.channels(files: [declarations, calls]) == ["/constructed"])
        #expect(Self.channels(files: [calls, declarations]) == ["/constructed"])
    }

    @Test("두 파일이 같은 표기로 다른 타입에 중첩한 타입은 경로로 적어도 저마다의 멤버를 본다", arguments: ["private", "fileprivate"])
    func pathToATypeNestedInAnExtensionSelectsItsFile(access: String) {
        // 두 `Env` 는 `Network.Provider.Env` 로 함께 기록되지만 `Actual.Provider.Env` 와 `Other.Provider.Env` 다.
        let bus = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider {
                struct Env {
                    var client: LocalBus { LocalBus() }
                    static func APIClient() -> LocalBus { LocalBus() }
                }
            }

            """
        let api = """
            struct APIClient { func send(_ path: String) {} }
            class Other { class Provider {} }
            \(access) class Network: Other {}
            extension Network.Provider {
                struct Env { var client: APIClient { APIClient() } }
            }
            extension Actual.Provider.Env {
                func load() { client.send("/bus") }
            }
            extension Other.Provider.Env {
                func load() { client.send("/api") }
            }
            func load() {
                let bus = Actual.Provider.Env.APIClient()
                bus.send("/bus/factory")
            }

            """
        #expect(Self.channels(files: [bus, api]) == ["/api"])
        #expect(Self.channels(files: [api, bus]) == ["/api"])
    }

    @Test(
        "같은 타입을 확장한 다른 파일의 익스텐션이 적은 멤버도 그 타입의 것이다",
        arguments: ["private", "fileprivate"], ["Network.Provider.Env", "Actual.Provider.Env"]
    )
    func membersOfAnotherFilesExtensionOfTheSameType(access: String, extended: String) {
        // 두 파일의 `Network` 는 다른 타입이지만 둘 다 `Actual.Provider` 를 물려받는다. 뒤 파일의
        // `extension Network.Provider.Env` 는 앞 파일이 선언한 `Env` 를 확장한다. 첫 이름이 파일마다 다르다고 그
        // 익스텐션이 적은 것을 빼면 로컬 버스의 팩터리 호출이 래퍼 생성자가 된다.
        let declarations = """
            struct APIClient { func send(_ path: String) {} }
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            \(access) class Network: Actual {}
            extension Network.Provider { struct Env {} }
            protocol Service {}

            """
        let load = """
            func load() {
                let made = Actual.Provider.Env.APIClient()
                made.send("/factory")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        // 직접 적은 팩터리와 속성. 직접 적은 속성은 프로토콜이 준 같은 이름보다 먼저다.
        let direct = """
            \(access) class Network: Actual {}
            extension Service {
                var client: APIClient { APIClient() }
                var api: LocalBus { LocalBus() }
            }
            extension Actual.Provider.Env: Service {}
            extension \(extended) {
                static func APIClient() -> LocalBus { LocalBus() }
                var client: LocalBus { LocalBus() }
                var api: APIClient { .init() }
                func relay() {
                    client.send("/bus")
                    api.send("/api")
                }
            }

            """
        #expect(Self.channels(files: [declarations, direct + load]) == ["/api", "/constructed"])
        #expect(Self.channels(files: [direct + load, declarations]) == ["/api", "/constructed"])
        // 그 익스텐션에서 채택한 프로토콜이 준 팩터리.
        let adopted = """
            \(access) class Network: Actual {}
            extension Service { static func APIClient() -> LocalBus { LocalBus() } }
            extension \(extended): Service {}

            """
        #expect(Self.channels(files: [declarations, adopted + load]) == ["/constructed"])
        #expect(Self.channels(files: [adopted + load, declarations]) == ["/constructed"])
        // 그 익스텐션에 중첩한 타입의 팩터리.
        let nested = """
            \(access) class Network: Actual {}
            extension \(extended) {
                struct Inner { static func APIClient() -> LocalBus { LocalBus() } }
            }
            func relay() {
                let made = Actual.Provider.Env.Inner.APIClient()
                made.send("/factory")
                let constructed = APIClient()
                constructed.send("/constructed")
            }

            """
        #expect(Self.channels(files: [declarations, nested]) == ["/constructed"])
        #expect(Self.channels(files: [nested, declarations]) == ["/constructed"])
    }

    @Test(
        "다른 파일이 같은 표기로 선언한 다른 타입은 컴파일러가 준 이니셜라이저와 물려받은 이니셜라이저를 가리지 않는다",
        arguments: [
            "struct APIClient { let host: String; func send(_ path: String) {} }",
            "class APIClient: Actual.Base { func send(_ path: String) {} }",
            "class APIClient: Derived.Base { func send(_ path: String) {} }",
        ], ["private", "fileprivate"]
    )
    func implicitInitializerOfATypeAnotherFileDeclaresUnderTheSameSpelling(nested: String, access: String) {
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual {
                class Provider {}
                class Base { init(host: String) {} }
            }
            class Derived: Actual {}
            \(access) class Network: Actual {}
            protocol Service {}
            extension Service { static func APIClient(host: String) -> LocalBus { LocalBus() } }
            extension Network.Provider: Service {
                \(nested)
            }

            """
        // 이 파일의 `Network.Provider.APIClient` 는 `Other.Provider` 에 중첩한 다른 타입이다. 사슬만 보고 주 선언이
        // 둘이라고 세면 앞 파일의 타입이 받는 이니셜라이저를 모른다고 한다.
        let calls = """
            class Other { class Provider {} }
            \(access) class Network: Other {}
            extension Network.Provider {
                struct APIClient { var name: String }
            }
            func load() {
                let client = Actual.Provider.APIClient(host: "foo")
                client.send("/event")
            }

            """
        #expect(Self.channels(files: [declarations, calls]) == ["/event"])
        #expect(Self.channels(files: [calls, declarations]) == ["/event"])
    }

    @Test(
        "다른 파일의 비공개 프로토콜이나 별칭은 이 파일에 같은 이름으로 선언한 상위 클래스를 가리지 않는다",
        arguments: [
            "", "private struct Base {}", "private protocol Base {}", "fileprivate protocol Base {}",
            "private typealias Base = Int", "fileprivate typealias Base = Int",
        ]
    )
    func superclassBesideAnotherFilesPrivateProtocolOrAlias(other: String) {
        // `APIClient` 는 이 파일의 `private class Base` 에서 `init(host:)` 를 물려받는다. 다른 파일의 `Base` 는 여기서
        // 보이지 않는다. 그것을 섞어 `Base` 가 프로토콜이거나 별칭이라고 보면 물려받은 이니셜라이저를 모른다고 한다.
        let calls = """
            struct LocalBus { func send(_ topic: String) {} }
            protocol Service {}
            extension Service { static func APIClient(host: String) -> LocalBus { LocalBus() } }
            private class Base { init(host: String) {} }
            private struct Provider: Service {
                class APIClient: Base {
                    func send(_ path: String) {}
                }
            }
            func load() {
                let client = Provider.APIClient(host: "foo")
                client.send("/event")
            }

            """
        #expect(Self.channels(files: [other + "\n", calls]) == ["/event"])
        #expect(Self.channels(files: [calls, other + "\n"]) == ["/event"])
    }

    @Test(
        "다른 타입을 확장한 다른 파일의 익스텐션이 같은 표기로 선언한 프로토콜이나 별칭도 상위 클래스를 가리지 않는다",
        arguments: ["struct Base {}", "protocol Base {}", "typealias Base = Int"]
    )
    func superclassBesideANamesakeNestedInAnotherType(nested: String) {
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            class Actual { class Provider {} }
            private class Network: Actual {}
            protocol Service {}
            extension Service { static func APIClient(host: String) -> LocalBus { LocalBus() } }
            extension Network.Provider: Service {
                class Base { init(host: String) {} }
                class APIClient: Base { func send(_ path: String) {} }
            }

            """
        // 이 파일의 `Network.Provider.Base` 는 `Other.Provider` 에 중첩한 다른 것이다.
        let calls = """
            class Other { class Provider {} }
            private class Network: Other {}
            extension Network.Provider {
                \(nested)
            }
            func load() {
                let client = Actual.Provider.APIClient(host: "foo")
                client.send("/event")
            }

            """
        #expect(Self.channels(files: [declarations, calls]) == ["/event"])
        #expect(Self.channels(files: [calls, declarations]) == ["/event"])
    }

    @Test(
        "별칭으로 적은 프로토콜 익스텐션의 팩터리도 타입에 중첩한 타입보다 뒤다",
        arguments: ["Serving", "Service"], [true, false]
    )
    func factoryInAProtocolExtensionWrittenThroughAnAlias(extended: String, hasNestedType: Bool) {
        // `extension Serving` 은 `Service` 의 익스텐션이다. `Provider.APIClient(host:)` 는 중첩한 타입이 있으면 그것을
        // 만들고, 없으면 `LocalBus` 를 돌려주는 팩터리다. 사슬의 이름(`Serving`)이 프로토콜인지만 물으면 중첩한 타입이
        // 있어도 어느 쪽인지 가리지 못해 래퍼 호출을 놓친다.
        let nested = "class APIClient: Base {\n        func send(_ path: String) {}\n    }"
        let declarations = """
            struct LocalBus { func send(_ topic: String) {} }
            protocol Service {}
            typealias Serving = Service
            extension \(extended) { static func APIClient(host: String) -> LocalBus { LocalBus() } }

            """
        let calls = """
            private class Base { init(host: String) {} }
            private struct Provider: Service {
                \(hasNestedType ? nested : "")
            }
            func load() {
                let client = Provider.APIClient(host: "foo")
                client.send("/event")
            }

            """
        for files in [[declarations + calls], [declarations, calls], [calls, declarations]] {
            #expect(Self.channels(files: files) == (hasNestedType ? ["/event"] : []))
        }
    }

    @Test(
        "`#if` 안에서만 선언한 중첩 타입은 프로토콜 익스텐션의 팩터리보다 먼저라고 하지 않는다",
        arguments: ["false", "DEBUG", ""], ["Serving", "Service"]
    )
    func conditionalNestedTypeBesideAProtocolExtensionFactory(condition: String, extended: String) {
        // `#if false` 의 `class APIClient` 는 컴파일되지 않는다. `Provider.APIClient(host:)` 는 `LocalBus` 를 돌려주는
        // 팩터리를 부른다. 조건이 성립하는지 모르면 그 타입을 만든다고 하지 않는다.
        let nested = "class APIClient: Base {\n        func send(_ path: String) {}\n    }"
        let calls = """
            struct LocalBus { func send(_ topic: String) {} }
            protocol Service {}
            typealias Serving = Service
            extension \(extended) { static func APIClient(host: String) -> LocalBus { LocalBus() } }
            private class Base { init(host: String) {} }
            private struct Provider: Service {
                \(condition.isEmpty ? nested : "#if \(condition)\n    \(nested)\n    #endif")
            }
            func load() {
                let client = Provider.APIClient(host: "foo")
                client.send("/event")
            }

            """
        #expect(Self.channels(files: [calls]) == (condition.isEmpty ? ["/event"] : []))
    }

    @Test(
        "주 선언이 조건 없이 있으면 그 타입의 조건부 익스텐션이나 다른 파일의 조건부 선언이 있어도 중첩 타입이 먼저다",
        arguments: [
            (before: "#if DEBUG\nextension Provider.APIClient {}\n#endif\n", after: "", other: ""),
            (before: "", after: "#if DEBUG\nextension Provider.APIClient {}\n#endif\n", other: ""),
            (
                before: "", after: "",
                other: "private struct Provider {\n    #if DEBUG\n    class APIClient {}\n    #endif\n}\n"
            ),
            (
                before: "", after: "",
                other: "private struct Provider { class APIClient {} }\n"
                    + "#if DEBUG\nextension Provider.APIClient {}\n#endif\n"
            ),
        ],
        ["Serving", "Service"]
    )
    func unconditionalNestedTypeBesideConditionalDeclarations(
        variant: (before: String, after: String, other: String), extended: String
    ) {
        // `class APIClient` 는 어느 빌드에나 있다. 그 앞에 적은 `#if DEBUG` 의 빈 익스텐션이나 다른 파일의 비공개
        // `Provider` 가 `#if` 안에 둔 다른 `APIClient` 를 이 타입의 조건으로 읽으면 실제 호출을 놓친다.
        let calls = """
            struct LocalBus { func send(_ topic: String) {} }
            protocol Service {}
            typealias Serving = Service
            extension \(extended) { static func APIClient(host: String) -> LocalBus { LocalBus() } }
            private class Base { init(host: String) {} }
            \(variant.before)private struct Provider: Service {
                class APIClient: Base {
                    func send(_ path: String) {}
                }
            }
            \(variant.after)func load() {
                let client = Provider.APIClient(host: "foo")
                client.send("/event")
            }

            """
        let layouts = variant.other.isEmpty ? [[calls]] : [[variant.other, calls], [calls, variant.other]]
        for files in layouts {
            #expect(Self.channels(files: files) == ["/event"])
        }
    }

    @Test(
        "`#if` 가지 안의 지역 함수는 같은 `#if` 의 다른 가지에서 부른 호출을 가리지 않는다",
        arguments: [
            (
                body: "#if DEBUG\n        func send(_ topic: String) {}\n        send(\"/preview\")\n"
                    + "        #else\n        send(\"/items\")\n        #endif",
                channels: ["/items"]
            ),
            (
                body: "#if !DEBUG\n        send(\"/items\")\n        #else\n"
                    + "        func send(_ topic: String) {}\n        send(\"/preview\")\n        #endif",
                channels: ["/items"]
            ),
            (
                body: "#if DEBUG\n        func send(_ topic: String) {}\n        send(\"/preview\")\n"
                    + "        #elseif os(macOS)\n        send(\"/items\")\n        #else\n        send(\"/other\")\n"
                    + "        #endif",
                channels: ["/items", "/other"]
            ),
            (
                body: "#if os(macOS)\n        #if DEBUG\n        func `send`(_ topic: String) {}\n"
                    + "        send(\"/preview\")\n        #else\n        send(\"/items\")\n        #endif\n"
                    + "        #endif",
                channels: ["/items"]
            ),
            (
                body: "#if os(macOS)\n        send(\"/preview\")\n        func send(_ topic: String) {}\n"
                    + "        #else\n        send(\"/items\")\n        #endif",
                channels: ["/items"]
            ),
        ] as [(body: String, channels: [String])]
    )
    func localFunctionInAnotherConditionalBranch(variant: (body: String, channels: [String])) {
        // `#if DEBUG` 가지의 지역 `send` 는 `#else` 가지와 함께 컴파일되지 않는다. 블록 처음부터 보인다고 가지를
        // 가리지 않고 합치면 `#else` 의 `send("/items")` 가 부르는 멤버를 놓친다. 같은 가지 안의 호출은 그 지역 함수를
        // 부르므로 선언보다 앞에 있어도 세지 않는다.
        let use = """
            extension APIClient {
                func request() {
                    \(variant.body)
                }
            }

            """
        for files in [[Self.types + use], [Self.types, use], [use, Self.types]] {
            #expect(Self.channels(files: files) == variant.channels)
        }
    }

    @Test("`#if` 가지 안의 지역 함수는 다른 가지에서 같은 이름으로 만든 수신자의 타입을 가리지 않는다")
    func localFactoryInAnotherConditionalBranch() {
        // `#if DEBUG` 의 `func APIClient() -> LocalBus` 는 그 가지의 `APIClient()` 만 바꾼다. `#else` 가지의
        // `APIClient()` 는 타입을 만든다.
        let use = """
            func request() {
                #if DEBUG
                func APIClient() -> LocalBus { LocalBus() }
                let client = APIClient()
                client.send("/preview")
                #else
                let client = APIClient()
                client.send("/items")
                #endif
            }

            """
        for files in [[Self.types + use], [Self.types, use], [use, Self.types]] {
            #expect(Self.channels(files: files) == ["/items"])
        }
    }

    @Test(
        "`#if` 가지 안의 지역 함수에서 만든 수신자는 그 `#if` 뒤의 이름으로 다른 가지의 지역 함수를 고르지 않는다",
        arguments: [
            (body: "#if DEBUG\n    FACTORY\n    #else\n    DISPATCH\n    #endif", channels: ["/items"]),
            (body: "#if !DEBUG\n    DISPATCH\n    #else\n    FACTORY\n    #endif", channels: ["/items"]),
            (
                body: "#if DEBUG\n    FACTORY\n    #elseif os(macOS)\n    DISPATCH\n    #else\n"
                    + "    let client = APIClient()\n    client.send(\"/other\")\n    #endif",
                channels: ["/items", "/other"]
            ),
            (
                body: "#if os(macOS)\n    #if DEBUG\n    FACTORY\n    #else\n    DISPATCH\n    #endif\n    #endif",
                channels: ["/items"]
            ),
            (
                body: "#if DEBUG\n    func `APIClient`() -> LocalBus { LocalBus() }\n    #else\n    DISPATCH\n"
                    + "    #endif",
                channels: ["/items"]
            ),
            (
                body: "#if DEBUG\n    FACTORY\n    #else\n    var client: APIClient { APIClient() }\n"
                    + "    client.send(\"/items\")\n    #endif",
                channels: ["/items"]
            ),
            (
                body: "#if DEBUG\n    FACTORY\n    DISPATCH\n    #else\n    let client = APIClient()\n"
                    + "    client.send(\"/other\")\n    #endif",
                channels: ["/other"]
            ),
            (body: "DISPATCH\n    #if DEBUG\n    FACTORY\n    #endif", channels: []),
        ] as [(body: String, channels: [String])]
    )
    func localFunctionInsideABranchLooksPastItsOwnConditional(variant: (body: String, channels: [String])) {
        // `#else` 가지의 `dispatch()` 안에서 부른 `APIClient()` 는 블록 어디서 선언한 지역 함수든 볼 수 있어 뒤에
        // 선언한 것도 찾는다. `#if` 가 끝난 자리에 둔 이름은 그 `#if` 의 가지들이 선언한 것을 합친 것이라, 그것을 고르면
        // 함께 컴파일되지 않는 `#if DEBUG` 가지의 `func APIClient() -> LocalBus` 로 읽어 실제 호출을 놓친다.
        // 같은 가지의 지역 함수와 `#if` 밖에서 부른 호출은 그대로 그 지역 함수를 부를 수 있다.
        let body = variant.body
            .replacingOccurrences(of: "FACTORY", with: "func APIClient() -> LocalBus { LocalBus() }")
            .replacingOccurrences(
                of: "DISPATCH",
                with: "func dispatch() {\n        let client = APIClient()\n        client.send(\"/items\")\n    }\n"
                    + "    dispatch()"
            )
        let use = "func request() {\n    \(body)\n}\n"
        for files in [[Self.types + use], [Self.types, use], [use, Self.types]] {
            #expect(Self.channels(files: files) == variant.channels)
        }
    }

    @Test(
        "같은 `#if` 의 다른 가지에 든 주 선언의 제네릭 매개변수는 익스텐션에서 쓴 타입 이름을 가리지 않는다",
        arguments: [
            (source: "#if DEBUG\nstruct Box<Paths> {}\n#else\nstruct Box {}\nEXTENSION#endif\n", channels: ["/items"]),
            (source: "#if !DEBUG\nstruct Box {}\nEXTENSION#else\nstruct Box<Paths> {}\n#endif\n", channels: ["/items"]),
            (
                source: "#if os(macOS)\n#if DEBUG\nstruct Box<Paths> {}\n#else\nstruct Box {}\nEXTENSION#endif\n"
                    + "#endif\n",
                channels: ["/items"]
            ),
            (source: "#if DEBUG\nstruct Box<T> {}\n#else\nstruct Box {}\nEXTENSION#endif\n", channels: ["/items"]),
        ] as [(source: String, channels: [String])]
    )
    func genericParameterOfAPrimaryDeclarationInAnotherBranch(variant: (source: String, channels: [String])) {
        // `#else` 가지의 `extension Box` 는 `#if DEBUG` 가지의 `struct Box<Paths>` 와 함께 컴파일되지 않는다. 그
        // `Paths` 를 익스텐션의 제네릭 매개변수로 읽으면 모듈의 `Paths.users.rawValue` 가 가리키는 경로를 잃는다.
        let source = "enum Paths: String { case users = \"/items\" }\n" + variant.source.replacingOccurrences(
            of: "EXTENSION",
            with: "extension Box {\n    func run() {\n        let client = APIClient()\n"
                + "        client.send(Paths.users.rawValue)\n    }\n}\n"
        )
        for files in [[Self.types + source], [Self.types, source], [source, Self.types]] {
            #expect(Self.channels(files: files) == variant.channels)
        }
    }

    @Test(
        "주 선언이 모두 다른 `#if` 가지에 있는 이름은 익스텐션의 가지에서 가리키는 타입의 제네릭 매개변수를 본다",
        arguments: [("Paths", "Paths.users.rawValue"), ("`Paths`", "Paths.users.rawValue"), ("T", "/items")],
        [
            (
                shared: "struct Base<GENERIC: Source> {}\n", extended: "Box",
                conditional: "#if DEBUG\nstruct Box<Paths: Source> {}\n#else\ntypealias Box = Base\nEXTENSION#endif\n"
            ),
            (
                shared: "struct Base<GENERIC: Source> {}\n", extended: "Box",
                conditional: "#if !DEBUG\nprivate typealias Box = Base\nEXTENSION#else\n"
                    + "struct Box<Paths: Source> {}\n#endif\n"
            ),
            (
                shared: "struct Base<GENERIC: Source> {}\nstruct Decoy<Other> {}\n", extended: "Box",
                conditional: "#if DEBUG\nstruct Box<Paths: Source> {}\n#elseif os(macOS)\ntypealias Box = Base\n"
                    + "EXTENSION#else\ntypealias Box = Decoy\n#endif\n"
            ),
            (
                shared: "struct Base<GENERIC: Source> {}\n", extended: "Box",
                conditional: "#if os(macOS)\n#if DEBUG\nstruct Box<Paths: Source> {}\n#else\ntypealias Box = Base\n"
                    + "EXTENSION#endif\n#endif\n"
            ),
            (
                shared: "class Base { struct Inner<GENERIC: Source> {} }\n", extended: "Box.Inner",
                conditional: "#if DEBUG\nclass Box { struct Inner<Paths: Source> {} }\n#else\nclass Box: Base {}\n"
                    + "EXTENSION#endif\n"
            ),
            (
                shared: "class Base { struct Inner<GENERIC: Source> {} }\n", extended: "Box.Inner",
                conditional: "#if !DEBUG\nclass Box: Base {}\nEXTENSION#else\n"
                    + "class Box { struct Inner<Paths: Source> {} }\n#endif\n"
            ),
            (
                shared: "class Base { struct Inner<GENERIC: Source> {} }\n", extended: "Box.Inner",
                conditional: "#if os(macOS)\n#if DEBUG\nclass Box { struct Inner<Paths: Source> {} }\n"
                    + "#elseif !RELEASE\nclass Box: Base {}\nEXTENSION#else\nclass Box {}\n#endif\n#endif\n"
            ),
            (
                shared: "struct Base { struct Inner<GENERIC: Source> {} }\n", extended: "Box.Inner",
                conditional: "#if DEBUG\nstruct Box { struct Inner<Paths: Source> {} }\n#else\n"
                    + "typealias Box = Base\nEXTENSION#endif\n"
            ),
        ] as [(shared: String, extended: String, conditional: String)]
    )
    func nameDeclaredOnlyInAnotherBranchOfTheExtension(
        generic: (name: String, channel: String), variant: (shared: String, extended: String, conditional: String)
    ) {
        // `#else` 가지의 `extension Box` 에서 `Box` 는 `#if DEBUG` 의 `struct Box<Paths>` 가 아니라 `typealias Box =
        // Base` 가 가리키는 `Base` 고, `class Box: Base {}` 의 `Box.Inner` 는 `Base.Inner` 다. 다른 가지의 선언을
        // 고른 뒤 그 제네릭 매개변수만 빼면 제네릭 없는 타입으로 읽어, `Base<Paths>` 의 `Paths.users.rawValue` 에
        // 모듈의 `Paths` 가 적은 경로를 확정한다. 실제 타입의 매개변수 이름이 `T` 면 `Paths` 는 모듈의 그 타입이다.
        let shared = """
            protocol Source { static var users: Self { get }; var rawValue: String { get } }
            enum Live: String, Source { case users = "/users" }
            enum Paths: String { case users = "/items" }

            """ + variant.shared.replacingOccurrences(of: "GENERIC", with: generic.name)
        let conditional = variant.conditional.replacingOccurrences(
            of: "EXTENSION",
            with: "extension \(variant.extended) {\n    func load() {\n        let client = APIClient()\n"
                + "        client.send(Paths.users.rawValue)\n    }\n}\n"
        )
        let layouts = [
            [Self.types + shared + conditional], [Self.types + shared, conditional],
            [conditional, Self.types + shared], [Self.types, shared + conditional],
        ]
        for files in layouts {
            #expect(Self.channels(files: files) == [generic.channel])
        }
    }

    /// `Paths.users.rawValue` 를 보내는 `load()` 를 그 타입의 익스텐션에 적는다. `Source` 를 따르는 제네릭 매개변수
    /// `Paths` 가 보이는 자리면 모듈의 `enum Paths` 가 적은 `/items` 가 아니다.
    private static func pathsFromAnExtension(of type: String, in source: String) -> String {
        source.replacingOccurrences(
            of: "EXTENSION",
            with: "extension \(type) {\n    func load() {\n        let client = APIClient()\n"
                + "        client.send(Paths.users.rawValue)\n    }\n}\n"
        )
    }

    private static let pathSources = """
        protocol Source { static var users: Self { get }; var rawValue: String { get } }
        enum Live: String, Source { case users = "/users" }
        enum Paths: String { case users = "/items" }

        """

    @Test(
        "감싸는 타입을 별칭으로 확장한 익스텐션이 직접 선언한 중첩 타입은 물려받은 같은 이름보다 먼저다",
        arguments: [("Paths", "Paths.users.rawValue"), ("`Paths`", "Paths.users.rawValue"), ("T", "/items")],
        [
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<GENERIC: Source>: Base {}\n"
                    + "typealias Alias<U: Source> = Box<U>\nextension Alias { struct Inner {} }\nEXTENSION#endif\n",
                isDeclaredDirectly: true
            ),
            (
                conditional: "#if !DEBUG\nclass Box<GENERIC: Source>: Base {}\n"
                    + "private typealias Alias<U: Source> = Box<U>\nextension Alias { struct Inner {} }\n"
                    + "EXTENSION#else\nclass Box { struct Inner {} }\n#endif\n",
                isDeclaredDirectly: true
            ),
            (
                conditional: "#if os(macOS)\n#if DEBUG\nclass Box { struct Inner {} }\n#elseif !RELEASE\n"
                    + "class Box<GENERIC: Source>: Base {}\ntypealias Alias<U: Source> = Box<U>\n"
                    + "extension Alias { struct Inner {} }\nEXTENSION#else\nclass Box: Base {}\n#endif\n#endif\n",
                isDeclaredDirectly: true
            ),
            (
                conditional: "#if DEBUG\nclass Box: Base { struct Inner {} }\n#else\nclass Box<GENERIC: Source> {}\n"
                    + "typealias Alias<U: Source> = Box<U>\nextension Alias { struct Inner {} }\nEXTENSION#endif\n",
                isDeclaredDirectly: true
            ),
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<GENERIC: Source>: Base {}\n"
                    + "extension Box { struct Inner {} }\nEXTENSION#endif\n",
                isDeclaredDirectly: true
            ),
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<GENERIC: Source>: Base {}\n"
                    + "typealias Alias<U: Source> = Box<U>\nextension Alias { struct Other {} }\nEXTENSION#endif\n",
                isDeclaredDirectly: false
            ),
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\nstruct Alias {}\n#else\n"
                    + "class Box<GENERIC: Source>: Base {}\ntypealias Alias<U: Source> = Box<U>\n"
                    + "extension Alias { struct Inner {} }\nEXTENSION#endif\n",
                isDeclaredDirectly: true
            ),
            (
                conditional: "#if !DEBUG\nclass Box<GENERIC: Source>: Base {}\ntypealias Alias<U: Source> = Box<U>\n"
                    + "extension Alias { struct Inner {} }\nEXTENSION#else\nclass Box { struct Inner {} }\n"
                    + "struct Alias {}\n#endif\n",
                isDeclaredDirectly: true
            ),
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\nstruct Alias {}\n#else\n"
                    + "class Box<GENERIC: Source>: Base {}\ntypealias Alias<U: Source> = Box<U>\n"
                    + "extension Alias { struct Other {} }\nEXTENSION#endif\n",
                isDeclaredDirectly: false
            ),
        ] as [(conditional: String, isDeclaredDirectly: Bool)]
    )
    func nestedTypeDeclaredThroughAnAliasBeforeTheInheritedOne(
        generic: (name: String, channel: String), variant: (conditional: String, isDeclaredDirectly: Bool)
    ) {
        // `#else` 가지의 `extension Alias { struct Inner {} }` 는 `Box<Paths>` 에 `Inner` 를 직접 중첩한다.
        // `Box.Inner` 는 그 타입이고 `Base.Inner` 가 아니다. `#else` 안의 별칭은 따라가지 않으므로 그 익스텐션이 무엇을
        // 확장하는지 모르는데, 그것을 건너뛰고 상위 타입의 `Inner` 로 읽으면 `Box` 의 `Paths` 를 놓쳐 모듈의 `Paths`
        // 가 적은 경로를 확정한다. 그 익스텐션이 `Inner` 를 선언하지 않으면 `Box.Inner` 는 물려받은 `Base.Inner` 라
        // `Box` 의 매개변수는 보이지 않는다. `#if DEBUG` 가지에 `struct Alias {}` 가 있어도 같다. `#else` 의
        // `extension Alias` 는 함께 컴파일되지 않는 그 `struct` 를 확장하지 않는다.
        let shared = Self.types + Self.pathSources + "class Base { struct Inner {} }\n"
        let conditional = Self.pathsFromAnExtension(
            of: "Box.Inner", in: variant.conditional.replacingOccurrences(of: "GENERIC", with: generic.name)
        )
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.channels(files: files) == [variant.isDeclaredDirectly ? generic.channel : "/items"])
        }
    }

    @Test(
        "익스텐션이 컴파일될 때 언제나 있지는 않은 별칭은 별칭이 없는 빌드의 타입도 함께 본다",
        arguments: [
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Paths: Source>: Parent {}\n"
                    + "#if MOCK\nextension Box { typealias Inner = Standin }\n#endif\nEXTENSION#endif\n",
                channel: "Paths.users.rawValue"
            ),
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\n#if MOCK\n"
                    + "struct Box<Paths: Source> { typealias Inner = Standin }\n#else\n"
                    + "class Box<Paths: Source>: Parent {}\n#endif\nEXTENSION#endif\n",
                channel: "Paths.users.rawValue"
            ),
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Paths: Source>: Parent {}\n"
                    + "EXTENSION#endif\n",
                channel: "Paths.users.rawValue"
            ),
            (
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<Paths: Source>: Parent {}\n"
                    + "extension Box { typealias Inner = Standin }\nEXTENSION#endif\n",
                channel: "/items"
            ),
        ] as [(conditional: String, channel: String)]
    )
    func aliasThatIsNotAlwaysCompiledWithTheExtension(variant: (conditional: String, channel: String)) {
        // `#if MOCK` 안의 `typealias Inner = Standin` 은 그 밖의 `extension Box.Inner` 와 함께 컴파일될 수 있지만
        // 언제나 있지는 않다. MOCK 이 아닌 빌드에서 `Box.Inner` 는 물려받은 `Parent.Inner<Paths>` 다. 별칭이 하나
        // 보인다고 그 대상만 남기면 MOCK 에서만 맞는 경로를 모든 빌드의 것으로 확정한다. 익스텐션과 같은 가지에
        // 선언한 별칭은 언제나 있어 그 대상 `Standin<T>` 뿐이다.
        let shared = Self.types + Self.pathSources
            + "class Parent { struct Inner<Paths: Source> {} }\nstruct Standin<T: Source> {}\n"
        let conditional = Self.pathsFromAnExtension(of: "Box.Inner", in: variant.conditional)
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.channels(files: files) == [variant.channel])
        }
    }

    @Test(
        "물려받은 중첩 타입은 익스텐션의 가지에 적힌 상속 절에서, 가까운 상위 타입부터 찾는다",
        arguments: [
            (
                shared: "class Base { struct Inner {} }\nclass Decoy { struct Inner<Paths> {} }\n",
                conditional: "#if DEBUG\nclass Box: Decoy { struct Inner {} }\n#else\nclass Box: Base {}\n"
                    + "EXTENSION#endif\n",
                channel: "/items"
            ),
            (
                shared: "class Base { struct Inner {} }\nclass Decoy { struct Inner<Paths> {} }\n",
                conditional: "#if !DEBUG\nclass Box: Base {}\nEXTENSION#else\n"
                    + "class Box: Decoy { struct Inner {} }\n#endif\n",
                channel: "/items"
            ),
            (
                shared: "class Base { struct Inner {} }\nclass Decoy { struct Inner<Paths: Source> {} }\n",
                conditional: "#if DEBUG\nclass Box: Base { struct Inner {} }\n#else\nclass Box: Decoy {}\n"
                    + "EXTENSION#endif\n",
                channel: "Paths.users.rawValue"
            ),
            (
                shared: "class Parent { struct Inner<Paths: Source> {} }\n"
                    + "class Base: Parent { struct Inner<T: Source> {} }\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box: Base {}\nEXTENSION#endif\n",
                channel: "/items"
            ),
            (
                shared: "class Parent { struct Inner<Paths: Source> {} }\nclass Base: Parent {}\n",
                conditional: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box: Base {}\nEXTENSION#endif\n",
                channel: "Paths.users.rawValue"
            ),
        ] as [(shared: String, conditional: String, channel: String)]
    )
    func inheritedNestedTypeFromTheCompiledBranch(variant: (shared: String, conditional: String, channel: String)) {
        // `#else class Box: Base {}` 의 `Box.Inner` 는 `Base.Inner` 다. `#if DEBUG class Box: Decoy` 의 상속 절까지
        // 합치면 함께 컴파일되지 않는 `Decoy.Inner<Paths>` 때문에 확정할 수 있는 경로를 잃는다. `Base` 가 `Inner` 를
        // 직접 선언했으면 그것이 `Parent.Inner<Paths>` 를 가린다. 선언하지 않았으면 `Parent` 의 것을 물려받는다.
        let shared = Self.types + Self.pathSources + variant.shared
        let conditional = Self.pathsFromAnExtension(of: "Box.Inner", in: variant.conditional)
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.channels(files: files) == [variant.channel])
        }
    }

    @Test(
        "가까운 상위 타입의 중첩 타입은 그 타입을 거치는 상속만 가리고 다른 빌드의 상속 경로는 가리지 않는다",
        arguments: [
            (
                shared: "",
                conditional: "#if MOCK\nclass Box: Near {}\n#else\nclass Box: Mid {}\n#endif\n",
                channel: "Paths.users.rawValue"
            ),
            (
                shared: "",
                conditional: "#if MOCK\nclass Box: Mid {}\n#else\nclass Box: Near {}\n#endif\n",
                channel: "Paths.users.rawValue"
            ),
            (
                shared: "#if MOCK\nclass Top: Near {}\n#else\nclass Top: Mid {}\n#endif\n",
                conditional: "class Box: Top {}\n", channel: "Paths.users.rawValue"
            ),
            (
                shared: "",
                conditional: "#if MOCK\nclass Box: Near {}\n#else\nclass Box: Far {}\n#endif\n",
                channel: "Paths.users.rawValue"
            ),
            (shared: "", conditional: "class Box: Mid {}\n", channel: "Paths.users.rawValue"),
            (shared: "", conditional: "class Box: Near {}\n", channel: "/items"),
        ] as [(shared: String, conditional: String, channel: String)]
    )
    func nearNestedTypeHidesOnlyItsOwnSupertypes(variant: (shared: String, conditional: String, channel: String)) {
        // MOCK 빌드의 `Box` 는 `Near.Inner<T>` 를, 다른 빌드의 `Box` 는 `Mid` 를 거쳐 `Far.Inner<Paths>` 를 물려받는다.
        // `Near.Inner` 는 `Near` 의 상위 타입만 가린다. 그것을 찾았다고 `Mid` 를 따라 올라가는 것까지 멈추면 MOCK
        // 에서만 맞는 경로를 모든 빌드의 것으로 확정한다. `Box: Near` 뿐이면 `Near.Inner` 하나다.
        let shared = Self.types + Self.pathSources + """
            class Near { struct Inner<T: Source> {} }
            class Far { struct Inner<Paths: Source> {} }
            class Mid: Far {}

            """ + variant.shared
        let conditional = Self.pathsFromAnExtension(
            of: "Box.Inner",
            in: "#if DEBUG\nclass Box { struct Inner {} }\n#else\n\(variant.conditional)EXTENSION#endif\n"
        )
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.channels(files: files) == [variant.channel])
        }
    }

    @Test(
        "익스텐션의 머리에서 볼 수 없는 중첩 타입은 상위 타입의 같은 이름을 가리지 않는다",
        arguments: [
            (
                base: "class Base: Parent { private struct Inner<T: Source> {} }\n", superclass: "Base",
                channels: (sameFile: "Paths.users.rawValue", otherFile: "Paths.users.rawValue")
            ),
            (
                base: "class Base: Parent { fileprivate struct Inner<T: Source> {} }\n", superclass: "Base",
                channels: (sameFile: "/items", otherFile: "Paths.users.rawValue")
            ),
            (
                base: "class Base: Parent { struct Inner<T: Source> {} }\n", superclass: "Base",
                channels: (sameFile: "/items", otherFile: "/items")
            ),
            (
                base: "class Base: Parent {}\nextension Base { private struct Inner<T: Source> {} }\n",
                superclass: "Base", channels: (sameFile: "Paths.users.rawValue", otherFile: "Paths.users.rawValue")
            ),
            (
                base: "class Base: Parent { private struct Inner<T: Source> {} }\nclass Middle: Base {}\n",
                superclass: "Middle", channels: (sameFile: "Paths.users.rawValue", otherFile: "Paths.users.rawValue")
            ),
        ] as [(base: String, superclass: String, channels: (sameFile: String, otherFile: String))]
    )
    func inaccessibleNestedTypeDoesNotHideTheInheritedOne(
        variant: (base: String, superclass: String, channels: (sameFile: String, otherFile: String))
    ) {
        // `Base` 의 `private struct Inner` 는 `extension Box.Inner` 에서 보이지 않아 `Box.Inner` 는
        // `Parent.Inner<Paths>` 다. 보이는지 확인하지 않고 가까운 선언에서 멈추면 `Paths` 를 모듈의 타입으로 읽는다.
        // `fileprivate` 은 같은 파일에서만, 접근 수준을 적지 않은 선언은 어디서나 `Parent.Inner` 를 가린다.
        let shared = Self.types + Self.pathSources + "class Parent { struct Inner<Paths: Source> {} }\n" + variant.base
        let conditional = Self.pathsFromAnExtension(
            of: "Box.Inner",
            in: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box: \(variant.superclass) {}\n"
                + "EXTENSION#endif\n"
        )
        #expect(Self.channels(files: [shared + conditional]) == [variant.channels.sameFile])
        for files in [[shared, conditional], [conditional, shared]] {
            #expect(Self.channels(files: files) == [variant.channels.otherFile])
        }
    }

    @Test(
        "같은 파일의 다른 가지가 같은 중첩 타입을 다른 접근 수준으로 선언해도 이 가지의 선언에 적힌 수준으로 본다",
        arguments: [
            (debug: "private ", current: "", channel: "/items"),
            (debug: "private ", current: "fileprivate ", channel: "/items"),
            (debug: "", current: "private ", channel: "Paths.users.rawValue"),
            (debug: "fileprivate ", current: "private ", channel: "Paths.users.rawValue"),
        ] as [(debug: String, current: String, channel: String)]
    )
    func accessLevelOfTheNestedTypeCompiledWithTheExtension(
        variant: (debug: String, current: String, channel: String)
    ) {
        // `#else` 의 `Box.Inner` 는 그 가지의 `Base.Inner<T>` 다. 접근 수준을 파일과 이름으로 다시 찾으면 `#if DEBUG`
        // 가지의 `private` 이 섞여 보이는 선언을 보이는지 모르는 것으로 읽고 `Parent.Inner<Paths>` 까지 올라간다.
        // 거꾸로 이 가지의 선언이 `private` 이면 다른 가지의 수준과 무관하게 `Parent.Inner<Paths>` 다.
        let shared = Self.types + Self.pathSources + "class Parent { struct Inner<Paths: Source> {} }\n"
        let conditional = Self.pathsFromAnExtension(
            of: "Box.Inner",
            in: "#if DEBUG\nclass Box { struct Inner {} }\n"
                + "class Base: Parent { \(variant.debug)struct Inner<T: Source> {} }\n#else\n"
                + "class Base: Parent { \(variant.current)struct Inner<T: Source> {} }\nclass Box: Base {}\n"
                + "EXTENSION#endif\n"
        )
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.channels(files: files) == [variant.channel])
        }
    }

    @Test(
        "별칭으로 적은 익스텐션은 자기 가지에서 함께 컴파일되지 않는 같은 이름의 타입을 확장하지 않는다",
        arguments: [("Paths", "Paths.users.rawValue"), ("T", "/items")],
        [
            (
                aliases: "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Source> = Box<U>\n"
                    + "extension Alias { struct Inner {} }\n#endif\n",
                isDeclaredDirectly: true
            ),
            (
                aliases: "#if !MOCK\ntypealias Alias<U: Source> = Box<U>\nextension Alias { struct Inner {} }\n"
                    + "#else\nstruct Alias {}\n#endif\n",
                isDeclaredDirectly: true
            ),
            (
                aliases: "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Source> = Box<U>\n#endif\n",
                isDeclaredDirectly: false
            ),
            (
                aliases: "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Source> = Box<U>\n"
                    + "extension Alias { struct Other {} }\n#endif\n",
                isDeclaredDirectly: false
            ),
            (
                aliases: "#if MOCK\nstruct Alias {}\nextension Alias { struct Inner {} }\n#else\n"
                    + "typealias Alias<U: Source> = Box<U>\n#endif\n",
                isDeclaredDirectly: false
            ),
        ] as [(aliases: String, isDeclaredDirectly: Bool)]
    )
    func aliasExtensionInABranchWithoutTheNamesakeType(
        generic: (name: String, channel: String), variant: (aliases: String, isDeclaredDirectly: Bool)
    ) {
        // `extension Box.Inner` 는 MOCK 과 그 밖의 빌드에서 모두 컴파일되지만 `extension Alias` 는 `struct Alias {}`
        // 와 함께 컴파일되지 않는다. 그 `struct` 가 `extension Box.Inner` 와 함께 컴파일될 수 있다고 `extension Alias`
        // 를 그 `struct` 의 익스텐션으로 읽으면, 별칭을 거쳐 `Box<Paths>` 에 직접 중첩한 `Inner` 를 놓치고
        // `Base.Inner` 로 확정한다. `struct Alias {}` 와 같은 가지의 `extension Alias` 는 그 `struct` 를 확장한다.
        let shared = Self.types + Self.pathSources + "class Base { struct Inner {} }\n"
        let conditional = Self.pathsFromAnExtension(
            of: "Box.Inner",
            in: "#if DEBUG\nclass Box { struct Inner {} }\n#else\nclass Box<\(generic.name): Source>: Base {}\n"
                + variant.aliases + "EXTENSION#endif\n"
        )
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.channels(files: files) == [variant.isDeclaredDirectly ? generic.channel : "/items"])
        }
    }

    @Test(
        "익스텐션의 머리에서 볼 수 없는 별칭은 물려받은 같은 이름의 중첩 타입을 가리지 않는다",
        arguments: [(parent: "Paths", standin: "T"), (parent: "T", standin: "Paths")],
        [
            (box: "class Box: Parent { private typealias Inner = Standin }\n", isAliased: false),
            (box: "class Box: Parent {}\nextension Box { private typealias Inner = Standin }\n", isAliased: false),
            (box: "class Box: Parent { fileprivate typealias Inner = Standin }\n", isAliased: true),
            (box: "class Box: Parent {}\nextension Box { fileprivate typealias Inner = Standin }\n", isAliased: true),
            (box: "class Box: Parent { typealias Inner = Standin }\n", isAliased: true),
            (box: "class Box: Parent {}\n", isAliased: false),
        ] as [(box: String, isAliased: Bool)]
    )
    func inaccessibleAliasDoesNotHideTheInheritedNestedType(
        generic: (parent: String, standin: String), variant: (box: String, isAliased: Bool)
    ) {
        // 파일 최상위의 `extension Box.Inner` 는 `Box` 안의 `private typealias Inner` 를 보지 못해 `Parent.Inner` 를
        // 확장한다. 같은 파일이라고 `fileprivate` 처럼 통과시키면 `Standin` 으로 확정한다. 같은 파일의 `fileprivate`
        // 과 접근 수준을 적지 않은 별칭은 `Standin` 이다.
        let shared = Self.types + Self.pathSources
            + "class Parent { struct Inner<\(generic.parent): Source> {} }\n"
            + "struct Standin<\(generic.standin): Source> {}\n"
        let conditional = Self.pathsFromAnExtension(
            of: "Box.Inner", in: "#if DEBUG\nclass Box { struct Inner {} }\n#else\n\(variant.box)EXTENSION#endif\n"
        )
        let extended = variant.isAliased ? generic.standin : generic.parent
        for files in [[shared + conditional], [shared, conditional], [conditional, shared]] {
            #expect(Self.channels(files: files) == [extended == "Paths" ? "Paths.users.rawValue" : "/items"])
        }
    }

    @Test(
        "직접 선언한 중첩 타입이 익스텐션에서 언제나 보이는 것이 아니면 물려받은 같은 이름도 본다",
        arguments: [(parent: "Paths", direct: "T"), (parent: "T", direct: "Paths")],
        [
            (
                box: "class Box: Parent {}\n#if MOCK\nextension Box { struct Inner<DIRECT: Source> {} }\n#endif\n",
                extends: (direct: true, inherited: true)
            ),
            (
                box: "#if MOCK\nclass Box: Parent { struct Inner<DIRECT: Source> {} }\n#else\n"
                    + "class Box: Parent {}\n#endif\n",
                extends: (direct: true, inherited: true)
            ),
            (
                box: "class Box: Parent { private struct Inner<DIRECT: Source> {} }\n",
                extends: (direct: false, inherited: true)
            ),
            (
                box: "class Box: Parent {}\nextension Box { private struct Inner<DIRECT: Source> {} }\n",
                extends: (direct: false, inherited: true)
            ),
            (
                box: "class Box: Parent { fileprivate struct Inner<DIRECT: Source> {} }\n",
                extends: (direct: true, inherited: false)
            ),
            (
                box: "class Box: Parent { struct Inner<DIRECT: Source> {} }\n",
                extends: (direct: true, inherited: false)
            ),
            (
                box: "class Box: Parent {}\nextension Box { struct Inner<DIRECT: Source> {} }\n",
                extends: (direct: true, inherited: false)
            ),
            (box: "class Box: Parent {}\n", extends: (direct: false, inherited: true)),
        ] as [(box: String, extends: (direct: Bool, inherited: Bool))]
    )
    func directNestedTypeThatIsNotAlwaysVisible(
        generic: (parent: String, direct: String), variant: (box: String, extends: (direct: Bool, inherited: Bool))
    ) {
        // `#if MOCK` 안의 `extension Box { struct Inner<T> {} }` 는 MOCK 빌드에만 있어 다른 빌드의 `Box.Inner` 는
        // 물려받은 `Parent.Inner<Paths>` 다. `private struct Inner<T>` 는 파일 최상위의 `extension Box.Inner` 에서
        // 보이지 않아 어느 빌드에서나 `Parent.Inner<Paths>` 다. 직접 선언이 있다는 것만 보고 그 선언의 매개변수만
        // 읽으면 `Paths` 를 모듈의 타입으로 확정한다. 언제나 있고 보이는 직접 선언은 `Parent.Inner` 를 가린다.
        let shared = Self.types + Self.pathSources
            + "class Parent { struct Inner<\(generic.parent): Source> {} }\n"
        let use = Self.pathsFromAnExtension(
            of: "Box.Inner", in: variant.box.replacingOccurrences(of: "DIRECT", with: generic.direct) + "EXTENSION"
        )
        let isGeneric = (variant.extends.direct && generic.direct == "Paths")
            || (variant.extends.inherited && generic.parent == "Paths")
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.channels(files: files) == [isGeneric ? "Paths.users.rawValue" : "/items"])
        }
    }

    @Test(
        "보이지 않거나 언제나 있지는 않은 중간 타입 아래의 이름은 물려받은 타입 아래에서 다시 찾는다",
        arguments: [("Paths", "Paths.users.rawValue"), ("T", "/items")],
        [
            (
                parent: "struct Leaf<LEAF: Source> {}", extended: "Box.Inner.Leaf",
                box: "class Box: Parent { private struct Inner<Paths: Source> { struct Leaf {} } }\n", isInherited: true
            ),
            (
                parent: "struct Leaf<LEAF: Source> {}", extended: "Box.Inner.Leaf",
                box: "class Box: Parent {}\nextension Box { private struct Inner<Paths: Source> { struct Leaf {} } }\n",
                isInherited: true
            ),
            (
                parent: "struct Leaf<LEAF: Source> {}", extended: "Box.Inner.Leaf",
                box: "class Box: Parent {}\n#if MOCK\nextension Box { struct Inner { struct Leaf {} } }\n#endif\n",
                isInherited: true
            ),
            (
                parent: "struct Link { struct Leaf<LEAF: Source> {} }", extended: "Box.Inner.Link.Leaf",
                box: "class Box: Parent { private struct Inner<Paths: Source> { struct Link { struct Leaf {} } } }\n",
                isInherited: true
            ),
            (
                parent: "struct Link { struct Leaf<LEAF: Source> {} }", extended: "Box.Inner.Link.Leaf",
                box: "class Box: Parent {}\n#if MOCK\n"
                    + "extension Box { struct Inner { struct Link { struct Leaf {} } } }\n#endif\n",
                isInherited: true
            ),
            (
                parent: "struct Leaf<LEAF: Source> {}", extended: "Box.Inner.Leaf",
                box: "class Box: Parent { struct Inner<T: Source> { struct Leaf {} } }\n", isInherited: false
            ),
            (
                parent: "struct Leaf<LEAF: Source> {}", extended: "Box.Inner.Leaf",
                box: "class Box: Parent { fileprivate struct Inner<T: Source> { struct Leaf {} } }\n",
                isInherited: false
            ),
            (
                parent: "struct Leaf<LEAF: Source> {}", extended: "Box.Inner.Leaf", box: "class Box: Parent {}\n",
                isInherited: true
            ),
        ] as [(parent: String, extended: String, box: String, isInherited: Bool)]
    )
    func nameUnderAnIntermediateTypeThatIsNotAlwaysVisible(
        generic: (name: String, channel: String),
        variant: (parent: String, extended: String, box: String, isInherited: Bool)
    ) {
        // `Box` 의 `private struct Inner` 는 파일 최상위의 `extension Box.Inner.Leaf` 에서 보이지 않아 그 익스텐션은
        // `Parent.Inner.Leaf<Paths>` 를 확장한다. 같은 파일에 `Box.Inner.Leaf` 의 주 선언이 있다고 거기서 시작해
        // `Inner` 만 `Parent.Inner` 로 바꾸면 `Parent.Inner` 아래의 `Leaf` 를 보지 않는다. `Inner` 가 `#if MOCK` 안에만
        // 있으면 다른 빌드에서 그렇다. 언제나 있고 보이는 `Box.Inner` 아래의 `Leaf` 는 `Box.Inner.Leaf` 다.
        let parent = variant.parent.replacingOccurrences(of: "LEAF", with: generic.name)
        let shared = Self.types + Self.pathSources + "class Parent { struct Inner { \(parent) } }\n"
        let use = Self.pathsFromAnExtension(of: variant.extended, in: variant.box + "EXTENSION")
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.channels(files: files) == [variant.isInherited ? generic.channel : "/items"])
        }
    }

    @Test(
        "풀지 못한 별칭 익스텐션이 감싸는 타입에 직접 선언했을 수 있는 중첩 타입은 물려받은 것으로 확정하지 않는다",
        arguments: [("Paths", "Paths.users.rawValue"), ("T", "/items")],
        [
            (
                aliases: "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Source> = Box<U>\n#endif\n"
                    + "extension Alias { struct Inner {} }\n",
                isDeclaredDirectly: true
            ),
            (
                aliases: "#if !MOCK\ntypealias Alias<U: Source> = Box<U>\n#else\nstruct Alias {}\n#endif\n"
                    + "extension Alias { struct Inner {} }\n",
                isDeclaredDirectly: true
            ),
            (
                aliases: "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Source> = Box<U>\n"
                    + "extension Alias { struct Inner {} }\n#endif\n",
                isDeclaredDirectly: true
            ),
            (
                aliases: "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Source> = Box<U>\n#endif\n"
                    + "extension Alias { struct Other {} }\n",
                isDeclaredDirectly: false
            ),
            (
                aliases: "#if MOCK\nstruct Alias {}\nextension Alias { struct Inner {} }\n#else\n"
                    + "typealias Alias<U: Source> = Box<U>\n#endif\n",
                isDeclaredDirectly: false
            ),
            (
                aliases: "#if MOCK\nstruct Alias {}\n#else\nstruct Alias {}\n#endif\n"
                    + "extension Alias { struct Inner {} }\n",
                isDeclaredDirectly: false
            ),
            (
                aliases: "#if MOCK\nstruct Alias {}\n#else\ntypealias Alias<U: Source> = Box<U>\n#endif\n",
                isDeclaredDirectly: false
            ),
        ] as [(aliases: String, isDeclaredDirectly: Bool)]
    )
    func nestedTypeAnUnresolvedAliasExtensionMayDeclareDirectly(
        generic: (name: String, channel: String), variant: (aliases: String, isDeclaredDirectly: Bool)
    ) {
        // `#if MOCK` 밖의 `extension Alias` 는 MOCK 에서 `struct Alias` 를, 다른 빌드에서 별칭이 가리키는 `Box<Paths>`
        // 를 확장한다. 그 `struct` 가 함께 컴파일될 수 있다고 그것의 익스텐션으로 확정하면 `Box` 에 직접 중첩한
        // `Inner` 를 놓친다. 다른 가지에 `Box.Inner` 의 선언이 없어도 같다. 그 파일에 `Box.Inner` 의 주 선언이 없으면
        // 이름을 풀 때 `Base.Inner` 하나로 정해지므로, 적힌 경로의 `Box` 에서 `Inner` 를 다시 찾아야 한다.
        let shared = Self.types + Self.pathSources + "class Base { struct Inner {} }\n"
        let box = "class Box<\(generic.name): Source>: Base {}\n" + variant.aliases + "EXTENSION"
        let uses = [box, "#if DEBUG\nclass Box { struct Inner {} }\n#else\n\(box)#endif\n"].map {
            Self.pathsFromAnExtension(of: "Box.Inner", in: $0)
        }
        for use in uses {
            for files in [[shared + use], [shared, use], [use, shared]] {
                #expect(Self.channels(files: files) == [variant.isDeclaredDirectly ? generic.channel : "/items"])
            }
        }
    }

    @Test(
        "익스텐션의 첫 이름에 언제나 있지는 않은 주 선언과 별칭이 함께 있으면 별칭이 가리키는 타입도 본다",
        arguments: [("Paths", "Paths.users.rawValue"), ("V", "/items")],
        [
            (
                parent: "struct Parent<GENERIC: Source> {}\n", extended: "Alias",
                aliases: "#if MOCK\nstruct Alias<T: Source> {}\n#else\ntypealias Alias<U: Source> = Parent<U>\n"
                    + "#endif\nEXTENSION",
                isAliased: true
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n", extended: "Alias",
                aliases: "#if !MOCK\ntypealias Alias<U: Source> = Parent<U>\n#else\nstruct Alias<T: Source> {}\n"
                    + "#endif\nEXTENSION",
                isAliased: true
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n", extended: "Alias",
                aliases: "#if MOCK\nstruct Alias<T: Source> {}\n#else\ntypealias Alias<U: Source> = Parent<U>\n"
                    + "EXTENSION#endif\n",
                isAliased: true
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n", extended: "Alias",
                aliases: "#if MOCK\nstruct Alias<T: Source> {}\nEXTENSION#else\n"
                    + "typealias Alias<U: Source> = Parent<U>\n#endif\n",
                isAliased: false
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n", extended: "Alias",
                aliases: "#if MOCK\nstruct Alias<T: Source> {}\n#else\nstruct Alias<W: Source> {}\n#endif\nEXTENSION",
                isAliased: false
            ),
            (
                parent: "struct Parent { struct Inner<GENERIC: Source> {} }\n", extended: "Alias.Inner",
                aliases: "#if MOCK\nstruct Alias { struct Inner<T: Source> {} }\n#else\ntypealias Alias = Parent\n"
                    + "#endif\nEXTENSION",
                isAliased: true
            ),
            (
                parent: "struct Parent { struct Inner<GENERIC: Source> {} }\n", extended: "Alias.Inner",
                aliases: "#if !MOCK\ntypealias Alias = Parent\n#else\nstruct Alias { struct Inner<T: Source> {} }\n"
                    + "#endif\nEXTENSION",
                isAliased: true
            ),
            (
                parent: "struct Parent { struct Inner<GENERIC: Source> {} }\n", extended: "Alias.Inner",
                aliases: "#if MOCK\nstruct Alias { struct Inner<T: Source> {} }\n#else\n"
                    + "struct Alias { struct Inner<W: Source> {} }\n#endif\nEXTENSION",
                isAliased: false
            ),
            (
                parent: "struct Parent { struct Inner { struct Leaf<GENERIC: Source> {} } }\n",
                extended: "Alias.Inner.Leaf",
                aliases: "#if MOCK\nstruct Alias { struct Inner { struct Leaf<T: Source> {} } }\n#else\n"
                    + "typealias Alias = Parent\n#endif\nEXTENSION",
                isAliased: true
            ),
        ] as [(parent: String, extended: String, aliases: String, isAliased: Bool)]
    )
    func firstNameWithAConditionalTypeAndAnAlias(
        generic: (name: String, channel: String),
        variant: (parent: String, extended: String, aliases: String, isAliased: Bool)
    ) {
        // `#if MOCK` 밖의 `extension Alias` 는 MOCK 에서 `struct Alias<T>` 를, 다른 빌드에서 별칭이 가리키는
        // `Parent<Paths>` 를 확장한다. 같은 파일에 `Alias` 의 주 선언이 있다고 그것 하나로 정하면 `Parent` 의 `Paths` 를
        // 놓쳐 MOCK 에서만 맞는 경로를 확정한다. 이름이 더 이어지면 `Parent` 아래에서도 나머지를 찾는다. 주 선언과
        // 같은 가지의 익스텐션은 그 주 선언의 것이고, 별칭 없이 가지마다 주 선언이 있으면 별칭의 대상은 없다.
        // `Unrelated<Paths>` 가 있어 `Parent` 가 `V` 를 적은 대조군에서도 경로를 다시 따라간다.
        let shared = Self.types + Self.pathSources + "struct Unrelated<Paths: Source> {}\n"
            + variant.parent.replacingOccurrences(of: "GENERIC", with: generic.name)
        let use = Self.pathsFromAnExtension(of: variant.extended, in: variant.aliases)
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.channels(files: files) == [variant.isAliased ? generic.channel : "/items"])
        }
    }

    @Test(
        "익스텐션의 첫 이름이 빌드에 따라 프로토콜이거나 별칭이면 별칭이 가리키는 타입도 본다",
        arguments: [("Paths", "Paths.users.rawValue"), ("V", "/items")],
        [
            (
                parent: "struct Parent<GENERIC: Source> {}\n",
                aliases: "#if MOCK\nprotocol Alias {}\n#else\ntypealias Alias<U: Source> = Parent<U>\n#endif\n"
                    + "EXTENSION",
                isAliased: true
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n",
                aliases: "#if !MOCK\ntypealias Alias<U: Source> = Parent<U>\n#else\nprotocol Alias {}\n#endif\n"
                    + "EXTENSION",
                isAliased: true
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n",
                aliases: "#if MOCK\nprotocol Alias {}\n#else\ntypealias Alias = Parent<Live>\n#endif\nEXTENSION",
                isAliased: true
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n",
                aliases: "#if MOCK\nprotocol Alias {}\n#else\ntypealias Alias<U: Source> = Parent<U>\n"
                    + "EXTENSION#endif\n",
                isAliased: true
            ),
            (
                parent: "enum Outer { struct Parent<GENERIC: Source> {} }\n",
                aliases: "#if MOCK\nprotocol Alias {}\n#else\ntypealias Alias<U: Source> = Outer.Parent<U>\n"
                    + "#endif\nEXTENSION",
                isAliased: true
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n",
                aliases: "#if MOCK\nprotocol Alias {}\nEXTENSION#else\n"
                    + "typealias Alias<U: Source> = Parent<U>\n#endif\n",
                isAliased: false
            ),
            (
                parent: "struct Parent<GENERIC: Source> {}\n", aliases: "protocol Alias {}\nEXTENSION",
                isAliased: false
            ),
        ] as [(parent: String, aliases: String, isAliased: Bool)]
    )
    func firstNameWithAConditionalProtocolAndAnAlias(
        generic: (name: String, channel: String), variant: (parent: String, aliases: String, isAliased: Bool)
    ) {
        // `#if MOCK protocol Alias {} #else typealias Alias<U> = Parent<U> #endif` 밖의 `extension Alias` 는 MOCK 에서
        // 프로토콜을, 다른 빌드에서 `Parent<Paths>` 를 확장한다. 프로토콜은 주 선언으로 세지 않는다. 주 선언이 없다고
        // 그 이름 하나로 정하면 `Parent` 의 `Paths` 를 놓쳐 MOCK 에서만 맞는 경로를 확정한다. 프로토콜과 같은 가지의
        // 익스텐션이나 별칭이 없는 프로토콜의 익스텐션은 프로토콜의 것이다.
        let shared = Self.types + Self.pathSources + "struct Unrelated<Paths: Source> {}\n"
            + variant.parent.replacingOccurrences(of: "GENERIC", with: generic.name)
        let use = Self.pathsFromAnExtension(of: "Alias", in: variant.aliases)
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.channels(files: files) == [variant.isAliased ? generic.channel : "/items"])
        }
    }

    @Test(
        "별칭의 대상에 적힌 경로도 별칭과 익스텐션이 함께 컴파일되는 가지에서 이름마다 다시 찾는다",
        arguments: [("Paths", "Paths.users.rawValue"), ("V", "/items")],
        [
            (
                root: "class Root { struct Link { struct Inner<GENERIC: Source> {} } }\n", extended: "Alias.Inner",
                aliases: "#if MOCK\nextension Parent { struct Link { struct Inner<T: Source> {} } }\n"
                    + "struct Alias { struct Inner<T: Source> {} }\n#else\ntypealias Alias = Parent.Link\n#endif\n"
                    + "EXTENSION",
                isInherited: true
            ),
            (
                root: "class Root { struct Link { struct Inner<GENERIC: Source> {} } }\n", extended: "Alias.Inner",
                aliases: "#if !MOCK\ntypealias Alias = Parent.Link\n#else\n"
                    + "extension Parent { struct Link { struct Inner<T: Source> {} } }\n"
                    + "struct Alias { struct Inner<T: Source> {} }\n#endif\nEXTENSION",
                isInherited: true
            ),
            (
                root: "class Root { struct Link { struct Inner<GENERIC: Source> {} } }\n", extended: "Alias.Inner",
                aliases: "#if ALT\nextension Parent { struct Link { struct Inner<T: Source> {} } }\n#endif\n"
                    + "#if MOCK\nstruct Alias { struct Inner<T: Source> {} }\n#else\n"
                    + "typealias Alias = Parent.Link\n#endif\nEXTENSION",
                isInherited: true
            ),
            (
                root: "class Root { struct Link { struct Inner<GENERIC: Source> {} } }\n", extended: "Alias.Inner",
                aliases: "#if ALT\nextension Parent { struct Link { struct Inner<T: Source> {} } }\n#endif\n"
                    + "#if MOCK\nstruct Alias { struct Inner<T: Source> {} }\n#else\n"
                    + "typealias Alias = Parent.Link\nEXTENSION#endif\n",
                isInherited: true
            ),
            (
                root: "class Root { struct Inner { struct Leaf<GENERIC: Source> {} } }\n", extended: "Alias",
                aliases: "#if ALT\nextension Parent { struct Inner { struct Leaf<T: Source> {} } }\n#endif\n"
                    + "#if MOCK\nstruct Alias<T: Source> {}\n#else\n"
                    + "typealias Alias<U: Source> = Parent.Inner.Leaf<U>\nEXTENSION#endif\n",
                isInherited: true
            ),
            (
                root: "class Root { struct Link { struct Inner<GENERIC: Source> {} } }\n", extended: "Alias.Inner",
                aliases: "extension Parent { struct Link { struct Inner<T: Source> {} } }\n"
                    + "#if MOCK\nstruct Alias { struct Inner<T: Source> {} }\n#else\n"
                    + "typealias Alias = Parent.Link\nEXTENSION#endif\n",
                isInherited: false
            ),
            (
                root: "class Root { struct Link { struct Inner<GENERIC: Source> {} } }\n", extended: "Alias.Inner",
                aliases: "#if ALT\nextension Parent { struct Link { struct Inner<T: Source> {} } }\n#endif\n"
                    + "typealias Alias = Parent.Link\nEXTENSION",
                isInherited: true
            ),
            (
                root: "class Root { struct Link { struct Inner<GENERIC: Source> {} } }\n", extended: "Alias.Inner",
                aliases: "extension Parent { struct Link { struct Inner<T: Source> {} } }\n"
                    + "#if MOCK\nstruct Alias { struct Inner<T: Source> {} }\n#else\n"
                    + "typealias Alias = Parent.Link\n#endif\nEXTENSION",
                isInherited: false
            ),
            (
                root: "class Root { struct Inner { struct Leaf<GENERIC: Source> {} } }\n", extended: "Alias",
                aliases: "#if MOCK\nextension Parent { struct Inner { struct Leaf<T: Source> {} } }\n"
                    + "struct Alias<T: Source> {}\n#else\ntypealias Alias<U: Source> = Parent.Inner.Leaf<U>\n"
                    + "#endif\nEXTENSION",
                isInherited: true
            ),
            (
                root: "class Root { struct Inner { struct Leaf<GENERIC: Source> {} } }\n", extended: "Alias",
                aliases: "extension Parent { struct Inner { struct Leaf<T: Source> {} } }\n"
                    + "#if MOCK\nstruct Alias<T: Source> {}\n#else\n"
                    + "typealias Alias<U: Source> = Parent.Inner.Leaf<U>\n#endif\nEXTENSION",
                isInherited: false
            ),
        ] as [(root: String, extended: String, aliases: String, isInherited: Bool)]
    )
    func aliasTargetPathIsFollowedInTheBranchOfTheAlias(
        generic: (name: String, channel: String),
        variant: (root: String, extended: String, aliases: String, isInherited: Bool)
    ) {
        // `#else` 의 `typealias Alias = Parent.Link` 는 `#if MOCK` 안의 `extension Parent { struct Link }` 와 함께
        // 컴파일되지 않는다. 그 가지에서 `Parent.Link` 는 `Parent` 가 물려받은 `Root.Link` 이고 `extension
        // Alias.Inner` 는 `Root.Link.Inner<Paths>` 를 확장한다. 가지를 보지 않고 `Parent.Link` 하나로 정하면 MOCK
        // 에서만 맞는 경로를 확정한다. `Parent.Link` 가 별칭과 무관한 `#if ALT` 안에 있으면 빌드에 따라 둘 다다.
        // 익스텐션이 별칭과 같은 `#else` 안에 있어 `struct Alias` 가 모두 다른 가지의 것일 때도 같다.
        // 언제나 있는 `Parent.Link` 는 `Root.Link` 를 가린다.
        let shared = Self.types + Self.pathSources + "struct Unrelated<Paths: Source> {}\n"
            + variant.root.replacingOccurrences(of: "GENERIC", with: generic.name) + "class Parent: Root {}\n"
        let use = Self.pathsFromAnExtension(of: variant.extended, in: variant.aliases)
        for files in [[shared + use], [shared, use], [use, shared]] {
            #expect(Self.channels(files: files) == [variant.isInherited ? generic.channel : "/items"])
        }
    }
}
