@testable import CartographSyntax
import Testing

/// 이니셜라이저를 적지 않은 타입을 어떤 호출로 만들 수 있는지.
///
/// `Provider.APIClient(host:)` 가 중첩한 타입을 만드는지 프로토콜의 팩터리를 부르는지 가릴 때 쓴다. 만들 수 있다고
/// 증명하지 못하면 nil 이고, 그때는 호출을 생성자로 확정하지 않는다.
@Suite("HTTP 컴파일러가 준 이니셜라이저")
struct HTTPImplicitInitializerTests {
    private static let wrapper = "@propertyWrapper struct Wrapped { var wrappedValue: String }\n"

    /// 다른 파일의 최상위 코드가 `Target` 을 그 레이블로 만들 수 있는지.
    private static func constructs(
        _ source: String, _ labels: [String?], trailingClosures: Int = 0, from viewer: String = "",
        path: String = "/p/Use.swift"
    ) -> Bool? {
        HTTPRouteCallScanner.declarations(source: source, path: "/p/Types.swift")
            .constructs(
                HTTPDeclaredType("Target"), labels: labels, trailingClosures: trailingClosures, from: viewer, path: path
            )
    }

    @Test(
        "구조체는 저장 속성을 선언 순서대로 받고 기본값이 있는 것은 생략할 수 있다",
        arguments: [
            ("struct Target { let host: String }", ["host"], true),
            ("struct Target { let host: String }", [], false),
            ("struct Target { let host: String }", ["port"], false),
            ("struct Target { let host: String }", [nil], false),
            ("struct Target { var host = \"a\"; var port: Int }", ["port"], true),
            ("struct Target { var host = \"a\"; var port: Int }", ["host", "port"], true),
            ("struct Target { var host = \"a\"; var port: Int }", ["port", "host"], false),
            ("struct Target { var host = \"a\"; var port: Int }", ["host"], false),
            ("struct Target { var a = 1; var b: Int; var c = 3 }", ["b"], true),
            ("struct Target { var a = 1; var b: Int; var c = 3 }", ["a", "c"], false),
            // 값이 정해진 상수는 매개변수가 아니다. `T?` 로 적은 변수는 `nil` 로 시작한다.
            ("struct Target { let fixed = 1; var port: Int? }", [], true),
            ("struct Target { let fixed = 1; var port: Int? }", ["port"], true),
            ("struct Target { let fixed = 1; var port: Int? }", ["fixed"], false),
            ("struct Target { let port: Int? }", [], false),
            ("struct Target { var port: Optional<Int> }", [], false),
            // 쉼표로 묶은 선언은 뒤 바인딩의 타입을 함께 쓴다. 묶인 것이 모두 `nil` 로 시작할 때만 생략할 수 있다.
            ("struct Target { var x, y: String? }", [], true),
            ("struct Target { var x, y: String! }", ["y"], true),
            ("struct Target { var x, y: String?; let host: String }", ["x", "host"], true),
            ("struct Target { var x, y: String }", ["y"], false),
            ("struct Target { var x = 1, y: Int? }", [], true),
            ("struct Target { var x = 1, z: Int }", ["z"], true),
            ("struct Target { var x: Int, y: Int? }", ["x"], false),
            ("struct Target { var x, y: Int?, z: Int }", ["z"], false),
            ("struct Target { let x, y: Int? }", [], false),
            // `lazy` 속성은 생략할 수 있는 매개변수다.
            ("struct Target { lazy var host = \"a\" }", ["host"], true),
            ("struct Target { lazy var host = \"a\" }", [], true),
            ("struct Target { var port: Int; lazy var host = \"a\" }", ["port", "host"], true),
            ("struct Target { var port: Int; lazy var host = \"a\" }", ["host"], false),
            // 계산 속성과 `static` 속성은 매개변수가 아니다. 관찰자만 있는 속성은 저장 속성이다.
            (
                "struct Target { static var shared = 1; lazy var cache = 1; var name: String { \"\" }\n"
                    + "var port: Int { didSet {} } }", ["port"], true
            ),
            (
                "struct Target { static var shared = 1; lazy var cache = 1; var name: String { \"\" }\n"
                    + "var port: Int { didSet {} } }", ["cache", "port"], true
            ),
            (
                "struct Target { static var shared = 1; lazy var cache = 1; var name: String { \"\" }\n"
                    + "var port: Int { didSet {} } }", ["name", "port"], false
            ),
            ("struct Target {}", [], true),
            ("struct Target {}", ["host"], false),
        ] as [(String, [String?], Bool)]
    )
    func memberwiseParameters(source: String, labels: [String?], expected: Bool) {
        #expect(Self.constructs(source, labels) == expected)
    }

    @Test("익스텐션의 이니셜라이저는 멤버와이즈를 없애지 않고, 본문의 이니셜라이저는 없앤다")
    func initializersInTheBodyAndInExtensions() {
        let extended = "struct Target { let host: String }\nextension Target { init(port: Int) { self.init(host: \"\") } }"
        #expect(Self.constructs(extended, ["host"]) == true)
        #expect(Self.constructs(extended, ["port"]) == true)
        #expect(Self.constructs(extended, []) == false)
        let declared = "struct Target { let host: String; init(port: Int) { host = \"\" } }"
        #expect(Self.constructs(declared, ["host"]) == false)
        #expect(Self.constructs(declared, ["port"]) == true)
    }

    @Test("좁힌 저장 속성은 멤버와이즈의 접근 수준을 좁힌다")
    func memberwiseAccess() {
        let hidden = "struct Target { private var port: Int }"
        #expect(Self.constructs(hidden, ["port"]) == false)
        #expect(Self.constructs(hidden, ["port"], path: "/p/Types.swift") == false)
        #expect(Self.constructs(hidden, ["port"], from: "Target", path: "/p/Types.swift") == true)
        let scoped = "struct Target { fileprivate var port: Int }"
        #expect(Self.constructs(scoped, ["port"]) == false)
        #expect(Self.constructs(scoped, ["port"], path: "/p/Types.swift") == true)
        // 기본값이 있는 비공개 속성은 생략한 호출을 막지 않는다. 그 레이블을 넘긴 호출은 컴파일러에 따라 다르다.
        let defaulted = "struct Target { private var cache = 0; let host: String }"
        #expect(Self.constructs(defaulted, ["host"]) == true)
        #expect(Self.constructs(defaulted, ["cache", "host"]) == nil)
        // 값을 적지 않아도 `nil` 로 시작하는 비공개 변수와 비공개 `lazy` 속성도 그렇다.
        for hidden in ["private var cache: Int?", "fileprivate var cache: Int?", "private lazy var cache = 0"] {
            let implicit = "struct Target { \(hidden); let host: String }"
            #expect(Self.constructs(implicit, ["host"]) == true, "\(hidden)")
            #expect(Self.constructs(implicit, ["cache", "host"]) == nil, "\(hidden)")
        }
        // 상수는 `nil` 로 시작하지 않아 생략할 수 없다.
        #expect(Self.constructs("struct Target { private let cache: Int?; let host: String }", ["host"]) == false)
        // 인자 없는 호출은 `internal` 인 기본 이니셜라이저가 받는다.
        #expect(Self.constructs("struct Target { fileprivate var port: Int? }", []) == true)
    }

    @Test(
        "값을 담는 방식을 바꾸지 않는 표준 특성이 붙은 속성은 그대로 읽는다",
        arguments: ["@usableFromInline", "@available(*, deprecated)", "@MainActor", "@usableFromInline @MainActor"]
    )
    func storageNeutralAttributes(attribute: String) {
        let source = "struct Target { \(attribute) var host: String?; let port: Int }"
        #expect(Self.constructs(source, ["port"]) == true)
        #expect(Self.constructs(source, ["host", "port"]) == true)
        #expect(Self.constructs(source, ["host"]) == false)
        // 속성 래퍼와 함께 붙으면 읽지 못한다.
        let wrapped = Self.wrapper + "struct Target { \(attribute) @Wrapped var host: String }"
        #expect(Self.constructs(wrapped, ["host"]) == nil)
    }

    @Test(
        "저장 속성을 다 읽지 못한 구조체는 만들 수 있는지 모른다",
        arguments: [
            (wrapper + "struct Target { @Wrapped var host: String }", ["host"], 0),
            ("struct Target {\n#if DEBUG\nvar extra: Int\n#endif\nvar host: String\n}", ["host"], 0),
            ("struct Target { var (a, b): (Int, Int) }", ["a", "b"], 0),
            // 후행 클로저는 함수 타입의 속성이 받는다. 속성의 타입은 읽지 않는다.
            ("struct Target { var onDone: () -> Void }", [], 1),
            // 같은 이름의 주 선언이 둘이면 어느 것의 속성인지 모른다.
            ("struct Target { let host: String }\nstruct Target { let port: Int }", ["host"], 0),
        ] as [(String, [String?], Int)]
    )
    func unreadableStoredProperties(source: String, labels: [String?], trailingClosures: Int) {
        #expect(Self.constructs(source, labels, trailingClosures: trailingClosures) == nil)
    }

    @Test(
        "클래스는 본문에 이니셜라이저를 적지 않으면 상위 클래스의 것을 물려받는다",
        arguments: [
            ("class Target {}", [], true),
            ("class Target {}", ["host"], false),
            ("protocol Service {}\nclass Target: Service {}", [], true),
            ("protocol Service {}\nclass Target: Service {}", ["host"], false),
            ("class Base { init(host: String) {} }\nclass Target: Base {}", ["host"], true),
            ("class Base { init(host: String) {} }\nclass Target: Base {}", [], false),
            ("class Root { init(host: String) {} }\nclass Base: Root {}\nclass Target: Base {}", ["host"], true),
            // 상위 클래스를 상속 경로로 적었다. `Network.Base` 는 `Root.Base` 다.
            (
                "class Root { class Base { init(host: String) {} } }\nclass Network: Root {}\n"
                    + "class Target: Network.Base {}", ["host"], true
            ),
            (
                "class Root { class Base { init(host: String) {} } }\nclass Network: Root {}\n"
                    + "class Target: Network.Base {}", [], false
            ),
            ("class Root { class Base { init(host: String) {} } }\nclass Target: Root.Base {}", ["host"], true),
            // 상위 클래스의 익스텐션이 적은 편의 이니셜라이저도 물려받는다.
            (
                "class Base {}\nextension Base { convenience init(host: String) { self.init() } }\nclass Target: Base {}",
                ["host"], true
            ),
            (
                "class Base {}\nextension Base { convenience init(host: String) { self.init() } }\nclass Target: Base {}",
                [], true
            ),
            // 볼 수 없는 이니셜라이저는 물려받아도 부르지 못한다.
            ("class Base { private init(host: String) {} }\nclass Target: Base {}", ["host"], false),
            ("actor Target {}", [], true),
            ("actor Target {}", ["host"], false),
            ("enum Target { case a; init(host: String) { self = .a } }", ["host"], true),
            ("enum Target { case a; init(host: String) { self = .a } }", [], false),
        ] as [(String, [String?], Bool)]
    )
    func inheritedInitializers(source: String, labels: [String?], expected: Bool) {
        #expect(Self.constructs(source, labels) == expected)
    }

    @Test(
        "무엇을 물려받는지 가릴 수 없으면 만들 수 있는지 모른다",
        arguments: [
            // 본문이 편의 이니셜라이저만 적었으면 지정 이니셜라이저를 그대로 물려받는다. 어느 쪽인지는 읽지 않는다.
            (
                "class Base { init(host: String) {} }\n"
                    + "class Target: Base { convenience init(port: Int) { self.init(host: \"\") } }", ["host"]
            ),
            ("class Target: Missing {}", ["host"]),
            ("typealias Base = Root\nclass Root { init(host: String) {} }\nclass Target: Base {}", ["host"]),
            // 원시값이 있는 열거형의 `init(rawValue:)` 은 읽지 않는다.
            ("enum Target: String { case a }", ["rawValue"]),
        ] as [(String, [String?])]
    )
    func undecidableInitializers(source: String, labels: [String?]) {
        #expect(Self.constructs(source, labels) == nil)
    }
}
