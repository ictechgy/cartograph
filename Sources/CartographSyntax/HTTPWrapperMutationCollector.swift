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
        "append", "insert", "partition", "popFirst", "popLast", "remove", "removeAll", "removeFirst", "removeLast",
        "removeSubrange", "replace", "replaceSubrange", "reverse", "shuffle", "sort", "swapAt", "trimPrefix",
        "withContiguousMutableStorageIfAvailable", "withUnsafeMutableBufferPointer",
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
    static func boundValue(_ expression: ExprSyntax) -> ExprSyntax {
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
        return list.parent?.as(SwitchCaseSyntax.self).flatMap(HTTPNameScope.enclosingSwitch).map(ExprSyntax.init)
    }

    /// 이름을 지역 변수로 선언한 가장 가까운 블록. 매개변수나 저장 속성이면 nil.
    private static func declaringScope(of name: String, from node: Syntax) -> Syntax? {
        var current = node
        while let parent = current.parent, HTTPSyntax.typeName(of: parent) == nil {
            if !HTTPNameScope.declarations(of: name, in: parent, reachedFrom: current, at: node.position).isEmpty {
                return parent.is(CodeBlockItemListSyntax.self) ? parent : nil
            }
            current = parent
        }
        return nil
    }

    // MARK: 변경

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        let compound = node.operator.as(BinaryOperatorExprSyntax.self)?.operator.text
        if node.operator.is(AssignmentExprSyntax.self)
            || compound.map({ $0.hasSuffix("=") && !Self.comparisonOperators.contains($0) }) == true {
            for target in HTTPSyntax.assignmentTargets(of: node.leftOperand) { record(target, at: Syntax(node)) }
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

    /// 변경 자리의 이름이 안쪽에서 다시 선언한 다른 변수인지. 지역 타입은 바깥 지역 변수를 잡지 못한다.
    private func isShadowed(at node: Syntax) -> Bool {
        var current = node
        while let parent = current.parent, parent.id != scope.id {
            let declarations = HTTPNameScope.declarations(of: name, in: parent, reachedFrom: current, at: node.position)
            if declarations.contains(where: { !$0.values.contains(where: \.isOuter) }) || HTTPSyntax.typeName(of: parent) != nil {
                return true
            }
            current = parent
        }
        return false
    }
}

/// 지역 이름이 어디에서 무엇을 가리키는지.
private enum HTTPNameScope {
    /// 이름을 쓴 자리. 여기서 바깥으로 올라가며 `position` 까지 나온 선언을 찾는다.
    struct Reference: Hashable {
        let node: Syntax
        let position: AbsolutePosition

        init(_ node: some SyntaxProtocol, at position: AbsolutePosition? = nil) {
            self.node = Syntax(node)
            self.position = position ?? node.position
        }
    }

    enum Value {
        /// 같은 이름의 바깥 값을 풀어 다시 묶은 것(`if let e`, `guard let e = e as? Item`). 클래스면 같은 객체라 안에서
        /// 바꾼 것이 밖에서도 바뀐다. 값 타입이면 복사본이지만 그것을 보냈을 수 있어 나누지 않는다.
        case outer(Reference)
        /// 같은 이름의 멤버(`self.send`·`Endpoint.send`). 수신자가 어느 타입인지는 쓰는 쪽이 정한다.
        case member(of: ExprSyntax)
        case other

        var isOuter: Bool { if case .outer = self { true } else { false } }
    }

    /// 이름을 한 번 묶은 자리.
    struct Declaration {
        /// 가리킬 수 있는 값들. `a ?? b`, 삼항 식, 빌드마다 가지가 다른 `#if` 만 여럿이다. 초기식 없이 선언한 변수는
        /// 아직 아무 값도 없어 비어 있다. 무엇인지 모르는 값은 `other` 다.
        let values: [Value]
        /// 이름이 보이기 시작하는 자리. 자기 초기식에서는 아직 보이지 않고, 같은 선언의 다음 초기식부터 보인다.
        let start: AbsolutePosition
        /// 적어 둔 타입이나 초기식이 만든 타입. 구문만으로 모르면 nil 이다.
        var type: [String]?
        /// 이름 하나에 바로 묶은 초기식. 매개변수·반복 변수·패턴처럼 식 하나로 말할 수 없으면 nil 이다.
        var initializer: ExprSyntax?
        /// `var` 로 선언했는지.
        var isVariable = false
        /// 초기식의 `Endpoint()` 에서 타입을 적은 이름. 같은 이름의 지역 함수나 변수일 수도 있다.
        var constructor: DeclReferenceExprSyntax?
        /// 타입을 읽은 초기식의 호출. `.init` 을 적었으면 nil 이다.
        var call: HTTPConstructorCall?
        /// 선언을 감싼 `#if` 마다 그 선언이 든 가지. 블록 처음부터 보이는 지역 함수에만 적는다. 같은 `#if` 의 다른
        /// 가지에서는 이 선언이 컴파일되지 않는다.
        var branches: [SyntaxIdentifier: SyntaxIdentifier] = [:]
        /// `#if` 가 끝난 뒤의 이름을 나타내려고 만든 선언이면 그 `#if`. 그 `#if` 안에서 쓴 자리의 이름은 아니다.
        var conditional: SyntaxIdentifier?

        /// `branches` 가지들에 든 자리에서 이 선언이 함께 컴파일될 수 있는지. 빌드 조건은 풀지 않는다.
        func isCompiled(within branches: [SyntaxIdentifier: SyntaxIdentifier]) -> Bool {
            self.branches.allSatisfy { conditional, branch in branches[conditional].map { $0 == branch } ?? true }
        }
    }

    /// 노드를 감싼 `#if` 마다 그 노드가 든 가지.
    static func branches(around node: Syntax) -> [SyntaxIdentifier: SyntaxIdentifier] {
        var branches: [SyntaxIdentifier: SyntaxIdentifier] = [:]
        var current = node.parent
        while let syntax = current {
            if syntax.is(IfConfigClauseSyntax.self), let conditional = syntax.parent?.parent {
                branches[conditional.id] = syntax.id
            }
            current = syntax.parent
        }
        return branches
    }

    /// 지역 변수에 다른 값을 넣는 자리.
    struct Assignment {
        let values: [Value]
        /// 어느 선언의 변수에 넣는지. `guard let` 은 같은 블록에서 이름을 다시 선언하므로 그 선언이 보이기 시작하는 자리로 가른다.
        let target: AbsolutePosition
        let position: AbsolutePosition
        let end: AbsolutePosition
        /// 조건 없이 실행하는 문장이면 그 문장이 든 블록.
        let block: SyntaxIdentifier?
        /// 클로저나 지역 함수 안처럼 언제 실행할지 모르는 자리인지.
        let isDeferred: Bool
        /// 이 뒤로는 실행했을 수 있다. 지역 함수와 지역 계산 속성은 선언하기 전에도 실행하므로 블록의 처음이다.
        let earliest: AbsolutePosition
        /// 감싸는 `#if` 가지들. 그 밖에서는 대입 하나하나가 아니라 가지를 고른 결과를 `#if` 자리의 대입으로 본다.
        let branches: [ClosedRange<AbsolutePosition>]
    }

    /// `child` 를 거쳐 올라온 구문이 이름을 묶은 것 가운데 `position` 에서 보이는 것. 안쪽부터다.
    static func declarations(
        of name: String, in syntax: Syntax, reachedFrom child: Syntax, at position: AbsolutePosition
    ) -> [Declaration] {
        guard let list = syntax.as(CodeBlockItemListSyntax.self) else {
            return introducedDeclarations(of: name, in: syntax, reachedFrom: child)
        }
        return visible(list.flatMap { declarations(of: name, in: $0) }, at: position)
    }

    static func visible(_ declarations: [Declaration], at position: AbsolutePosition) -> [Declaration] {
        declarations.filter { $0.start <= position }.reversed()
    }

    /// 블록 하나가 묶은 이름마다 그 자리. 문장을 한 번만 훑어 모은다.
    ///
    /// 이름마다 문장을 다시 훑으면 서로 다른 이름이 많은 블록에서 문장 수의 제곱이 든다.
    struct BlockNames {
        private enum Site {
            case binding(PatternBindingSyntax, of: VariableDeclSyntax)
            case conditions([ConditionElementSyntax], of: CodeBlockItemSyntax)
            /// 가지 안에서 이름을 선언한 `#if`.
            case conditional(IfConfigDeclSyntax, of: CodeBlockItemSyntax)
        }

        private let start: AbsolutePosition
        private var sites: [String: [Site]] = [:]
        /// 지역 함수마다, 그것을 감싼 `#if` 가지들. `#if` 가지 안의 함수도 그 가지를 고른 빌드에서는 블록 어디서나
        /// 보이므로, 호출보다 아래의 `#if os(macOS) func Endpoint(…)` 도 앞의 호출이 부르는 이름이다. 같은 `#if` 의
        /// `#else` 가지에서는 보이지 않으므로 어느 가지에 들었는지 함께 적는다.
        private var functions: [String: [[SyntaxIdentifier: SyntaxIdentifier]]] = [:]

        init(_ list: CodeBlockItemListSyntax) {
            start = list.position
            for statement in list { collect(statement) }
        }

        private mutating func collect(_ statement: CodeBlockItemSyntax) {
            if let function = statement.item.as(FunctionDeclSyntax.self) {
                functions[SyntaxIdentifiers.unescaped(function.name.text), default: []].append([:])
            } else if let variable = statement.item.as(VariableDeclSyntax.self) {
                for binding in variable.bindings {
                    for name in PatternNameCollector.names(in: binding.pattern) {
                        sites[name, default: []].append(.binding(binding, of: variable))
                    }
                }
            } else if let conditions = statement.item.as(GuardStmtSyntax.self)?.conditions {
                var elements: [String: [ConditionElementSyntax]] = [:]
                for element in conditions {
                    for name in PatternNameCollector.names(in: element) { elements[name, default: []].append(element) }
                }
                for (name, elements) in elements { sites[name, default: []].append(.conditions(elements, of: statement)) }
            } else if let conditional = statement.item.as(IfConfigDeclSyntax.self) {
                var names: Set<String> = []
                for clause in conditional.clauses {
                    guard let items = clause.elements?.as(CodeBlockItemListSyntax.self) else { continue }
                    let inner = BlockNames(items)
                    names.formUnion(inner.sites.keys)
                    names.formUnion(inner.functions.keys)
                    for (name, branches) in inner.functions {
                        functions[name, default: []] += branches.map { $0.merging([conditional.id: clause.id]) { _, new in new } }
                    }
                }
                for name in names { sites[name, default: []].append(.conditional(conditional, of: statement)) }
            }
        }

        /// 블록에서 함수로 부를 수 있는 이름까지 본 것. 지역 함수는 블록 어디서나 보인다.
        func declarations(of name: String) -> [Declaration] {
            var branches = functions[name] ?? []
            // 조건 없이 선언한 함수가 있으면 어느 가지에서나 그것이 보인다.
            if branches.contains(where: \.isEmpty) { branches = [[:]] }
            return branches.map { Declaration(values: [.other], start: start, branches: $0) }
                + (sites[name] ?? []).flatMap { site in
                    switch site {
                    case let .binding(binding, variable): [HTTPNameScope.declaration(of: name, binding, in: variable)]
                    case let .conditions(elements, statement):
                        HTTPNameScope.declarations(of: name, in: elements, guardedBy: statement)
                    case let .conditional(conditional, statement): [Declaration(
                        values: HTTPNameScope.values(after: conditional, statement), start: statement.endPosition,
                        conditional: conditional.id
                    )]
                    }
                }
        }
    }

    /// `#if` 뒤에서 이름은 빌드가 고른 가지의 끝에서 보이던 것이다. `#else` 가 없으면 아무 가지도 고르지 않는 빌드가 있다.
    private static func values(after conditional: IfConfigDeclSyntax, _ statement: CodeBlockItemSyntax) -> [Value] {
        let isExhaustive = conditional.clauses.last?.poundKeyword.tokenKind == .poundElse
        let ends = conditional.clauses.map { clause in
            let list = clause.elements?.as(CodeBlockItemListSyntax.self)
            return list.flatMap { list in list.last.map { Reference($0, at: list.endPosition) } } ?? Reference(statement)
        }
        return (isExhaustive ? ends : ends + [Reference(statement)]).map(Value.outer)
    }

    /// 문장이 이름을 지역 변수로 선언한 것. `guard let` 도 같은 블록에 이름을 남긴다.
    private static func declarations(of name: String, in statement: CodeBlockItemSyntax) -> [Declaration] {
        if let variable = statement.item.as(VariableDeclSyntax.self) {
            // 구문 목록의 `filter` 는 걸러 낸 목록으로 새 트리를 만들어 노드의 위치와 부모가 원래 소스와 달라진다.
            return Array(variable.bindings).filter { binds(name, in: $0.pattern) }
                .map { declaration(of: name, $0, in: variable) }
        }
        guard let conditions = statement.item.as(GuardStmtSyntax.self)?.conditions else { return [] }
        return declarations(of: name, in: conditions, guardedBy: statement)
    }

    private static func declaration(
        of name: String, _ binding: PatternBindingSyntax, in variable: VariableDeclSyntax
    ) -> Declaration {
        let (type, constructor, call) = type(of: binding)
        let isUninitialized = binding.initializer == nil && binding.accessorBlock == nil && variable.attributes.isEmpty
        // `didSet` 같은 자기 접근자에서는 이미 보인다.
        return Declaration(
            values: isUninitialized ? [] : values(of: binding.initializer?.value, as: name),
            start: binding.accessorBlock?.position ?? binding.endPosition, type: type,
            initializer: binding.pattern.is(IdentifierPatternSyntax.self) ? binding.initializer?.value : nil,
            isVariable: variable.bindingSpecifier.tokenKind == .keyword(.var),
            constructor: constructor, call: call
        )
    }

    /// `guard` 의 조건이 묶은 이름은 그 문장이 끝난 뒤부터 보인다.
    private static func declarations(
        of name: String, in conditions: some BidirectionalCollection<ConditionElementSyntax>,
        guardedBy statement: CodeBlockItemSyntax
    ) -> [Declaration] {
        declarations(of: name, in: conditions).reversed().map {
            Declaration(
                values: $0.values, start: statement.endPosition, type: $0.type, initializer: $0.initializer,
                isVariable: $0.isVariable
            )
        }
    }

    private static func type(
        of binding: PatternBindingSyntax
    ) -> (name: [String]?, constructor: DeclReferenceExprSyntax?, call: HTTPConstructorCall?) {
        // `let (a, b) = …` 는 이름 하나의 타입을 말하지 않는다.
        guard binding.pattern.is(IdentifierPatternSyntax.self) else { return (nil, nil, nil) }
        if let annotation = binding.typeAnnotation { return (HTTPSyntax.typeComponents(annotation.type), nil, nil) }
        if let cast = castType(of: binding.initializer?.value) { return (cast, nil, nil) }
        guard let call = binding.initializer.map({ HTTPSyntax.unwrapped($0.value) })?.as(FunctionCallExprSyntax.self),
              let name = HTTPSyntax.dottedName(call.calledExpression) else { return (nil, nil, nil) }
        var root = call.calledExpression
        while let base = root.as(MemberAccessExprSyntax.self)?.base { root = base }
        return (name.last == "init" ? name.dropLast() : name, root.as(DeclReferenceExprSyntax.self), HTTPSyntax.constructorCall(call))
    }

    /// `if let url: URL = …`·`guard let view = value as? WKWebView` 가 적은 타입.
    private static func type(of binding: OptionalBindingConditionSyntax?) -> [String]? {
        guard let binding, binding.pattern.is(IdentifierPatternSyntax.self) else { return nil }
        if let annotation = binding.typeAnnotation { return HTTPSyntax.typeComponents(annotation.type) }
        return castType(of: binding.initializer?.value)
    }

    /// `value as? WKWebView` 처럼 캐스팅한 식의 타입.
    private static func castType(of expression: ExprSyntax?) -> [String]? {
        expression.map(HTTPSyntax.unwrapped)?.as(AsExprSyntax.self).flatMap { HTTPSyntax.typeComponents($0.type) }
    }

    /// 매개변수·캡처·조건 바인딩·반복 변수·`case let` 으로 이름을 새로 들이는 구문이 묶은 것.
    private static func introducedDeclarations(of name: String, in syntax: Syntax, reachedFrom child: Syntax) -> [Declaration] {
        // 매개변수와 캡처는 본문에서만 보인다. 기본 인자와 캡처 초기식은 바깥 이름을 쓴다.
        if let function = syntax.as(FunctionDeclSyntax.self) {
            return function.body?.id == child.id ? declarations(of: name, in: function.signature.parameterClause) : []
        }
        if let initializer = syntax.as(InitializerDeclSyntax.self) {
            return initializer.body?.id == child.id ? declarations(of: name, in: initializer.signature.parameterClause) : []
        }
        if let element = syntax.as(SubscriptDeclSyntax.self) {
            return element.accessorBlock?.id == child.id ? declarations(of: name, in: element.parameterClause) : []
        }
        if let accessor = syntax.as(AccessorDeclSyntax.self) {
            let isParameter = accessor.parameters.map { SyntaxIdentifiers.unescaped($0.name.text) } == name
            return isParameter ? [Declaration(values: [.other], start: syntax.position)] : []
        }
        if let closure = syntax.as(ClosureExprSyntax.self) {
            return closure.statements.id == child.id ? closure.signature.map { declarations(of: name, in: $0) } ?? [] : []
        }
        // 조건이 묶은 이름은 뒤의 조건과 본문에서 보인다. 앞의 조건과 `else` 에서는 보이지 않는다.
        if let conditions = syntax.as(ConditionElementListSyntax.self) {
            return declarations(of: name, in: conditions.prefix { $0.id != child.id })
        }
        if let branch = syntax.as(IfExprSyntax.self) {
            return branch.body.id == child.id ? declarations(of: name, in: branch.conditions) : []
        }
        if let loop = syntax.as(WhileStmtSyntax.self) {
            return loop.body.id == child.id ? declarations(of: name, in: loop.conditions) : []
        }
        if let loop = syntax.as(ForStmtSyntax.self) {
            let isLoopVariable = loop.sequence.id != child.as(ExprSyntax.self)?.id && binds(name, in: loop.pattern)
            return isLoopVariable ? [Declaration(values: [.other], start: syntax.position)] : []
        }
        if let branch = syntax.as(SwitchCaseSyntax.self) {
            guard binds(name, in: branch.label) else { return [] }
            return [Declaration(values: values(of: enclosingSwitch(of: branch)?.subject, as: name), start: syntax.position)]
        }
        if let clause = syntax.as(CatchClauseSyntax.self) {
            return binds(name, in: clause.catchItems) ? [Declaration(values: [.other], start: syntax.position)] : []
        }
        return []
    }

    /// case 를 감싸는 `switch`. case 는 `#if` 안에 있을 수도 있다.
    static func enclosingSwitch(of branch: SwitchCaseSyntax) -> SwitchExprSyntax? {
        var current = branch.parent
        while let syntax = current, syntax.is(SwitchCaseListSyntax.self) || syntax.is(IfConfigClauseSyntax.self)
            || syntax.is(IfConfigClauseListSyntax.self) || syntax.is(IfConfigDeclSyntax.self) {
            current = syntax.parent
        }
        return current?.as(SwitchExprSyntax.self)
    }

    private static func declarations(of name: String, in clause: FunctionParameterClauseSyntax) -> [Declaration] {
        // 구문 목록의 `filter` 는 새 트리를 만들어 위치가 원래 소스와 달라진다.
        Array(clause.parameters).filter { SyntaxIdentifiers.unescaped(($0.secondName ?? $0.firstName).text) == name }.map {
            Declaration(values: [.other], start: $0.position, type: $0.ellipsis == nil ? HTTPSyntax.typeComponents($0.type) : nil)
        }
    }

    /// 매개변수가 캡처보다 안쪽이다. `[weak e]` 와 `[e = e]` 는 같은 객체를 가리키고, `[e = other]` 만 다른 값이다.
    private static func declarations(of name: String, in signature: ClosureSignatureSyntax) -> [Declaration] {
        let parameters: [Declaration] = switch signature.parameterClause {
        case let .simpleInput(parameters):
            Array(parameters).filter { SyntaxIdentifiers.unescaped($0.name.text) == name }.map { Declaration(values: [.other], start: $0.position) }
        case let .parameterClause(clause):
            Array(clause.parameters).filter { SyntaxIdentifiers.unescaped(($0.secondName ?? $0.firstName).text) == name }.map {
                let type = $0.ellipsis == nil ? $0.type.flatMap(HTTPSyntax.typeComponents) : nil
                return Declaration(values: [.other], start: $0.position, type: type)
            }
        case nil: []
        }
        let captures = signature.capture.map { Array($0.items) }?.filter { SyntaxIdentifiers.unescaped($0.name.text) == name } ?? []
        return parameters + captures.map {
            Declaration(values: $0.initializer.map { values(of: $0.value, as: name) } ?? [.outer(Reference($0))], start: $0.position)
        }
    }

    private static func declarations(of name: String, in conditions: some Sequence<ConditionElementSyntax>) -> [Declaration] {
        conditions.filter { binds(name, in: $0) }.reversed().map { element in
            // 이름이 `values` 면 Swift 6.3 이 가지 안의 `values(of:as:)` 를 이 상수로 읽는다.
            let bound: [Value] = switch element.condition {
            case let .optionalBinding(condition):
                condition.initializer.map { values(of: $0.value, as: name) } ?? [.outer(Reference(element))]
            case let .matchingPattern(condition): values(of: condition.initializer.value, as: name)
            default: [.other]
            }
            let binding = element.condition.as(OptionalBindingConditionSyntax.self)
            return Declaration(
                values: bound, start: element.position,
                type: type(of: binding),
                initializer: binding?.pattern.is(IdentifierPatternSyntax.self) == true
                    ? binding?.initializer?.value : nil,
                isVariable: binding?.bindingSpecifier.tokenKind == .keyword(.var)
            )
        }
    }

    /// 이름을 그 식에 묶었을 때 가리킬 수 있는 값. 강제 해제와 캐스팅을 지나도 같은 값이다.
    private static func values(of expression: ExprSyntax?, as name: String) -> [Value] {
        guard let bound = expression.map(HTTPSyntax.uncast) else { return [.other] }
        if let reference = bound.as(DeclReferenceExprSyntax.self) {
            return SyntaxIdentifiers.unescaped(reference.baseName.text) == name ? [.outer(Reference(reference))] : [.other]
        }
        if let member = bound.as(MemberAccessExprSyntax.self), let base = member.base {
            return SyntaxIdentifiers.unescaped(member.declName.baseName.text) == name ? [.member(of: HTTPSyntax.unwrapped(base))] : [.other]
        }
        if let ternary = bound.as(TernaryExprSyntax.self) {
            return values(of: ternary.thenExpression, as: name) + values(of: ternary.elseExpression, as: name)
        }
        if let infix = bound.as(InfixOperatorExprSyntax.self),
           infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "??" {
            return values(of: infix.leftOperand, as: name) + values(of: infix.rightOperand, as: name)
        }
        return [.other]
    }

    /// `scope` 가 묶은 이름에 다른 값을 넣는 자리들. 끝난 순서다. `declared` 는 `scope` 가 블록일 때 거기서 묶은 자리들이다.
    static func assignments(of name: String, in scope: Syntax, declared: [Declaration]) -> [Assignment] {
        let collector = LocalAssignmentCollector(name: name)
        collector.walk(scope)
        var conditionals: Set<CodeBlockItemSyntax> = []
        let direct = collector.assignments.compactMap { node, value in
            assignment(of: values(of: value, as: name), to: name, at: node, in: scope, declared: declared, conditionals: &conditionals)
        }
        // 바깥 `#if` 는 안쪽 것을 만들 때 이미 모았다.
        let selected = conditionals.compactMap { statement in
            statement.item.as(IfConfigDeclSyntax.self).flatMap {
                assignment(
                    of: values(after: $0, statement), to: name, at: Syntax(statement), in: scope, declared: declared,
                    conditionals: &conditionals
                )
            }
        }
        return (direct + selected).sorted { $0.end < $1.end }
    }

    /// `scope` 가 아니라 더 안쪽이나 바깥에서 묶은 같은 이름에 넣는 것이면 nil 이다.
    private static func assignment(
        of values: [Value], to name: String, at node: Syntax, in scope: Syntax, declared: [Declaration],
        conditionals: inout Set<CodeBlockItemSyntax>
    ) -> Assignment? {
        var current = node
        var isDeferred = false
        var isHoisted = false
        var earliest = node.endPosition
        var branches: [ClosedRange<AbsolutePosition>] = []
        var enclosing: [CodeBlockItemSyntax] = []
        while let parent = current.parent, parent.id != scope.id {
            let isRedeclared = !declarations(of: name, in: parent, reachedFrom: current, at: node.position).isEmpty
            if isRedeclared || HTTPSyntax.typeName(of: parent) != nil { return nil }
            isDeferred = isDeferred || defers(parent, reachedFrom: current)
            isHoisted = isHoisted || hoists(parent)
            if hoists(parent) { earliest = scope.position }
            if parent.is(CodeBlockItemListSyntax.self), let clause = parent.parent?.as(IfConfigClauseSyntax.self),
               let statement = clause.parent?.parent?.parent?.as(CodeBlockItemSyntax.self) {
                branches.append(parent.position...parent.endPosition)
                enclosing.append(statement)
            }
            current = parent
        }
        let target = scope.is(CodeBlockItemListSyntax.self)
            ? visible(declared, at: node.position).first ?? (isHoisted ? declared.first : nil)
            : introducedDeclarations(of: name, in: scope, reachedFrom: current).first
        guard let target else { return nil }
        conditionals.formUnion(enclosing)
        return Assignment(
            values: values, target: target.start, position: node.position, end: node.endPosition,
            block: (node.as(CodeBlockItemSyntax.self) ?? node.parent?.as(CodeBlockItemSyntax.self))?.parent?.id,
            isDeferred: isDeferred, earliest: earliest, branches: branches
        )
    }

    /// 안의 문장을 적힌 자리가 아니라 나중에 실행할 수 있는 구문인지.
    static func defers(_ syntax: Syntax, reachedFrom child: Syntax) -> Bool {
        syntax.is(FunctionDeclSyntax.self) || syntax.is(AccessorBlockSyntax.self) || syntax.is(DeferStmtSyntax.self)
            || syntax.as(ClosureExprSyntax.self)?.statements.id == child.id
            || syntax.as(VariableDeclSyntax.self)?.modifiers.contains { $0.name.tokenKind == .keyword(.lazy) } == true
    }

    /// 선언한 자리보다 먼저 실행할 수 있고 바깥 블록이 뒤에 선언한 변수까지 보는 구문인지. 지역 함수와, 지역 함수를 거쳐
    /// 읽는 지역 계산 속성이 그렇다.
    static func hoists(_ syntax: Syntax) -> Bool { syntax.is(FunctionDeclSyntax.self) || syntax.is(AccessorBlockSyntax.self) }

    private static func binds(_ name: String, in syntax: some SyntaxProtocol) -> Bool {
        let finder = PatternNameFinder(name: name)
        finder.walk(syntax)
        return finder.isFound
    }
}

/// 초기식에서 타입 이름을 읽은 호출. `Factory.APIClient()` 가 타입을 만드는지 함수를 부르는지는 표면을 아는 쪽이 가린다.
struct HTTPConstructorCall: Hashable, Sendable {
    /// 부른 이름(`Factory.APIClient`). 마지막이 타입으로 읽은 이름이다.
    let callee: [String]
    let labels: [String?]
    let trailingClosures: Int
}

/// 타입의 주 선언 하나를 볼 수 있는 범위.
struct HTTPTypeAccess: Hashable, Sendable {
    let access: HTTPCallableTraits.Access
    /// 선언이 있는 파일. 모르면 빈 문자열이다.
    let path: String
}

/// 멤버나 파일 최상위의 선언 하나가 말하는 값의 타입.
struct HTTPDeclaredReceiver: Hashable, Sendable {
    /// 타입 이름. 선언이 말하지 않으면 nil 이다.
    var type: String?
    /// 타입을 초기식의 호출에서 읽었으면 그 호출. 표기나 `.init` 에서 읽었으면 nil 이다.
    var call: HTTPConstructorCall?
    /// 선언의 접근 수준. `private(set)` 처럼 쓰기만 좁힌 것은 읽는 쪽의 수준이다.
    var access: HTTPCallableTraits.Access = .internalAccess
    /// 선언이 있는 파일. 모르면 빈 문자열이다.
    var path = ""
}

extension HTTPDeclaredReceiver {
    /// 멤버나 파일 최상위의 선언 하나를 읽는다.
    ///
    /// 적어 둔 타입이 먼저다(`let client: APIClient = MyClient()` 는 `APIClient` 다). 표기가 없으면 초기식이 대문자로
    /// 시작하는 이름을 부른 호출일 때 그 이름이고, 그 호출을 함께 남긴다. 같은 이름의 함수가 소스에 있는지는 표면을
    /// 아는 쪽이 가린다. 그 밖의 초기식(`makeBus()`, `.shared`)은 타입을 말하지 않는다.
    ///
    /// - Parameter path: 선언이 있는 파일. 모르면 빈 문자열이다.
    init(_ binding: PatternBindingSyntax, path: String = "") {
        let modifiers = binding.parent?.parent?.as(VariableDeclSyntax.self)?.modifiers ?? []
        self.init(type: nil, access: .readable(modifiers, of: binding), path: path)
        if let annotation = binding.typeAnnotation {
            type = HTTPSyntax.typeBaseName(annotation.type)
        } else if let call = binding.initializer.map({ HTTPSyntax.unwrapped($0.value) })?.as(FunctionCallExprSyntax.self),
                  var name = HTTPSyntax.dottedName(call.calledExpression) {
            if name.last == "init" { name.removeLast() }
            if let last = name.last, last.first?.isUppercase == true {
                type = last
                self.call = HTTPSyntax.constructorCall(call)
            }
        }
    }
}

/// 타입 문맥에서 프로퍼티 이름이 가리키는 것.
enum HTTPMemberReceiver: Equatable {
    /// 감싸는 어느 타입도 그 이름을 선언하지 않았다.
    case undeclared
    /// 이름을 선언한 가장 안쪽 타입이 말하는 타입. 선언이 타입을 말하지 않거나 선언마다 다르면 nil 이다.
    case declared(String?)
}

/// 값 이름을 쓴 자리에서 그 이름이 무엇으로 보이는지.
enum HTTPLocalType: Equatable {
    /// 지역 선언이 없다. 감싸는 타입의 멤버이거나 모듈 값이다.
    case notLocal
    /// 같은 이름의 `self` 멤버를 풀어 묶었다(`guard let client = self.client`).
    case member
    /// 가장 가까운 지역 선언의 타입. 구문으로 증명하지 못했으면 nil 이다. 타입을 초기식의 호출에서 읽었으면 그 호출도 준다.
    case local([String]?, constructedBy: HTTPConstructorCall? = nil)
}

/// 값 이름을 쓴 자리에서 가장 가까운 지역 선언이 묶은 식.
enum HTTPLocalValue {
    /// 지역 선언이 없다. 감싸는 타입의 멤버이거나 모듈 값이다.
    case notLocal
    /// 그 이름에 묶은 초기식. `isVariable` 이면 `var` 선언을 하나 이상 지났다.
    case initialized(ExprSyntax, isVariable: Bool)
    /// 매개변수·클로저 인자·패턴처럼 지역 이름이지만 묶은 식을 모른다.
    case unknown
    /// 쓰기 전에 바뀌었을 수 있어 초기식이 그 자리의 값이라고 할 수 없다.
    case mutated
}

/// 지역 이름을 별칭까지 따라간 끝의 선언.
struct HTTPNameOrigin {
    let name: String
    /// 그 선언이 보이기 시작하는 자리. 이름과 함께 선언 하나를 가리킨다.
    let start: AbsolutePosition
    /// 따라오는 동안 선언들이 적은 타입의 마지막 이름.
    let types: Set<String>
    /// 이름에 묶은 식. 매개변수면 nil 이다.
    let initializer: ExprSyntax?
    /// 이름을 묶은 구문. 클로저 인자면 그 클로저다.
    let scope: Syntax
}

/// 한정 없이 부른 함수 이름을 매개변수·지역 변수·지역 함수가 가리는지 본다. 가린 호출은 멤버나 모듈 함수의 것이 아니다.
struct HTTPFunctionNameScope {
    private struct Key: Hashable {
        let scope: SyntaxIdentifier
        let name: String
    }

    /// 이름을 묶은 가장 가까운 자리와, 이름을 쓴 자리에서 거기까지 올라온 길.
    private struct Lookup {
        let declaration: HTTPNameScope.Declaration
        let scope: Syntax
        /// 앞선 문장을 반드시 실행하고 온 블록들. 지역 함수와 지역 계산 속성은 선언하기 전에도 실행하므로 그 바깥 블록은 들지 않는다.
        /// `horizon` 은 거기까지 올라왔을 때, 쓰기 전에 실행했을 수 있는 문장의 끝이다.
        let blocks: [(id: SyntaxIdentifier, horizon: AbsolutePosition)]
        let horizon: AbsolutePosition
    }

    /// 호출 하나를 증명하려고 거슬러 올라갈 이름의 수. 대입이 끝없이 이어지는 생성 코드에서 비용과 재귀 깊이를 묶는다.
    static let referenceLimit = 100

    private var knownBlocks: [SyntaxIdentifier: HTTPNameScope.BlockNames] = [:]
    private var knownDeclarations: [Key: [HTTPNameScope.Declaration]] = [:]
    private var knownAssignments: [Key: [HTTPNameScope.Assignment]] = [:]
    /// 블록마다, 그 안에서 URL 값을 바꾸는 자리. 이름마다 다시 훑지 않게 한 번에 모은다.
    private var knownWrites: [SyntaxIdentifier: [String: [DeclReferenceExprSyntax]]] = [:]
    /// 블록마다, 그 안에서 값을 쓰는 자리. 마찬가지로 한 번에 모은다.
    private var knownUses: [SyntaxIdentifier: [String: [DeclReferenceExprSyntax]]] = [:]
    /// 문장을 실제로 훑은 블록의 수. 호출이나 이름마다 훑으면 한 블록에 든 수의 제곱으로 늘어 테스트가 센다.
    private(set) var scannedBlocks = 0

    /// 이름을 묶은 가장 가까운 자리가 정한다. 찾는 함수를 묶었으면 더 바깥에서 가린 이름이 있어도 그 함수를 부르는 것이다.
    ///
    /// 지역 타입은 바깥 지역 이름보다 자기 멤버를 먼저 찾으므로 감싸는 타입 선언까지만 본다.
    /// - Parameter isOwner: `let send = Endpoint.send` 의 수신자 타입(`Endpoint`)이나 `self` 가 찾는 함수의 소유자인지.
    mutating func hides(_ name: String, at node: some SyntaxProtocol, isOwner: ([String]) -> Bool) -> Bool {
        var known: [HTTPNameScope.Reference: Bool] = [:]
        return hides(name, at: HTTPNameScope.Reference(node), known: &known, isOwner: isOwner)
    }

    private mutating func hides(
        _ name: String, at reference: HTTPNameScope.Reference, known: inout [HTTPNameScope.Reference: Bool],
        isOwner: ([String]) -> Bool
    ) -> Bool {
        if let isHidden = known[reference] { return isHidden }
        // 자기 값으로 되돌아오는 대입과 한도를 넘긴 이름은 무엇인지 증명하지 못한 것이다.
        known[reference] = true
        guard known.count <= Self.referenceLimit else { return true }
        var isHidden = false
        if let lookup = nearestDeclaration(of: name, from: reference) {
            // 대입했을 수 있는 값은 모두, 한 식이 고르는 값은 하나라도 찾는 함수여야 한다.
            isHidden = possibleValues(of: name, lookup, at: reference.position).contains { values in
                !values.contains { value in
                    switch value {
                    case let .outer(outer): !hides(name, at: outer, known: &known, isOwner: isOwner)
                    case let .member(base): owner(of: base).map(isOwner) == true
                    case .other: false
                    }
                }
            }
        }
        known[reference] = isHidden
        return isHidden
    }

    /// 이름을 쓴 자리에서 변수에 들었을 수 있는 값들. 선언한 값과 대입한 값마다 하나다.
    private mutating func possibleValues(
        of name: String, _ lookup: Lookup, at position: AbsolutePosition
    ) -> [[HTTPNameScope.Value]] {
        let assignments = assignments(of: name, in: lookup.scope).filter { assignment in
            assignment.target == lookup.declaration.start && assignment.branches.allSatisfy { $0.contains(position) }
        }
        // 쓰기 전에 반드시 지나온 대입은 그 앞의 값을 지운다.
        for block in lookup.blocks {
            guard let latest = assignments.last(where: { $0.block == block.id && $0.end <= position }) else { continue }
            let later = assignments.filter { ($0.isDeferred || $0.position >= latest.end) && $0.earliest <= block.horizon }
            return [latest.values] + later.map(\.values)
        }
        let assigned = assignments.filter { $0.earliest <= lookup.horizon }.map(\.values)
        // 초기식 없이 선언한 변수는 대입한 뒤에야 읽는다. 대입을 찾지 못했으면 빈 값이 남아 가린 것이 된다.
        return lookup.declaration.values.isEmpty && !assigned.isEmpty ? assigned : [lookup.declaration.values] + assigned
    }

    private mutating func nearestDeclaration(of name: String, from reference: HTTPNameScope.Reference) -> Lookup? {
        var current = reference.node
        var horizon = reference.position
        var blocks: [(id: SyntaxIdentifier, horizon: AbsolutePosition)] = []
        var isHoisted = false
        var later: Lookup?
        // 이름을 쓴 자리와 같은 `#if` 의 다른 가지에 선언한 지역 함수는 그 자리와 함께 컴파일되지 않는다. 블록의
        // 선언은 한 번 모아 다시 쓰므로 쓴 자리마다 가른다.
        var enclosing: [SyntaxIdentifier: SyntaxIdentifier]?
        func isCompiled(_ declaration: HTTPNameScope.Declaration) -> Bool {
            guard !declaration.branches.isEmpty || declaration.conditional != nil else { return true }
            let branches = enclosing ?? HTTPNameScope.branches(around: reference.node)
            enclosing = branches
            // `#if` 뒤의 이름은 그 `#if` 안의 자리에서는 아직 없다. 가지 안의 지역 함수가 뒤에 선언한 이름을 찾을 때
            // 자기를 감싼 `#if` 의 것을 고르면 다른 가지의 선언을 다시 들인다.
            if let conditional = declaration.conditional, branches[conditional] != nil { return false }
            return declaration.isCompiled(within: branches)
        }
        while let parent = current.parent, HTTPSyntax.typeName(of: parent) == nil {
            let list = parent.as(CodeBlockItemListSyntax.self)
            if list != nil, !isHoisted { blocks.append((parent.id, horizon)) }
            let declared = (list.map { declarations(of: name, in: $0) } ?? []).filter(isCompiled)
            let visible = list == nil
                ? HTTPNameScope.declarations(of: name, in: parent, reachedFrom: current, at: reference.position)
                : HTTPNameScope.visible(declared, at: reference.position)
            if let declaration = visible.first {
                return Lookup(declaration: declaration, scope: parent, blocks: blocks, horizon: horizon)
            }
            // 앞에서 선언한 이름이 어디에도 없을 때만 뒤에 선언한 것을 가리킨다.
            if isHoisted, later == nil, let declaration = declared.first {
                later = Lookup(declaration: declaration, scope: parent, blocks: blocks, horizon: horizon)
            }
            isHoisted = isHoisted || HTTPNameScope.hoists(parent)
            if HTTPNameScope.defers(parent, reachedFrom: current) {
                horizon = AbsolutePosition(utf8Offset: .max)
            } else if parent.is(ForStmtSyntax.self) || parent.is(WhileStmtSyntax.self) || parent.is(RepeatStmtSyntax.self) {
                horizon = max(horizon, parent.endPosition)
            }
            current = parent
        }
        return later
    }

    /// 이름을 쓴 자리에서 그 이름을 묶은 지역 선언(지역 변수·매개변수·조건 바인딩·지역 함수)이 보이는지.
    ///
    /// 끝난 블록의 선언과, 같은 블록에서 쓴 자리보다 뒤에 선언한 변수는 보이지 않는다.
    mutating func declaresLocally(_ name: String, at node: some SyntaxProtocol) -> Bool {
        nearestDeclaration(of: name, from: HTTPNameScope.Reference(node)) != nil
    }

    /// 값 이름을 쓴 자리에서 가장 가까운 지역 선언이 묶은 초기식.
    ///
    /// 바깥의 동명 상수로 넘어가지 않는다. 매개변수나 `if let url = u` 가 가린 이름을 바깥 URL 로 풀면 실제로 보내지
    /// 않는 경로가 확정 사실이 된다. `if let url` 처럼 같은 이름을 다시 묶은 것만 바깥 선언을 따라간다.
    /// - Parameter checksWrites: 쓰기 전에 대입·변경 메서드·`&name` 이 있었을 수 있으면 `.mutated` 로 답할지.
    mutating func localValue(of name: String, at node: some SyntaxProtocol, checksWrites: Bool) -> HTTPLocalValue {
        var reference = HTTPNameScope.Reference(node)
        for _ in 0..<Self.referenceLimit {
            guard let lookup = nearestDeclaration(of: name, from: reference) else { return .notLocal }
            if checksWrites, isWritten(name, lookup) { return .mutated }
            let declaration = lookup.declaration
            if let initializer = declaration.initializer {
                return .initialized(initializer, isVariable: declaration.isVariable)
            }
            guard declaration.values.count == 1, case let .outer(outer) = declaration.values[0] else { return .unknown }
            reference = outer
        }
        return .unknown
    }

    /// 이름을 쓴 자리에서 `let c = call`·`guard let call = call as? T`·`[call]` 을 거슬러 올라간 원래 선언. 지역 이름이 아니면 nil 이다.
    ///
    /// 다른 값을 다시 넣을 수 있는 `var` 는 별칭으로 보지 않고 거기서 멈춘다.
    mutating func origin(of name: String, at node: some SyntaxProtocol) -> HTTPNameOrigin? {
        var name = name
        var reference = HTTPNameScope.Reference(node)
        var types: Set<String> = []
        var origin: HTTPNameOrigin?
        for _ in 0..<Self.referenceLimit {
            guard let lookup = nearestDeclaration(of: name, from: reference) else { return origin }
            let declaration = lookup.declaration
            if let type = declaration.type?.last { types.insert(type) }
            origin = HTTPNameOrigin(
                name: name, start: declaration.start, types: types, initializer: declaration.initializer, scope: lookup.scope
            )
            if declaration.values.count == 1, case let .outer(outer) = declaration.values[0] {
                reference = outer
            } else if !declaration.isVariable,
                      let alias = declaration.initializer.map(HTTPSyntax.uncast)?.as(DeclReferenceExprSyntax.self) {
                name = SyntaxIdentifiers.unescaped(alias.baseName.text)
                reference = HTTPNameScope.Reference(alias)
            } else {
                return origin
            }
        }
        return origin
    }

    /// `lookup` 이 찾은 변수를, 그 이름을 쓴 자리보다 먼저 바꿨을 수 있는지. 반복문 안에서는 뒤에 적은 변경도 다음 회차의
    /// 앞이고, 클로저와 지역 함수 안에서 쓴 이름은 언제 읽는지 모르므로 모든 변경을 본다(`horizon`).
    private mutating func isWritten(_ name: String, _ lookup: Lookup) -> Bool {
        writes(of: name, in: lookup.scope).contains { write in
            (write.position < lookup.horizon || Self.isHoisted(write, within: lookup.scope))
                && nearestDeclaration(of: name, from: HTTPNameScope.Reference(write))?.declaration.start
                    == lookup.declaration.start
        }
    }

    /// 생성한 요청을 묶은 변수의 `url` 을 보내기 전에 바꿀 수 있는지(`request.url = …`, `request.url?.append(path:)`).
    ///
    /// 같은 이름을 다시 선언한 다른 요청의 변경과, 요청을 마지막으로 쓴 뒤의 변경(`URLSession` 에는 이미 사본을
    /// 넘겼다)은 세지 않는다. 반복문과 클로저 안에서 쓴 요청은 뒤에 적은 변경도 먼저 실행했을 수 있다.
    mutating func rewritesURL(of request: HTTPBoundRequest, in body: Syntax) -> Bool {
        let declaration = declaration(of: request)
        if declaration == nil, !self.writes(of: "self." + request.name + ".url", in: body).isEmpty { return true }
        let writes = writes(of: request.name + ".url", in: body)
        guard !writes.isEmpty else { return false }
        let relevant = writes.filter { write in
            nearestDeclaration(of: request.name, from: HTTPNameScope.Reference(write))?.declaration.start == declaration?.start
                && !runsOnlyBefore(write, request)
        }
        guard !relevant.isEmpty else { return false }
        let uses = uses(of: request, in: body)
        // 지역 선언이 없는 저장 속성은 다른 함수가 언제 보내는지 모른다.
        guard declaration != nil, !uses.isEmpty else { return true }
        let horizons = uses.map { nearestDeclaration(of: request.name, from: HTTPNameScope.Reference($0))?.horizon }
        guard let horizon = horizons.compactMap({ $0 }).max() else { return true }
        return relevant.contains { $0.position < horizon || Self.isHoisted($0, within: body) }
    }

    /// 요청을 묶은 변수의 값을 쓰는 자리들. 다른 선언의 같은 이름은 뺀다.
    mutating func uses(of request: HTTPBoundRequest, in body: Syntax) -> [DeclReferenceExprSyntax] {
        let start = declaration(of: request)?.start
        let known: [String: [DeclReferenceExprSyntax]]
        if let uses = knownUses[body.id] {
            known = uses
        } else {
            let collector = ValueUseCollector()
            collector.walk(body)
            known = collector.uses
            knownUses[body.id] = known
        }
        return (known[request.name] ?? []).filter {
            nearestDeclaration(of: request.name, from: HTTPNameScope.Reference($0))?.declaration.start == start
        }
    }

    /// 요청을 묶은 변수가 지역 변수인지. 저장 속성은 다른 함수도 바꾼다.
    mutating func isLocal(_ request: HTTPBoundRequest) -> Bool { declaration(of: request) != nil }

    /// 요청을 묶은 변수가 `let` 인지. 저장 속성이면 모르므로 아니라고 한다.
    mutating func isConstant(_ request: HTTPBoundRequest) -> Bool {
        declaration(of: request).map { !$0.isVariable } ?? false
    }

    private mutating func declaration(of request: HTTPBoundRequest) -> HTTPNameScope.Declaration? {
        if request.isSelfMember { return nil }
        if let assigned = request.assigned {
            return nearestDeclaration(of: request.name, from: HTTPNameScope.Reference(assigned))?.declaration
        }
        // 선언의 이름은 초기식이 끝난 뒤에야 보인다. 블록의 선언 가운데 이 초기식의 것을 찾는다.
        var current = Syntax(request.value)
        while let parent = current.parent, HTTPSyntax.typeName(of: parent) == nil {
            let declared: [HTTPNameScope.Declaration]
            if let list = parent.as(CodeBlockItemListSyntax.self) {
                declared = declarations(of: request.name, in: list)
            } else if let branch = parent.as(IfExprSyntax.self) {
                declared = HTTPNameScope.declarations(
                    of: request.name, in: parent, reachedFrom: Syntax(branch.body), at: branch.body.position
                )
            } else if let loop = parent.as(WhileStmtSyntax.self) {
                declared = HTTPNameScope.declarations(
                    of: request.name, in: parent, reachedFrom: Syntax(loop.body), at: loop.body.position
                )
            } else {
                declared = []
            }
            if let found = declared.first(where: { $0.initializer?.id == request.value.id }) { return found }
            current = parent
        }
        return nil
    }

    /// `q = URLRequest(…)` 보다 앞에서만 실행하는 변경인지. 그 변경은 덮어쓴 앞의 요청을 바꾼 것이다.
    private mutating func runsOnlyBefore(_ write: DeclReferenceExprSyntax, _ request: HTTPBoundRequest) -> Bool {
        guard let assigned = request.assigned, write.position < assigned.position,
              let lookup = nearestDeclaration(of: request.name, from: HTTPNameScope.Reference(assigned)),
              let written = nearestDeclaration(of: request.name, from: HTTPNameScope.Reference(write)) else { return false }
        // 반복문이나 클로저 안이면 위치가 실행 순서를 말하지 않는다.
        return lookup.horizon == assigned.position && written.horizon == write.position
    }

    private mutating func writes(of key: String, in scope: Syntax) -> [DeclReferenceExprSyntax] {
        if let known = knownWrites[scope.id] { return known[key] ?? [] }
        let collector = URLWriteCollector()
        collector.walk(scope)
        knownWrites[scope.id] = collector.writes
        return collector.writes[key] ?? []
    }

    /// 지역 함수나 지역 계산 속성 안의 변경인지. 적힌 자리보다 먼저 실행할 수 있다.
    private static func isHoisted(_ node: some SyntaxProtocol, within scope: Syntax) -> Bool {
        var current = node.parent
        while let syntax = current, syntax.id != scope.id {
            if HTTPNameScope.hoists(syntax) { return true }
            current = syntax.parent
        }
        return false
    }

    /// 값 이름을 쓴 자리에서 가장 가까운 지역 선언이 알리는 타입.
    ///
    /// 파일의 다른 함수가 같은 이름에 붙인 타입 표기는 보지 않는다. 가장 가까운 선언이 타입을 말하지 않으면
    /// (`let client = makeClient()`, 클로저 인자 `{ client in … }`) 더 바깥이나 다른 선언으로 넘어가지 않고 모른다고 한다.
    /// 같은 이름을 풀어 다시 묶은 것(`if let client`, `guard let client = client`)만 바깥 선언을 따라간다.
    mutating func localType(of name: String, at node: some SyntaxProtocol) -> HTTPLocalType {
        var reference = HTTPNameScope.Reference(node)
        for _ in 0..<Self.referenceLimit {
            guard let declaration = nearestDeclaration(of: name, from: reference)?.declaration else { return .notLocal }
            if let type = declaration.type {
                guard let constructor = declaration.constructor else { return .local(type) }
                // 초기식의 `Endpoint()` 가 같은 이름의 지역 함수나 변수면 타입을 만든 것이 아니다.
                let callee = SyntaxIdentifiers.unescaped(constructor.baseName.text)
                let isType = type.last?.first?.isUppercase == true
                    && nearestDeclaration(of: callee, from: HTTPNameScope.Reference(constructor)) == nil
                return .local(isType ? type : nil, constructedBy: isType ? declaration.call : nil)
            }
            guard declaration.values.count == 1 else { return .local(nil) }
            switch declaration.values[0] {
            case let .outer(outer): reference = outer
            case let .member(base): return HTTPSyntax.isSelfReference(base) ? .member : .local(nil)
            case .other: return .local(nil)
            }
        }
        return .local(nil)
    }

    /// 묶은 멤버의 수신자가 어느 타입인지. 지역 값이면 멤버를 읽은 자리에서 가장 가까운 선언이 알리는 타입만 믿는다.
    private mutating func owner(of base: ExprSyntax) -> [String]? {
        guard let reference = base.as(DeclReferenceExprSyntax.self), !HTTPSyntax.isSelfReference(base) else {
            return HTTPSyntax.dottedName(base)
        }
        let name = SyntaxIdentifiers.unescaped(reference.baseName.text)
        guard let declaration = nearestDeclaration(of: name, from: HTTPNameScope.Reference(base))?.declaration else { return [name] }
        if let constructor = declaration.constructor {
            let callee = SyntaxIdentifiers.unescaped(constructor.baseName.text)
            if nearestDeclaration(of: callee, from: HTTPNameScope.Reference(constructor)) != nil { return nil }
        }
        return declaration.type
    }

    private mutating func declarations(of name: String, in list: CodeBlockItemListSyntax) -> [HTTPNameScope.Declaration] {
        // 파일 최상위의 선언은 지역 이름이 아니라 모듈 함수 자신일 수 있다.
        guard DeclarationCollector.isInsideBody(list) else { return [] }
        let key = Key(scope: list.id, name: name)
        if let known = knownDeclarations[key] { return known }
        let names: HTTPNameScope.BlockNames
        if let known = knownBlocks[list.id] {
            names = known
        } else {
            scannedBlocks += 1
            names = HTTPNameScope.BlockNames(list)
            knownBlocks[list.id] = names
        }
        let declarations = names.declarations(of: name)
        knownDeclarations[key] = declarations
        return declarations
    }

    private mutating func assignments(of name: String, in scope: Syntax) -> [HTTPNameScope.Assignment] {
        let key = Key(scope: scope.id, name: name)
        if let known = knownAssignments[key] { return known }
        scannedBlocks += 1
        let declared = scope.as(CodeBlockItemListSyntax.self).map { declarations(of: name, in: $0) } ?? []
        let assignments = HTTPNameScope.assignments(of: name, in: scope, declared: declared)
        knownAssignments[key] = assignments
        return assignments
    }
}

/// 생성한 `URLRequest` 를 묶은 변수.
struct HTTPBoundRequest {
    let name: String
    /// 묶인 식 전체. `try`·괄호·삼항을 포함한다.
    let value: ExprSyntax
    /// 초기식이 아니라 대입(`q = URLRequest(…)`)이면 왼쪽의 이름.
    let assigned: DeclReferenceExprSyntax?
    /// `self.request` 처럼 지금 인스턴스의 저장 속성인지.
    let isSelfMember: Bool
    /// 초기식이면 그 변수가 보이는 블록.
    let scope: Syntax?
}

/// 지역 변수의 값을 쓰는 자리를 이름마다 모은다. 속성을 읽거나 값을 바꾸기만 하는 자리는 값을 내보내지 않는다.
private final class ValueUseCollector: SyntaxVisitor {
    /// `URLRequest` 를 제자리에서 바꾸는 표준 메서드.
    private static let mutatingMethods: Set<String> = ["setValue", "addValue"]

    private(set) var uses: [String: [DeclReferenceExprSyntax]] = [:]

    init() { super.init(viewMode: .sourceAccurate) }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        if isUse(node) { uses[SyntaxIdentifiers.unescaped(node.baseName.text), default: []].append(node) }
        return .visitChildren
    }

    private func isUse(_ node: DeclReferenceExprSyntax) -> Bool {
        if let member = node.parent?.as(MemberAccessExprSyntax.self) {
            // `a.request` 의 `request` 는 지역 변수가 아니다.
            guard member.declName.id != node.id else { return false }
            // 메서드는 값을 보낼 수 있다(`request.send()`).
            return member.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id == ExprSyntax(member).id
                && !Self.mutatingMethods.contains(member.declName.baseName.text)
        }
        guard let assignment = node.parent?.as(InfixOperatorExprSyntax.self),
              assignment.operator.is(AssignmentExprSyntax.self) else { return true }
        return assignment.leftOperand.id != ExprSyntax(node).id
            && !assignment.leftOperand.is(DiscardAssignmentExprSyntax.self)
    }
}

/// `URL` 값과 요청의 `url` 을 바꾸는 자리를 이름마다 모은다. 키는 `name`·`name.url`·`self.name.url` 이다.
///
/// 바뀐 값은 풀지 않는다. query 만 붙이는 `append(queryItems:)` 는 경로를 바꾸지 않으므로 세지 않는다.
private final class URLWriteCollector: SyntaxVisitor {
    private static let mutatingMethods: Set<String> = [
        "append", "appendPathComponent", "appendPathExtension", "deleteLastPathComponent", "deletePathExtension",
        "standardize", "resolveSymlinksInPath",
    ]

    private(set) var writes: [String: [DeclReferenceExprSyntax]] = [:]

    init() { super.init(viewMode: .sourceAccurate) }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.is(AssignmentExprSyntax.self) {
            HTTPSyntax.assignmentTargets(of: node.leftOperand).forEach(record)
        }
        return .visitChildren
    }

    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
        record(node.expression)
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let method = node.calledExpression.as(MemberAccessExprSyntax.self), let receiver = method.base,
           Self.mutatingMethods.contains(method.declName.baseName.text),
           node.arguments.first?.label?.text != "queryItems" {
            record(receiver)
        }
        return .visitChildren
    }

    private func record(_ target: ExprSyntax) {
        let value = HTTPSyntax.unwrapped(target)
        if let reference = value.as(DeclReferenceExprSyntax.self) {
            writes[SyntaxIdentifiers.unescaped(reference.baseName.text), default: []].append(reference)
        } else if let member = value.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "url",
                  let base = member.base.map(HTTPSyntax.unwrapped) {
            if let reference = base.as(DeclReferenceExprSyntax.self) {
                writes[SyntaxIdentifiers.unescaped(reference.baseName.text) + ".url", default: []].append(reference)
            } else if let owner = base.as(MemberAccessExprSyntax.self), owner.base.map(HTTPSyntax.isSelfReference) == true {
                let name = SyntaxIdentifiers.unescaped(owner.declName.baseName.text)
                writes["self." + name + ".url", default: []].append(owner.declName)
            }
        }
    }
}

/// 이름에 값을 넣는 대입과 `&` 로 넘기는 자리를 모은다. 무엇이 들어가는지 모르면 값이 nil 이다.
private final class LocalAssignmentCollector: SyntaxVisitor {
    private let name: String
    private(set) var assignments: [(node: Syntax, value: ExprSyntax?)] = []

    init(name: String) {
        self.name = name
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.is(AssignmentExprSyntax.self) {
            let targets = HTTPSyntax.assignmentTargets(of: node.leftOperand)
            if targets.contains(where: refers) { assignments.append((Syntax(node), targets.count == 1 ? node.rightOperand : nil)) }
        }
        return .visitChildren
    }

    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
        if refers(node.expression) { assignments.append((Syntax(node), nil)) }
        return .visitChildren
    }

    private func refers(_ target: ExprSyntax) -> Bool {
        let reference = HTTPSyntax.unwrapped(target).as(DeclReferenceExprSyntax.self)
        return reference.map { SyntaxIdentifiers.unescaped($0.baseName.text) } == name
    }
}

/// 패턴이 묶는 이름을 모두 모은다. `PatternNameFinder` 와 같은 자리를 본다.
private final class PatternNameCollector: SyntaxVisitor {
    private var names: Set<String> = []

    static func names(in syntax: some SyntaxProtocol) -> Set<String> {
        let collector = PatternNameCollector(viewMode: .sourceAccurate)
        collector.walk(syntax)
        return collector.names
    }

    override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
        names.insert(SyntaxIdentifiers.unescaped(node.identifier.text))
        return .skipChildren
    }

    override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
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
