import CartographCore
@testable import CartographKit
import CartographTestSupport
import Foundation
import Testing

/// README 의 `http-wrappers` 예시를 실제 파서와 스캐너로 읽는다. 예시만 보고 선언을 쓰므로 틀리면 안 된다.
@Suite("README 의 HTTP 래퍼 예시")
struct HTTPWrapperReadmeTests {
    /// 문서의 `http-wrappers` JSON 코드 블록들. 순서대로 v1, v2 배열, v2 오버로드 예시다.
    private static func examples(in file: String) throws -> [String] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
        return text.components(separatedBy: "```json\n").dropFirst().compactMap { $0.components(separatedBy: "\n```").first }
            .filter { $0.contains("\"http-wrappers\"") }
    }

    @Test("두 README 의 선언 예시는 서로 같고 파서가 받는다")
    func examplesParse() throws {
        let english = try Self.examples(in: "README.md")
        #expect(try Self.examples(in: "README.ko.md") == english)
        let parsed = try english.map { try HTTPWrapperFile.parse(Data($0.utf8), path: "README.md") }
        #expect(parsed.map(\.count) == [1, 1, 3])
        #expect(parsed.last?.map(\.pathSuffix.count) == [0, 1, 1])
    }

    @Test("오버로드 예시는 README 가 적은 경로를 낸다")
    func overloadExampleProducesTheDocumentedPaths() throws {
        let source = """
            enum Verb { case get, post }
            enum PathKind: String { case items = "/a/b" }
            struct Endpoint {
                init(pathKind: PathKind, method: Verb) {}
                init(pathKind: PathKind, method: Verb, suffix: String) {}
                init(pathKind: PathKind, method: Verb, suffixes: [String]) {}
            }
            func load(id: String) {
                _ = Endpoint(pathKind: .items, method: .get)
                _ = Endpoint(pathKind: .items, method: .get, suffix: id)
                _ = Endpoint(pathKind: .items, method: .get, suffixes: [id, "x"])
            }
            """
        var configuration = CartographConfiguration.default
        configuration.projectPath = "/p"
        let service = CartographService(configuration: configuration, environment: CartographEnvironment(
            fileSystem: InMemoryFileSystem(files: [
                "/p/Sources/Api.swift": source, "/w.json": try #require(try Self.examples(in: "README.md").last),
            ]),
            indexProviderOverride: StaticIndexProvider(IndexSnapshot())
        ))
        let document = try service.routeCalls(wrappersPath: "/w.json")
        #expect(document.facts.map(\.channel) == ["/a/b", "/a/b/{}", "/a/b/{}/x"])
        #expect(document.limitations.allSatisfy { $0.hasPrefix("missing-route-usrs:") })
    }
}
