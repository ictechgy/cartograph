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
}
