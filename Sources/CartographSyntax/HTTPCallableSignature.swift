import CartographCore
import SwiftSyntax

/// 매개변수 타입이 경로 조각을 담을 수 있는지로 가른 종류.
enum HTTPParameterKind: Hashable, Sendable {
    case string
    case stringArray
    /// 경로 조각일 수 없다고 아는 타입(Bool·실수·딕셔너리·클로저·`Data` 등).
    case other
    /// 이름만으로는 모르는 타입. 정수와 프로젝트 타입은 조각으로 쓰일 수 있어 여기에 둔다.
    case unknown

    /// 경로 조각이 될 수 없다고 이름만으로 아는 표준·Foundation 타입.
    ///
    /// `Encodable`·`Hashable`·`Any` 처럼 `String` 과 `[String]` 을 받을 수 있는 타입은 넣지 않는다. 넣으면
    /// `suffix: any Encodable` 에 넘긴 문자열이 경로에 붙어도 이름과 인자를 보지 않고 지나친다.
    private static let nonSegmentNames: Set<String> = [
        "Bool", "Double", "Float", "CGFloat", "Decimal", "TimeInterval", "Data", "Date", "DateComponents",
        "Dictionary", "Error", "HTTPHeaders", "Never", "URL", "URLComponents", "URLQueryItem", "URLRequest", "Void",
    ]
    private static let stringNames: Set<String> = ["String", "Substring", "StaticString", "StringProtocol"]

    init(_ type: TypeSyntax) {
        if let array = type.as(ArrayTypeSyntax.self) {
            self = Self(array.element).arrayKind
        } else if let wrapped = Self.wrapped(type) {
            self = Self(wrapped)
        } else if let name = HTTPSyntax.typeBaseName(type) {
            self = Self.named(name, type: type)
        } else if type.is(DictionaryTypeSyntax.self) || type.is(FunctionTypeSyntax.self) || type.is(TupleTypeSyntax.self) {
            self = .other
        } else {
            self = .unknown
        }
    }

    /// 매개변수 하나의 종류. 가변 인자 `String...` 는 배열과 같다.
    init(_ parameter: FunctionParameterSyntax) {
        let kind = Self(parameter.type)
        self = parameter.ellipsis == nil ? kind : kind.arrayKind
    }

    /// 타입 표기가 없을 때 저장 속성의 초기식이나 호출 인자의 모양으로 읽는 종류.
    ///
    /// 정수는 경로 조각으로 쓰일 수 있어 모른다고 한다.
    init(literal expression: ExprSyntax) {
        let value = BindingCollector.unparenthesized(expression)
        if value.is(StringLiteralExprSyntax.self) {
            self = .string
        } else if value.is(BooleanLiteralExprSyntax.self) || value.is(FloatLiteralExprSyntax.self)
            || value.is(DictionaryExprSyntax.self) || value.is(ClosureExprSyntax.self) || value.is(KeyPathExprSyntax.self) {
            self = .other
        } else if let array = value.as(ArrayExprSyntax.self), let first = array.elements.first,
                  first.expression.is(StringLiteralExprSyntax.self) {
            self = .stringArray
        } else if let call = value.as(FunctionCallExprSyntax.self), let array = call.calledExpression.as(ArrayExprSyntax.self),
                  array.elements.count == 1, let element = array.elements.first.flatMap({ HTTPSyntax.dottedName($0.expression) }),
                  element.last.map(Self.stringNames.contains) == true {
            self = .stringArray
        } else {
            self = .unknown
        }
    }

    var isStringFamily: Bool { self == .string || self == .stringArray }

    /// 원소가 무엇이든 목록이라고 표기만으로 아는 타입인지.
    static func isList(_ type: TypeSyntax) -> Bool {
        if type.is(ArrayTypeSyntax.self) { return true }
        if let wrapped = wrapped(type) { return isList(wrapped) }
        return HTTPSyntax.typeBaseName(type).map(listNames.contains) == true
    }

    private static let listNames: Set<String> = ["Array", "ArraySlice", "ContiguousArray"]

    private var arrayKind: Self {
        switch self {
        case .string, .stringArray: .stringArray
        case .other: .other
        case .unknown: .unknown
        }
    }

    private static func named(_ name: String, type: TypeSyntax) -> Self {
        if stringNames.contains(name) { return .string }
        if listNames.contains(name) {
            return genericArgument(of: type).map { Self($0).arrayKind } ?? .unknown
        }
        return nonSegmentNames.contains(name) ? .other : .unknown
    }

    private static func genericArgument(of type: TypeSyntax) -> TypeSyntax? {
        let clause = type.as(IdentifierTypeSyntax.self)?.genericArgumentClause
            ?? type.as(MemberTypeSyntax.self)?.genericArgumentClause
        return clause?.arguments.first?.argument.as(TypeSyntax.self)
    }

    /// 옵셔널·속성·`some`/`any`·한 겹 괄호 안의 타입. 벗길 것이 없으면 nil.
    private static func wrapped(_ type: TypeSyntax) -> TypeSyntax? {
        if let optional = type.as(OptionalTypeSyntax.self) { return optional.wrappedType }
        if let forced = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return forced.wrappedType }
        if let some = type.as(SomeOrAnyTypeSyntax.self) { return some.constraint }
        if let attributed = type.as(AttributedTypeSyntax.self) { return attributed.baseType }
        if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
           only.firstName == nil {
            return only.type
        }
        return nil
    }
}

/// 매개변수의 기본값. 호출이 인자를 생략했을 때 경로에 무엇이 붙는지 정하는 데 필요한 만큼만 가른다.
enum HTTPParameterDefault: Hashable, Sendable {
    /// 기본값이 없다. 호출이 반드시 넘긴다.
    case required
    case nilLiteral
    case string(String)
    /// 문자열 리터럴만 담은 배열. 빈 배열도 여기에 든다.
    case strings([String])
    /// 값을 소스에서 바로 읽지 못하는 식.
    case opaque

    /// 호출이 인자를 쓰지 않았을 때 경로에 조각이 붙을 수 있는지. 빈 값이면 붙지 않고, 읽지 못하면 붙을 수 있다고 본다.
    var mayAddSegment: Bool {
        switch self {
        case let .string(text): !text.isEmpty
        case let .strings(texts): !texts.isEmpty
        case .opaque: true
        case .required, .nilLiteral: false
        }
    }

    init(_ clause: InitializerClauseSyntax?) {
        guard let clause else {
            self = .required
            return
        }
        let value = BindingCollector.unparenthesized(clause.value)
        if value.is(NilLiteralExprSyntax.self) {
            self = .nilLiteral
        } else if let literal = value.as(StringLiteralExprSyntax.self) {
            self = literal.representedLiteralValue.map(Self.string) ?? .opaque
        } else if let array = value.as(ArrayExprSyntax.self) {
            let texts = array.elements.map { $0.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue }
            self = texts.contains(nil) ? .opaque : .strings(texts.compactMap(\.self))
        } else {
            self = .opaque
        }
    }
}

/// 이니셜라이저나 함수 오버로드 하나의 레이블·타입·기본값, 제네릭 이름과 선언 위치 종류.
struct HTTPCallableSignature: Hashable, Sendable {
    let labels: [String?]
    /// 본문에서 쓰는 매개변수 이름. 레이블이 `_` 인 매개변수가 무엇인지 말해 준다.
    let names: [String]
    let types: [[String]?]
    let kinds: [HTTPParameterKind]
    let defaultValues: [HTTPParameterDefault]
    /// 매개변수마다 인자를 몇 개든 받는지(`Int...`, 매개변수 팩).
    let isVariadic: [Bool]
    /// 매개변수마다 값이 경로 조각 하나인지 목록인지. 타입 표기로 알 수 없으면 nil.
    let shapes: [HTTPWrapperDeclaration.PathSuffix.ArgumentShape?]
    /// 매개변수마다 주석과 공백을 뺀 타입 표기. 제네릭 매개변수를 쓰면 같은 표기가 다른 타입일 수 있어 nil 이다.
    let typeTexts: [String?]
    let shadowedTypeNames: Set<String>
    let isInExtension: Bool

    init(_ parameters: FunctionParameterListSyntax, shadowedTypeNames: Set<String>, isInExtension: Bool) {
        labels = HTTPSyntax.labels(parameters)
        names = parameters.map { SyntaxIdentifiers.unescaped(($0.secondName ?? $0.firstName).text) }
        types = parameters.map { HTTPSyntax.typeComponents($0.type) }
        kinds = parameters.map(HTTPParameterKind.init)
        defaultValues = parameters.map { HTTPParameterDefault($0.defaultValue) }
        isVariadic = parameters.map { $0.ellipsis != nil || $0.type.is(PackExpansionTypeSyntax.self) }
        shapes = parameters.map(Self.shape)
        typeTexts = parameters.map { parameter in
            let tokens = parameter.type.tokens(viewMode: .sourceAccurate).map(\.text)
            return shadowedTypeNames.isDisjoint(with: tokens.map(SyntaxIdentifiers.unescaped)) ? tokens.joined(separator: " ") : nil
        }
        self.shadowedTypeNames = shadowedTypeNames
        self.isInExtension = isInExtension
    }

    private static func shape(_ parameter: FunctionParameterSyntax) -> HTTPWrapperDeclaration.PathSuffix.ArgumentShape? {
        let kind = HTTPParameterKind(parameter)
        if kind == .stringArray || parameter.ellipsis != nil || HTTPParameterKind.isList(parameter.type) { return .array }
        return kind == .string ? .scalar : nil
    }

    /// 호출이 그 매개변수의 인자를 쓰지 않아도 되는지. 가변 매개변수는 기본값이 없어도 0개를 받는다.
    func canOmit(at index: Int) -> Bool { isVariadic[index] || defaultValues[index] != .required }

    /// 호출의 인자마다 매개변수 위치. 이 시그니처로 부를 수 없으면 nil.
    ///
    /// 후행 클로저는 인자 목록에 없다. `trailingClosures` 를 주면 뒤에 남은 필수 매개변수를 그 수만큼 채운다.
    func mapping(_ supplied: [String?], trailingClosures: Int = 0) -> [Int]? {
        guard let (mapping, next) = positions(of: supplied, skipping: canOmit) else { return nil }
        let missing = (next..<labels.count).count { !canOmit(at: $0) }
        return missing <= trailingClosures ? mapping : nil
    }

    /// 인자 레이블이 이 시그니처의 순서대로인지. 빠진 필수 인자는 보지 않는다.
    func accepts(_ supplied: [String?]) -> Bool { positions(of: supplied) { _ in true } != nil }

    /// 인자마다 매개변수 위치와, 그 뒤에 남은 첫 매개변수.
    ///
    /// 가변 매개변수의 둘째 값부터는 레이블이 없다(`tags: "a", "b"`). Swift 는 그런 인자를 뒤의 매개변수보다
    /// 앞의 가변 매개변수에 먼저 준다.
    private func positions(of supplied: [String?], skipping: (Int) -> Bool) -> (mapping: [Int], next: Int)? {
        var next = 0
        var mapping: [Int] = []
        for label in supplied {
            if label == nil, let last = mapping.last, isVariadic[last] {
                mapping.append(last)
                continue
            }
            while next < labels.count, labels[next] != label {
                guard skipping(next) else { return nil }
                next += 1
            }
            guard next < labels.count else { return nil }
            mapping.append(next)
            next += 1
        }
        return (mapping, next)
    }
}

/// 구성된 suffix 인자가 호출에 없을 때 경로에 붙는 것.
enum HTTPOmittedArgument: Hashable, Sendable {
    /// 호출이 고른 시그니처의 기본값. 매개변수가 없는 오버로드면 `nil` 기본값과 같이 아무것도 붙지 않는다.
    case value(HTTPParameterDefault)
    /// 알려진 어느 시그니처에도 그 인자가 없다. 선언 파일의 레이블이 틀렸을 수 있다.
    case undeclared
    /// 시그니처를 모르거나 후보마다 답이 다르다.
    case unresolved
}

/// 호출과 맞는 시그니처 하나.
struct HTTPViableSignature {
    /// 시그니처를 선언한 타입 사슬. 최상위 함수면 빈 문자열이다.
    let owner: String
    let signature: HTTPCallableSignature
    /// 호출 인자마다 매개변수 위치.
    let mapping: [Int]

    /// 호출이 쓰지 않은 인자를 기본값이나 0개로 채운 매개변수가 하나도 없는지.
    var usesEveryParameter: Bool {
        !signature.labels.indices.contains { signature.canOmit(at: $0) && !mapping.contains($0) }
    }

    /// 두 시그니처가 모두 이 호출의 타입 검사를 통과하고, Swift 가 기본값을 쓰지 않는 이쪽을 고른다고 아는지.
    ///
    /// 같은 타입의 오버로드이고 넘긴 인자의 타입 표기가 모두 같을 때만 안다. 표기가 다르면 인자의 타입이 정한다.
    func isPreferred(over other: Self) -> Bool {
        usesEveryParameter && !other.usesEveryParameter && owner == other.owner
            && zip(mapping, other.mapping).allSatisfy { index, otherIndex in
                signature.typeTexts[index] != nil && signature.typeTexts[index] == other.signature.typeTexts[otherIndex]
                    && signature.isVariadic[index] == other.signature.isVariadic[otherIndex]
            }
    }

    /// 구성된 인자가 이 시그니처의 몇 번째 매개변수인지. 없으면 nil.
    func parameterIndex(for binding: HTTPWrapperDeclaration.ArgumentBinding) -> Int? {
        HTTPWrapperBinding.argumentIndex(for: binding, labels: signature.labels)
    }

    /// 호출이 쓰지 않은 매개변수의 값. 호출이 이미 넘긴 매개변수면 모른다고 한다. 가변 매개변수에 0개를 넘기면 빈 배열이다.
    func omittedValue(at index: Int) -> HTTPParameterDefault {
        if mapping.contains(index) { return .opaque }
        return signature.isVariadic[index] ? .strings([]) : signature.defaultValues[index]
    }
}

extension HTTPDeclarationSurface {
    /// 호출과 맞는 시그니처들. 소유 타입마다 찾는다. 함수면 소유 타입이 없을 때 모듈 함수를 보고, 소유 타입이 있으면
    /// 상속한 메서드와 프로토콜 익스텐션의 메서드도 후보다.
    func viableSignatures(
        of declaration: HTTPWrapperDeclaration, labels: [String?], trailingClosures: Int = 0
    ) -> [HTTPViableSignature] {
        (ownSignatures(of: declaration) + inheritedFunctions(of: declaration)).compactMap { owner, signature in
            signature.mapping(labels, trailingClosures: trailingClosures).map {
                HTTPViableSignature(owner: owner, signature: signature, mapping: $0)
            }
        }
    }

    /// 호출의 레이블이 소유 타입에 선언된 시그니처 중 하나와 순서대로 맞는지. 시그니처를 모르면 검사하지 않는다.
    func acceptsLabels(_ labels: [String?], of declaration: HTTPWrapperDeclaration) -> Bool {
        let known = ownSignatures(of: declaration)
        return known.isEmpty || known.contains { $0.signature.accepts(labels) }
    }

    /// 선언이 가리키는 심볼의 시그니처를 하나라도 아는지.
    func hasSignatures(of declaration: HTTPWrapperDeclaration) -> Bool { !ownSignatures(of: declaration).isEmpty }

    /// 소유 타입이 직접 선언한 시그니처들.
    private func ownSignatures(
        of declaration: HTTPWrapperDeclaration
    ) -> [(owner: String, signature: HTTPCallableSignature)] {
        let owners = chains(matching: declaration)
        switch declaration.kind {
        case .constructor:
            return owners.flatMap { owner in initializerSignatures[owner, default: []].map { (owner, $0) } }
        case .function:
            return (owners.isEmpty ? [""] : owners).flatMap { functions(named: declaration.name, in: $0) }
        }
    }

    private func inheritedFunctions(
        of declaration: HTTPWrapperDeclaration
    ) -> [(owner: String, signature: HTTPCallableSignature)] {
        guard declaration.kind == .function else { return [] }
        let owners = chains(matching: declaration)
        let inherited = Set(owners.flatMap { supertypes(of: $0).chains }).subtracting(owners)
        return inherited.sorted().flatMap { functions(named: declaration.name, in: $0) }
    }

    private func functions(named name: String, in owner: String) -> [(owner: String, signature: HTTPCallableSignature)] {
        functionSignatures[owner + "\0" + name, default: []].map { (owner, $0) }
    }

    /// 타입 문맥이 상속한 같은 이름의 메서드가 있는지. 한정 없는 호출은 모듈 함수보다 그것을 먼저 찾는다.
    private func inheritsFunction(named name: String, in caller: [String]) -> Bool {
        supertypes(of: caller.joined(separator: ".")).chains.contains { !functions(named: name, in: $0).isEmpty }
    }

    /// 프로토콜 익스텐션이 이 레이블의 이니셜라이저를 더하는지.
    private func protocolSuppliesInitializer(_ owner: String, labels: [String?], trailingClosures: Int) -> Bool {
        supertypes(of: owner).chains.contains { chain in
            !isConcreteType(chain) && initializerSignatures[chain, default: []].contains {
                $0.isInExtension && $0.mapping(labels, trailingClosures: trailingClosures) != nil
            }
        }
    }

    /// 알려진 이니셜라이저만으로는 이 레이블의 생성자 호출이 성립하지 않는지. 그렇다면 이름만 같은 다른 타입이다.
    ///
    /// 멤버와이즈나 상속·표면 밖 이니셜라이저가 받을 수 있으면 아니라고 한다.
    func cannotConstruct(_ declaration: HTTPWrapperDeclaration, labels: [String?], trailingClosures: Int) -> Bool {
        let owners = chains(matching: declaration)
        return !owners.isEmpty
            && owners.allSatisfy {
                primaryInitializerOwners.contains($0) && initializerSetIsComplete(owner: $0, suppliedLabels: labels)
                    && !protocolSuppliesInitializer($0, labels: labels, trailingClosures: trailingClosures)
            }
            && viableSignatures(of: declaration, labels: labels, trailingClosures: trailingClosures).isEmpty
    }

    /// 호출이 생략한 suffix 인자를 시그니처로 판정한다.
    ///
    /// "없으면 붙지 않는다"로 두면 `suffix: String = "details"` 같은 기본값이 빠진 경로가 확정 경로로 나간다.
    /// 호출과 맞는 시그니처가 모두 같은 답일 때만 확정하고, 보지 못한 후보가 끼어들 수 있으면 모른다고 한다.
    ///
    /// - Parameter caller: 호출을 감싸는 타입 사슬. 그 타입이 상속한 메서드가 모듈 함수를 가릴 수 있다.
    func omittedArgument(
        _ binding: HTTPWrapperDeclaration.ArgumentBinding, of declaration: HTTPWrapperDeclaration,
        labels: [String?], trailingClosures: Int, caller: [String] = []
    ) -> HTTPOmittedArgument {
        let known = ownSignatures(of: declaration)
        let owners = chains(matching: declaration)
        guard !known.isEmpty, !owners.isEmpty || !inheritsFunction(named: declaration.name, in: caller) else {
            return .unresolved
        }
        guard owners.allSatisfy({ owner in
            switch declaration.kind {
            case .constructor:
                return initializerSetIsComplete(owner: owner, suppliedLabels: labels)
                    && !protocolSuppliesInitializer(owner, labels: labels, trailingClosures: trailingClosures)
            case .function:
                return supertypes(of: owner).isComplete
            }
        }) else { return .unresolved }
        guard known.contains(where: {
            HTTPWrapperBinding.argumentIndex(for: binding, labels: $0.signature.labels) != nil
        }) else { return .undeclared }
        let answers = viableSignatures(of: declaration, labels: labels, trailingClosures: trailingClosures)
            .map { viable -> HTTPParameterDefault in
                let value = viable.parameterIndex(for: binding).map(viable.omittedValue) ?? .nilLiteral
                return value == .strings([]) ? .nilLiteral : value
            }
        guard let first = answers.first, answers.allSatisfy({ $0 == first }) else { return .unresolved }
        return .value(first)
    }
}
