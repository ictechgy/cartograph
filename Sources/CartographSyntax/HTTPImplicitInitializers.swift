import SwiftSyntax

/// 구조체의 저장 속성으로 읽은 멤버와이즈 이니셜라이저.
///
/// 본문에 이니셜라이저를 적지 않은 구조체는 저장 속성을 선언 순서대로 받는다. 기본값이 있는 `var` 는 생략할 수
/// 있다. `lazy var` 도 그렇게 받는다. 기본값이 있는 `let` 과 계산 속성·`static` 속성은 매개변수가 아니다.
struct HTTPMemberwiseInitializer: Hashable, Sendable {
    struct Parameter: Hashable, Sendable {
        let name: String
        /// 기본값이 있어 호출이 생략할 수 있는지.
        let isOmittable: Bool
        /// 생략할 수 있는 `private`·`fileprivate` 속성인지. 적은 기본값이 없어도 `nil` 로 시작하면 그렇다. 컴파일러
        /// 버전에 따라 매개변수에서 빠지므로, 호출이 이 레이블을 넘기면 받는지 모른다. 생략한 호출은 어느 쪽이든
        /// 받는다.
        let mayBeExcluded: Bool
    }

    /// 선언 순서의 매개변수들.
    let parameters: [Parameter]
    /// 인자를 받는 멤버와이즈 이니셜라이저의 접근 수준. 가장 좁은 저장 속성을 따르고 `internal` 을 넘지 않는다.
    let access: HTTPCallableTraits.Access
    /// 주 선언이 있는 파일. 모르면 빈 문자열이다.
    let path: String
    /// 저장 속성을 모두 읽었는지. 속성 래퍼나 `#if`, 매크로가 있으면 매개변수를 모른다.
    let isReadable: Bool

    /// 속성이 값을 담는 방식을 바꾸지 않는 표준 특성. 그 밖의 특성은 속성 래퍼나 매크로일 수 있다.
    private static let storageNeutralAttributes: Set<String> = [
        "MainActor", "available", "nonobjc", "preconcurrency", "safe", "unsafe", "usableFromInline",
    ]

    init(_ members: MemberBlockSyntax, path: String) {
        var parameters: [Parameter] = []
        var access = HTTPCallableTraits.Access.internalAccess
        var isReadable = true
        for member in members.members {
            if member.decl.is(IfConfigDeclSyntax.self) || member.decl.is(MacroExpansionDeclSyntax.self) {
                isReadable = false
                continue
            }
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
            let modifiers = Set(variable.modifiers.map(\.name.text))
            guard modifiers.isDisjoint(with: ["static", "class"]) else { continue }
            let isLet = variable.bindingSpecifier.tokenKind == .keyword(.let)
            let startsNil = !isLet && Self.startsNil(variable.bindings)
            for binding in variable.bindings where !Self.isComputed(binding) {
                // 값이 정해진 상수는 매개변수가 아니고 접근 수준도 좁히지 않는다.
                if isLet, binding.initializer != nil { continue }
                guard Self.keepsStorage(variable.attributes),
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else {
                    isReadable = false
                    continue
                }
                let level = HTTPCallableTraits.Access.readable(variable.modifiers, of: binding)
                let isOmittable = binding.initializer != nil || startsNil
                let mayBeExcluded = isOmittable && level < .internalAccess
                parameters.append(Parameter(
                    name: SyntaxIdentifiers.unescaped(name), isOmittable: isOmittable, mayBeExcluded: mayBeExcluded
                ))
                // 매개변수에서 빠지는 속성은 이니셜라이저의 접근 수준을 좁히지 않는다. 빠지지 않는 컴파일러에서는
                // 좁혀진 이니셜라이저를 다른 자리에서 부른 코드가 컴파일되지 않는다.
                if !mayBeExcluded { access = min(access, level) }
            }
        }
        self.parameters = parameters
        self.access = access
        self.path = path
        self.isReadable = isReadable
    }

    /// 값을 적지 않은 바인딩이 모두 `nil` 로 시작하는 `var` 선언인지. 타입을 `T?` 나 `T!` 로 적었을 때다.
    ///
    /// 쉼표로 묶은 `var x, y: String?` 에서 주석도 값도 없는 `x` 는 뒤따르는 `y` 의 주석을 함께 쓴다. 묶인 바인딩
    /// 가운데 하나라도 값 없이 시작하지 못하면(`var x: Int?, y: Int`) 컴파일러는 나머지에도 기본값을 주지 않는다.
    private static func startsNil(_ bindings: PatternBindingListSyntax) -> Bool {
        var shared: TypeSyntax?
        for binding in bindings.reversed() {
            guard binding.initializer == nil else {
                shared = nil
                continue
            }
            shared = binding.typeAnnotation?.type ?? shared
            let isOptional = shared?.is(OptionalTypeSyntax.self) == true
                || shared?.is(ImplicitlyUnwrappedOptionalTypeSyntax.self) == true
            guard isOptional else { return false }
        }
        return true
    }

    /// 특성이 모두 값을 담는 방식을 그대로 두는 것인지. `@usableFromInline var host: String?` 는 그대로 저장 속성이다.
    private static func keepsStorage(_ attributes: AttributeListSyntax) -> Bool {
        attributes.allSatisfy { element in
            guard let attribute = element.as(AttributeSyntax.self) else { return false }
            return storageNeutralAttributes.contains(attribute.attributeName.trimmedDescription)
        }
    }

    /// 값을 담지 않는 속성인지. 관찰자(`willSet`, `didSet`)만 있으면 저장 속성이다.
    private static func isComputed(_ binding: PatternBindingSyntax) -> Bool {
        guard let block = binding.accessorBlock else { return false }
        switch block.accessors {
        case .getter: return true
        case let .accessors(accessors):
            return accessors.contains { !["willSet", "didSet"].contains($0.accessorSpecifier.text) }
        }
    }

    /// 그 레이블의 호출을 받는지. 가릴 수 없으면 nil 이다.
    ///
    /// 레이블은 선언 순서를 따르고 건너뛴 속성은 모두 기본값이 있어야 한다. 후행 클로저는 함수 타입의 속성이 받는데
    /// 속성의 타입은 읽지 않아 가리지 않는다.
    func accepts(labels: [String?], trailingClosures: Int) -> Bool? {
        guard isReadable else { return nil }
        guard trailingClosures == 0 else { return parameters.isEmpty ? false : nil }
        var next = parameters.startIndex
        for label in labels {
            guard let label, let index = parameters[next...].firstIndex(where: { $0.name == label }),
                  parameters[next..<index].allSatisfy(\.isOmittable) else { return false }
            if parameters[index].mayBeExcluded { return nil }
            next = index + 1
        }
        return parameters[next...].allSatisfy(\.isOmittable)
    }
}

/// 주 선언이 적지 않아도 컴파일러에게서 받는 이니셜라이저.
enum HTTPImplicitInitializer {
    /// 본문이 이니셜라이저를 적어 받는 것이 없다.
    case none
    /// 구조체의 멤버와이즈 이니셜라이저.
    case memberwise(HTTPMemberwiseInitializer)
    /// 인자 없는 `init()` 하나.
    case noArgument
    /// 상위 클래스의 이니셜라이저를 물려받는다.
    case inherited(from: HTTPDeclaredType)
    /// 주 선언이 여럿이거나 상위 클래스를 소스에서 찾지 못했다.
    case unknown
}

extension HTTPDeclarationSurface {
    /// 물려받은 이니셜라이저를 찾아 올라가는 상위 클래스 수. 넘으면 모른다고 한다.
    private static let maximumInheritanceDepth = 16

    /// 그 사슬이 선언한 것 가운데 이 레이블의 호출로 부를 수 있고 부르는 자리에서 보이는 것이 있는지.
    ///
    /// - Parameters:
    ///   - declaring: 후보가 기록된 사슬.
    ///   - viewer: 호출을 감싸는 사슬. `path` 파일에 적힌 것이다.
    func accepts(
        _ candidates: [HTTPCallableCandidate], declaredIn declaring: String, labels: [String?], trailingClosures: Int,
        from viewer: String, path: String, in lookup: HTTPSupertypeLookup
    ) -> Bool {
        candidates.contains { candidate in
            let traits = candidate.signature.traits
            return HTTPViableSignature(candidate, labels: labels, trailingClosures: trailingClosures) != nil
                && isVisible(
                    traits.access, declaredIn: declaring, path: traits.path, from: viewer, path: path, in: lookup
                ) != false
        }
    }

    /// 그 타입을 이 레이블의 호출로 만들 수 있는지. 가릴 수 없으면 nil 이다.
    ///
    /// 적은 이니셜라이저가 먼저다. 주 선언의 것과 익스텐션의 것을 모두 본다. 받는 것이 없으면 컴파일러가 주는 것을
    /// 본다. 익스텐션의 `init` 은 구조체의 멤버와이즈도 클래스가 물려받는 이니셜라이저도 없애지 않는다.
    /// `struct APIClient { let host: String }` 는 `APIClient(host:)` 를 받고, `class APIClient: Base {}` 는
    /// `Base` 가 받는 호출을 받는다.
    ///
    /// - Parameters:
    ///   - type: 주 선언. 그 타입과 상위 클래스의 이니셜라이저는 저마다 선언이 있는 파일의 것을 본다.
    ///   - viewer: 호출을 감싸는 사슬. `path` 파일에 적힌 것이다.
    func constructs(
        _ type: HTTPDeclaredType, labels: [String?], trailingClosures: Int, from viewer: String, path: String,
        in lookup: HTTPSupertypeLookup = HTTPSupertypeLookup()
    ) -> Bool? {
        var current = type
        for _ in 0..<Self.maximumInheritanceDepth {
            let isDeclared = records(of: spellings(of: current, in: lookup)).contains { record in
                accepts(
                    initializerCandidates(in: record), declaredIn: record.chain, labels: labels,
                    trailingClosures: trailingClosures, from: viewer, path: path, in: lookup
                )
            }
            if isDeclared { return true }
            switch implicitInitializer(of: current.chain) {
            case .none: return false
            case .unknown: return nil
            case .noArgument: return labels.isEmpty && trailingClosures == 0
            case let .memberwise(memberwise):
                guard let accepts = memberwise.accepts(labels: labels, trailingClosures: trailingClosures) else { return nil }
                // 인자 없는 호출은 `internal` 인 기본 이니셜라이저가 받는다.
                guard accepts, !labels.isEmpty, memberwise.access < .internalAccess else { return accepts }
                return isVisible(
                    memberwise.access, declaredIn: current.chain, path: memberwise.path, from: viewer, path: path,
                    in: lookup
                )
            case let .inherited(superclass):
                current = superclass
            }
        }
        return nil
    }
}
