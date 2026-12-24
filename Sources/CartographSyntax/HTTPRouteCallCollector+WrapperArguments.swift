import CartographCore
import SwiftSyntax

/// 래퍼 호출의 인자 목록.
typealias HTTPWrapperArguments = [(label: String?, expression: ExprSyntax)]

/// 구성된 suffix 를 읽은 결과와, 읽지 못했을 때 그 까닭이 된 인자들.
struct HTTPWrapperSuffixReading {
    var expansion: HTTPWrapperSuffixComposer.Expansion
    /// 값이나 기본값을 읽지 못한 인자.
    var unresolved: [String] = []
    /// 알려진 어느 시그니처에도 없는 인자.
    var undeclared: [String] = []
}

// MARK: - 구성된 suffix

extension HTTPRouteCallCollector {
    /// 선언의 `pathSuffix` 를 호출 인자와 시그니처의 기본값으로 펼친다. 하나라도 모르면 전체가 dynamic 이다.
    func readWrapperSuffix(
        _ declaration: HTTPWrapperDeclaration, arguments: HTTPWrapperArguments, trailingClosures: Int,
        context: BindingCollector.Context
    ) -> HTTPWrapperSuffixReading {
        let labels = arguments.map(\.label)
        var reading = HTTPWrapperSuffixReading(expansion: .dynamic)
        var segments: [HTTPWrapperSuffixComposer.Segment] = []
        for suffix in declaration.pathSuffix {
            switch suffix {
            case let .literal(text):
                segments.append(.literal(text))
            case let .argument(binding, shape):
                let read: [HTTPWrapperSuffixComposer.Segment]?
                if let index = HTTPWrapperBinding.argumentIndex(for: binding, labels: labels) {
                    read = suppliedSuffix(arguments[index].expression, shape: shape, context: context)
                } else {
                    let omitted = surface.omittedArgument(
                        binding, of: declaration, labels: labels, trailingClosures: trailingClosures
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
        let value = wrapperSuffixValue(expression)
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
        let value = wrapperSuffixValue(expression)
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

    private func wrapperSuffixValue(_ expression: ExprSyntax) -> ExprSyntax {
        var value = HTTPSyntax.unwrapped(expression)
        while let cast = value.as(AsExprSyntax.self) {
            value = HTTPSyntax.unwrapped(cast.expression)
        }
        return value
    }

    private func isNonScalarSuffixValue(_ expression: ExprSyntax) -> Bool {
        expression.is(NilLiteralExprSyntax.self)
            || expression.is(ArrayExprSyntax.self)
            || expression.is(DictionaryExprSyntax.self)
            || expression.is(TupleExprSyntax.self)
            || expression.is(ClosureExprSyntax.self)
    }
}

extension HTTPWrapperDeclaration.ArgumentBinding {
    /// 한계 문구에 쓰는 인자 이름. 레이블이 없으면 위치다.
    var displayName: String { label ?? "argument \(index ?? 0)" }
}
