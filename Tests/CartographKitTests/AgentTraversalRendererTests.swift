import CartographCore
@testable import CartographKit
import CartographTestSupport
import Foundation
import Testing

@Suite("impact --format agent 출력")
struct AgentTraversalRendererTests {
    @Test("도달 심볼을 깊이·위치·이름·근거·소스 줄 한 줄로 내고 방향에 맞는 머리말을 쓴다")
    func rendersOneLinePerSymbol() throws {
        let service = service(callers: 2)
        #expect(try service.agentTraversal(symbols: ["s:target"]).output == """
            [IMPACT] target (Sources/Target.swift:2) | reached:2 | depth:2
              d1 Sources/Callers.swift:1 caller0 [direct] | func caller0() { target() }
              d2 Sources/Callers.swift:2 caller1 [direct] | func caller1() { target() }

            """)
        let forward = try service.agentTraversal(symbols: ["s:caller1"], direction: "dependencies").output
        #expect(forward == """
            [REACH] caller1 (Sources/Callers.swift:2) | reached:2 | depth:2
              d1 Sources/Callers.swift:1 caller0 [direct] | func caller0() { target() }
              d2 Sources/Target.swift:2 target [direct] | func target() {}

            """)
    }

    @Test("20줄까지만 보이고 머리말은 전체 개수를, 마지막 줄은 생략한 개수를 말한다")
    func capsLinesAndCountsOmitted() throws {
        let exact = try service(callers: 20).agentTraversal(symbols: ["s:target"]).output
        #expect(rows(exact).count == 20)
        #expect(!exact.contains("more (re-run"))
        let over = try service(callers: 25).agentTraversal(symbols: ["s:target"]).output
        #expect(rows(over).count == 20)
        #expect(over.contains("| reached:25 | depth:25\n"))
        #expect(over.hasSuffix("  ... +5 more (re-run with --format json for full list)\n"))
        let wide = try service(callers: 25).agentTraversal(
            symbols: ["s:target"], lineLimit: 3, detailFormat: "language-traversal").output
        #expect(rows(wide).count == 3)
        #expect(wide.hasSuffix("  ... +22 more (re-run with --format language-traversal for full list)\n"))
    }

    @Test("한계는 개수 한 줄로 접고, 해석하지 못한 root 는 이름을 남긴 뒤 사용 오류로 알린다")
    func summarizesLimitationsAndMissingRoots() throws {
        let service = service(callers: 1)
        let document = try service.languageTraversalDocument(symbols: ["s:target", "Missing"])
        let outcome = try service.agentTraversal(symbols: ["s:target", "Missing"])
        #expect(outcome.subjectNotFound)
        #expect(outcome.output.hasPrefix("[IMPACT] target (Sources/Target.swift:2), Missing (not-found) "
            + "| reached:1 | depth:1 | truncated:root-not-found\n"))
        #expect(document.limitations.count == 1)
        #expect(outcome.output.hasSuffix("\nnot-found: Missing\n"
            + "unknown: 1 repo-wide limitation(s) (see --format json)\n"))
        #expect(!outcome.output.contains(document.limitations[0]))
    }

    @Test("깊이로 잘린 순회는 전부 본 것처럼 보이지 않는다")
    func marksDepthTruncation() throws {
        let output = try service(callers: 3).agentTraversal(symbols: ["s:target"], maxDepth: 1).output
        #expect(output.hasPrefix("[IMPACT] target (Sources/Target.swift:2) | reached:1 | depth:1 | truncated:depth\n"))
    }

    @Test("미리보기는 72자에서 자르고 제어 문자를 빼며, 읽을 수 없는 줄이면 미리보기만 뺀다")
    func boundsAndSanitizesPreview() throws {
        let long = "\tlet\tvalue = \u{1B}[31m\"" + String(repeating: "가", count: 100) + "\"\r"
        let output = try service(callers: 1, source: long).agentTraversal(symbols: ["s:target"]).output
        let preview = try #require(rows(output).first?.components(separatedBy: " | ").last)
        #expect(preview.count == 72)
        #expect(preview.hasPrefix("let value = [31m\"가"))
        for source in [nil, ""] as [String?] {
            let bare = try service(callers: 2, source: source).agentTraversal(symbols: ["s:target"]).output
            #expect(rows(bare) == ["  d1 Sources/Callers.swift:1 caller0 [direct]",
                                   "  d2 Sources/Callers.swift:2 caller1 [direct]"])
        }
    }

    @Test("agent 를 더해도 기존 순회 문서는 그대로 JSON 이고 도달 정점을 줄이지 않는다")
    func keepsExchangeDocument() throws {
        let service = service(callers: 25)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let output = try service.languageTraversal(symbols: ["s:target"], generatedAt: date).output
        let object = try #require(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        #expect(object["format"] as? String == "language-traversal")
        #expect((object["reached"] as? [Any])?.count == 25)
        #expect(object["truncated"] as? Bool == false)
    }

    private func rows(_ output: String) -> [String] {
        output.split(separator: "\n").map(String.init).filter { $0.hasPrefix("  d") }
    }

    /// 호출자마다 소스 한 줄이 있는 기본 픽스처.
    private func service(callers: Int) -> CartographService {
        service(callers: callers, source: (0..<callers).map { "func caller\($0)() { target() }" }.joined(separator: "\n"))
    }

    /// `target` ← `caller0` ← `caller1` … 사슬. `source` 는 호출자 파일의 내용이고 nil 이면 파일이 없다.
    private func service(callers: Int, source: String?) -> CartographService {
        let path = "/p/Sources/Callers.swift"
        var builder = SnapshotBuilder(module: "App", path: "/p/Sources/Target.swift")
        builder.symbol("s:target", name: "target()", kind: .function, line: 2)
        for index in 0..<callers {
            builder.symbol("s:caller\(index)", name: "caller\(index)()", kind: .function, path: path, line: index + 1)
            builder.reference(from: "s:caller\(index)", to: index == 0 ? "s:target" : "s:caller\(index - 1)",
                kind: .call, path: path)
        }
        var files = ["/p/Sources/Target.swift": "// target\nfunc target() {}\n"]
        files[path] = source
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        return CartographService(configuration: configuration, environment: .init(
            fileSystem: InMemoryFileSystem(currentDirectoryPath: "/p", files: files),
            indexProviderOverride: StaticIndexProvider(builder.build())))
    }
}
