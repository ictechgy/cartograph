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
}
