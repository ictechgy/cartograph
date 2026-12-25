import SwiftSyntax

/// 이니셜라이저가 매개변수 하나를 어느 속성에 담는지.
///
/// 래퍼 선언은 경로 인자를 호출 쪽 이름으로만 말한다(`pathArg: {index: 0}`, `{label: "path"}`). 생성한 값의 경로를
/// 뒤에서 바꾸는 `e.kind = .users` 가 그 인자를 바꾸는 것인지는 본문의 `self.kind = kind` 가 말해 준다.
struct HTTPParameterStorage: Hashable, Sendable {
    /// 본문이 이 매개변수에서 온 값을 대입한 속성들(`self.kind = kind`, `route = "/" + path`).
    var properties: Set<String> = []
    /// 이 매개변수를 인자로 받은 호출의 결과를 대입한 속성들(`self.log = String(describing: kind)`,
    /// `self.kind = Kind(rawValue: kind.rawValue)!`). 값이 거기 담겼을 수 있지만 경로를 담는 속성을 찾았다는 증명은 아니다.
    var callResults: Set<String> = []
    /// 이 매개변수를 다른 이니셜라이저에 넘긴 자리들(`self.init(value: raw)`).
    var delegations: Set<HTTPInitializerDelegation> = []
    /// 값을 지역 변수에 옮겨 담았는지(`let copy = value`). 그 뒤의 흐름을 끝까지 따라갔다고 말하지 못한다.
    var hasLocalCopy = false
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
    /// 매개변수를 인자로 받은 호출이나 첨자의 결과를 넘겼는지(`self.init(log: Self.labels[kind]!)`). 그렇다면 대상이
    /// 그 값을 담은 속성은 경로를 담는 속성이라는 증명이 아니다.
    let isThroughCall: Bool

    /// 대상을 찾지 못했을 때 속성 이름으로 볼 레이블. 멤버와이즈 이니셜라이저의 레이블은 속성 이름이다.
    var label: String? { labels[argument] }
}

/// 이니셜라이저 본문의 대입과 위임에서 매개변수가 흘러가는 곳을 모은다.
///
/// 값을 옮기는 식을 따라간다: 이름 그 자체, 그 멤버와 메서드(`kind.rawValue`), 괄호·`try`·`!`·`as`,
/// `??`·`+`·삼항 식의 가지, 문자열 보간. 그 값을 인자로 받은 호출과 첨자(`Kind(rawValue: kind.rawValue)`,
/// `routes[kind]`)의 결과는 값이 왔을 수 있는 곳으로만 따로 적는다. 무엇을 돌려주는지 모르기 때문이다. 조건에만 쓰인 매개변수(`self.timeout = kind == .items ? 3 : 5`)는
/// 그 속성에 담긴 것이 아니다.
///
/// 지역 변수는 속성이 아니다. `let copy: Kind; copy = value` 의 `copy` 를 속성으로 읽으면 담는 곳을 증명한 것처럼
/// 보여, 정작 `self.kind = copy` 가 담은 `kind` 를 놓친다. 지역 변수에 옮긴 값은 그 이름으로 계속 따라간다.
///
/// 이름은 선언한 스코프 안에서만 지역 변수다. `if let kind = …`·`for kind in …`·`case let kind` 가 묶은 이름은
/// 그 본문에서 끝나고, `guard let` 이 묶은 이름만 뒤의 문장에 남는다. 블록이 끝나면 거기서 선언한 이름과 그 이름이
/// 옮겨 받은 값도 함께 끝난다. 같은 이름을 다시 선언한 다른 블록의 `tmp` 는 앞 블록의 `tmp` 가 아니다.
final class HTTPParameterStorageCollector: SyntaxVisitor {
    /// 값이 매개변수에서 온 길들. `labels[kind] ?? kind.rawValue` 는 가지마다 길이 달라 둘 다다. 한 길이 다른 길을
    /// 덮으면 호출을 거친 가지가 고른 값을 매개변수 그대로라고 말하게 된다.
    private struct Flow: OptionSet, Hashable {
        let rawValue: Int
        /// 매개변수의 값 그대로거나 그 멤버다.
        static let direct = Flow(rawValue: 1 << 0)
        /// 매개변수를 인자로 받은 호출이 돌려준 값이다.
        static let throughCall = Flow(rawValue: 1 << 1)
    }

    /// 값을 준 매개변수의 위치 → 온 길들.
    private typealias Sources = [Int: Flow]

    private let names: [String]
    private var storage: [HTTPParameterStorage]
    /// 지금 자리를 감싸는 스코프마다 거기서 선언한 지역 이름 → 그 지역 변수가 값을 옮겨 받은 매개변수들. 안쪽이 뒤다.
    private var scopes: [[String: Sources]] = [[:]]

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

    override func visit(_: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        scopes.append([:])
        return .visitChildren
    }

    override func visitPost(_: CodeBlockSyntax) { scopes.removeLast() }

    override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        scopes.append([:])
        return .visitChildren
    }

    override func visitPost(_: ClosureExprSyntax) { scopes.removeLast() }

    // `if let kind = …` 이 묶은 이름은 조건의 뒤쪽과 본문에서만 보인다. `else` 와 뒤의 문장은 보지 못한다.
    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        scopes.append([:])
        walk(node.conditions)
        walk(node.body)
        scopes.removeLast()
        if let elseBody = node.elseBody { walk(elseBody) }
        return .skipChildren
    }

    // `guard let kind = …` 이 묶은 이름은 `else` 본문이 아니라 뒤의 문장에서 보인다.
    override func visit(_ node: GuardStmtSyntax) -> SyntaxVisitorContinueKind {
        scopes.append([:])
        walk(node.conditions)
        let bound = scopes.removeLast()
        walk(node.body)
        scopes[scopes.count - 1].merge(bound) { _, new in new }
        return .skipChildren
    }

    override func visit(_: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        scopes.append([:])
        return .visitChildren
    }

    override func visitPost(_: WhileStmtSyntax) { scopes.removeLast() }

    // `for kind in kinds` 의 `kind` 는 `where` 절과 본문에서만 보인다. `kinds` 는 그 이름을 보지 못한다.
    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        walk(node.sequence)
        scopes.append([:])
        walk(node.pattern)
        if let whereClause = node.whereClause { walk(whereClause) }
        walk(node.body)
        scopes.removeLast()
        return .skipChildren
    }

    // `case let kind:` 가 묶은 이름은 그 case 의 문장들에서만 보인다.
    override func visit(_: SwitchCaseSyntax) -> SyntaxVisitorContinueKind {
        scopes.append([:])
        return .visitChildren
    }

    override func visitPost(_: SwitchCaseSyntax) { scopes.removeLast() }

    override func visit(_: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        scopes.append([:])
        return .visitChildren
    }

    override func visitPost(_: CatchClauseSyntax) { scopes.removeLast() }

    override func visit(_ node: ClosureShorthandParameterSyntax) -> SyntaxVisitorContinueKind {
        declareLocal(node.name.text)
        return .visitChildren
    }

    override func visit(_ node: ClosureParameterSyntax) -> SyntaxVisitorContinueKind {
        declareLocal((node.secondName ?? node.firstName).text)
        return .visitChildren
    }

    // 묶는 값을 읽은 뒤에 이름을 선언한다. `let kind = kind` 의 오른쪽은 아직 매개변수다.
    override func visitPost(_ node: IdentifierPatternSyntax) {
        declareLocal(node.identifier.text, holding: sources(boundTo: node))
    }

    /// 이름을 지금 스코프의 지역 변수로 선언한다. 매개변수에서 온 값을 받았으면 그 이름으로 계속 따라간다.
    private func declareLocal(_ name: String, holding sources: Sources = [:]) {
        scopes[scopes.count - 1][SyntaxIdentifiers.unescaped(name)] = sources
        for index in sources.keys { storage[index].hasLocalCopy = true }
    }

    /// 그 이름을 선언한 가장 안쪽 스코프의 위치. 지역 변수가 아니면 nil 이다.
    private func scope(declaring name: String) -> Int? { scopes.lastIndex { $0[name] != nil } }

    /// 패턴의 이름이 받는 값이 어느 매개변수에서 왔는지.
    ///
    /// `let copy = value`, `if let copy = value`(같은 이름을 푸는 `if let value` 도), `case let .some(copy) = value`,
    /// `switch value { case let copy: }`, `for copy in value` 를 본다. `let (a, b) = …` 처럼 짝을 알 수 없으면 비어 있다.
    private func sources(boundTo pattern: IdentifierPatternSyntax) -> Sources {
        var current = pattern.parent
        while let syntax = current {
            if let binding = syntax.as(PatternBindingSyntax.self) {
                guard binding.pattern.id == pattern.id else { return [:] }
                return binding.initializer.map { sources(of: $0.value) } ?? [:]
            }
            if let condition = syntax.as(OptionalBindingConditionSyntax.self) {
                guard let initializer = condition.initializer else {
                    return holders(of: SyntaxIdentifiers.unescaped(pattern.identifier.text))
                }
                return sources(of: initializer.value)
            }
            if let condition = syntax.as(MatchingPatternConditionSyntax.self) { return sources(of: condition.initializer.value) }
            if let loop = syntax.as(ForStmtSyntax.self) { return sources(of: loop.sequence) }
            if syntax.is(SwitchCaseSyntax.self) {
                // case 와 switch 사이에 `#if` 가 낄 수 있다. case 를 가진 가장 가까운 switch 를 찾는다.
                var owner = syntax.parent
                while let node = owner, !node.is(SwitchExprSyntax.self) { owner = node.parent }
                return owner?.as(SwitchExprSyntax.self).map { sources(of: $0.subject) } ?? [:]
            }
            if syntax.is(CodeBlockItemSyntax.self) || syntax.is(ClosureExprSyntax.self) || syntax.is(CatchClauseSyntax.self) {
                return [:]
            }
            current = syntax.parent
        }
        return [:]
    }

    private func sources(of value: ExprSyntax) -> Sources {
        names.indices.reduce(into: Sources()) { result, index in result[index] = flow(of: value, from: index) }
    }

    /// 그 이름이 지금 자리에서 값을 담고 있는 매개변수들. 지역 변수가 가리면 그 변수가 옮겨 받은 것만이다.
    private func holders(of name: String) -> Sources {
        if let scope = scope(declaring: name) { return scopes[scope][name] ?? [:] }
        return names.indices.reduce(into: Sources()) { result, index in
            if names[index] == name { result[index] = .direct }
        }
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
            // 짝을 맞출 수 없는 튜플 대입은 오른쪽 전체를 각 속성의 값으로 본다.
            let value = values?[offset] ?? node.rightOperand
            // `let copy: Kind` 뒤의 `copy = value` 다. 선언한 스코프의 변수가 값을 받는다.
            if let name = local(of: target), let scope = scope(declaring: name) {
                let sources = sources(of: value)
                scopes[scope][name, default: [:]].merge(sources) { $0.union($1) }
                for index in sources.keys { storage[index].hasLocalCopy = true }
                continue
            }
            guard let property = property(of: target) else { continue }
            for (index, flow) in sources(of: value) {
                if flow.contains(.direct) { storage[index].properties.insert(property) }
                if flow.contains(.throughCall) { storage[index].callResults.insert(property) }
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
            for index in names.indices {
                guard let flow = flow(of: argument.expression, from: index) else { continue }
                // 가지마다 길이 다른 인자(`labels[kind] ?? kind.rawValue`)는 길마다 넘긴 것으로 적는다. 가지를
                // `if`·`else` 의 두 위임으로 풀어 쓴 것과 같다.
                for isThroughCall in [false, true] where flow.contains(isThroughCall ? .throughCall : .direct) {
                    storage[index].delegations.insert(HTTPInitializerDelegation(
                        isSuper: isSuper, labels: labels, trailingClosures: HTTPSyntax.trailingClosureCount(node),
                        argument: offset, isThroughCall: isThroughCall
                    ))
                }
            }
        }
        return .visitChildren
    }

    /// `(a, b) = (x, y)` 의 오른쪽을 왼쪽과 같은 수의 값으로 나눈 것. 모양이 다르면 nil.
    private static func tupleValues(of expression: ExprSyntax, count: Int) -> [ExprSyntax]? {
        guard count > 1, let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == count else { return nil }
        return tuple.elements.map(\.expression)
    }

    /// 대입 대상이 지역 변수면 그 이름. `let copy: Kind` 뒤의 `copy = value` 다.
    private func local(of target: ExprSyntax) -> String? {
        guard let reference = target.as(DeclReferenceExprSyntax.self) else { return nil }
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        return scope(declaring: name) == nil ? nil : name
    }

    /// 대입 대상이 가리키는 속성 이름. `self.kind`, 또는 매개변수도 지역 변수도 가리지 않은 `kind`.
    private func property(of target: ExprSyntax) -> String? {
        if let member = target.as(MemberAccessExprSyntax.self), let base = member.base {
            guard base.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.`self`) else { return nil }
            return SyntaxIdentifiers.unescaped(member.declName.baseName.text)
        }
        guard let reference = target.as(DeclReferenceExprSyntax.self) else { return nil }
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        return names.contains(name) || scope(declaring: name) != nil ? nil : name
    }

    /// 식의 값이 그 매개변수에서 온 길들. 오지 않았으면 nil 이다. 그 값을 옮겨 담은 지역 변수에서 온 것도 같다.
    private func flow(of expression: ExprSyntax, from index: Int) -> Flow? {
        let value = HTTPSyntax.uncast(expression)
        if let reference = value.as(DeclReferenceExprSyntax.self) {
            return holders(of: SyntaxIdentifiers.unescaped(reference.baseName.text))[index]
        }
        if let member = value.as(MemberAccessExprSyntax.self) {
            return member.base.flatMap { flow(of: $0, from: index) }
        }
        if let call = value.as(FunctionCallExprSyntax.self) {
            // `path.lowercased()` 는 그 값에서 왔다. `Kind(rawValue: value.rawValue)`·`Optional(value)` 처럼 인자로
            // 받은 값을 무엇으로 돌려주는지는 모르지만, 무관한 값이라고 말하지도 못한다.
            // 수신자와 인자는 따로 온다. `kind.label(for: kind)` 는 `kind` 의 메서드면서 `kind` 를 인자로 받았다.
            let receiver = call.calledExpression.as(MemberAccessExprSyntax.self)?.base
            return Self.union([
                receiver.flatMap { flow(of: $0, from: index) }, flow(throughArguments: call.arguments, from: index),
            ])
        }
        if let element = value.as(SubscriptCallExprSyntax.self) {
            return Self.union([
                flow(of: element.calledExpression, from: index), flow(throughArguments: element.arguments, from: index),
            ])
        }
        if let ternary = value.as(TernaryExprSyntax.self) {
            return flow(ofAny: [ternary.thenExpression, ternary.elseExpression], from: index)
        }
        if let infix = value.as(InfixOperatorExprSyntax.self),
           let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text, operation == "??" || operation == "+" {
            return flow(ofAny: [infix.leftOperand, infix.rightOperand], from: index)
        }
        if let literal = value.as(StringLiteralExprSyntax.self) {
            let interpolated = literal.segments.flatMap { $0.as(ExpressionSegmentSyntax.self)?.expressions.map(\.expression) ?? [] }
            return flow(ofAny: interpolated, from: index)
        }
        if let array = value.as(ArrayExprSyntax.self) {
            return flow(ofAny: array.elements.map(\.expression), from: index)
        }
        return nil
    }

    /// 여러 식 가운데 어느 것이든 값이 될 때의 길들. 모두 합친다.
    private func flow(ofAny expressions: [ExprSyntax], from index: Int) -> Flow? {
        Self.union(expressions.map { flow(of: $0, from: index) })
    }

    /// 온 길들을 모두 합친 것. 하나도 없으면 nil 이다.
    private static func union(_ flows: [Flow?]) -> Flow? {
        let flows = flows.compactMap(\.self)
        return flows.isEmpty ? nil : flows.reduce(into: Flow()) { $0.formUnion($1) }
    }

    private func flow(throughArguments arguments: LabeledExprListSyntax, from index: Int) -> Flow? {
        arguments.contains { flow(of: $0.expression, from: index) != nil } ? .throughCall : nil
    }
}
