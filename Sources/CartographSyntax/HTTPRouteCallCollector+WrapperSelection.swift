import CartographCore
import SwiftSyntax

/// 호출과 맞는 래퍼 선언 하나와, 그 선언의 suffix 인자가 호출에 얼마나 있는지.
struct HTTPWrapperCandidate {
    let index: Int
    let declaration: HTTPWrapperDeclaration
    let suppliedSuffixes: Int
    let missingSuffixes: Int

    init(index: Int, declaration: HTTPWrapperDeclaration, labels: [String?]) {
        self.index = index
        self.declaration = declaration
        let supplied = declaration.suffixArguments.map {
            HTTPWrapperBinding.argumentIndex(for: $0.binding, labels: labels) != nil
        }
        suppliedSuffixes = supplied.count { $0 }
        missingSuffixes = supplied.count { !$0 }
    }
}

/// 호출을 읽을 선언.
struct HTTPWrapperChoice {
    let index: Int
    let declaration: HTTPWrapperDeclaration
    /// 선언들만으로는 경로에 무엇을 붙이는지 정하지 못한 인자. 있으면 경로를 확정하지 않는다.
    let unresolvedSuffixes: [String]

    init(_ candidate: HTTPWrapperCandidate, unresolvedSuffixes: [String] = []) {
        index = candidate.index
        declaration = candidate.declaration
        self.unresolvedSuffixes = unresolvedSuffixes
    }
}

extension HTTPWrapperDeclaration {
    typealias SuffixArgument = (binding: ArgumentBinding, shape: PathSuffix.ArgumentShape)

    /// 호출 인자에서 오는 suffix 항목들.
    var suffixArguments: [SuffixArgument] {
        pathSuffix.compactMap {
            guard case let .argument(binding, shape) = $0 else { return nil }
            return (binding, shape)
        }
    }
}

extension HTTPRouteCallCollector {
    /// 경로 인자가 맞는 선언들 가운데 이 호출을 읽을 하나를 고른다.
    ///
    /// 오버로드마다 선언을 나누면 `pathArg` 가 같아 모두 맞는다. 첫 선언을 고르면 suffix 를 붙이는 호출도 suffix 가
    /// 없는 선언으로 읽혀 앞부분만 확정 경로가 된다. 그래서 실제로 불릴 시그니처가 붙이는 조각을 모르는 선언을 먼저
    /// 빼고, 호출에 있는 suffix 인자가 많은 선언, 없는 인자가 적은 선언, 먼저 적은 선언 순으로 고른다. suffix 를
    /// 하나도 선언하지 않았으면(v1) 선언 순서다.
    func chooseWrapper(_ candidates: [HTTPWrapperCandidate], node: FunctionCallExprSyntax) -> HTTPWrapperChoice? {
        guard let first = candidates.first else { return nil }
        let known = (siblings(of: first.declaration) + [first.declaration]).flatMap(\.suffixArguments).map(\.binding)
        guard !known.isEmpty else { return HTTPWrapperChoice(first) }
        let kept = candidates.filter { discardedDefaults($0.declaration, known: known, node: node).isEmpty }
        guard !kept.isEmpty else {
            return Self.mostSpecific(candidates).map {
                HTTPWrapperChoice($0, unresolvedSuffixes: discardedDefaults($0.declaration, known: known, node: node))
            }
        }
        let supplied = kept.map(\.suppliedSuffixes).max()
        return resolvingShapes(kept.filter { $0.suppliedSuffixes == supplied }, known: known, node: node)
    }

    /// suffix 인자가 가장 많이 맞는 후보. 같으면 먼저 적은 것이다.
    static func mostSpecific(_ candidates: [HTTPWrapperCandidate]) -> HTTPWrapperCandidate? {
        candidates.min {
            ($1.suppliedSuffixes, $0.missingSuffixes, $0.index) < ($0.suppliedSuffixes, $1.missingSuffixes, $1.index)
        }
    }

    // MARK: 버려지는 기본값

    /// 호출이 생략해 기본값이 경로에 붙을 수 있는데 이 선언에는 없는 suffix 인자들.
    ///
    /// 맞는 시그니처 중 하나라도 그런 값을 붙이면 이 선언의 경로는 증명되지 않는다. Swift 가 기본값을 쓰지 않는 다른
    /// 오버로드를 고른다고 아는 경우만 괜찮다. 보지 못한 시그니처가 있을 수 있으면 다른 선언이 말하는 인자를 근거로 삼는다.
    private func discardedDefaults(
        _ declaration: HTTPWrapperDeclaration, known: [HTTPWrapperDeclaration.ArgumentBinding], node: FunctionCallExprSyntax
    ) -> [String] {
        let candidates = surface.candidates(of: declaration, caller: chain)
        guard candidates.coverage != .absent else { return [] }
        let labels = HTTPSyntax.labels(node.arguments)
        let viable = candidates.viable(labels, trailingClosures: HTTPSyntax.trailingClosureCount(node))
        guard candidates.coverage == .complete, !viable.isEmpty else {
            return suffixesOfLongerDeclarations(than: declaration, labels: labels)
        }
        let declared = [declaration.pathArg, declaration.methodArg].compactMap(\.self) + declaration.suffixArguments.map(\.binding)
        let discarded = viable.map { signature -> [String] in
            let modelled = Set(declared.compactMap(signature.parameterIndex))
            return known.compactMap { binding in
                guard let index = signature.parameterIndex(for: binding), !modelled.contains(index),
                      !signature.mapping.contains(index), signature.omittedValue(at: index).mayAddSegment else { return nil }
                return binding.displayName
            }
        }
        var names: [String] = []
        for (signature, bindings) in zip(viable, discarded) where !bindings.isEmpty {
            let isUnused = zip(viable, discarded).contains { $1.isEmpty && $0.isPreferred(over: signature) }
            if !isUnused { names += bindings.filter { !names.contains($0) } }
        }
        return names
    }

    /// 호출이 넘긴 suffix 인자를 모두 말하면서 이 선언에 없는 인자까지 말하는 다른 선언의 그 인자들.
    ///
    /// 그런 선언이 있으면 이 호출이 그 오버로드를 기본값으로 부른 것일 수 있다. 호출이 넘긴 인자를 모르는 선언은 이
    /// 호출의 오버로드가 아니므로 근거가 아니다.
    private func suffixesOfLongerDeclarations(than declaration: HTTPWrapperDeclaration, labels: [String?]) -> [String] {
        func supplied(_ declaration: HTTPWrapperDeclaration) -> Set<Int> {
            Set(declaration.suffixArguments.compactMap { HTTPWrapperBinding.argumentIndex(for: $0.binding, labels: labels) })
        }
        let own = declaration.suffixArguments.map(\.binding)
        let suppliedAnywhere = (siblings(of: declaration) + [declaration]).reduce(into: Set<Int>()) { $0.formUnion(supplied($1)) }
        var names: [String] = []
        for sibling in siblings(of: declaration) where supplied(sibling) == suppliedAnywhere {
            for (binding, _) in sibling.suffixArguments where !own.contains(binding) && !names.contains(binding.displayName)
                && HTTPWrapperBinding.argumentIndex(for: binding, labels: labels) == nil {
                names.append(binding.displayName)
            }
        }
        return names
    }

    // MARK: 모양이 갈리는 선언

    /// 같은 인자를 `scalar` 와 `array` 로 다르게 적은 선언들을 실제 타입으로 가른다. 모르면 그 인자를 확정하지 않는다.
    ///
    /// 고르지 않고 선언 순서를 따르면 `suffix: ids` 가 어느 선언을 먼저 적었느냐에 따라 조각 하나로 굳는다.
    private func resolvingShapes(
        _ candidates: [HTTPWrapperCandidate], known: [HTTPWrapperDeclaration.ArgumentBinding], node: FunctionCallExprSyntax
    ) -> HTTPWrapperChoice? {
        let labels = HTTPSyntax.labels(node.arguments)
        var remaining = candidates
        var unresolved: [String] = []
        for binding in known {
            let argument = HTTPWrapperBinding.argumentIndex(for: binding, labels: labels)
            func shape(in candidate: HTTPWrapperCandidate) -> HTTPWrapperDeclaration.PathSuffix.ArgumentShape? {
                candidate.declaration.suffixArguments.first {
                    $0.binding == binding
                        || (argument != nil && HTTPWrapperBinding.argumentIndex(for: $0.binding, labels: labels) == argument)
                }?.shape
            }
            guard let first = remaining.first, Set(remaining.compactMap(shape)).count > 1 else { continue }
            let actual: HTTPWrapperDeclaration.PathSuffix.ArgumentShape?
            if let argument {
                actual = suppliedShape(at: argument, of: first.declaration, node: node)
                if actual == nil, !unresolved.contains(binding.displayName) { unresolved.append(binding.displayName) }
            } else {
                actual = omittedShape(binding, of: first.declaration, node: node)
            }
            if let actual { remaining.removeAll { shape(in: $0).map { $0 != actual } == true } }
        }
        return Self.mostSpecific(remaining).map { HTTPWrapperChoice($0, unresolvedSuffixes: unresolved) }
    }

    /// 넘긴 인자가 조각 하나인지 목록인지. 맞는 시그니처의 타입으로, 거기서도 갈리면 인자의 모양으로 본다.
    ///
    /// 상속한 이니셜라이저처럼 보지 못한 시그니처가 있을 수 있으면 본 시그니처의 타입은 답이 아니다. 인자만 본다.
    private func suppliedShape(
        at index: Int, of declaration: HTTPWrapperDeclaration, node: FunctionCallExprSyntax
    ) -> HTTPWrapperDeclaration.PathSuffix.ArgumentShape? {
        let candidates = surface.candidates(of: declaration, caller: chain)
        let shapes = Set(
            candidates.viable(HTTPSyntax.labels(node.arguments), trailingClosures: HTTPSyntax.trailingClosureCount(node))
                .map { $0.signature.shapes[$0.mapping[index]] }
        )
        if candidates.coverage == .complete, shapes.count == 1, let shape = shapes.first.flatMap(\.self) { return shape }
        let argument = node.arguments[node.arguments.index(node.arguments.startIndex, offsetBy: index)].expression
        return argumentShape(argument, context: HTTPSyntax.context(of: node), depth: 0)
    }

    private func argumentShape(
        _ expression: ExprSyntax, context: BindingCollector.Context, depth: Int
    ) -> HTTPWrapperDeclaration.PathSuffix.ArgumentShape? {
        guard depth < 16 else { return nil }
        let value = HTTPSyntax.uncast(expression)
        if value.is(ArrayExprSyntax.self) || HTTPParameterKind(literal: value) == .stringArray { return .array }
        if value.is(StringLiteralExprSyntax.self) || !bindings.resolveString(value, in: context).isDynamic { return .scalar }
        guard let bound = bindings.constantExpression(for: value, in: context) else { return nil }
        return argumentShape(bound.expression, context: bound.context, depth: depth + 1)
    }

    /// 생략한 인자의 기본값이 정하는 모양. 붙는 것이 없거나 읽지 못하면 어느 선언으로 읽어도 같다.
    private func omittedShape(
        _ binding: HTTPWrapperDeclaration.ArgumentBinding, of declaration: HTTPWrapperDeclaration, node: FunctionCallExprSyntax
    ) -> HTTPWrapperDeclaration.PathSuffix.ArgumentShape? {
        let omitted = surface.omittedArgument(
            binding, of: declaration, labels: HTTPSyntax.labels(node.arguments),
            trailingClosures: HTTPSyntax.trailingClosureCount(node), caller: chain
        )
        switch omitted {
        case .value(.string): return .scalar
        case .value(.strings): return .array
        default: return nil
        }
    }
}
