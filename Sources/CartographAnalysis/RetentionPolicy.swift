import CartographCore

/// "쓰이지 않는 것처럼 보여도 지우면 안 되는" 선언을 판정한다.
///
/// 인덱스 스토어는 컴파일러가 본 참조만 담는다. 런타임 셀렉터, 합성된 Codable,
/// Interface Builder 연결, 원시값 열거형의 동적 생성처럼 컴파일 시점에 보이지
/// 않는 사용은 전부 빠져 있다. 그 공백을 규칙으로 메우는 것이 이 타입의 역할이다.
///
/// 각 판정은 근거(`RetentionReason`)를 함께 남긴다. 사용자가 결과를 믿으려면
/// 왜 살아남았는지 되짚을 수 있어야 하기 때문이다.
public struct RetentionPolicy: Sendable {
    private let options: RetentionOptions
    /// `retained_files` 판정에 쓰는 경로 필터. 기준 디렉터리를 품는다.
    ///
    /// 기준 경로의 여러 표기를 한 번만 펼쳐 두려고 미리 만든다. 정점마다 다시 만들면
    /// 심볼 수만큼 URL 연산이 생긴다.
    private let pathFilter: PathFilter
    /// 다른 도구가 알려 온 언어 경계 너머의 사용.
    private let externalRetentions: ExternalRetentionIndex

    public init(
        options: RetentionOptions = .default,
        basePath: String? = nil,
        externalRetentions: ExternalRetentionIndex = .empty
    ) {
        self.options = options
        self.externalRetentions = externalRetentions
        pathFilter = PathFilter(basePath: basePath)
    }

    /// 보존해야 할 정점과 그 근거.
    ///
    /// - Parameters:
    ///   - graph: 심볼 레벨 그래프.
    ///   - snapshot: 외부 심볼 판정에 필요한 원본 스냅샷.
    public func retainedNodes(in graph: CodeGraph, snapshot: IndexSnapshot) -> [NodeID: RetentionReason] {
        retainedNodes(in: graph, snapshot: snapshot, honoringIgnoreComments: true)
    }

    /// `cartograph:ignore` 를 보존 근거로 인정하지 않은 판정.
    ///
    /// 무시 주석이 실제로 보고를 억제하고 있는지 재는 데 쓴다. 주석을 떼어 내도
    /// 다른 근거가 살리는 선언에는 주석이 아무 일도 하지 않는다.
    public func retainedNodesWithoutIgnoreComments(
        in graph: CodeGraph, snapshot: IndexSnapshot
    ) -> [NodeID: RetentionReason] {
        retainedNodes(in: graph, snapshot: snapshot, honoringIgnoreComments: false)
    }

    private func retainedNodes(
        in graph: CodeGraph,
        snapshot: IndexSnapshot,
        honoringIgnoreComments: Bool
    ) -> [NodeID: RetentionReason] {
        let externalRelations = outsideGraphRelations(in: snapshot, graph: graph)
        let externalBases = Set(externalRelations.map(\.sourceUSR))
        let typeWitnesses = Self.associatedTypeWitnesses(externalRelations, in: graph)
        let synthesized = Self.synthesizedConformances(in: snapshot)
        let dynamicCallOwners = Self.dynamicCallOwners(in: snapshot)
        var decisions: [NodeID: RetentionReason] = [:]
        // 같은 파일의 정점은 수백 개다. retained_files 판정은 파일의 성질이지
        // 정점의 성질이 아니므로 경로별로 한 번만 답한다.
        var pathDecisions: [String: Bool] = [:]

        for node in graph.sortedNodes {
            if let reason = reason(
                for: node, in: graph, symbolsWithExternalBase: externalBases, typeWitnesses: typeWitnesses,
                pathDecisions: &pathDecisions, honoringIgnoreComments: honoringIgnoreComments,
                synthesizedConformances: synthesized, dynamicCallOwners: dynamicCallOwners
            ) {
                decisions[node.id] = reason
            }
        }
        return decisions
    }

    /// 영향 검토에 필요한 모든 런타임·보존 근거를 정점별로 돌려준다.
    ///
    /// `retainedNodes`는 사용자에게 보여 줄 대표 사유 하나를 고르는 API다. 영향 분석은
    /// 그 선택으로 `@Test`와 `ignore`, Codable과 외부 브리지처럼 함께 존재하는 근거를
    /// 잃으면 안 된다. 따라서 설정 토글이나 대표 사유를 가리는 표식과 무관하게 실제
    /// 런타임 경로를 모두 수집한다. 사용자 설정·무시 주석·소스 접근 실패는 이 사실 목록에
    /// 포함하지 않는다.
    public func reviewReasons(in graph: CodeGraph, snapshot: IndexSnapshot) -> [NodeID: Set<RetentionReason>] {
        let externalRelations = outsideGraphRelations(in: snapshot, graph: graph)
        let externalRelationFacts = Self.externalRelationFacts(externalRelations)
        let typeWitnesses = Self.associatedTypeWitnesses(externalRelations, in: graph)
        let synthesized = Self.synthesizedConformances(in: snapshot)
        let dynamicCallOwners = Self.dynamicCallOwners(in: snapshot)
        var results: [NodeID: Set<RetentionReason>] = [:]
        for node in graph.sortedNodes {
            let reasons = reviewReasons(for: node, in: graph, externalRelationFacts: externalRelationFacts,
                typeWitnesses: typeWitnesses, synthesizedConformances: synthesized,
                dynamicCallOwners: dynamicCallOwners)
            if !reasons.isEmpty { results[node.id] = reasons }
        }
        return results
    }

    /// 분석 범위 밖 선언을 오버라이드하거나 준수하는 심볼의 USR 집합.
    ///
    /// 그래프는 양쪽 끝이 모두 있는 간선만 남기므로, 외부로 향하는 관계는
    /// 그래프가 아니라 원본 스냅샷에서 읽어야 한다. 이 차이를 놓치면
    /// "UIKit 메서드 오버라이드가 전부 미사용으로 보고되는" 결과가 된다.
    private func outsideGraphRelations(in snapshot: IndexSnapshot, graph: CodeGraph) -> [IndexedReference] {
        let knownUSRs = Set(graph.sortedNodes.filter { !$0.isExternal }.compactMap(\.usr))
        let visible = Set(graph.edges.filter {
            $0.kind == .overrides || $0.kind == .conformance
        }.map { $0.withWeight(1) })
        return snapshot.references.filter { reference in
            guard reference.sourceUSR != reference.targetUSR,
                  reference.kind == .overrides || reference.kind == .conformance else { return false }
            let edge = GraphEdge(source: NodeID(reference.sourceUSR), target: NodeID(reference.targetUSR),
                kind: reference.kind)
            // 양 끝 정점이 있어도 사용자가 관계 종류를 제외하면 디스패치를 추적할 수 없다.
            return !knownUSRs.contains(reference.targetUSR) || !visible.contains(edge)
        }
    }

    /// 정점 하나에 대한 보존 근거. 없으면 nil.
    ///
    /// 규칙 순서는 "사용자가 가장 납득하기 쉬운 설명"이 먼저 오도록 정했다.
    /// 예컨대 `// cartograph:ignore` 가 붙어 있으면 그것이 유일하게 의미 있는 설명이다.
    func reason(
        for node: GraphNode,
        in graph: CodeGraph,
        symbolsWithExternalBase: Set<String>,
        typeWitnesses: Set<String>,
        pathDecisions: inout [String: Bool],
        honoringIgnoreComments: Bool = true,
        synthesizedConformances: [String: Set<SymbolAttribute>],
        dynamicCallOwners: Set<String>
    ) -> RetentionReason? {
        // 구문 누락을 설명해야 하므로 이미 있던 근거보다 우선한다.
        // 테스트 전용 판정도 소스 접근을 복구하기 전에는 보수적으로 억제한다.
        if node.attributes.contains(.sourceUnavailable) { return .sourceUnavailable }
        if honoringIgnoreComments, node.attributes.contains(.ignoreComment) { return .ignoreComment }
        if isUserRetained(node, memo: &pathDecisions) { return .userConfigured }
        // 사용자 설정 다음이다. 외부 도구의 주장은 설정보다 약하고, 인덱스에서 유도한
        // 나머지 규칙보다는 구체적이다(어느 줄이 불렀는지까지 안다).
        if !externalRetentions.isEmpty,
           externalRetentions.retention(
               for: node, names: [ExternalRetentionIndex.syntaxQualifiedName(of: node, in: graph)]
           ) != nil {
            return .externalBridge
        }
        if node.attributes.contains(.implicit) { return .compilerSynthesized }
        if node.kind == .macro, node.attributes.contains(.compileTimeReference) { return .compileTimeReference }
        if node.attributes.contains(.entryPoint) { return .entryPoint }
        if Self.isTopLevelCodeDeclaration(node, in: graph) { return .entryPoint }

        if options.retainTests {
            if node.attributes.contains(.unitTest) { return .xcTest }
            if node.attributes.contains(.testFunction) || node.attributes.contains(.testSuite) {
                return .swiftTesting
            }
        }
        if options.retainPreviews, node.attributes.contains(.preview) { return .preview }
        if options.retainPublic, node.accessibility.isExposedOutsideModule { return .publicAPI }
        if options.retainObjectiveCAccessible, isObjectiveCAccessible(node) { return .objectiveCAccessible }
        if options.retainInterfaceBuilder, node.attributes.contains(where: \.isInterfaceBuilderRelated) {
            return .interfaceBuilder
        }
        if isDynamicallyDispatched(node) { return .dynamicDispatch }
        if node.attributes.contains(.runtimeManaged) { return .runtimeManaged }

        let derived = parentDrivenReason(for: node, in: graph, synthesizedConformances: synthesizedConformances,
            dynamicCallOwners: dynamicCallOwners)
            ?? externalRelationReason(for: node, symbolsWithExternalBase: symbolsWithExternalBase,
                typeWitnesses: typeWitnesses)
        // 무시됐지만 컴파일된 소스(생성 코드)가 부른다. 그 소스는 분석 범위 밖이라 그래프에 간선이 없다.
        // 무조건 성립하는 근거보다는 뒤다. 앞에 두면 진입점·테스트 근거가 이 근거로 바뀌어 테스트 루트 분류가
        // 달라진다. 소유 타입이 살아야 성립하는 근거보다는 앞이다. 직접 쓴 증거가 있는데 조건부 근거만 남기면, 케이스
        // 하나를 이름으로 부르는 생성 코드가 있어도 열거형이 보고된다. 이 사유가 가린 근거에 기대는 판정은 사유가 아니라
        // 표식을 봐야 한다(redundant-public 이 그렇다).
        if node.attributes.contains(.referencedFromIgnoredSource), derived?.needsReachableOwner != false {
            return .ignoredSourceReference
        }
        return derived
    }

    private func reviewReasons(
        for node: GraphNode,
        in graph: CodeGraph,
        externalRelationFacts: [String: Set<RetentionReason>],
        typeWitnesses: Set<String>,
        synthesizedConformances: [String: Set<SymbolAttribute>],
        dynamicCallOwners: Set<String>
    ) -> Set<RetentionReason> {
        var reasons: Set<RetentionReason> = []
        if node.attributes.contains(.entryPoint) || Self.isTopLevelCodeDeclaration(node, in: graph) {
            reasons.insert(.entryPoint)
        }
        if node.attributes.contains(.unitTest) { reasons.insert(.xcTest) }
        if node.attributes.contains(where: { $0 == .testFunction || $0 == .testSuite }) {
            reasons.insert(.swiftTesting)
        }
        if node.attributes.contains(.preview) { reasons.insert(.preview) }
        if isObjectiveCAccessible(node) { reasons.insert(.objectiveCAccessible) }
        if node.attributes.contains(where: \.isInterfaceBuilderRelated) {
            reasons.insert(.interfaceBuilder)
        }
        if isDynamicallyDispatched(node) { reasons.insert(.dynamicDispatch) }
        if node.attributes.contains(.runtimeManaged) { reasons.insert(.runtimeManaged) }
        // 무시된 컴파일 소스의 호출자는 그래프에 없다. impact 가 그 사용처를 검토 근거로 알려야 한다.
        if node.attributes.contains(.referencedFromIgnoredSource) { reasons.insert(.ignoredSourceReference) }
        reasons.formUnion(parentDrivenReasons(for: node, in: graph, synthesizedConformances: synthesizedConformances,
            dynamicCallOwners: dynamicCallOwners))
        if !node.kind.isTypeDeclaration, node.kind != .extensionDeclaration {
            reasons.formUnion(externalRelationFacts[node.usr ?? ""] ?? [])
        }
        if typeWitnesses.contains(node.usr ?? "") { reasons.insert(.externalConformance) }
        if !externalRetentions.isEmpty,
           !externalRetentions.matchingRetentions(
               for: node,
               names: [ExternalRetentionIndex.syntaxQualifiedName(of: node, in: graph)]
           ).isEmpty {
            reasons.insert(.externalBridge)
        }
        return reasons
    }

    // MARK: - 개별 규칙

    private func isUserRetained(_ node: GraphNode, memo: inout [String: Bool]) -> Bool {
        // 제외와 같은 규칙으로 본다. 절대 경로까지 후보로 두면 프로젝트 루트의 조상
        // 디렉터리 이름이 패턴에 걸려, `retained_files` 한 줄이 프로젝트 전체를 보존하고
        // `dead` 가 아무것도 보고하지 않는다. 제외 쪽과 정확히 같은 모양의 거짓 초록이다.
        if let path = node.location?.path {
            let removed: Bool
            if let known = memo[path] {
                removed = known
            } else {
                removed = pathFilter.removes(options.retainedFiles, path)
                memo[path] = removed
            }
            if removed { return true }
        }
        return options.retainedNames.matchesAny(node.name)
            || options.retainedNames.matchesAny(node.baseName)
            || options.retainedNames.matchesAny(node.qualifiedName)
    }

    /// `main.swift` 의 최상위 선언인지 확인한다.
    ///
    /// Swift 는 `main.swift` 에서만 최상위 코드를 허용하고, 그것이 실행 파일의
    /// 진입점이다. 여기에 `@main` 같은 표식은 붙지 않으므로 그냥 두면 시작점이
    /// 하나도 없는 그래프가 되어 실행 파일 전체가 미사용으로 보고된다.
    ///
    /// 최상위 선언만 본다. `main.swift` 안에 정의한 타입의 멤버까지 살려 두면
    /// 그 파일에 무엇을 넣든 분석이 멎는다.
    ///
    /// 함수·타입·변수를 가리지 않는다. 그래서 그 파일에 둔 안 쓰는 도우미는 보고되지 않는다.
    /// 설명(`dead --explain`)이 이 사실을 `@main` 과 구분해 말할 수 있도록 패키지 안에만 연다.
    /// 임베더용 계약이 아니라 같은 술어를 두 벌 두지 않기 위한 통로다.
    package static func isTopLevelCodeDeclaration(_ node: GraphNode, in graph: CodeGraph) -> Bool {
        guard let path = node.location?.path,
              Self.lastComponent(of: path) == Self.topLevelCodeFileName
        else { return false }
        return graph.semanticParent(of: node.id) == nil
    }

    static func lastComponent(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// Swift 가 최상위 코드를 허용하는 유일한 파일 이름.
    static let topLevelCodeFileName = "main.swift"

    private func isObjectiveCAccessible(_ node: GraphNode) -> Bool {
        if node.attributes.contains(where: \.isObjectiveCRelated) { return true }
        // Clang 계열 USR 은 `c:` 로 시작한다. Swift 심볼이 @objc 로 노출되면
        // 별도의 Clang USR 이 함께 만들어지므로 이것만으로도 판정할 수 있다.
        return node.usr?.hasPrefix("c:") == true
    }

    private func isDynamicallyDispatched(_ node: GraphNode) -> Bool {
        node.attributes.contains(.dynamicMemberLookup)
            || node.attributes.contains(.dynamicReplacement)
            || node.attributes.contains(.dynamicDispatch)
    }

    /// 부모 선언의 성격 때문에 살아남는 경우.
    ///
    /// 원시값 열거형의 케이스, CodingKey, 프로퍼티 래퍼/결과 빌더의 규약 멤버,
    /// Codable 타입의 저장 프로퍼티가 여기에 해당한다.
    private func parentDrivenReason(
        for node: GraphNode, in graph: CodeGraph, synthesizedConformances: [String: Set<SymbolAttribute>],
        dynamicCallOwners: Set<String>
    ) -> RetentionReason? {
        parentDrivenReasons(for: node, in: graph, synthesizedConformances: synthesizedConformances,
            dynamicCallOwners: dynamicCallOwners).first { reason in
            switch reason {
            case .rawRepresentableEnumCase: options.retainRawRepresentableEnumCases
            // 케이스도 합성 코딩이 만드는 대상이라 프로퍼티와 같은 설정을 따른다(README 보존 규칙 표).
            case .codableProperty, .codableEnumCase: options.retainCodableProperties
            case .equatableProperty: options.retainEquatableProperties
            case .hashableProperty: options.retainHashableProperties
            default: true
            }
        }
    }

    /// 부모 선언이 만들어 내는 모든 런타임 근거를 대표 사유 순서로 수집한다.
    private func parentDrivenReasons(
        for node: GraphNode, in graph: CodeGraph, synthesizedConformances: [String: Set<SymbolAttribute>],
        dynamicCallOwners: Set<String>
    ) -> [RetentionReason] {
        guard let parent = parent(of: node, in: graph) else { return [] }
        let conformances = conformanceAttributes(
            of: parent, in: graph, synthesizedConformances: synthesizedConformances)
        var reasons: [RetentionReason] = []

        // @main 타입의 static main() 은 런타임이 부르므로 코드 어디에도 참조가 없다.
        if parent.attributes.contains(.entryPoint), node.baseName == Self.entryPointMethodName {
            reasons.append(.entryPoint)
        }
        if node.kind == .enumCase {
            if conformances.contains(.codingKey) { reasons.append(.codingKey) }
            if conformances.contains(.caseIterable) { reasons.append(.caseIterableEnumCase) }
            if conformances.contains(.rawRepresentable) { reasons.append(.rawRepresentableEnumCase) }
            // 원시값 없는 Codable 열거형도 합성 디코딩이 케이스 이름으로 값을 만든다(SE-0295). 소스에서 한 번도
            // 만들지 않는 케이스가 서버 응답으로 들어온다. 원시값이 있으면 위 근거가 먼저 설명한다.
            if conformances.contains(.codable) { reasons.append(.codableEnumCase) }
        }
        if parent.attributes.contains(.propertyWrapper) {
            // 래퍼를 붙이는 자리에서 컴파일러가 부르는 init(wrappedValue:)는
            // 인덱스에 호출로 남지 않는다.
            if Self.propertyWrapperMembers.contains(node.baseName) || node.kind == .initializer
                || Self.isEnclosingInstanceSubscript(node) {
                reasons.append(.propertyWrapperRequirement)
            }
        }
        // `callable(1, 2)` 를 컴파일러가 `dynamicallyCall(withArguments:)` 로 바꾸지만 인덱스에는 값의 참조만
        // 남는다. 미사용으로 보고해 지우면 호출하는 자리가 컴파일되지 않는다.
        if Self.isDynamicCallMethod(node), parent.usr.map(dynamicCallOwners.contains) == true {
            reasons.append(.dynamicCallableRequirement)
        }
        if parent.attributes.contains(.resultBuilder), node.baseName.hasPrefix("build") {
            reasons.append(.resultBuilderRequirement)
        }
        if conformances.contains(.codable), node.kind == .property {
            reasons.append(.codableProperty)
        }
        // 합성된 `==`/`hash(into:)` 는 클래스에서 합성되지 않으므로 값 타입만
        // 본다. Periphery 도 같은 이유로 클래스를 제외한다. `Hashable` 은
        // `Equatable` 을 상속하므로 Equatable 옵션만 켜도 Hashable 타입의
        // 프로퍼티를 보존한다 — Periphery 의 isEquatable 목록과 같다.
        if node.kind == .property, parent.kind != .classType {
            if conformances.contains(.hashable) {
                reasons.append(.hashableProperty)
            }
            if conformances.contains(.equatable) || conformances.contains(.hashable) {
                reasons.append(.equatableProperty)
            }
        }
        if parent.attributes.contains(.runtimeManaged), node.kind == .property {
            reasons.append(.runtimeManaged)
        }
        return reasons
    }

    /// 분석 범위 밖 선언과 연결되어 살아남는 경우.
    ///
    /// UIKit 메서드 오버라이드나 외부 프로토콜 요구사항 구현은 우리 코드 어디에서도
    /// 호출되지 않지만 프레임워크가 호출한다.
    private func externalRelationReason(
        for node: GraphNode,
        symbolsWithExternalBase: Set<String>,
        typeWitnesses: Set<String>
    ) -> RetentionReason? {
        guard let usr = node.usr, symbolsWithExternalBase.contains(usr) else { return nil }
        // 별칭도 type declaration이지만 associatedtype 증인은 준수 멤버다. 이름 추정 대신
        // compiler overrideOf와 대상 kind를 확인하고, 기존 owner 조건부 보존을 그대로 쓴다.
        if typeWitnesses.contains(usr) { return .externalConformance }
        // 증인 멤버만 보존한다. 타입 자신에게 이 규칙을 적용하면 "이 타입이 한 번이라도
        // 만들어지는가" 를 묻지 않고 살리게 된다. `struct NeverUsed: Equatable {}` 나 아무도
        // 그리지 않는 `View` 가 그래서 한 번도 보고되지 않았다. 준수를 만족시키는 멤버
        // (`body`·`encode(to:)`·`==`)는 그대로 보존되므로 프레임워크가 부르는 것은 안전하다.
        //
        // 익스텐션도 같이 막는다. `extension X: View` 로 쓰면 준수가 익스텐션 노드에 붙고,
        // 그 노드의 `extends` 간선이 방금 보존을 뗀 타입을 되살린다. 같은 코드의 두 표기가
        // 반대 답을 내면 판정이 코드가 아니라 작성 취향의 함수가 된다.
        guard !node.kind.isTypeDeclaration, node.kind != .extensionDeclaration else { return nil }
        return node.attributes.contains(.overrideDeclaration) ? .externalOverride : .externalConformance
    }

    /// 외부 associatedtype 요구사항을 구현하는 별칭만 고른다. 잘린 부모·알 수 없는
    /// 관계·동명 별칭은 증인이라고 단정하지 않는다. 반환값은 무조건 뿌리가 아니다.
    private static func associatedTypeWitnesses(
        _ references: [IndexedReference], in graph: CodeGraph
    ) -> Set<String> {
        let owners: Set<SymbolKind> = [.classType, .structType, .enumType, .protocolType]
        return Set(references.compactMap { reference in
            guard reference.origin == .compiler, reference.kind == .overrides,
                  reference.targetKind == .associatedType,
                  let node = graph.node(NodeID(reference.sourceUSR)), node.kind == .typeAlias,
                  let parent = graph.semanticParent(of: node.id), let owner = graph.node(parent),
                  owners.contains(owner.kind), !owner.isExternal
            else { return nil }
            return reference.sourceUSR
        })
    }

    /// 그래프 밖 기반 선언과 맺은 모든 관계를 수집한다.
    private static func externalRelationFacts(_ references: [IndexedReference]) -> [String: Set<RetentionReason>] {
        var facts: [String: Set<RetentionReason>] = [:]
        for reference in references {
            switch reference.kind {
            case .overrides: facts[reference.sourceUSR, default: []].insert(.externalOverride)
            case .conformance: facts[reference.sourceUSR, default: []].insert(.externalConformance)
            default: break
            }
        }
        return facts
    }

    /// 부모 타입 본체와 그 익스텐션들이 함께 선언한 준수 표식.
    ///
    /// `extension Money: Codable {}` 처럼 준수를 익스텐션에 선언하는 것은 흔한
    /// 스타일이다. 이때 표식은 익스텐션 쪽에 붙어, 타입 본체만 보면 Codable
    /// 타입의 저장 프로퍼티가 통째로 미사용으로 보고된다.
    ///
    /// 상속/준수 절에서만 나오는 표식으로 한정한다. `@main`, `@propertyWrapper`
    /// 같은 것은 익스텐션에 붙을 수 없어 옮겨 올 이유가 없다.
    private func conformanceAttributes(
        of parent: GraphNode, in graph: CodeGraph, synthesizedConformances: [String: Set<SymbolAttribute>]
    ) -> Set<SymbolAttribute> {
        var declarations = [parent]
        for edge in graph.incomingEdges(to: parent.id) where edge.kind == .extends {
            guard let extensionNode = graph.node(edge.source) else { continue }
            declarations.append(extensionNode)
        }
        var result: Set<SymbolAttribute> = []
        for declaration in declarations {
            result.formUnion(declaration.attributes.intersection(Self.conformanceDerivedAttributes))
        }
        // 프로토콜 요구사항은 저장 프로퍼티도 케이스도 아니다. 인덱스가 증명한 준수는 준수하는 타입에만 옮긴다.
        guard parent.kind != .protocolType else { return result }
        for declaration in declarations {
            result.formUnion(declaration.usr.flatMap { synthesizedConformances[$0] } ?? [])
        }
        return result
    }

    /// 합성 구현이 저장 프로퍼티나 케이스를 읽는 표준 프로토콜의 USR 과, 그 준수가 뜻하는 표식.
    ///
    /// `ReachabilityAnalyzer.synthesizedReaderProtocolUSRs` 와 같은 근거다. `Codable` 자체가 별칭이라
    /// 인덱스는 상속 절의 별칭을 실제 프로토콜 준수로 풀어 기록한다. 그래서 구문의 글자 비교가 놓치는
    /// 사용자 별칭(`typealias Model = Codable & Hashable`)과 한정 이름도 여기서 잡힌다.
    static let synthesizedConformanceAttributes: [String: SymbolAttribute] = [
        "s:SE": .codable,  // Encodable
        "s:Se": .codable,  // Decodable
        "s:SQ": .equatable,  // Equatable
        // Comparable 은 Equatable 을 상속한다. 상속 절에 Comparable 만 쓰면 인덱스도 그것만 기록할 수 있는데,
        // 이때도 합성 `==` 가 저장 프로퍼티를 읽는다.
        "s:SL": .equatable,  // Comparable
        "s:SH": .hashable,  // Hashable
        // 원시값 케이스는 소유 타입이 도달할 때만 보존한다(`needsReachableOwner`). 합성 코딩은 `CodingKeys` 를
        // 부르는 참조를 남기지 않으므로, 별칭이나 프로젝트 프로토콜로 준수를 적은 키 열거형도 키로 알아봐야 한다.
        "s:s9CodingKeyP": .codingKey,  // CodingKey
    ]

    /// 선언(타입·익스텐션·프로토콜) USR 마다 인덱스가 증명한 합성 준수 표식. 프로토콜을 거친 준수를 포함한다.
    ///
    /// `protocol APIRequest: Encodable {}` 뒤의 `struct Login: APIRequest { let password: String }` 은 상속 절에
    /// Encodable 이 없어도 합성 `encode(to:)` 가 `password` 를 읽는다. 지우면 전송 페이로드가 바뀐다.
    /// conformance 참조는 대상이 프로토콜일 때만 생기므로(클래스 상속은 inheritance) 상위 클래스의 준수를
    /// 하위 클래스 프로퍼티로 옮기지 않는다 — 합성 코딩은 하위 클래스 프로퍼티를 읽지 않는다.
    /// 사용자가 간선 종류를 걸러도 답이 같도록 그래프 간선이 아니라 스냅샷 참조를 따라간다.
    static func synthesizedConformances(in snapshot: IndexSnapshot) -> [String: Set<SymbolAttribute>] {
        var direct: [String: Set<SymbolAttribute>] = [:]
        var conformsTo: [String: [String]] = [:]
        for reference in snapshot.references where reference.kind == .conformance {
            if let attribute = synthesizedConformanceAttributes[reference.targetUSR] {
                direct[reference.sourceUSR, default: []].insert(attribute)
            } else {
                conformsTo[reference.sourceUSR, default: []].append(reference.targetUSR)
            }
        }
        var result: [String: Set<SymbolAttribute>] = [:]
        for source in Set(direct.keys).union(conformsTo.keys) {
            var attributes: Set<SymbolAttribute> = []
            var visited: Set<String> = [source]
            var pending = [source]
            while let next = pending.popLast() {
                attributes.formUnion(direct[next] ?? [])
                for target in conformsTo[next] ?? [] where visited.insert(target).inserted {
                    pending.append(target)
                }
            }
            if !attributes.isEmpty { result[source] = attributes }
        }
        return result
    }

    /// 컴파일러가 `value(1)` 자리에서 `dynamicallyCall` 을 찾는 타입들의 USR.
    ///
    /// `@dynamicCallable` 을 직접 적은 타입만으로는 모자라다. 상위 클래스나 준수하는 프로토콜에 적혀 있어도 값을
    /// 부를 수 있고, 메서드는 그 타입의 멤버로 찾으므로 속성이 없는 조상이나 프로토콜의 익스텐션에 있어도 된다.
    /// 어느 쪽이든 인덱스에 호출이 남지 않고, 지우면 부르는 자리가 컴파일되지 않는다. 그래서 속성에서 아래로 내려가
    /// 부를 수 있는 타입을 모으고, 거기서 위로 올라가 메서드를 물려주는 타입을 더한다.
    ///
    /// 포함 관계는 따라가지 않는다. 부를 수 있는 타입 안에 중첩됐다는 이유로 부를 수 있게 되지는 않는다. 사용자가
    /// 간선 종류를 걸러도 답이 같도록 그래프 간선이 아니라 스냅샷 참조를 따라간다.
    static func dynamicCallOwners(in snapshot: IndexSnapshot) -> Set<String> {
        let declared = Set(snapshot.symbols.filter { $0.attributes.contains(.dynamicCallable) }.map(\.usr))
        guard !declared.isEmpty else { return [] }
        // 익스텐션에 적은 준수는 익스텐션에서 나간다. 확장하는 타입의 관계로 읽는다.
        var extendedType: [String: String] = [:]
        for reference in snapshot.references where reference.kind == .extends {
            extendedType[reference.sourceUSR] = reference.targetUSR
        }
        var derived: [String: [String]] = [:]
        var bases: [String: [String]] = [:]
        for reference in snapshot.references where reference.kind == .inheritance || reference.kind == .conformance {
            let type = extendedType[reference.sourceUSR] ?? reference.sourceUSR
            derived[reference.targetUSR, default: []].append(type)
            bases[type, default: []].append(reference.targetUSR)
        }
        func closure(from start: Set<String>, through relations: [String: [String]]) -> Set<String> {
            var visited = start
            var pending = Array(start)
            while let next = pending.popLast() {
                for related in relations[next] ?? [] where visited.insert(related).inserted { pending.append(related) }
            }
            return visited
        }
        return closure(from: closure(from: declared, through: derived), through: bases)
    }

    /// 익스텐션에서 타입으로 옮겨 오는 표식.
    static let conformanceDerivedAttributes: Set<SymbolAttribute> = [
        .codable, .codingKey, .rawRepresentable, .caseIterable, .equatable, .hashable,
    ]

    /// 포함 관계를 거슬러 의미상의 부모 선언을 찾는다.
    ///
    /// 익스텐션을 건너뛴다. `extension Status { }` 안의 케이스도 열거형 본체의
    /// 성질(원시값, CodingKey)을 따라야 하기 때문이다.
    private func parent(of node: GraphNode, in graph: CodeGraph) -> GraphNode? {
        graph.semanticParent(of: node.id).flatMap { graph.node($0) }
    }

    /// `@propertyWrapper` 규약이 요구하는 멤버 이름.
    static let propertyWrapperMembers: Set<String> = ["wrappedValue", "projectedValue"]
    /// 래퍼를 가진 클래스 인스턴스를 받는 정적 첨자인지.
    ///
    /// 컴파일러는 클래스 프로퍼티에 붙은 래퍼를 `wrappedValue` 대신
    /// `static subscript(_enclosingInstance:wrapped:storage:)`(투영은 `projected:`)로 읽고 쓴다. 그 호출도
    /// 인덱스에 남지 않는다. 다른 첨자는 소스가 직접 부르므로 첫 레이블로만 고른다.
    private static func isEnclosingInstanceSubscript(_ node: GraphNode) -> Bool {
        node.kind == .subscriptDeclaration && node.name.hasPrefix("subscript(_enclosingInstance:")
    }
    /// `callable(1, 2)` 나 `callable(a: 1)` 을 컴파일러가 바꿔 부르는 메서드인지.
    ///
    /// 컴파일러는 이 두 이름의 인스턴스 메서드만 찾는다. 기본 이름만 보면 `dynamicallyCall(_:)` 나 같은 이름의
    /// 프로퍼티처럼 소스가 직접 불러야 하는 멤버까지 살아남는다. 정적 메서드는 종류가 같으므로 맹글링된 USR 이
    /// 함수 표식 뒤에 붙이는 `Z` 로 가른다.
    private static func isDynamicCallMethod(_ node: GraphNode) -> Bool {
        node.kind == .method && dynamicCallMethodNames.contains(node.name) && node.usr?.hasSuffix("FZ") != true
    }
    /// `@dynamicCallable` 규약이 요구하는 메서드 이름.
    static let dynamicCallMethodNames: Set<String> = [
        "dynamicallyCall(withArguments:)", "dynamicallyCall(withKeywordArguments:)",
    ]
    /// `@main` 타입이 제공해야 하는 진입 메서드 이름.
    static let entryPointMethodName = "main"
}
