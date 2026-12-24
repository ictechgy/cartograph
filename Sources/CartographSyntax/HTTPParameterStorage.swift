import SwiftSyntax

/// 이니셜라이저가 매개변수 하나를 어느 속성에 담는지.
///
/// 래퍼 선언은 경로 인자를 호출 쪽 이름으로만 말한다(`pathArg: {index: 0}`, `{label: "path"}`). 생성한 값의 경로를
/// 뒤에서 바꾸는 `e.kind = .users` 가 그 인자를 바꾸는 것인지는 본문의 `self.kind = kind` 가 말해 준다.
struct HTTPParameterStorage: Hashable, Sendable {
    /// 본문이 이 매개변수에서 온 값을 대입한 속성들(`self.kind = kind`, `route = "/" + path`).
    var properties: Set<String> = []
    /// 이 매개변수를 다른 이니셜라이저에 넘긴 자리들(`self.init(value: raw)`).
    var delegations: Set<HTTPInitializerDelegation> = []
}

/// 이니셜라이저가 매개변수 하나를 다른 이니셜라이저에 넘긴 자리.
///
/// 넘긴 레이블만으로는 값이 담기는 속성을 모른다. `self.init(value: raw)` 가 부르는 `init(value:)` 가
/// `self.kind = value` 로 담으면 속성은 `kind` 다. 그래서 부른 모양과 인자의 위치를 남겨 대상의 본문까지 따라간다.
struct HTTPInitializerDelegation: Hashable, Sendable {
    /// `super.init(...)` 인지. 아니면 `self.init(...)` 이다.
    let isSuper: Bool
    /// 위임 호출의 인자 레이블들.
    let labels: [String?]
    let trailingClosures: Int
    /// 매개변수를 넘긴 인자의 위치.
    let argument: Int

    /// 대상을 찾지 못했을 때 속성 이름으로 볼 레이블. 멤버와이즈 이니셜라이저의 레이블은 속성 이름이다.
    var label: String? { labels[argument] }
}

/// 이니셜라이저 본문의 대입과 위임에서 매개변수가 흘러가는 곳을 모은다.
///
/// 값을 그대로 옮기는 식만 따라간다: 이름 그 자체, 그 멤버와 메서드(`kind.rawValue`), 괄호·`try`·`!`·`as`,
/// `??`·`+`·삼항 식의 가지, 문자열 보간. 조건에만 쓰인 매개변수(`self.timeout = kind == .items ? 3 : 5`)는
/// 그 속성에 담긴 것이 아니다.
final class HTTPParameterStorageCollector: SyntaxVisitor {
    private let names: [String]
    private var storage: [HTTPParameterStorage]

    /// 매개변수마다 하나. 본문이 없으면 모두 비어 있다.
    static func read(names: [String], body: CodeBlockSyntax?) -> [HTTPParameterStorage] {
        guard let body, !names.isEmpty else { return names.map { _ in HTTPParameterStorage() } }
        let collector = HTTPParameterStorageCollector(names: names)
        collector.walk(body)
        return collector.storage
    }

    private init(names: [String]) {
        self.names = names
        storage = names.map { _ in HTTPParameterStorage() }
        super.init(viewMode: .sourceAccurate)
    }

    // 지역 타입과 지역 함수의 본문은 이 이니셜라이저의 `self` 와 매개변수가 아니다.
    override func visit(_: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_: ClassDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_: EnumDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_: ActorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.operator.is(AssignmentExprSyntax.self) else { return .visitChildren }
        let targets = HTTPSyntax.assignmentTargets(of: node.leftOperand)
        let values = Self.tupleValues(of: node.rightOperand, count: targets.count)
        for (offset, target) in targets.enumerated() {
            guard let property = property(of: target) else { continue }
            // 짝을 맞출 수 없는 튜플 대입은 오른쪽 전체를 각 속성의 값으로 본다.
            let value = values?[offset] ?? node.rightOperand
            for index in names.indices where derives(value, from: names[index]) {
                storage[index].properties.insert(property)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let callee = node.calledExpression.as(MemberAccessExprSyntax.self),
              callee.declName.baseName.tokenKind == .keyword(.`init`), let base = callee.base else { return .visitChildren }
        let isSuper = base.is(SuperExprSyntax.self)
        guard isSuper || base.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.`self`) else {
            return .visitChildren
        }
        let labels = HTTPSyntax.labels(node.arguments)
        for (offset, argument) in node.arguments.enumerated() {
            for index in names.indices where derives(argument.expression, from: names[index]) {
                storage[index].delegations.insert(HTTPInitializerDelegation(
                    isSuper: isSuper, labels: labels, trailingClosures: HTTPSyntax.trailingClosureCount(node),
                    argument: offset
                ))
            }
        }
        return .visitChildren
    }

    /// `(a, b) = (x, y)` 의 오른쪽을 왼쪽과 같은 수의 값으로 나눈 것. 모양이 다르면 nil.
    private static func tupleValues(of expression: ExprSyntax, count: Int) -> [ExprSyntax]? {
        guard count > 1, let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == count else { return nil }
        return tuple.elements.map(\.expression)
    }

    /// 대입 대상이 가리키는 속성 이름. `self.kind`, 또는 매개변수가 가리지 않은 `kind`.
    private func property(of target: ExprSyntax) -> String? {
        if let member = target.as(MemberAccessExprSyntax.self), let base = member.base {
            guard base.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.`self`) else { return nil }
            return SyntaxIdentifiers.unescaped(member.declName.baseName.text)
        }
        guard let reference = target.as(DeclReferenceExprSyntax.self) else { return nil }
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        return names.contains(name) ? nil : name
    }

    /// 식의 값이 그 매개변수에서 왔는지.
    private func derives(_ expression: ExprSyntax, from name: String) -> Bool {
        let value = HTTPSyntax.uncast(expression)
        if let reference = value.as(DeclReferenceExprSyntax.self) {
            return SyntaxIdentifiers.unescaped(reference.baseName.text) == name
        }
        if let member = value.as(MemberAccessExprSyntax.self) {
            return member.base.map { derives($0, from: name) } ?? false
        }
        if let call = value.as(FunctionCallExprSyntax.self) {
            // `path.lowercased()` 는 그 값에서 왔다. `make(path)` 가 무엇을 돌려주는지는 모른다.
            return call.calledExpression.as(MemberAccessExprSyntax.self)?.base.map { derives($0, from: name) } ?? false
        }
        if let element = value.as(SubscriptCallExprSyntax.self) { return derives(element.calledExpression, from: name) }
        if let ternary = value.as(TernaryExprSyntax.self) {
            return derives(ternary.thenExpression, from: name) || derives(ternary.elseExpression, from: name)
        }
        if let infix = value.as(InfixOperatorExprSyntax.self),
           let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text, operation == "??" || operation == "+" {
            return derives(infix.leftOperand, from: name) || derives(infix.rightOperand, from: name)
        }
        if let literal = value.as(StringLiteralExprSyntax.self) {
            return literal.segments.contains { segment in
                segment.as(ExpressionSegmentSyntax.self)?.expressions.contains { derives($0.expression, from: name) } == true
            }
        }
        if let array = value.as(ArrayExprSyntax.self) {
            return array.elements.contains { derives($0.expression, from: name) }
        }
        return false
    }
}
