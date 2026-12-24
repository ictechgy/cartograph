import CartographCore
import SwiftSyntax

/// 래퍼 호출의 인자 목록.
typealias HTTPWrapperArguments = [(label: String?, expression: ExprSyntax)]

/// 래퍼 호출의 경로 인자가 가질 수 있는 경로 하나와 그 원문 식.
struct HTTPWrapperPath {
    let parts: [HTTPScannedPart]
    let source: ExprSyntax
}

/// 구성된 suffix 를 읽은 결과와, 읽지 못했을 때 그 까닭이 된 인자들.
struct HTTPWrapperSuffixReading {
    var expansion: HTTPWrapperSuffixComposer.Expansion
    /// 값이나 기본값을 읽지 못한 인자.
    var unresolved: [String] = []
    /// 알려진 어느 시그니처에도 없는 인자.
    var undeclared: [String] = []
}

/// 선언이 말하지 않아 읽은 경로를 믿을 수 없게 하는 것들.
struct HTTPWrapperPathGaps {
    /// 이름이 경로 조각이라고 말하는데 선언에 없는 인자.
    var pathArguments: [String] = []
    /// 생성 뒤에 바뀐 경로 속성과 처음 바꾼 자리.
    var mutatedProperties: [String] = []
    var mutationSite: Syntax?
    /// 경로에 쓰이는지 모르는 문자열 인자와 속성. 경로는 그대로 두고 알리기만 한다.
    var unmodelled: [String] = []
    /// 읽은 부분이 여전히 경로의 접두사인지. 아니면 거기서 읽은 host 도 요청의 host 가 아니다.
    var keepsPrefix = true

    var blocksPath: Bool { !pathArguments.isEmpty || !mutatedProperties.isEmpty }
}

// MARK: - 경로 인자의 후보

extension HTTPRouteCallCollector {
    /// 삼항식 하나에서 펼치는 경로 수. 넘으면 하나의 dynamic 사실로 둔다.
    private static let maximumPathCandidates = 8

    /// 경로 인자가 가질 수 있는 경로들. 삼항식은 가지마다 읽는다. 사실로 낼 것이 없으면 빈 배열이다.
    ///
    /// 읽지 못한 가지도 dynamic 으로 남긴다. 읽은 가지만 내면 나머지 경로가 없는 것처럼 보인다. 매개변수를 그대로
    /// 흘려보내는 가지는 호출자가 경로를 정하므로 사실로 내지 않고 센다. 읽은 가지가 없으면 식 전체를 하나로 둔다.
    func wrapperPaths(
        _ expression: ExprSyntax, node: FunctionCallExprSyntax, read: (ExprSyntax) -> [HTTPScannedPart]
    ) -> [HTTPWrapperPath] {
        let value = BindingCollector.unparenthesized(expression)
        guard value.is(TernaryExprSyntax.self) else {
            let parts = read(expression)
            return recordPassThrough(parts, node: node) == .none ? [HTTPWrapperPath(parts: parts, source: expression)] : []
        }
        let whole = [HTTPWrapperPath(parts: [.value(value)], source: expression)]
        guard let leaves = Self.ternaryLeaves(value) else { return whole }
        let candidates = leaves.map { HTTPWrapperPath(parts: read($0), source: $0) }
        let outcomes = candidates.map { passThrough($0.parts, node: node) }
        if outcomes.contains(.undeclared) { counts.undeclaredWrapperSites.append(site(of: node)) }
        let paths = zip(candidates, outcomes).filter { $0.1 == .none }.map(\.0)
        guard !paths.isEmpty else { return [] }
        return paths.contains { $0.parts.contains(where: \.isMeaningfulLiteral) } ? paths : whole
    }

    /// 중첩된 삼항식과 괄호를 풀어 고를 수 있는 식들을 소스 순서로 모은다. 한도를 넘으면 nil.
    private static func ternaryLeaves(_ expression: ExprSyntax) -> [ExprSyntax]? {
        var pending = [expression]
        var leaves: [ExprSyntax] = []
        while let next = pending.popLast() {
            let value = BindingCollector.unparenthesized(next)
            if let ternary = value.as(TernaryExprSyntax.self) {
                pending += [ternary.elseExpression, ternary.thenExpression]
            } else {
                leaves.append(value)
            }
            guard leaves.count + pending.count <= maximumPathCandidates else { return nil }
        }
        return leaves
    }
}

// MARK: - 구성된 suffix

extension HTTPRouteCallCollector {
    /// 선언의 `pathSuffix` 를 호출 인자와 시그니처의 기본값으로 펼친다. 하나라도 모르면 전체가 dynamic 이다.
    func readWrapperSuffix(
        _ choice: HTTPWrapperChoice, arguments: HTTPWrapperArguments, trailingClosures: Int,
        context: BindingCollector.Context
    ) -> HTTPWrapperSuffixReading {
        let declaration = choice.declaration
        let labels = arguments.map(\.label)
        var reading = HTTPWrapperSuffixReading(expansion: .dynamic, unresolved: choice.unresolvedSuffixes)
        guard reading.unresolved.isEmpty else { return reading }
        let signatures = surface.candidates(of: declaration).viable(labels, trailingClosures: trailingClosures)
        var segments: [HTTPWrapperSuffixComposer.Segment] = []
        for suffix in declaration.pathSuffix {
            switch suffix {
            case let .literal(text):
                segments.append(.literal(text))
            case let .argument(binding, shape):
                let read: [HTTPWrapperSuffixComposer.Segment]?
                if let index = HTTPWrapperBinding.argumentIndex(for: binding, labels: labels) {
                    // 가변 매개변수에 값을 여러 개 넘긴 호출. 첫 값만 읽으면 나머지 조각이 빠진다.
                    let isRepeated = labels.indices.contains { $0 != index && Self.isRepetition($0, of: index, labels, signatures) }
                    read = isRepeated ? nil : suppliedSuffix(arguments[index].expression, shape: shape, context: context)
                } else {
                    let omitted = surface.omittedArgument(
                        binding, of: declaration, labels: labels, trailingClosures: trailingClosures, caller: chain
                    )
                    guard omitted != .undeclared else {
                        reading.undeclared.append(binding.displayName)
                        continue
                    }
                    read = Self.omittedSuffix(omitted, shape: shape)
                }
                guard let read else {
                    reading.unresolved.append(binding.displayName)
                    continue
                }
                segments += read
            }
            // 원소마다 한도까지 펼치므로 선언 전체의 한도를 넘으면 더 읽지 않는다.
            if segments.count > HTTPWrapperSuffixComposer.maximumExpandedSegments { return reading }
        }
        if reading.unresolved.isEmpty, reading.undeclared.isEmpty { reading.expansion = .segments(segments) }
        return reading
    }

    /// 인자가 `first` 번째 인자와 같은 가변 매개변수에 들어가는지.
    ///
    /// 맞는 시그니처를 하나도 모르면 레이블로 본다. 레이블을 단 인자 바로 뒤에 레이블 없이 이어지는 값은 대개 그
    /// 매개변수의 다음 값이다(`suffix: "a", "b"`).
    private static func isRepetition(
        _ index: Int, of first: Int, _ labels: [String?], _ signatures: [HTTPViableSignature]
    ) -> Bool {
        guard signatures.isEmpty else { return signatures.contains { $0.mapping[index] == $0.mapping[first] } }
        return index > first && labels[first] != nil && labels[(first + 1)...index].allSatisfy { $0 == nil }
    }

    /// 호출이 생략한 인자가 경로에 붙이는 segment. 확정할 수 없으면 nil.
    ///
    /// 빈 문자열 기본값은 계약이 정적 경로로 만들지 않는 segment 라 모른다고 한다.
    private static func omittedSuffix(
        _ omitted: HTTPOmittedArgument, shape: HTTPWrapperDeclaration.PathSuffix.ArgumentShape
    ) -> [HTTPWrapperSuffixComposer.Segment]? {
        guard case let .value(value) = omitted else { return nil }
        switch (value, shape) {
        case (.nilLiteral, _), (.strings([]), _): return []
        case let (.string(text), .scalar): return text.isEmpty ? nil : [.literal(text)]
        case let (.strings(texts), .array): return texts.contains("") ? nil : texts.map { .literal($0) }
        case (.required, _), (.opaque, _), (.string, .array), (.strings, .scalar): return nil
        }
    }

    private func suppliedSuffix(
        _ expression: ExprSyntax, shape: HTTPWrapperDeclaration.PathSuffix.ArgumentShape, context: BindingCollector.Context
    ) -> [HTTPWrapperSuffixComposer.Segment]? {
        let limit = HTTPWrapperSuffixComposer.maximumExpandedSegments
        switch shape {
        case .scalar: return wrapperSuffixScalar(expression, context: context, remaining: limit).map { [$0] }
        case .array: return wrapperSuffixArray(expression, context: context, remaining: limit)
        }
    }

    /// scalar 선언은 값의 실행 시 문자열을 몰라도 segment 하나라는 모델 주장을 보존한다.
    private func wrapperSuffixScalar(
        _ expression: ExprSyntax,
        context: BindingCollector.Context,
        remaining: Int
    ) -> HTTPWrapperSuffixComposer.Segment? {
        guard remaining > 0 else { return nil }
        let value = HTTPSyntax.uncast(expression)
        guard !isNonScalarSuffixValue(value) else { return nil }
        let resolved = bindings.resolveString(value, in: context)
        if !resolved.isDynamic { return .literal(resolved.text) }
        if let bound = bindings.constantExpression(for: value, in: context) {
            return wrapperSuffixScalar(
                bound.expression, context: bound.context, remaining: remaining - 1
            )
        }
        return .value
    }

    /// array 선언은 길이를 증명한 배열 리터럴만 펼친다. 빈 배열은 segment를 추가하지 않는다.
    private func wrapperSuffixArray(
        _ expression: ExprSyntax,
        context: BindingCollector.Context,
        remaining: Int
    ) -> [HTTPWrapperSuffixComposer.Segment]? {
        guard remaining > 0 else { return nil }
        let value = HTTPSyntax.uncast(expression)
        if let array = value.as(ArrayExprSyntax.self) {
            guard array.elements.count <= HTTPWrapperSuffixComposer.maximumExpandedSegments else { return nil }
            var result: [HTTPWrapperSuffixComposer.Segment] = []
            for element in array.elements {
                guard let segment = wrapperSuffixScalar(
                    element.expression, context: context, remaining: remaining - 1
                ) else { return nil }
                result.append(segment)
            }
            return result
        }
        guard let bound = bindings.constantExpression(for: value, in: context) else { return nil }
        return wrapperSuffixArray(
            bound.expression, context: bound.context, remaining: remaining - 1
        )
    }

    private func isNonScalarSuffixValue(_ expression: ExprSyntax) -> Bool {
        expression.is(NilLiteralExprSyntax.self)
            || expression.is(ArrayExprSyntax.self)
            || expression.is(DictionaryExprSyntax.self)
            || expression.is(TupleExprSyntax.self)
            || expression.is(ClosureExprSyntax.self)
    }
}

// MARK: - 선언에 없는 인자와 생성 뒤 변경

extension HTTPRouteCallCollector {
    /// 선언이 말하지 않은 인자와 생성 뒤 속성 변경에서 경로를 바꿀 수 있는 것을 찾는다.
    func wrapperPathGaps(
        _ declaration: HTTPWrapperDeclaration, node: FunctionCallExprSyntax, arguments: HTTPWrapperArguments
    ) -> HTTPWrapperPathGaps {
        var gaps = HTTPWrapperPathGaps()
        readUndeclaredArguments(declaration, node: node, arguments: arguments, into: &gaps)
        if declaration.kind == .constructor { readMutations(declaration, node: node, into: &gaps) }
        return gaps
    }

    /// 확정했을 경로를 내린 까닭을 센다. 경로를 어차피 읽지 못한 호출은 `dynamic` 사실이 이미 말한다.
    func countPathGaps(_ gaps: HTTPWrapperPathGaps, node: FunctionCallExprSyntax) {
        if !gaps.pathArguments.isEmpty {
            counts.undeclaredPathArgumentSites.append(site(of: node, names: gaps.pathArguments))
        }
        if let mutation = gaps.mutationSite {
            counts.mutatedWrapperSites.append(site(of: mutation, names: gaps.mutatedProperties))
        }
        if !gaps.blocksPath, !gaps.unmodelled.isEmpty {
            counts.unmodelledArgumentSites.append(site(of: node, names: gaps.unmodelled))
        }
    }

    private func readUndeclaredArguments(
        _ declaration: HTTPWrapperDeclaration, node: FunctionCallExprSyntax, arguments: HTTPWrapperArguments,
        into gaps: inout HTTPWrapperPathGaps
    ) {
        let labels = arguments.map(\.label)
        func indexes(_ bindings: [HTTPWrapperDeclaration.ArgumentBinding]) -> Set<Int> {
            Set(bindings.compactMap { HTTPWrapperBinding.argumentIndex(for: $0, labels: labels) })
        }
        let pathIndexes = indexes([declaration.pathArg])
        let declared = indexes(declaration.suffixArguments.map(\.binding) + [declaration.methodArg].compactMap(\.self))
            .union(pathIndexes)
        guard declared.count < arguments.count else { return }
        let siblingIndexes = indexes(siblings(of: declaration).flatMap(\.suffixArguments).map(\.binding))
        let candidates = surface.candidates(of: declaration)
        let signatures = candidates.viable(labels, trailingClosures: HTTPSyntax.trailingClosureCount(node))
        for (index, argument) in arguments.enumerated() where !declared.contains(index) {
            // 경로가 가변 매개변수면 둘째 값부터는 레이블이 없다. 첫 값만 경로로 읽었으므로 나머지는 빠진 조각이다.
            // 소유 타입이 소스에 없으면 선언 파일이 말한 대로 읽는다.
            let continuesPath = candidates.coverage != .absent
                && pathIndexes.contains { Self.isRepetition(index, of: $0, labels, signatures) }
            let parameters = Set(signatures.map { $0.signature.names[$0.mapping[index]] })
            let kinds = Set(signatures.map { $0.signature.kinds[$0.mapping[index]] })
            let kind = argumentKind(argument, signatureKinds: kinds, declaration: declaration)
            let name = argument.label ?? (parameters.count == 1 ? parameters.first : nil) ?? "argument \(index)"
            let words = parameters.union([name]).map(HTTPPathSegmentNames.init)
            if siblingIndexes.contains(index) || continuesPath || (kind != .other && words.contains(where: \.isSegment)) {
                if !gaps.pathArguments.contains(name) { gaps.pathArguments.append(name) }
                if words.contains(where: \.isLeading) { gaps.keepsPrefix = false }
            } else if kind.isStringFamily, !gaps.unmodelled.contains(name) {
                gaps.unmodelled.append(name)
            }
        }
    }

    /// 인자가 경로 조각일 수 있는 타입인지. 시그니처, 같은 이름의 속성, 인자의 리터럴 순으로 본다.
    private func argumentKind(
        _ argument: (label: String?, expression: ExprSyntax), signatureKinds: Set<HTTPParameterKind>,
        declaration: HTTPWrapperDeclaration
    ) -> HTTPParameterKind {
        if !signatureKinds.isEmpty, signatureKinds.allSatisfy(\.isStringFamily) { return .string }
        if signatureKinds.count == 1, let kind = signatureKinds.first, kind != .unknown { return kind }
        // 이니셜라이저를 못 찾았으면 멤버와이즈일 수 있다.
        if signatureKinds.isEmpty, declaration.kind == .constructor, let label = argument.label {
            let kind = surface.memberKind(named: label, of: declaration)
            if kind != .unknown { return kind }
        }
        return HTTPParameterKind(literal: argument.expression)
    }

    private func readMutations(
        _ declaration: HTTPWrapperDeclaration, node: FunctionCallExprSyntax, into gaps: inout HTTPWrapperPathGaps
    ) {
        let mutations = HTTPWrapperMutationCollector.mutations(after: node)
        guard !mutations.isEmpty else { return }
        let suffixLabels = Set((siblings(of: declaration) + [declaration]).flatMap(\.suffixArguments).compactMap(\.binding.label))
        let stored = storedProperties(of: declaration, node: node)
        for mutation in mutations {
            guard let property = mutation.members.first else { continue }
            let kind = surface.memberKind(named: property, of: declaration)
            let isPath = property == declaration.pathArg.label || stored.path.mayHold(property)
            let isSuffix = suffixLabels.contains(property) || stored.suffix.mayHold(property)
            let words = mutation.members.map(HTTPPathSegmentNames.init)
            if isPath || isSuffix || (kind != .other && words.contains(where: \.isSegment)) {
                gaps.mutatedProperties.append(property)
                gaps.mutationSite = gaps.mutationSite ?? mutation.node
                // 경로 속성이 바뀌면 앞서 읽은 부분도 버린다. 뒤에 붙는 속성만 접두사를 남긴다.
                let isTrailing = isSuffix || words.contains(where: \.isTrailing)
                if isPath || !isTrailing { gaps.keepsPrefix = false }
            } else if kind.isStringFamily {
                gaps.unmodelled.append(property)
            }
        }
    }

    /// 이 호출이 경로 인자와 suffix 인자를 담는 속성들.
    ///
    /// 레이블 없이 위치로 적은 선언(`pathArg: {index: 0}`)은 속성 이름을 말하지 않고, 레이블이 있어도 본문이 다른
    /// 이름의 속성에 담을 수 있다. 호출에 맞는 시그니처마다 인자의 매개변수 위치를 찾아 본문의 `self.kind = kind` 와
    /// 다른 이니셜라이저로 넘긴 값을 따른다. 호출이 생략한 인자도 기본값이 그 매개변수의 속성에 담기므로 같이 찾는다.
    /// Swift 가 고르지 않는다고 증명된 오버로드의 본문은 따르지 않는다. 시그니처를 못 찾았으면(멤버와이즈 등) 비어
    /// 있고, 호출한 쪽은 레이블로만 견준다.
    private func storedProperties(
        of declaration: HTTPWrapperDeclaration, node: FunctionCallExprSyntax
    ) -> (path: HTTPStoredProperties, suffix: HTTPStoredProperties) {
        let labels = HTTPSyntax.labels(node.arguments)
        let trailingClosures = HTTPSyntax.trailingClosureCount(node)
        let candidates = surface.candidates(of: declaration)
        let signatures = candidates.viable(labels, trailingClosures: trailingClosures).withoutBeaten
        // 무엇을 확장하는지 풀지 못한 익스텐션의 이니셜라이저가 이 호출을 받을 수 있으면 어느 본문이 인자를 담는지
        // 모른다. 본 것만으로 정하면 바꾼 속성을 놓쳐 이전 경로를 확정한다. 호출과 맞는 시그니처가 없는데 보지 못한
        // 상위 타입이 있을 때도 같다. 그 이니셜라이저는 거기서 물려받은 것이다.
        // 맞는 것이 있어도 이 호출이 부른다고 증명되지 않으면 없는 것과 같다. 바깥에서 부른 `Endpoint("…")` 는
        // `private convenience init(_ input: Int)` 도, `#if false` 안의 것도, `Other.Endpoint` 의 것도 부르지 않는다.
        let isComplete = !candidates.mayBeUnresolved(labels, trailingClosures: trailingClosures)
            && !(candidates.mayInheritUnseen && !(trailingClosures == 0 && surface.provesInitializer(
                among: signatures, constructing: constructedTypeNames(node),
                arguments: Self.literalArguments(node), from: chain, path: surfacePath
            )))
        func properties(of binding: HTTPWrapperDeclaration.ArgumentBinding) -> HTTPStoredProperties {
            let argument = HTTPWrapperBinding.argumentIndex(for: binding, labels: labels)
            return signatures.reduce(into: HTTPStoredProperties(isComplete: isComplete)) { result, viable in
                let omitted = viable.parameterIndex(for: binding).flatMap { viable.mapping.contains($0) ? nil : $0 }
                guard let parameter = argument.map({ viable.mapping[$0] }) ?? omitted else { return }
                result.formUnion(surface.storedProperties(of: viable, at: parameter))
            }
        }
        let suffix = declaration.suffixArguments.reduce(into: HTTPStoredProperties()) {
            $0.formUnion(properties(of: $1.binding))
        }
        return (properties(of: declaration.pathArg), suffix)
    }

    /// 같은 래퍼를 가리키는 다른 선언들. 오버로드마다 선언을 나누면 한 선언의 suffix 가 다른 선언의 빈틈을 말해 준다.
    func siblings(of declaration: HTTPWrapperDeclaration) -> [HTTPWrapperDeclaration] {
        wrappers.filter {
            $0 != declaration && $0.kind == declaration.kind && $0.name == declaration.name
                && $0.ownerMatches(declaration.ownerComponents)
        }
    }
}

extension HTTPWrapperDeclaration.ArgumentBinding {
    /// 한계 문구에 쓰는 인자 이름. 레이블이 없으면 위치다.
    var displayName: String { label ?? "argument \(index ?? 0)" }
}
