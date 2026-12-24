import SwiftSyntax

/// 생성한 래퍼 값의 속성을 그 뒤에 바꾸는 자리를 찾는다.
///
/// `let e = Endpoint(kind: .items); e.suffixes = ["x"]` 는 생성자 호출만 보면 앞부분이 확정 경로로 나간다.
/// 바뀐 값은 풀지 않는다. 대입 순서·별칭·보내는 시점을 증명해야 하므로 바뀐다는 사실만 알린다.
/// 저장 속성, 클로저의 `$0.suffixes`, 다른 함수에 넘긴 값은 지역 이름으로 따라갈 수 없어 보지 않는다.
final class HTTPWrapperMutationCollector: SyntaxVisitor {
    /// 속성 변경 하나. `members` 는 지역 이름 뒤의 멤버 사슬이다(`e.options.suffixes` → `["options", "suffixes"]`).
    struct Mutation {
        let members: [String]
        let node: Syntax
    }

    /// 문자열과 배열을 제자리에서 바꾸는 표준 메서드.
    private static let mutatingMethods: Set<String> = [
        "append", "insert", "popLast", "remove", "removeAll", "removeFirst", "removeLast", "removeSubrange",
        "replaceSubrange", "reverse", "shuffle", "sort", "swapAt",
    ]
    private static let comparisonOperators: Set<String> = ["==", "!=", "<=", ">=", "===", "!==", "~="]

    private let name: String
    private let scope: Syntax
    private let start: AbsolutePosition
    private var mutations: [Mutation] = []

    /// 생성자 호출을 묶은 지역 이름의 변경. 지역 이름에 묶이지 않은 호출이면 비어 있다.
    static func mutations(after call: FunctionCallExprSyntax) -> [Mutation] {
        guard let (name, scope) = localBinding(of: call) else { return [] }
        let collector = HTTPWrapperMutationCollector(name: name, scope: scope, start: call.endPosition)
        collector.walk(scope)
        return collector.mutations
    }

    private init(name: String, scope: Syntax, start: AbsolutePosition) {
        self.name = name
        self.scope = scope
        self.start = start
        super.init(viewMode: .sourceAccurate)
    }

    // MARK: 묶인 이름

    /// 호출 결과가 묶인 지역 이름과 그 이름이 보이는 블록.
    private static func localBinding(of call: FunctionCallExprSyntax) -> (name: String, scope: Syntax)? {
        let value = boundValue(ExprSyntax(call))
        if let assignment = value.parent?.as(InfixOperatorExprSyntax.self) {
            guard assignment.operator.is(AssignmentExprSyntax.self), assignment.rightOperand.id == value.id,
                  let target = assignment.leftOperand.as(DeclReferenceExprSyntax.self) else { return nil }
            let name = SyntaxIdentifiers.unescaped(target.baseName.text)
            return declaringScope(of: name, from: Syntax(assignment)).map { (name, $0) }
        }
        guard let clause = value.parent?.as(InitializerClauseSyntax.self) else { return nil }
        if let binding = clause.parent?.as(PatternBindingSyntax.self),
           let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
           let list = binding.parent?.parent?.parent?.as(CodeBlockItemSyntax.self)?.parent {
            return (SyntaxIdentifiers.unescaped(name), list)
        }
        guard let condition = clause.parent?.as(OptionalBindingConditionSyntax.self),
              let name = condition.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let statement = condition.parent?.parent?.parent else { return nil }
        let scope: Syntax? = if let branch = statement.as(IfExprSyntax.self) {
            Syntax(branch.body)
        } else if let loop = statement.as(WhileStmtSyntax.self) {
            Syntax(loop.body)
        } else {
            statement.parent?.as(CodeBlockItemSyntax.self)?.parent
        }
        return scope.map { (SyntaxIdentifiers.unescaped(name), $0) }
    }

    /// 괄호·`try`·`await`·`!`·`as`·삼항 가지·`??`·`if` 와 `switch` 식의 가지를 지나 실제로 묶이는 식.
    private static func boundValue(_ expression: ExprSyntax) -> ExprSyntax {
        var value = expression
        while let parent = value.parent {
            if parent.is(TryExprSyntax.self) || parent.is(AwaitExprSyntax.self) || parent.is(ForceUnwrapExprSyntax.self)
                || parent.is(AsExprSyntax.self) {
                value = parent.cast(ExprSyntax.self)
            } else if let ternary = parent.as(TernaryExprSyntax.self), ternary.condition.id != value.id {
                value = ExprSyntax(ternary)
            } else if let infix = parent.as(InfixOperatorExprSyntax.self),
                      infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "??" {
                value = ExprSyntax(infix)
            } else if let element = parent.as(LabeledExprSyntax.self), element.label == nil,
                      let tuple = element.parent?.parent?.as(TupleExprSyntax.self), tuple.elements.count == 1 {
                value = ExprSyntax(tuple)
            } else if let branching = branchingExpression(resultingIn: value) {
                value = branching
            } else {
                break
            }
        }
        return value
    }

    /// 식이 `if`·`switch` 식의 한 가지가 내는 값이면 그 식 전체. 가지의 값은 마지막 문장이다.
    ///
    /// 문장으로 쓴 `if` 도 같은 모양이지만 아무 데도 묶이지 않으므로 호출한 쪽이 이름을 찾지 못한다.
    private static func branchingExpression(resultingIn value: ExprSyntax) -> ExprSyntax? {
        if let chain = value.parent?.as(IfExprSyntax.self), chain.elseBody?.id == value.id { return ExprSyntax(chain) }
        let statement = value.parent?.as(ExpressionStmtSyntax.self).map(Syntax.init) ?? Syntax(value)
        guard let item = statement.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self), list.last?.id == item.id else { return nil }
        if let block = list.parent?.as(CodeBlockSyntax.self) {
            return block.parent?.as(IfExprSyntax.self).map(ExprSyntax.init)
        }
        return list.parent?.as(SwitchCaseSyntax.self).flatMap(enclosingSwitch).map(ExprSyntax.init)
    }

    /// case 를 감싸는 `switch`. case 는 `#if` 안에 있을 수도 있다.
    private static func enclosingSwitch(of branch: SwitchCaseSyntax) -> SwitchExprSyntax? {
        var current = branch.parent
        while let syntax = current, syntax.is(SwitchCaseListSyntax.self) || syntax.is(IfConfigClauseSyntax.self)
            || syntax.is(IfConfigClauseListSyntax.self) || syntax.is(IfConfigDeclSyntax.self) {
            current = syntax.parent
        }
        return current?.as(SwitchExprSyntax.self)
    }

    /// 이름을 지역 변수로 선언한 가장 가까운 블록. 매개변수나 저장 속성이면 nil.
    private static func declaringScope(of name: String, from node: Syntax) -> Syntax? {
        var current = node
        while let parent = current.parent {
            if let list = parent.as(CodeBlockItemListSyntax.self), declares(name, .anyValue, in: list, before: current) {
                return parent
            }
            if introduces(name, .anyValue, parent, reachedFrom: current) || HTTPSyntax.typeName(of: parent) != nil { return nil }
            current = parent
        }
        return nil
    }

    // MARK: 변경

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        let compound = node.operator.as(BinaryOperatorExprSyntax.self)?.operator.text
        if node.operator.is(AssignmentExprSyntax.self)
            || compound.map({ $0.hasSuffix("=") && !Self.comparisonOperators.contains($0) }) == true {
            if let tuple = node.leftOperand.as(TupleExprSyntax.self) {
                for element in tuple.elements { record(element.expression, at: Syntax(node)) }
            } else {
                record(node.leftOperand, at: Syntax(node))
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let method = node.calledExpression.as(MemberAccessExprSyntax.self), let receiver = method.base,
           Self.mutatingMethods.contains(method.declName.baseName.text) {
            record(receiver, at: Syntax(node))
        }
        return .visitChildren
    }

    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
        record(node.expression, at: Syntax(node))
        return .visitChildren
    }

    private func record(_ target: ExprSyntax, at node: Syntax) {
        guard node.positionAfterSkippingLeadingTrivia >= start, let members = members(of: target),
              !isShadowed(at: node) else { return }
        mutations.append(Mutation(members: members, node: node))
    }

    /// `e.suffixes[0]`·`e?.suffixes` 에서 지역 이름 뒤의 멤버들. 뿌리가 그 이름이 아니거나 멤버가 없으면 nil.
    private func members(of expression: ExprSyntax) -> [String]? {
        var value = BindingCollector.unparenthesized(expression)
        var members: [String] = []
        while true {
            if let member = value.as(MemberAccessExprSyntax.self), let base = member.base {
                members.append(SyntaxIdentifiers.unescaped(member.declName.baseName.text))
                value = base
            } else if let element = value.as(SubscriptCallExprSyntax.self) {
                value = element.calledExpression
            } else if let chained = value.as(OptionalChainingExprSyntax.self) {
                value = chained.expression
            } else if let forced = value.as(ForceUnwrapExprSyntax.self) {
                value = forced.expression
            } else {
                break
            }
            value = BindingCollector.unparenthesized(value)
        }
        guard let root = value.as(DeclReferenceExprSyntax.self), SyntaxIdentifiers.unescaped(root.baseName.text) == name,
              !members.isEmpty else { return nil }
        return members.reversed()
    }

    // MARK: 이름 가림

    /// 이름을 묶는 구문 가운데 어느 것을 찾는지.
    private enum Binding {
        case anyValue
        /// 같은 값을 풀어 같은 이름에 다시 묶는 것(`if let e`, `guard let e = e as? Item`)은 뺀다. 클래스면 같은 객체라
        /// 안에서 바꾼 것이 밖에서도 바뀐다. 값 타입이면 복사본이지만 그것을 보냈을 수 있어 나누지 않는다.
        case otherValue
    }

    /// 변경 자리의 이름이 안쪽에서 다시 선언한 다른 변수인지. 지역 타입은 바깥 지역 변수를 잡지 못한다.
    private func isShadowed(at node: Syntax) -> Bool {
        var current = node
        while current.id != scope.id, let parent = current.parent {
            if parent.id != scope.id, let list = parent.as(CodeBlockItemListSyntax.self),
               Self.declares(name, .otherValue, in: list, before: current) { return true }
            if Self.introduces(name, .otherValue, parent, reachedFrom: current) || HTTPSyntax.typeName(of: parent) != nil {
                return true
            }
            current = parent
        }
        return false
    }

    /// 블록의 앞선 문장이 이름을 지역 변수로 선언했는지. `guard let` 도 같은 블록에 이름을 남긴다.
    private static func declares(
        _ name: String, _ binding: Binding, in list: CodeBlockItemListSyntax, before item: Syntax
    ) -> Bool {
        list.prefix { $0.id != item.id }.contains { statement in
            if let variable = statement.item.as(VariableDeclSyntax.self) {
                return variable.bindings.contains {
                    binds(name, in: $0.pattern) && !(binding == .otherValue && refers($0.initializer?.value, to: name))
                }
            }
            return statement.item.as(GuardStmtSyntax.self).map { binds(name, binding, in: $0.conditions) } == true
        }
    }

    /// 매개변수·조건 바인딩·반복 변수·`case let` 으로 이름을 새로 들이는 구문의 안쪽인지.
    private static func introduces(
        _ name: String, _ binding: Binding, _ syntax: Syntax, reachedFrom child: Syntax
    ) -> Bool {
        if let function = syntax.as(FunctionDeclSyntax.self) {
            return takes(name, function.signature.parameterClause)
        }
        if let initializer = syntax.as(InitializerDeclSyntax.self) {
            return takes(name, initializer.signature.parameterClause)
        }
        if let closure = syntax.as(ClosureExprSyntax.self) { return takes(name, closure.signature) }
        if let branch = syntax.as(IfExprSyntax.self) {
            return branch.elseBody.map(Syntax.init)?.id != child.id && binds(name, binding, in: branch.conditions)
        }
        if let loop = syntax.as(WhileStmtSyntax.self) { return binds(name, binding, in: loop.conditions) }
        if let loop = syntax.as(ForStmtSyntax.self) {
            return loop.sequence.id != child.as(ExprSyntax.self)?.id && binds(name, in: loop.pattern)
        }
        if let branch = syntax.as(SwitchCaseSyntax.self) {
            return binds(name, in: branch.label)
                && !(binding == .otherValue && refers(enclosingSwitch(of: branch)?.subject, to: name))
        }
        if let clause = syntax.as(CatchClauseSyntax.self) { return binds(name, in: clause.catchItems) }
        return false
    }

    private static func takes(_ name: String, _ clause: FunctionParameterClauseSyntax) -> Bool {
        clause.parameters.contains { SyntaxIdentifiers.unescaped(($0.secondName ?? $0.firstName).text) == name }
    }

    private static func takes(_ name: String, _ signature: ClosureSignatureSyntax?) -> Bool {
        // `[weak e]` 와 `[e = e]` 는 같은 객체를 가리킨다. `[e = other]` 만 다른 값이다.
        if signature?.capture?.items.contains(where: {
            $0.initializer.map { !refers($0.value, to: name) } == true && SyntaxIdentifiers.unescaped($0.name.text) == name
        }) == true { return true }
        switch signature?.parameterClause {
        case let .simpleInput(parameters):
            return parameters.contains { SyntaxIdentifiers.unescaped($0.name.text) == name }
        case let .parameterClause(clause):
            return clause.parameters.contains { SyntaxIdentifiers.unescaped(($0.secondName ?? $0.firstName).text) == name }
        case nil:
            return false
        }
    }

    private static func binds(_ name: String, _ binding: Binding, in conditions: ConditionElementListSyntax) -> Bool {
        conditions.contains { element in
            guard binds(name, in: element) else { return false }
            guard binding == .otherValue else { return true }
            return switch element.condition {
            case let .optionalBinding(condition): condition.initializer.map { !refers($0.value, to: name) } == true
            case let .matchingPattern(condition): !refers(condition.initializer.value, to: name)
            default: true
            }
        }
    }

    /// 식이 그 이름의 값 자체인지. 강제 해제와 캐스팅을 지나도 같은 값이다.
    private static func refers(_ expression: ExprSyntax?, to name: String) -> Bool {
        guard let expression else { return false }
        let value = HTTPSyntax.uncast(expression)
        return value.as(DeclReferenceExprSyntax.self).map { SyntaxIdentifiers.unescaped($0.baseName.text) } == name
    }

    private static func binds(_ name: String, in syntax: some SyntaxProtocol) -> Bool {
        let finder = PatternNameFinder(name: name)
        finder.walk(syntax)
        return finder.isFound
    }
}

/// 패턴이 어떤 이름을 묶는지 찾는다. 조건식 안 클로저의 지역 변수는 그 조건이 묶는 이름이 아니다.
private final class PatternNameFinder: SyntaxVisitor {
    private let name: String
    private(set) var isFound = false

    init(name: String) {
        self.name = name
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
        if SyntaxIdentifiers.unescaped(node.identifier.text) == name { isFound = true }
        return .skipChildren
    }

    override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
}
