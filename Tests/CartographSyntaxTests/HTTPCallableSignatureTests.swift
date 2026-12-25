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
            // 문자열과 배열을 받을 수 있는 타입.
            ("Encodable", .unknown), ("any Encodable", .unknown), ("(any Codable)?", .unknown), ("some Hashable", .unknown),
            ("any CustomStringConvertible", .unknown), ("Any", .unknown), ("AnyHashable", .unknown), ("any Sendable", .unknown),
            ("Int...", .unknown), ("Bool...", .other), ("[any Encodable]", .unknown),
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

    @Test("가변 매개변수는 0개·1개·여러 개를 받고 뒤의 필수 레이블은 그대로 요구한다")
    func variadicMapping() throws {
        let last = try signature("path: String, suffix: String = \"x\", flags: Int...")
        #expect(last.isVariadic == [false, false, true])
        #expect(last.mapping(["path"]) == [0])
        #expect(last.mapping(["path", "flags"]) == [0, 2])
        #expect(last.mapping(["path", "flags", nil, nil]) == [0, 2, 2, 2])
        #expect(last.mapping(["path", nil]) == nil)
        let middle = try signature("path: String, tags: Int..., retry: Bool")
        #expect(middle.mapping(["path", "retry"]) == [0, 2])
        #expect(middle.mapping(["path", "tags", nil, "retry"]) == [0, 1, 1, 2])
        #expect(middle.mapping(["path", "tags", nil]) == nil)
        let unlabelled = try signature("_ parts: String..., retry: Bool = true")
        #expect(unlabelled.mapping([]) == [])
        #expect(unlabelled.mapping([nil, nil, "retry"]) == [0, 0, 1])
        #expect(try signature("path: String, tags: String").isVariadic == [false, false])
    }

    @Test("상위 타입은 소스에서 끝까지 따라가고, 소스 밖이나 읽지 못하는 이름이 있으면 불완전하다고 한다")
    func supertypes() {
        func supertypes(_ source: String) -> HTTPSupertypes {
            HTTPRouteCallScanner.declarations(source: source).supertypes(of: "Endpoint")
        }
        let known = supertypes("class Root {}\nprotocol P {}\nclass Base: Root {}\nclass Endpoint: Base, P & Sendable {}")
        #expect(known.chains.map(\.chain) == ["Base", "P", "Root"])
        #expect(known.isComplete)
        let extended = supertypes("struct Endpoint: Codable, Hashable {}\nprotocol P {}\nextension Endpoint: P {}")
        #expect(extended.chains.map(\.chain) == ["P"])
        #expect(extended.isComplete)
        for source in [
            "class Endpoint: KitClient {}", "class Base: KitClient {}\nclass Endpoint: Base {}",
            "class Root {}\ntypealias Base = Root\nclass Endpoint: Base {}", "struct Endpoint: Codable, Requesting {}",
            // 별칭은 같은 이름의 다른 타입이나 표준 타입보다 먼저 보일 수 있다.
            "enum Other { class Base {} }\ntypealias Base = KitClient\nclass Endpoint: Base {}",
            "typealias ObservableObject = KitClient\nclass Endpoint: ObservableObject {}",
        ] {
            #expect(!supertypes(source).isComplete, "\(source)")
        }
        // 서로를 가리키는 잘못된 소스에서도 끝난다.
        #expect(supertypes("class Base: Endpoint {}\nclass Endpoint: Base {}").chains.map(\.chain) == ["Base"])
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
