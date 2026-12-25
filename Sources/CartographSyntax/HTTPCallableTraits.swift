import CartographCore
import SwiftSyntax

/// 매개변수 말고 어느 호출이 그 선언을 부를 수 있는지 정하는 것들.
///
/// Swift 가 기본값을 쓰지 않는 오버로드를 고르는 것은 둘 다 부를 수 있을 때뿐이다. 접근 수준·결과 타입·가용성·제네릭
/// 조건이 다르면 한쪽만 부를 수 있는 호출이 있어, 매개변수가 같아도 어느 쪽인지 모른다.
struct HTTPCallableTraits: Hashable, Sendable {
    enum Access: Int, Comparable, Sendable {
        case privateAccess, filePrivate, internalAccess, package, publicAccess, open

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let access: Access
    /// 선언이 있는 파일. `private` 선언끼리는 같은 파일일 때만 견줄 수 있다. 모르면 빈 문자열이다.
    let path: String
    let isStatic: Bool
    let isMutating: Bool
    let isAsync: Bool
    /// 함수의 결과 타입 표기나, 실패할 수 있는 이니셜라이저의 `?`·`!`.
    let result: String
    /// 제네릭 매개변수와 `where` 절. 감싸는 익스텐션의 `where` 절과 확장한 타입의 인자(`extension Endpoint<Int>`)도 든다.
    let generics: [String]
    /// 부를 수 있는 곳을 좁히거나 우선순위를 바꿀 수 있는 속성(`@available`, `@_disfavoredOverload` 등).
    let restrictions: Set<String>
    /// 선언을 감싸는 `#if` 가지들의 위치.
    let conditions: Set<Int>

    /// 제네릭 매개변수나 인자에 조건이 걸렸는지. `init(_:) where T == Int` 와 `extension Endpoint<Int>` 에 적은 것은
    /// 그 인자일 때만 부를 수 있다.
    var isConstrained: Bool { generics.contains { !$0.isEmpty } }

    /// 부를 수 있는 곳도 우선순위도 바꾸지 않는다고 아는 속성.
    private static let harmlessAttributes: Set<String> = [
        "IBAction", "MainActor", "Sendable", "discardableResult", "frozen", "inlinable", "inline", "nonobjc", "objc",
        "objcMembers", "usableFromInline",
    ]

    init(_ node: FunctionDeclSyntax, path: String) {
        self.init(
            node, path: path, effects: node.signature.effectSpecifiers,
            result: node.signature.returnClause.map { Self.text($0.type) } ?? "",
            generics: [node.genericParameterClause.map(Self.text), node.genericWhereClause.map(Self.text)]
        )
    }

    init(_ node: InitializerDeclSyntax, path: String) {
        self.init(
            node, path: path, effects: node.signature.effectSpecifiers,
            result: node.optionalMark?.text ?? "",
            generics: [node.genericParameterClause.map(Self.text), node.genericWhereClause.map(Self.text)]
        )
    }

    private init(
        _ node: some WithModifiersSyntax & WithAttributesSyntax, path: String,
        effects: FunctionEffectSpecifiersSyntax?, result: String, generics: [String?]
    ) {
        let enclosing = Self.enclosingExtension(of: node)
        let modifiers = Set(node.modifiers.map(\.name.text))
        self.path = path
        conditions = Self.conditions(around: node)
        self.result = result
        self.generics = (generics + [
            enclosing?.genericWhereClause.map(Self.text), enclosing.map { Self.boundArguments($0.extendedType) },
        ]).map { $0 ?? "" }
        isStatic = !modifiers.isDisjoint(with: ["static", "class"])
        isMutating = modifiers.contains("mutating")
        isAsync = effects?.asyncSpecifier != nil
        // 익스텐션에 적은 접근 수준은 멤버의 기본값이다. 파일 범위의 `private` 은 `fileprivate` 과 같다.
        access = Self.access(modifiers)
            ?? enclosing.flatMap { Self.access(Set($0.modifiers.map(\.name.text))) }.map { max($0, .filePrivate) }
            ?? .internalAccess
        restrictions = Self.restrictions(node.attributes).union(enclosing.map { Self.restrictions($0.attributes) } ?? [])
    }

    /// `other` 를 부를 수 있는 곳이면 이것도 언제나 부를 수 있다고 아는지.
    func isUsable(whereverUsable other: Self) -> Bool {
        let isInSameFile = !path.isEmpty && path == other.path
        return access >= other.access && (access >= .internalAccess || isInSameFile)
            && (conditions.isEmpty || (path == other.path && conditions.isSubset(of: other.conditions)))
            && isStatic == other.isStatic && isAsync == other.isAsync && (!isMutating || other.isMutating)
            && result == other.result && restrictions.isSubset(of: other.restrictions)
            // 제네릭 조건의 표기는 적은 파일에서 푼다. 두 파일이 저마다 `private struct Marker` 를 두면
            // `extension Endpoint<Marker>` 는 표기가 같아도 다른 조건이다.
            && generics == other.generics && (!isConstrained || isInSameFile)
    }

    private static func access(_ modifiers: Set<String>) -> Access? {
        let levels: [(String, Access)] = [
            ("private", .privateAccess), ("fileprivate", .filePrivate), ("internal", .internalAccess), ("package", .package),
            ("public", .publicAccess), ("open", .open),
        ]
        return levels.first { modifiers.contains($0.0) }?.1
    }

    private static func restrictions(_ attributes: AttributeListSyntax) -> Set<String> {
        Set(attributes.compactMap { element in
            if case let .attribute(attribute) = element, let name = HTTPSyntax.typeComponents(attribute.attributeName)?.last,
               harmlessAttributes.contains(name) { return nil }
            return text(element)
        })
    }

    private static func enclosingExtension(of node: some SyntaxProtocol) -> ExtensionDeclSyntax? {
        var current = node.parent
        while let syntax = current {
            if let found = syntax.as(ExtensionDeclSyntax.self) { return found }
            guard HTTPSyntax.typeName(of: syntax) == nil else { return nil }
            current = syntax.parent
        }
        return nil
    }

    /// 확장한 타입에 직접 적은 제네릭 인자. `where T == Int` 와 같은 제약이다. `[Int]` 같은 표기는 통째로 제약이다.
    ///
    /// 바깥 타입의 인자 앞에는 한 단계마다 점을 둔다. `Outer.Endpoint<Int>` 는 `<Int>`, `Outer<Int>.Endpoint` 는 `.<Int>` 다.
    private static func boundArguments(_ type: TypeSyntax) -> String {
        if let identifier = type.as(IdentifierTypeSyntax.self) { return identifier.genericArgumentClause.map(text) ?? "" }
        guard let member = type.as(MemberTypeSyntax.self) else { return text(type) }
        let outer = boundArguments(member.baseType)
        return (member.genericArgumentClause.map(text) ?? "") + (outer.isEmpty ? "" : "." + outer)
    }

    private static func conditions(around node: some SyntaxProtocol) -> Set<Int> {
        var offsets: Set<Int> = []
        var current = node.parent
        while let syntax = current {
            if syntax.is(IfConfigClauseSyntax.self) { offsets.insert(syntax.position.utf8Offset) }
            current = syntax.parent
        }
        return offsets
    }

    /// 주석과 공백을 뺀 표기.
    static func text(_ node: some SyntaxProtocol) -> String {
        node.tokens(viewMode: .sourceAccurate).map(\.text).joined(separator: " ")
    }
}

extension HTTPCallableTraits.Access {
    /// 선언을 읽을 수 있는 접근 수준.
    ///
    /// 선언에 적은 수준이 먼저다. `private extension Base { internal var client … }` 의 `client` 는 `internal` 이다.
    /// 적지 않았으면 감싸는 익스텐션에 적은 수준이 기본값이고, 파일 범위의 `private` 은 `fileprivate` 과 같다.
    /// `private(set)` 은 쓰기만 좁히므로 건너뛴다.
    static func readable(_ modifiers: DeclModifierListSyntax, of declaration: some SyntaxProtocol) -> Self {
        if let own = level(modifiers) { return own }
        var current = declaration.parent
        while let syntax = current {
            if let enclosing = syntax.as(ExtensionDeclSyntax.self) {
                return level(enclosing.modifiers).map { max($0, .filePrivate) } ?? .internalAccess
            }
            if syntax.asProtocol(DeclGroupSyntax.self) != nil { break }
            current = syntax.parent
        }
        return .internalAccess
    }

    private static func level(_ modifiers: DeclModifierListSyntax) -> Self? {
        for modifier in modifiers where modifier.detail == nil {
            switch modifier.name.tokenKind {
            case .keyword(.private): return .privateAccess
            case .keyword(.fileprivate): return .filePrivate
            case .keyword(.internal): return .internalAccess
            case .keyword(.package): return .package
            case .keyword(.public): return .publicAccess
            case .keyword(.open): return .open
            default: continue
            }
        }
        return nil
    }
}
