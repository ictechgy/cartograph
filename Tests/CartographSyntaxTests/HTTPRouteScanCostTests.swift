import CartographCore
@testable import CartographSyntax
import Testing

/// 파일 하나를 훑는 비용이 프로젝트 크기에 비례해 늘지 않는지 횟수와 표면으로 확인한다. 시간은 재지 않는다.
///
/// `routes` 는 파일마다 스캔한다. 파일마다 프로젝트 전체를 훑는 일이 하나라도 남으면 전체 비용이 파일 수의
/// 제곱으로 늘어, 4천 파일 앱에서 한 패스가 1분을 넘겼다.
@Suite("route-call 스캔 비용")
struct HTTPRouteScanCostTests {
    @Test("URL 재작성 어댑터 후보가 아닌 함수는 프로젝트 프로토콜을 훑어 준수 이름을 계산하지 않는다")
    func computesConformancesOnlyForAdapterCandidates() {
        let helpers = (0..<40).map { "    func helper\($0)(_ request: URLRequest) {}" }.joined(separator: "\n")
        let source = """
            import Alamofire
            protocol BaseInterceptor: RequestInterceptor {}
            final class Interceptor: BaseInterceptor {
                func adapt(_ urlRequest: URLRequest, for session: Session,
                           completion: @escaping (Result<URLRequest, Error>) -> Void) {
                    var request = urlRequest
                    request.url = URL(string: "https://mirror.example.com")
                    completion(.success(request))
                }
                func adapt(value: Int) {}
            \(helpers)
            }
            """
        let collector = HTTPRouteCallScanner(wrappers: []).collect(source: source, path: "/p/Interceptor.swift")
        #expect(collector.counts.urlRewriters == 1)
        #expect(collector.conformanceQueries == 1)
    }

    @Test("상속 절의 경로를 푸는 상위 타입 계산은 중첩한 타입마다 한 번이다", arguments: [4, 11, 18])
    func supertypeLookupsGrowWithNestingDepthOnly(depth: Int) {
        // `L1 { L2 { … Endpoint } }` 의 모든 타입이 `Network.Provider` 를 물려받는다. 안쪽 타입의 `Network` 를 찾으려면
        // 감싸는 타입마다 상위 타입을 알아야 한다. 끝난 결과를 다시 쓰지 않으면 한 단계마다 계산이 두 배가 된다.
        let levels = (1..<depth).map { "L\($0)" }
        let source = """
            enum Network {
                class Provider {
                    var route: String
                    init(_ input: String) { route = input }
                }
            }

            """
            + levels.map { "class \($0): Network.Provider {\n" }.joined()
            + "final class Endpoint: Network.Provider {}\n"
            + String(repeating: "}\n", count: levels.count)
        let surface = HTTPRouteCallScanner.declarations(source: source, path: "/p/App.swift")
        let lookup = HTTPSupertypeLookup()
        let supertypes = surface.supertypes(of: (levels + ["Endpoint"]).joined(separator: "."), in: lookup)
        #expect(supertypes.chains.map(\.chain) == ["Network.Provider"])
        #expect(supertypes.isComplete)
        #expect(!supertypes.hasAmbiguousName)
        #expect(lookup.computations == depth)
    }

    @Test(
        "끝 이름이 같은 다른 타입의 익스텐션이 있어도 상위 타입 계산은 중첩 깊이만큼이다",
        arguments: [8, 14], [false, true]
    )
    func unrelatedExtensionDoesNotMultiplySupertypeLookups(depth: Int, inheritsNestedTypes: Bool) {
        // `Network` 를 가리키는 사슬을 모으려면 `extension Proxy.Network` 가 무엇을 확장하는지 알아야 하고, 그러려면
        // `Proxy: Network.Backend` 의 `Network` 를 다시 풀어야 한다. 실제 상속은 돌지 않는다.
        //
        // 중첩 타입을 `Network` 가 직접 선언했으면 다른 사슬을 모을 일이 없다. 물려받았으면 모으는 도중에 같은 물음을
        // 다시 만난다. 그 한 번이 바깥 조회를 모두 버리게 하면 계산이 2 의 깊이 제곱이 된다.
        let nested = """
                class Provider {
                    var route: String
                    init(_ input: String) { route = input }
                }
                class Backend { class Network {} }

            """
        let network = inheritsNestedTypes
            ? "class Shared {\n\(nested)}\nclass Network: Shared {}\n" : "enum Network {\n\(nested)}\n"
        let levels = (1..<depth).map { "L\($0)" }
        let source = network
            + levels.map { "class \($0): Network.Provider {\n" }.joined()
            + "final class Endpoint: Network.Provider {}\n"
            + String(repeating: "}\n", count: levels.count)
            + "class Proxy: Network.Backend {}\nextension Proxy.Network {}\n"
        let surface = HTTPRouteCallScanner.declarations(source: source, path: "/p/App.swift")
        let lookup = HTTPSupertypeLookup()
        let supertypes = surface.supertypes(of: (levels + ["Endpoint"]).joined(separator: "."), in: lookup)
        let owner = inheritsNestedTypes ? "Shared" : "Network"
        #expect(supertypes.chains.map(\.chain) == ["\(owner).Provider"])
        #expect(supertypes.isComplete)
        #expect(!supertypes.hasAmbiguousName)
        // 중첩한 타입마다 한 번이다. 물려받은 중첩 타입을 찾느라 `Network` 한 번과, 다시 만난 물음에 기댄 `Proxy` 를
        // 한 번 더 계산할 수 있다.
        #expect(lookup.computations <= depth + (inheritsNestedTypes ? 3 : 0))
        #expect(surface.spellings(of: HTTPDeclaredType("Network")).map(\.chain) == ["Network"])
        let proxy = HTTPDeclaredType("Proxy.Network")
        #expect(surface.spellings(of: proxy).map(\.chain) == ["\(owner).Backend.Network", "Proxy.Network"])
    }

    @Test(
        "여러 파일이 조건부로 같은 중첩 타입을 선언해도 익스텐션의 제네릭 매개변수는 타입마다 한 번만 찾는다",
        arguments: [(files: 2, depth: 12), (files: 3, depth: 12), (files: 5, depth: 8)], [false, true]
    )
    func genericParameterLookupVisitsEachEnclosingTypeOnce(layout: (files: Int, depth: Int), isGeneric: Bool) {
        // 파일마다 서로 배타적인 `#if` 로 같은 `L0 { L1 { … } }` 를 선언한다. 감싸는 이름은 중첩 타입의 주 선언이 있는
        // 파일마다 다시 풀지만 답은 같은 타입이다. 푼 것을 파일마다 다시 따라가면 한 단계마다 파일 수만큼 곱해져,
        // 세 파일의 열두 단계에서 이름 하나에 265,720 번을 찾았다.
        let conditions = [
            "!DEBUG && !DEMO && !FAST && !LITE", "DEBUG", "!DEBUG && DEMO", "!DEBUG && !DEMO && FAST",
            "!DEBUG && !DEMO && !FAST && LITE",
        ]
        let levels = (0..<layout.depth).map { "L\($0)" }
        let nested = "enum L0\(isGeneric ? "<Paths>" : "") { " + levels.dropFirst().map { "enum \($0) { " }.joined()
            + String(repeating: "} ", count: layout.depth)
        let chain = levels.joined(separator: ".")
        let use = """
            enum Paths: String { case users = "/items" }
            extension \(chain) {
                static func run() -> String { "\\(Paths.self)" }
            }

            """
        var surface = HTTPRouteCallScanner.declarations(source: use, path: "/p/Use.swift")
        for (index, condition) in conditions.prefix(layout.files).enumerated() {
            let source = "#if \(condition)\n\(nested)\n#endif\n"
            surface.merge(HTTPRouteCallScanner.declarations(source: source, path: "/p/Shared\(index).swift"))
        }
        let lookup = HTTPSupertypeLookup()
        let site = HTTPExtensionSite(path: "/p/Use.swift", branches: [:])
        let isDeclared = surface.extendedTypeMayDeclareGenericParameter(
            "Paths", extensionOf: chain, at: site, in: lookup
        )
        #expect(isDeclared == isGeneric)
        #expect(lookup.genericParameterVisits == layout.depth)
    }

    @Test(
        "익스텐션의 머리에 적힌 경로를 첫 이름부터 다시 따라가도 닿는 타입마다 한 번만 찾는다",
        arguments: [(files: 2, depth: 12), (files: 3, depth: 12), (files: 5, depth: 8)]
    )
    func writtenPathWalkVisitsEachTypeOnce(layout: (files: Int, depth: Int)) {
        // 다른 타입이 `Paths` 를 제네릭 매개변수로 적었으면, 확장한 타입에서 찾지 못한 뒤 적힌 경로의 이름마다 후보를
        // 다시 모은다. 파일마다 조건부로 선언한 같은 중첩 타입은 후보 하나라 주 선언을 보는 횟수가 늘지 않는다.
        let conditions = [
            "!DEBUG && !DEMO && !FAST && !LITE", "DEBUG", "!DEBUG && DEMO", "!DEBUG && !DEMO && FAST",
            "!DEBUG && !DEMO && !FAST && LITE",
        ]
        let levels = (0..<layout.depth).map { "L\($0)" }
        let nested = levels.map { "enum \($0) { " }.joined() + String(repeating: "} ", count: layout.depth)
        let chain = levels.joined(separator: ".")
        let use = """
            enum Paths: String { case users = "/items" }
            struct Unrelated<Paths> {}
            extension \(chain) {
                static func run() -> String { "\\(Paths.self)" }
            }

            """
        var surface = HTTPRouteCallScanner.declarations(source: use, path: "/p/Use.swift")
        for (index, condition) in conditions.prefix(layout.files).enumerated() {
            let source = "#if \(condition)\n\(nested)\n#endif\n"
            surface.merge(HTTPRouteCallScanner.declarations(source: source, path: "/p/Shared\(index).swift"))
        }
        let lookup = HTTPSupertypeLookup()
        let site = HTTPExtensionSite(path: "/p/Use.swift", branches: [:])
        let isDeclared = surface.extendedTypeMayDeclareGenericParameter(
            "Paths", extensionOf: chain, at: site, in: lookup
        )
        #expect(!isDeclared)
        #expect(lookup.genericParameterVisits == layout.depth)
    }

    @Test("래퍼와 이름이 다른 호출은 시그니처 후보를 찾지 않는다")
    func queriesSignaturesOnlyForNamedCalls() {
        let wrappers = [("Endpoint", "send"), ("Client", "request"), ("App", "fetch")].map { owner, name in
            HTTPWrapperDeclaration(
                language: "swift", kind: .function, owner: owner, name: name, methodArg: nil,
                pathArg: .init(label: "path"), defaultMethod: "GET", pathAnchor: .root
            )
        }
        let unrelated = """
            unrelated()
                    self.unrelated(path: "/a")
                    Endpoint.unrelated(path: "/b")
                    api.unrelated(path: "/c")
                    makeClient().unrelated("/d") { _ in }
                    _ = Model(path: "/e")
                    _ = Model.init(path: "/f")
            """
        func queries(_ calls: String) -> Int {
            let source = """
                final class Endpoint {
                    func send(path: String) {}
                    func load(api: Client) {
                        \(calls)
                    }
                }
                final class Client { func request(path: String) {} }
                func fetch(path: String) {}
                """
            return HTTPRouteCallScanner(wrappers: wrappers).collect(source: source, path: "/p/Endpoint.swift").signatureQueries
        }
        #expect(queries(unrelated) == 0)
        // 이름이 같은 호출만 선언 하나에서 한 번씩 찾는다.
        #expect(queries(unrelated + "\nsend(path: \"/x\")\napi.request(path: \"/y\")\nfetch(path: \"/z\")") == 3)
        // 이름이 같아도 소유 타입이 다르다고 알거나 지역 이름이 가리면 찾지 않는다.
        #expect(queries("Client.send(path: \"/x\")\nrequest(path: \"/y\")\nlet send = api.request\nsend(\"/z\")") == 0)
    }

    @Test("한 블록에 래퍼 호출이 여럿이어도 가리는 지역 이름을 찾으려고 블록을 다시 훑지 않는다")
    func scansBlocksOnceForLocalNames() {
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .function, owner: "Endpoint", name: "send", methodArg: nil,
            pathArg: .init(label: "path"), defaultMethod: "GET", pathAnchor: .root
        )
        let calls = (0..<40).map { "send(path: \"/p\($0)\")" }.joined(separator: "\n")
        let source = """
            final class Endpoint {
                func send(path: String) {}
                func load() {
                    \(calls)
                    if ready { \(calls) }
                    let send = { (path: String) in }
                    \(calls)
                }
            }
            """
        let collector = HTTPRouteCallScanner(wrappers: [wrapper]).collect(source: source, path: "/p/Endpoint.swift")
        #expect(collector.calls.count == 80)
        // 두 블록의 선언과, 이름을 선언한 블록의 대입을 한 번씩.
        #expect(collector.functionNames.scannedBlocks == 3)
    }

    @Test("끝없이 이어지는 대입은 한도까지만 거슬러 올라가고 그 뒤로는 래퍼 호출로 확정하지 않는다")
    func stopsFollowingLongReassignmentChains() {
        let wrapper = HTTPWrapperDeclaration(
            language: "swift", kind: .function, owner: "Endpoint", name: "send", methodArg: nil,
            pathArg: .init(index: 0), defaultMethod: "GET", pathAnchor: .root
        )
        func calls(_ reassignments: Int) -> Int {
            let chain = (0..<reassignments).map { _ in "send = ready ? send : make()" }.joined(separator: "\n")
            let source = """
                final class Endpoint {
                    func send(_ path: String) {}
                    func load() {
                        var send = self.send
                        \(chain)
                        send("/items")
                    }
                }
                """
            return HTTPRouteCallScanner(wrappers: [wrapper]).scan(source: source, path: "/p/Endpoint.swift").calls.count
        }
        #expect(calls(10) == 1)
        #expect(calls(HTTPFunctionNameScope.referenceLimit - 1) == 1)
        #expect(calls(HTTPFunctionNameScope.referenceLimit) == 0)
    }

    @Test("선언 표면에 이미 합친 파일은 스캔할 때 프로젝트 표면을 복사해 다시 합치지 않는다")
    func reusesProjectSurfaceForDeclaredFile() {
        let source = "struct Client { func load() {} }\nenum Route: String { case users = \"/users\" }"
        var surface = HTTPDeclarationSurface()
        surface.merge(HTTPRouteCallScanner.declarations(source: source, path: "/p/Client.swift"))
        surface.merge(HTTPRouteCallScanner.declarations(source: "struct Other {}", path: "/p/Other.swift"))
        let scanner = HTTPRouteCallScanner(wrappers: [], surface: surface)
        #expect(scanner.collect(source: source, path: "/p/Client.swift").surface == surface)
    }

    @Test("표면에 없는 파일과 경로 없이 만든 표면은 지금처럼 그 파일의 선언을 더해 훑는다")
    func mergesFilesOutsideTheSurface() {
        let source = "struct Client { func load() {} }"
        let other = HTTPRouteCallScanner.declarations(source: "struct Other {}", path: "/p/Other.swift")
        let merged = HTTPRouteCallScanner(wrappers: [], surface: other).collect(source: source, path: "/p/Client.swift")
        #expect(merged.surface.typeChains == ["Client", "Other"])
        #expect(merged.surface.functions["Client\0load"]?.count == 1)
        // 경로 없는 표면은 파일을 가를 수 없어 같은 소스라도 다시 합친다(시그니처 목록이 겹칠 뿐 판정은 같다).
        let unnamed = HTTPRouteCallScanner(wrappers: [], surface: HTTPRouteCallScanner.declarations(source: source))
        #expect(unnamed.collect(source: source, path: "").surface.functions["Client\0load"]?.count == 2)
    }

    @Test("이미 합친 파일을 다시 합치지 않아도 같은 파일 상수·enum 원시값 경로는 합칠 때와 같다")
    func skippingMergeKeepsScanResult() {
        let source = """
            import Foundation
            enum Route: String { case users = "/users" }
            enum API { static let base = "https://api.example.com"; typealias Path = Route }
            struct Client {
                func load() { _ = URLRequest(url: URL(string: API.base + Route.users.rawValue)!) }
                func alias() { _ = URLRequest(url: URL(string: API.base + API.Path.users.rawValue)!) }
            }
            """
        let path = "/p/Client.swift"
        let surface = HTTPRouteCallScanner.declarations(source: source, path: path)
        let declared = HTTPRouteCallScanner(wrappers: [], surface: surface)
        let standalone = HTTPRouteCallScanner(wrappers: [])
        let reused = declared.scan(source: source, path: path)
        #expect(reused == standalone.scan(source: source, path: path))
        #expect(reused.calls.map(\.fact.isDynamic) == [false, false])
    }

    @Test("값 흐름 재스캔이 실제 경로 표기를 써도 같은 파일 상수·enum 원시값 경로는 1차 패스와 같다")
    func rescanUnderCanonicalSpellingMatchesFirstPass() {
        // 재스캔은 값 흐름 상수의 위치와 맞추려고 실제 경로를 쓴다. 표면은 1차 패스의 표기로 합쳐져 있어,
        // 그 파일의 선언을 다시 합치면 같은 선언이 위치 표기만 다른 두 벌이 되고 유일성 검사가 경로를 거부한다.
        let source = """
            import Foundation
            enum Route: String { case users = "/users" }
            enum API { static let base = "https://api.example.com" }
            func load() { _ = URLRequest(url: URL(string: API.base + Route.users.rawValue)!) }
            """
        let declared = "/link/App/Load.swift"
        let canonical = "/real/App/Load.swift"
        let surface = HTTPRouteCallScanner.declarations(source: source, path: declared)
        let scanner = HTTPRouteCallScanner(wrappers: [], surface: surface)
        let first = scanner.scan(source: source, path: declared)
        let rescan = scanner.scan(source: source, path: canonical, declaredPath: declared)
        #expect(first.calls.map(\.fact.isDynamic) == [false])
        #expect(rescan.calls.map(\.fact.channel) == first.calls.map(\.fact.channel))
        #expect(rescan.calls.map(\.fact.isDynamic) == [false])
        #expect(rescan.calls.map(\.fact.location.path) == [canonical])
        #expect(scanner.collect(source: source, path: canonical, declaredPath: declared).surface == surface)
    }

    /// 준수 이름 닫힘의 선형 정의. 상속 이름마다 마지막 구성 요소가 같은 프로젝트 프로토콜 사슬을 모두 훑는다.
    private func naiveConformedNames(of chain: String, in surface: HTTPDeclarationSurface) -> Set<String> {
        var seen: Set<String> = []
        var queue = Array(surface.inheritedNames[chain] ?? [])
        while let name = queue.popLast() {
            guard seen.insert(name).inserted else { continue }
            for protocolChain in surface.protocolChains
            where protocolChain.split(separator: ".").last == Substring(name) {
                queue.append(contentsOf: surface.inheritedNames[protocolChain] ?? [])
            }
        }
        return seen
    }

    @Test("라우터 사슬과 준수 이름은 프로토콜 이름 색인으로 구해도 선형 정의와 같다")
    func routerChainsMatchLinearDefinition() {
        var surface = HTTPDeclarationSurface()
        surface.merge(HTTPRouteCallScanner.declarations(source: """
            import Moya
            import Alamofire
            protocol BaseTarget: TargetType {}
            protocol AuthTarget: BaseTarget, Codable {}
            enum Outer { protocol BaseTarget: Sendable {} }
            enum Users: AuthTarget { case list }
            struct Login: Outer.BaseTarget {}
            enum Router: URLRequestConvertible { case home }
            protocol Cycle: Loop {}
            protocol Loop: Cycle {}
            struct Looping: Loop {}
            extension Login: BaseTarget {}
            """, path: "/p/Targets.swift"))
        surface.merge(HTTPRouteCallScanner.declarations(source: """
            protocol URLRequestConvertible {}
            enum Shadowed: URLRequestConvertible { case a }
            struct Plain: Codable {}
            """, path: "/p/Shadow.swift"))
        let naive = surface.typeChains.filter { chain in
            guard !surface.protocolChains.contains(chain) else { return false }
            let names = naiveConformedNames(of: chain, in: surface)
            return HTTPRouterKind.allCases.contains {
                names.contains($0.rawValue) && !surface.declaresTypeNamed($0.rawValue)
            }
        }.sorted()
        #expect(surface.routerChains == naive)
        #expect(surface.routerChains == ["Login", "Users"])
        for chain in surface.typeChains.sorted() {
            #expect(surface.conformedNames(of: chain) == naiveConformedNames(of: chain, in: surface), "\(chain)")
        }
    }

    @Test("접미 표기로 찾는 타입 사슬은 마지막 이름 색인으로 구해도 선형 대조와 같다")
    func suffixLookupMatchesLinearFilter() {
        var surface = HTTPDeclarationSurface()
        surface.merge(HTTPRouteCallScanner.declarations(source: """
            enum Paths { enum V1 { static let users = "/v1" } }
            enum V1 {}
            struct PathsV2 {}
            extension Outer.Paths { static let more = "/more" }
            """, path: "/p/A.swift"))
        surface.merge(HTTPRouteCallScanner.declarations(
            source: "enum Outer { enum Paths { static let users = \"/outer\" } }", path: "/p/B.swift"))
        surface.merge(HTTPRouteCallScanner.declarations(source: "enum Paths {}", path: "/p/C.swift"))
        let types = [["Paths"], ["V1"], ["Paths", "V1"], ["Outer", "Paths"], ["Missing"], ["PathsV2"], ["Outer"], []]
        for type in types {
            let linear = surface.typeChains.filter { chain in
                let components = chain.split(separator: ".").map(String.init)
                return components.count >= type.count && Array(components.suffix(type.count)) == type
            }.sorted()
            #expect(surface.typeChains(endingWith: type) == linear, "\(type)")
        }
    }

    @Test("load 가 여럿이어도 웹 뷰인지는 수신자 타입마다 한 번만 보고 프로토콜 색인을 만들지 않는다")
    func judgesWebViewsOncePerType() {
        let protocols = (0..<30).map { "protocol P\($0) {}" }.joined(separator: "\n")
        let loads = (0..<40).map { "loader.load(URLRequest(url: URL(string: \"https://x.com/p\($0)\")!))" }.joined(separator: "\n")
        let collector = HTTPRouteCallScanner(wrappers: []).collect(source: """
            \(protocols)
            struct Loader { func load(_ request: URLRequest) {} }
            func run(loader: Loader) {
            \(loads)
            }
            """, path: "/p/App.swift")
        #expect(collector.calls.count == 40)
        #expect(collector.webViewQueries == 1)
        #expect(collector.conformanceQueries == 0)
    }

    @Test("서로 다른 지역 이름이 많아도 선언을 찾으려고 블록을 다시 훑지 않는다", arguments: [5, 40])
    func scansBlocksOnceForDistinctNames(count: Int) {
        let calls = (0..<count).map { "let u\($0) = URL(string: \"https://x.com/p\($0)\")!\n_ = URLRequest(url: u\($0))" }
        let collector = HTTPRouteCallScanner(wrappers: []).collect(
            source: "func run() {\n\(calls.joined(separator: "\n"))\n}", path: "/p/App.swift"
        )
        #expect(collector.calls.count == count)
        #expect(collector.functionNames.scannedBlocks == 1)
    }
}
