import CartographCore
@testable import CartographSyntax
import Testing

@Suite("HTTP 래퍼 시그니처")
struct HTTPCallableSignatureTests {
    private func signature(_ parameters: String) throws -> HTTPCallableSignature {
        let surface = HTTPRouteCallScanner.declarations(source: "struct Endpoint { init(\(parameters)) {} }")
        return try #require(surface.initializerSignatures["Endpoint"]?.first)
    }

    private static let constructor = HTTPWrapperDeclaration(
        language: "swift", kind: .constructor, owner: "Endpoint", name: "init",
        methodArg: nil, pathArg: .init(label: "path"), defaultMethod: "GET", pathAnchor: .root
    )

    @Test("매개변수 타입을 문자열·문자열 배열·조각이 아닌 타입·모르는 타입으로 가른다")
    func parameterKinds() throws {
        let expected: [(String, HTTPParameterKind)] = [
            ("String", .string), ("String?", .string), ("Swift.String", .string), ("(String)", .string),
            ("Substring", .string), ("any StringProtocol", .string), ("@autoclosure () -> String", .other),
            ("[String]", .stringArray), ("[String]?", .stringArray), ("[String?]", .stringArray),
            ("Array<String>", .stringArray), ("Swift.Array<String>?", .stringArray), ("String...", .stringArray),
            ("Bool", .other), ("TimeInterval", .other), ("Data?", .other), ("[String: String]", .other),
            ("() -> Void", .other), ("(String, Int)", .other), ("[Bool]", .other), ("DateComponents", .other),
            ("Int", .unknown), ("Segments", .unknown), ("[Int]", .unknown), ("Array<Tag>", .unknown), ("Array", .unknown),
        ]
        for (type, kind) in expected {
            #expect(try signature("value: \(type)").kinds == [kind], "\(type)")
        }
    }

    @Test("생략한 인자의 뜻을 정하도록 기본값을 리터럴과 모르는 식으로 가른다")
    func parameterDefaults() throws {
        let expected: [(String, HTTPParameterDefault)] = [
            ("value: String", .required), ("value: String? = nil", .nilLiteral), ("value: String = \"details\"", .string("details")),
            ("value: String = (\"a\")", .string("a")), ("value: String = \"\"", .string("")), ("value: [String] = []", .strings([])),
            ("value: [String] = [\"a\", \"b\"]", .strings(["a", "b"])), ("value: [String] = [\"a\", other]", .opaque),
            ("value: String = \"\\(shared)\"", .opaque), ("value: String = Defaults.suffix", .opaque), ("value: Int = 1", .opaque),
        ]
        for (parameter, value) in expected {
            #expect(try signature(parameter).defaultValues == [value], "\(parameter)")
        }
    }

    @Test("호출 인자를 매개변수에 맞추고 남은 필수 매개변수는 후행 클로저 수만큼만 채운다")
    func argumentMapping() throws {
        let value = try signature("_ path: String, suffix: String? = nil, retries: Int = 0, completion: () -> Void")
        #expect(value.names == ["path", "suffix", "retries", "completion"])
        #expect(value.mapping([nil, "retries", "completion"]) == [0, 2, 3])
        #expect(value.mapping([nil]) == nil)
        #expect(value.mapping([nil, "suffix"], trailingClosures: 1) == [0, 1])
        #expect(value.mapping(["path"], trailingClosures: 1) == nil)
        #expect(value.mapping([nil, "completion", "suffix"]) == nil)
    }

    @Test("함수 오버로드도 타입과 기본값을 함께 기록한다")
    func functionSignatures() throws {
        let surface = HTTPRouteCallScanner.declarations(source: """
            final class Client {
                func send(path: String, suffix: String = "x") {}
                func send(path: String, tags: [String]) {}
            }
            func fetch(_ path: String) {}
            """)
        let sends = try #require(surface.functionSignatures["Client\0send"])
        #expect(sends.map(\.labels) == [["path", "suffix"], ["path", "tags"]])
        #expect(sends.map(\.kinds) == [[.string, .string], [.string, .stringArray]])
        #expect(surface.functions["Client\0send"]?.count == 2)
        #expect(surface.functionSignatures["\0fetch"]?.first?.labels == [nil])
    }

    @Test("래퍼 소유 타입의 속성 종류는 표기와 문자열 초기식에서 읽고, 선언이 갈리면 모른다고 한다")
    func memberKinds() {
        let surface = HTTPRouteCallScanner.declarations(source: """
            struct Endpoint {
                var tail: String?
                var pieces = [String]()
                var words = ["a"]
                var name = "x"
                var timeout: Double = 3
                var mixed: String
            }
            extension Endpoint { struct Inner { var tail: Int } }
            """)
        let kinds = ["tail", "pieces", "words", "name", "timeout", "absent"].map {
            surface.memberKind(named: $0, of: Self.constructor)
        }
        #expect(kinds == [.string, .stringArray, .stringArray, .string, .other, .unknown])
        var merged = surface
        merged.merge(HTTPRouteCallScanner.declarations(source: "enum Other { struct Endpoint { var mixed: Bool } }"))
        #expect(merged.memberKind(named: "mixed", of: Self.constructor) == .unknown)
    }
}
