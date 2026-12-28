import CartographCore
@testable import CartographSyntax
import Testing

/// 내장 `URLSession`·`URLRequest` 경로에서, 바뀐 URL 과 가려진 이름을 처음 값으로 확정하지 않는지 본다.
@Suite("지역 URL 의 변경과 가림")
struct HTTPLocalURLTests {
    private func scan(_ source: String) -> RouteCallScanResult {
        HTTPRouteCallScanner(wrappers: []).scan(source: source, path: "/p/App.swift")
    }

    private func routes(_ source: String) -> [String] {
        scan(source).calls.map { "\($0.fact.method ?? "?") \($0.fact.channel ?? "nil")" }
    }

    /// `body` 를 함수 하나에 넣어 읽는다. `u` 는 읽을 수 없는 옵셔널 URL 이다.
    private func function(_ body: String) -> String {
        "func run(flag: Bool, u: URL?) async throws {\n\(body)\n}"
    }

    private static let send = "_ = try await URLSession.shared.data(from: url)"
    private static let api = "var url = URL(string: \"https://x.com/api\")!"

    // MARK: URL 변경

    @Test("쓰기 전에 바뀌었을 수 있는 URL 은 처음 경로로 확정하지 않고 읽지 못한 요청으로 센다", arguments: [
        "\(api)\nurl.append(path: \"users\")\n\(send)",
        "\(api)\nurl.appendPathComponent(\"orders\")\n_ = URLRequest(url: url)",
        "\(api)\nurl.deleteLastPathComponent()\n\(send)",
        "\(api)\nif flag { url = URL(string: \"https://x.com/admin\")! }\n\(send)",
        "\(api)\nrewrite(&url)\n\(send)",
        "\(api)\n#if DEBUG\nurl = URL(string: \"https://x.com/v2\")!\n#endif\n\(send)",
        "var url = URL(string: \"https://x.com/api\")\nurl?.appendPathComponent(\"tail\")\n_ = URLRequest(url: url!)",
        "\(api)\n(url, _) = (u!, 1)\n\(send)",
        // 다음 회차에서는 뒤에 적은 변경이 먼저 실행된다.
        "\(api)\nfor _ in 0..<2 {\n\(send)\nurl.append(path: \"next\")\n}",
        // 지역 함수는 적힌 자리보다 먼저 부를 수 있다.
        "\(api)\nfunc bump() { url.append(path: \"x\") }\nbump()\n\(send)",
        "guard var url = URL(string: \"https://x.com/api\") else { return }\nurl.append(path: \"users\")\n\(send)",
        "\(api)\nurl.append(path: \"a\")\nlet copy = url\n_ = URLRequest(url: copy)",
    ])
    func mutatedURL(body: String) {
        let result = scan(function(body))
        #expect(result.calls.isEmpty)
        #expect(result.counts.unreadableSinks == 1)
    }

    @Test("바뀌지 않은 var, 쓴 뒤의 변경, query 추가, 안쪽 동명 변수의 변경은 경로를 읽는 데 방해가 되지 않는다", arguments: [
        "\(api)\n\(send)",
        "\(api)\n\(send)\nurl.append(path: \"later\")",
        "\(api)\nurl.append(queryItems: [])\n\(send)",
        "\(api)\ndo { var url = URL(string: \"https://x.com/inner\")!; url.append(path: \"x\") }\n\(send)",
        "\(api)\nlet same = url == u\n\(send)",
        "let base = URL(string: \"https://x.com\")!\nlet url = base.appendingPathComponent(\"api\")\n\(send)",
        "guard let url = URL(string: \"https://x.com/api\") else { return }\nTask { \(send) }",
        "let other = u, url = URL(string: \"https://x.com/api\")!\n\(send)",
        "let url = URL(string: \"https://x.com/api\")\nguard let url else { return }\n\(send)",
    ])
    func unchangedURL(body: String) {
        let result = scan(function(body))
        #expect(routes(function(body)) == ["GET /api"])
        #expect(result.counts.unreadableSinks == 0)
    }

    @Test("만든 뒤 request.url 을 바꾸면 처음 경로를 내지 않는다", arguments: [
        "r.url = URL(string: \"https://x.com/real\")!",
        "r.url?.appendPathComponent(\"tail\")",
        "r.url!.append(path: \"tail\")",
        "if flag { r.url = u }",
        "rewrite(&r.url)",
    ])
    func rewrittenRequestURL(change: String) {
        let result = scan(function("""
            var r = URLRequest(url: URL(string: "https://x.com/base")!)
            \(change)
            _ = try await URLSession.shared.data(for: r)
            """))
        #expect(result.calls.isEmpty)
        #expect(result.counts.unreadableSinks == 1)
    }

    @Test("request 의 다른 속성, query 추가, 다른 요청의 url 변경은 경로를 막지 않는다", arguments: [
        "r.timeoutInterval = 3",
        "r.url?.append(queryItems: [])",
        "print(r.url as Any)",
        "do { var r = URLRequest(url: u!); r.url = u }",
    ])
    func unchangedRequestURL(change: String) {
        #expect(routes(function("""
            var r = URLRequest(url: URL(string: "https://x.com/base")!)
            \(change)
            _ = try await URLSession.shared.data(for: r)
            """)).first == "GET /base")
    }

    // MARK: 동사

    @Test("보내기 전에 반드시 실행하지 않는 httpMethod 대입은 동사를 확정하지 않는다", arguments: [
        "if flag { r.httpMethod = \"POST\" }\nSEND",
        "switch flag { case true: r.httpMethod = \"POST\"\ndefault: break }\nSEND",
        "#if DEBUG\nr.httpMethod = \"POST\"\n#endif\nSEND",
        "if flag { r.httpMethod = \"POST\"; SEND } else { SEND }",
        "SEND\nr.httpMethod = \"POST\"\nSEND",
        "if flag { r.httpMethod = \"POST\" }",
    ])
    func conditionalVerb(body: String) {
        #expect(routes(verbSource(body)) == ["? /things"])
    }

    @Test("보내는 자리마다 앞에서 반드시 지나온 대입과, 초기 동사와 같은 조건부 대입은 동사를 확정한다", arguments: [
        ("r.httpMethod = \"POST\"\nSEND", "POST"),
        ("r.httpMethod = \"POST\"\nif flag { SEND }", "POST"),
        ("do { r.httpMethod = \"POST\"; SEND } catch {}", "POST"),
        ("r.httpMethod = \"POST\"", "POST"),
        ("if flag { r.httpMethod = \"GET\" }\nSEND", "GET"),
        ("SEND", "GET"),
    ])
    func provenVerb(body: String, verb: String) {
        #expect(routes(verbSource(body)) == ["\(verb) /things"])
    }

    private func verbSource(_ body: String) -> String {
        function("var r = URLRequest(url: URL(string: \"https://x.com/things\")!)\n"
            + body.replacingOccurrences(of: "SEND", with: "_ = try await URLSession.shared.data(for: r)"))
    }

    // MARK: 가림

    @Test("매개변수·클로저 인자·조건 바인딩이 가린 이름을 바깥 URL 상수로 풀지 않는다")
    func shadowedNames() {
        let result = scan("""
            struct S {
                let url = URL(string: "https://x.com/default")!
                func param(url: URL) async throws {
                    var r = URLRequest(url: url); r.httpMethod = "DELETE"
                    _ = try await URLSession.shared.data(for: r)
                }
                func closure(urls: [URL]) {
                    let url = URL(string: "https://x.com/outer")!
                    _ = urls.map { url in URLRequest(url: url) }
                }
                func condition(u: URL?) async throws {
                    let url = URL(string: "https://x.com/outer2")!
                    if let url = u { _ = try await URLSession.shared.data(from: url) }
                }
                func pattern(urls: [URL]) {
                    for url in urls { _ = URLRequest(url: url) }
                }
            }
            """)
        #expect(result.calls.isEmpty)
        #expect(result.counts.undeclaredWrapperSinks == 2)
        #expect(result.counts.unreadableSinks == 2)
    }

    @Test("가려진 base 에 붙인 경로는 바깥 상수의 경로를 앞에 붙이지 않는다")
    func shadowedBase() throws {
        let result = scan("""
            struct S {
                let url = URL(string: "https://x.com/default")!
                func appended(url: URL) async throws {
                    _ = try await URLSession.shared.data(from: url.appendingPathComponent("tail"))
                }
            }
            """)
        let fact = try #require(result.calls.first?.fact)
        #expect(fact.channel == "/tail")
        #expect(fact.pathAnchor == .base)
    }

    @Test("가리지 않은 멤버와 self 로 적은 멤버, 끝난 블록 뒤의 이름은 그대로 읽는다")
    func visibleNames() {
        #expect(routes("""
            struct S {
                let url = URL(string: "https://x.com/default")!
                func member() { _ = try? URLSession.shared.data(from: url) }
                func explicit(url: URL) { _ = try? URLSession.shared.data(from: self.url) }
                func ended() {
                    do { let url = URL(string: "https://x.com/inner")!; _ = url }
                    _ = try? URLSession.shared.data(from: url)
                }
            }
            """) == ["GET /default", "GET /default", "GET /default"])
    }

    // MARK: 읽지 못한 요청

    @Test("웹 뷰가 아닌 수신자의 load 는 요청으로 읽는다")
    func loadOnProjectClient() {
        let result = scan("""
            struct Loader { func load(_ request: URLRequest) async throws {} }
            struct Client {
                let loader: Loader
                func a() async throws { try await loader.load(URLRequest(url: URL(string: "https://x.com/loaded")!)) }
                func b(target: Target) async throws { try await loader.load(URLRequest(url: target.url)) }
                func c(webViewModel: Model) { webViewModel.load(URLRequest(url: URL(string: "https://x.com/model")!)) }
            }
            """)
        #expect(result.calls.map(\.fact.channel) == ["/loaded", "/model"])
        #expect(result.counts.undeclaredWrapperSinks == 1)
    }

    @Test("타입이나 이름이 웹 뷰라고 말하는 수신자의 load 는 사실도 한계도 아니다")
    func pageLoads() {
        let result = scan("""
            final class Page: WKWebView {
                func open() { self.load(URLRequest(url: URL(string: "https://x.com/a")!)) }
            }
            struct Screen {
                func a(_ view: WKWebView) { view.load(URLRequest(url: URL(string: "https://x.com/a")!)) }
                func b() { WKWebView(frame: .zero).load(URLRequest(url: URL(string: "https://x.com/b")!)) }
                func c() { coordinator.helpWebView?.load(URLRequest(url: URL(string: "https://x.com/c")!)) }
                func d(page: Page) { page.load(URLRequest(url: URL(string: "https://x.com/d")!)) }
            }
            """)
        #expect(result.calls.isEmpty)
        #expect(result.counts == RouteCallScanCounts())
    }

    @Test("URLSession 임이 분명한 호출은 URL 을 읽지 못해도 센다")
    func unreadableSessionURL() {
        let result = scan("""
            func a() async throws {
                #if DEBUG
                let url = URL(string: "https://x.com/debug")!
                #else
                let url = URL(string: "https://x.com/release")!
                #endif
                _ = try await URLSession.shared.data(from: url)
            }
            func b(session: URLSession, target: Target) async throws { _ = try await session.data(from: target.url) }
            func c(url: URL) { _ = URLSession.shared.dataTask(with: url) }
            """)
        #expect(result.calls.isEmpty)
        #expect(result.counts.unreadableSinks == 1)
        #expect(result.counts.undeclaredWrapperSinks == 2)
    }

    @Test("수신자나 인자가 분명하지 않은 호출은 세지 않는다")
    func unrelatedDataCalls() {
        let result = scan("""
            func a(cache: Cache, key: Key) { _ = cache.data(from: key) }
            func b(request: URLRequest) { _ = URLSession.shared.dataTask(with: request) }
            func c(request: URLRequest) { _ = URLSession.shared.dataTaskPublisher(for: request) }
            """)
        #expect(result.calls.isEmpty)
        #expect(result.counts == RouteCallScanCounts())
    }
}
