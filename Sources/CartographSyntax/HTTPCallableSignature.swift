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
    fileprivate static func wrapped(_ type: TypeSyntax) -> TypeSyntax? {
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

/// 매개변수 타입의 표기로 후행 클로저를 받을 수 없다고 아는지.
///
/// 경로 조각을 가르는 `HTTPParameterKind` 는 타입의 마지막 이름만 본다. 그것으로 후보를 빼면 `Handlers.Error` 가 클로저의
/// 별칭일 때 실제로 불릴 오버로드가 사라진다. 클로저가 아니라고 증명되는 표기만 따로 가른다.
enum HTTPClosureFit: Hashable, Sendable {
    case possible
    /// 배열·딕셔너리·튜플 표기.
    case never
    /// 한정 없는 표준 타입 이름. 별칭이나 제네릭 매개변수가 같은 이름을 쓰면 클로저일 수 있다.
    case neverUnlessRedefined(String)

    private static let standardNames: Set<String> = [
        "Array", "Bool", "CGFloat", "Character", "Data", "Date", "Decimal", "Dictionary", "Double", "Float", "Int", "Int32",
        "Int64", "Set", "StaticString", "String", "Substring", "TimeInterval", "UInt", "URL", "URLRequest", "UUID",
    ]

    init(_ type: TypeSyntax) {
        if let wrapped = HTTPParameterKind.wrapped(type) {
            self = Self(wrapped)
        } else if type.is(ArrayTypeSyntax.self) || type.is(DictionaryTypeSyntax.self) || type.is(TupleTypeSyntax.self) {
            self = .never
        } else if let name = type.as(IdentifierTypeSyntax.self).map({ SyntaxIdentifiers.unescaped($0.name.text) }),
                  Self.standardNames.contains(name) {
            self = .neverUnlessRedefined(name)
        } else {
            self = .possible
        }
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

    /// 호출이 인자를 쓰지 않았을 때 경로에 조각이 붙을 수 있는지. 읽지 못하면 붙을 수 있다고 본다.
    ///
    /// 빈 문자열은 붙지 않는 값이 아니라 빈 조각이다. `path + "/" + suffix` 면 `/items/` 가 되므로 계약이 정적 경로로
    /// 만들지 않는다.
    var mayAddSegment: Bool {
        switch self {
        case .string, .opaque: true
        case let .strings(texts): !texts.isEmpty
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
    /// 매개변수마다 주석과 공백을 뺀 타입 표기.
    let typeTexts: [String]
    /// 매개변수마다 표기로 본 후행 클로저를 받을 수 있는지. 이름이 다시 정의됐는지는 표면을 아는 쪽이 가린다.
    let closureFits: [HTTPClosureFit]
    let traits: HTTPCallableTraits
    let shadowedTypeNames: Set<String>
    let isInExtension: Bool
    /// 매개변수마다 본문이 그 값을 담은 속성. 이니셜라이저의 본문을 읽었을 때만 채운다.
    let storage: [HTTPParameterStorage]

    /// - Parameter body: 이니셜라이저의 본문. 매개변수가 어느 속성에 담기는지 읽는다.
    init(
        _ parameters: FunctionParameterListSyntax, traits: HTTPCallableTraits, shadowedTypeNames: Set<String>,
        isInExtension: Bool, body: CodeBlockSyntax? = nil
    ) {
        labels = HTTPSyntax.labels(parameters)
        names = parameters.map { SyntaxIdentifiers.unescaped(($0.secondName ?? $0.firstName).text) }
        types = parameters.map { HTTPSyntax.typeComponents($0.type) }
        kinds = parameters.map(HTTPParameterKind.init)
        defaultValues = parameters.map { HTTPParameterDefault($0.defaultValue) }
        isVariadic = parameters.map { $0.ellipsis != nil || $0.type.is(PackExpansionTypeSyntax.self) }
        shapes = parameters.map(Self.shape)
        typeTexts = parameters.map { HTTPCallableTraits.text($0.type) }
        closureFits = parameters.map { HTTPClosureFit($0.type) }
        self.traits = traits
        self.shadowedTypeNames = shadowedTypeNames
        self.isInExtension = isInExtension
        storage = HTTPParameterStorageCollector.read(names: names, body: body)
    }

    /// 그 매개변수의 값을 담는다고 볼 속성 이름들.
    ///
    /// 본문의 대입이 말해 주면 그것만 쓴다. 없으면(본문을 못 읽었거나 다른 이니셜라이저에 넘겼으면) 넘긴 레이블과
    /// 매개변수의 안쪽 이름이 같은 이름의 속성을 가리킨다고 본다 — `init(_ kind: Kind) { self.init(kind: kind) }`.
    func storedProperties(at index: Int) -> Set<String> {
        let stored = storage[index]
        return stored.properties.isEmpty ? stored.delegatedLabels.union([names[index]]) : stored.properties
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
    /// 후행 클로저는 인자 목록에 없다. `trailingClosures` 를 주면 뒤에 남은 필수 매개변수를 그 수만큼 채운다. 그
    /// 매개변수가 클로저를 받는 타입인지는 `HTTPViableSignature` 가 본다.
    func mapping(_ supplied: [String?], trailingClosures: Int = 0) -> [Int]? {
        guard let mapping = positions(of: supplied, skipping: canOmit) else { return nil }
        return remainingParameters(after: mapping).count { !canOmit(at: $0) } <= trailingClosures ? mapping : nil
    }

    /// 후행 클로저가 채우는 매개변수들. 생략할 수 있는 매개변수가 대신 받을 수 있어 하나로 정해지지 않으면 nil.
    func closureParameters(after mapping: [Int], trailingClosures: Int) -> [Int]? {
        let required = remainingParameters(after: mapping).filter { !canOmit(at: $0) }
        return required.count == trailingClosures ? required : nil
    }

    /// 넘긴 인자들 뒤에 남은 매개변수. 후행 클로저는 이 가운데 하나에 들어간다.
    func remainingParameters(after mapping: [Int]) -> Range<Int> { (mapping.last.map { $0 + 1 } ?? 0)..<labels.count }

    /// 인자 레이블이 이 시그니처의 순서대로인지. 빠진 필수 인자는 보지 않는다.
    func accepts(_ supplied: [String?]) -> Bool { positions(of: supplied) { _ in true } != nil }

    /// 인자마다 매개변수 위치.
    ///
    /// 가변 매개변수의 둘째 값부터는 레이블이 없다(`tags: "a", "b"`). Swift 는 그런 인자를 뒤의 매개변수보다
    /// 앞의 가변 매개변수에 먼저 준다.
    private func positions(of supplied: [String?], skipping: (Int) -> Bool) -> [Int]? {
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
        return mapping
    }
}
