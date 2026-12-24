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
    private static let nonSegmentNames: Set<String> = [
        "Bool", "Double", "Float", "CGFloat", "Decimal", "TimeInterval", "Data", "Date", "DateComponents",
        "Dictionary", "Encodable", "Error", "HTTPHeaders", "Never", "URL", "URLComponents", "URLQueryItem",
        "URLRequest", "Void",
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

    private var arrayKind: Self {
        switch self {
        case .string, .stringArray: .stringArray
        case .other: .other
        case .unknown: .unknown
        }
    }

    private static func named(_ name: String, type: TypeSyntax) -> Self {
        if stringNames.contains(name) { return .string }
        if ["Array", "ArraySlice", "ContiguousArray"].contains(name) {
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
    let shadowedTypeNames: Set<String>
    let isInExtension: Bool

    init(_ parameters: FunctionParameterListSyntax, shadowedTypeNames: Set<String>, isInExtension: Bool) {
        labels = HTTPSyntax.labels(parameters)
        names = parameters.map { SyntaxIdentifiers.unescaped(($0.secondName ?? $0.firstName).text) }
        types = parameters.map { HTTPSyntax.typeComponents($0.type) }
        kinds = parameters.map(HTTPParameterKind.init)
        defaultValues = parameters.map { HTTPParameterDefault($0.defaultValue) }
        self.shadowedTypeNames = shadowedTypeNames
        self.isInExtension = isInExtension
    }

    func hasDefault(at index: Int) -> Bool { defaultValues[index] != .required }

    /// 호출의 인자마다 매개변수 위치. 이 시그니처로 부를 수 없으면 nil.
    ///
    /// 후행 클로저는 인자 목록에 없다. `trailingClosures` 를 주면 뒤에 남은 필수 매개변수를 그 수만큼 채운다.
    func mapping(_ supplied: [String?], trailingClosures: Int = 0) -> [Int]? {
        var position = 0
        var mapping: [Int] = []
        for label in supplied {
            while position < labels.count, labels[position] != label {
                guard hasDefault(at: position) else { return nil }
                position += 1
            }
            guard position < labels.count else { return nil }
            mapping.append(position)
            position += 1
        }
        let missing = (position..<labels.count).count { !hasDefault(at: $0) }
        return missing <= trailingClosures ? mapping : nil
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

extension HTTPDeclarationSurface {
    /// 호출과 맞는 시그니처들. 소유 타입마다 찾는다. 함수면 소유 타입이 없을 때 모듈 함수를 본다.
    func viableSignatures(
        of declaration: HTTPWrapperDeclaration, labels: [String?], trailingClosures: Int = 0
    ) -> [(owner: String, signature: HTTPCallableSignature, mapping: [Int])] {
        callableSignatures(of: declaration).compactMap { owner, signature in
            signature.mapping(labels, trailingClosures: trailingClosures).map { (owner, signature, $0) }
        }
    }

    private func callableSignatures(
        of declaration: HTTPWrapperDeclaration
    ) -> [(owner: String, signature: HTTPCallableSignature)] {
        let owners = chains(matching: declaration)
        switch declaration.kind {
        case .constructor:
            return owners.flatMap { owner in initializerSignatures[owner, default: []].map { (owner, $0) } }
        case .function:
            return (owners.isEmpty ? [""] : owners).flatMap { owner in
                functionSignatures[owner + "\0" + declaration.name, default: []].map { (owner, $0) }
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
            }
            && viableSignatures(of: declaration, labels: labels, trailingClosures: trailingClosures).isEmpty
    }

    /// 호출이 생략한 suffix 인자를 시그니처로 판정한다.
    ///
    /// "없으면 붙지 않는다"로 두면 `suffix: String = "details"` 같은 기본값이 빠진 경로가 확정 경로로 나간다.
    /// 호출과 맞는 시그니처가 모두 같은 답일 때만 확정하고, 표면 밖의 이니셜라이저가 끼어들 수 있으면 모른다고 한다.
    func omittedArgument(
        _ binding: HTTPWrapperDeclaration.ArgumentBinding, of declaration: HTTPWrapperDeclaration,
        labels: [String?], trailingClosures: Int
    ) -> HTTPOmittedArgument {
        let known = callableSignatures(of: declaration)
        guard !known.isEmpty else { return .unresolved }
        if declaration.kind == .constructor {
            guard chains(matching: declaration).allSatisfy({
                initializerSetIsComplete(owner: $0, suppliedLabels: labels)
            }) else { return .unresolved }
        }
        guard known.contains(where: {
            HTTPWrapperBinding.argumentIndex(for: binding, labels: $0.signature.labels) != nil
        }) else { return .undeclared }
        let answers = viableSignatures(of: declaration, labels: labels, trailingClosures: trailingClosures)
            .map { _, signature, mapping -> HTTPParameterDefault in
                guard let index = HTTPWrapperBinding.argumentIndex(for: binding, labels: signature.labels) else {
                    return .nilLiteral
                }
                return mapping.contains(index) ? .opaque : signature.defaultValues[index]
            }
        guard let first = answers.first, answers.allSatisfy({ $0 == first }) else { return .unresolved }
        return .value(first)
    }
}
