import CartographCore

/// 구성된 suffix 인자가 호출에 없을 때 경로에 붙는 것.
enum HTTPOmittedArgument: Hashable, Sendable {
    /// 호출이 고른 시그니처의 기본값. 매개변수가 없는 오버로드면 `nil` 기본값과 같이 아무것도 붙지 않는다.
    case value(HTTPParameterDefault)
    /// 알려진 어느 시그니처에도 그 인자가 없다. 선언 파일의 레이블이 틀렸을 수 있다.
    case undeclared
    /// 시그니처를 모르거나 후보마다 답이 다르다.
    case unresolved
}

/// 선언이 가리키는 이름으로 부를 수 있는 시그니처 하나와 그것을 선언한 타입.
struct HTTPCallableCandidate {
    /// 시그니처를 선언한 타입 사슬. 최상위 함수면 빈 문자열이다.
    let owner: String
    /// 그 사슬이 시그니처를 적은 파일에서 가리키는 주 선언. 풀지 못하면 적힌 사슬 그대로다.
    ///
    /// 두 파일의 `extension Network.Provider.Env` 는 같은 사슬이어도 다른 타입일 수 있고, 한 타입의 것이어도 다른
    /// 파일이 같은 표기로 선언한 다른 타입과 섞어 세면 안 된다.
    let declaredOwner: HTTPDeclaredType
    /// 시그니처를 적은 익스텐션의 머리가 거친 별칭 가운데 제네릭 인자를 적은 것들. `typealias Backend =
    /// Endpoint<Int>` 의 `extension Backend` 에 적은 것은 `T == Int` 일 때만 부를 수 있다. 값마다 별칭 선언 하나를
    /// 가리켜, 다른 별칭이 같은 표기를 적었어도 같은 조건으로 보지 않는다.
    let specialization: [String]
    /// 그 타입이 여러 번 선언됐는지(타깃마다 따로 두는 동명 타입 등).
    let isOwnerDeclaredRepeatedly: Bool
    let signature: HTTPCallableSignature
    /// 매개변수마다 후행 클로저를 받을 수 있는지. 받을 수 없다고 증명한 것만 false 다.
    let mayTakeClosure: [Bool]
}

/// 호출과 맞는 시그니처 하나.
struct HTTPViableSignature {
    let candidate: HTTPCallableCandidate
    /// 호출 인자마다 매개변수 위치.
    let mapping: [Int]
    /// 후행 클로저마다 매개변수 위치. 하나로 정해지지 않으면 nil.
    let closures: [Int]?

    var signature: HTTPCallableSignature { candidate.signature }

    /// 레이블이 맞지 않거나 후행 클로저를 모두 받을 수 없는 시그니처면 nil.
    init?(_ candidate: HTTPCallableCandidate, labels: [String?], trailingClosures: Int) {
        let signature = candidate.signature
        guard let mapping = signature.mapping(labels, trailingClosures: trailingClosures) else { return nil }
        let remaining = signature.remainingParameters(after: mapping)
        guard remaining.allSatisfy({ signature.canOmit(at: $0) || candidate.mayTakeClosure[$0] }),
              trailingClosures <= remaining.count(where: { candidate.mayTakeClosure[$0] }) else { return nil }
        self.candidate = candidate
        self.mapping = mapping
        closures = signature.closureParameters(after: mapping, trailingClosures: trailingClosures)
    }

    /// 조건부 컴파일이나 가용성, `async`, 제네릭 조건 때문에 호출이 쓰지 못할 수 있는지.
    var isRestricted: Bool {
        let traits = signature.traits
        return !traits.conditions.isEmpty || !traits.restrictions.isEmpty || traits.isAsync
            || traits.isConstrained || !candidate.specialization.isEmpty
    }

    /// 호출이 넘긴 인자를 모두 받는다고 표기만으로 증명되는지. 리터럴 인자가 그 리터럴의 타입을 적은 매개변수에
    /// 닿을 때만 안다. 변수나 호출의 결과는 타입을 모른다.
    func accepts(_ arguments: [HTTPLiteralArgument?]) -> Bool {
        arguments.count == mapping.count && zip(arguments, mapping).allSatisfy { argument, parameter in
            guard let argument, let type = signature.types[parameter], !signature.isVariadic[parameter]
            else { return false }
            return argument.typeNames.contains(type.joined(separator: "."))
                && !signature.shadowedTypeNames.contains(type.last ?? "")
        }
    }

    /// 호출이 쓰지 않은 인자를 기본값이나 0개로 채운 매개변수가 하나도 없는지.
    private var usesEveryParameter: Bool {
        !signature.labels.indices.contains { signature.canOmit(at: $0) && !mapping.contains($0) }
    }

    /// 다른 쪽을 부를 수 있는 호출이면 이쪽도 부를 수 있고, 그때 Swift 가 기본값을 쓰지 않는 이쪽을 고른다고 아는지.
    ///
    /// 한 타입의 오버로드이고 부를 수 있는 조건이 같으며, 넘긴 인자와 후행 클로저의 타입 표기가 모두 같을 때만 안다.
    /// 하나라도 다르면 인자의 타입이나 호출하는 자리가 어느 쪽인지 정한다.
    func isPreferred(over other: Self) -> Bool {
        guard usesEveryParameter, !other.usesEveryParameter,
              candidate.declaredOwner == other.candidate.declaredOwner,
              candidate.specialization == other.candidate.specialization,
              !candidate.isOwnerDeclaredRepeatedly, signature.traits.isUsable(whereverUsable: other.signature.traits),
              // 최상위 함수는 파일이 다르면 다른 모듈의 것일 수 있다.
              !candidate.owner.isEmpty || signature.traits.path == other.signature.traits.path,
              let closures, let otherClosures = other.closures else { return false }
        func matches(_ index: Int, _ otherIndex: Int) -> Bool {
            signature.typeTexts[index] == other.signature.typeTexts[otherIndex]
                && signature.isVariadic[index] == other.signature.isVariadic[otherIndex]
        }
        // 첫 후행 클로저에는 레이블이 없다. 둘째부터는 레이블까지 같아야 한다.
        return zip(mapping, other.mapping).allSatisfy(matches) && zip(closures, otherClosures).allSatisfy(matches)
            && zip(closures, otherClosures).dropFirst().allSatisfy { signature.labels[$0] == other.signature.labels[$1] }
    }

    /// 구성된 인자가 이 시그니처의 몇 번째 매개변수인지. 없으면 nil.
    func parameterIndex(for binding: HTTPWrapperDeclaration.ArgumentBinding) -> Int? {
        HTTPWrapperBinding.argumentIndex(for: binding, labels: signature.labels)
    }

    /// 호출이 쓰지 않은 매개변수의 값. 호출이 이미 넘긴 매개변수면 모른다고 한다. 가변 매개변수에 0개를 넘기면 빈 배열이다.
    func omittedValue(at index: Int) -> HTTPParameterDefault {
        if mapping.contains(index) { return .opaque }
        return signature.isVariadic[index] ? .strings([]) : signature.defaultValues[index]
    }
}

/// 호출 인자로 적은 리터럴의 종류. 리터럴이 아닌 인자는 구문만으로 타입을 모른다.
enum HTTPLiteralArgument: Sendable {
    case string, integer, float, boolean

    /// 그 리터럴을 받는다고 아는 매개변수 타입 표기.
    var typeNames: Set<String> {
        switch self {
        case .string: ["String", "Swift.String"]
        case .integer: ["Int", "Swift.Int", "Double", "Swift.Double"]
        case .float: ["Double", "Swift.Double"]
        case .boolean: ["Bool", "Swift.Bool"]
        }
    }
}

/// 선언이 가리키는 이름으로 부를 수 있는 시그니처들과, 그것이 전부인지.
///
/// 레이블 검사·선언 선택·기본값 계산이 저마다 후보를 모으면 한쪽만 상속한 시그니처를 보고 호출을 버리거나, 모르는
/// 후보가 있는데 본 것만으로 확정한다. 그래서 모두 이것을 쓴다.
struct HTTPCallableCandidates {
    enum Coverage {
        /// 소유 타입도 시그니처도 소스에 없다. 선언 파일이 유일한 근거라 그대로 믿는다.
        case absent
        /// 보지 못한 시그니처가 있을 수 있다. 본 것의 타입과 기본값으로 단정하지 않는다.
        case partial
        case complete
    }

    let all: [HTTPCallableCandidate]
    /// 무엇을 확장하는지 풀지 못한 익스텐션이 적은 시그니처들. 소유 타입이나 그 상위 타입의 것일 수 있다.
    ///
    /// `#if` 안의 `typealias Backend = Base` 로 적은 `extension Backend` 의 `init` 은 `Base` 의 것인지 모른다.
    /// `all` 에 넣으면 남의 본문을 따르고, 버리면 그 이니셜라이저를 부른 호출을 본 것만으로 확정한다.
    let unresolved: [HTTPCallableCandidate]
    /// 소유 타입이 소스에서 보지 못한 상위 타입에서 시그니처를 물려받을 수 있는지. 컴파일러가 주는 멤버와이즈
    /// 이니셜라이저만 못 본 것은 아니다.
    ///
    /// `typealias Backend = Base` 의 `final class Endpoint: Backend {}` 는 무엇을 물려받는지 읽지 못한다. 호출과
    /// 맞는 시그니처를 하나도 찾지 못했으면 인자가 어느 속성에 담기는지도 모른다.
    let mayInheritUnseen: Bool
    let coverage: Coverage

    /// 레이블과 후행 클로저 수가 호출과 맞는 시그니처들.
    func viable(_ labels: [String?], trailingClosures: Int) -> [HTTPViableSignature] {
        all.compactMap { HTTPViableSignature($0, labels: labels, trailingClosures: trailingClosures) }
    }

    /// 풀지 못한 익스텐션의 시그니처 가운데 이 호출이 부른 것일 수 있는 것이 있는지.
    func mayBeUnresolved(_ labels: [String?], trailingClosures: Int) -> Bool {
        unresolved.contains { HTTPViableSignature($0, labels: labels, trailingClosures: trailingClosures) != nil }
    }
}

extension [HTTPViableSignature] {
    /// Swift 가 고르지 않는다고 증명된 것을 뺀 시그니처들. 가릴 수 없는 것은 모두 남는다.
    ///
    /// 호출과 맞는 시그니처를 모두 합치면 `init(_:)` 을 부른 호출이 `init(_:mode:)` 의 본문까지 따른다.
    var withoutBeaten: [HTTPViableSignature] {
        filter { signature in !contains { $0.isPreferred(over: signature) } }
    }
}

extension HTTPDeclarationSurface {
    /// 선언이 가리키는 심볼의 시그니처 후보. 소유 타입이 상속한 것과 프로토콜 익스텐션이 더한 것도 든다.
    ///
    /// 상속한 이니셜라이저는 실제로 상속되는지까지 가르지 않는다. 자식이 지정 이니셜라이저를 선언해 가려진 것도 든다.
    ///
    /// - Parameter caller: 호출을 감싸는 타입 사슬. 그 타입이 상속한 메서드가 모듈 함수를 가릴 수 있다.
    func candidates(of declaration: HTTPWrapperDeclaration, caller: [String] = []) -> HTTPCallableCandidates {
        let owners = chains(matching: declaration)
        let lookup = HTTPSupertypeLookup()
        // 이름으로 고른 사슬은 파일마다 다른 타입일 수 있다. 가리킬 수 있는 타입마다 물려받은 것을 모은다.
        let types = Set(owners.flatMap { declaredTypes(writtenAs: $0, in: lookup) })
            .union(owners.map { HTTPDeclaredType($0) }).sorted()
        let members = types.flatMap { supertypes(of: $0, in: lookup).memberChains }
        let inherited = records(of: members).filter { !owners.contains($0.chain) }
        let all = ownCandidates(of: declaration) + inherited.flatMap { candidates(of: declaration, in: $0) }
        // 이름으로 고른 소유 사슬은 이미 `all` 에 있다. 그 밖의 풀지 못한 익스텐션만 따로 둔다.
        let extensions = Set(members.map(\.chain)).sorted().flatMap { unresolvedExtensions(of: $0, in: lookup) }
        let unresolved = records(of: extensions).filter { !owners.contains($0.chain) }
            .flatMap { candidates(of: declaration, in: $0) }
        let coverage: HTTPCallableCandidates.Coverage
        if all.isEmpty, unresolved.isEmpty, !owners.contains(where: isConcreteType) {
            coverage = .absent
        } else if owners.isEmpty {
            coverage = inheritsFunction(named: declaration.name, in: caller) ? .partial : .complete
        } else {
            let isShown = unresolved.isEmpty && owners.allSatisfy { showsEveryCandidate($0, kind: declaration.kind) }
            coverage = isShown ? .complete : .partial
        }
        // 소유 타입마다 따로 본다. 다른 파일이 같은 이름으로 선언한 구조체의 멤버와이즈 이니셜라이저가 이 파일의
        // 클래스가 물려받는 것을 가리지 않는다.
        let mayInheritUnseen = Set(types).union(owners.flatMap(primaryTypes)).contains {
            !hasMemberwiseInitializer($0) && !supertypes(of: $0, in: lookup).isComplete
        }
        return HTTPCallableCandidates(
            all: all, unresolved: unresolved, mayInheritUnseen: mayInheritUnseen, coverage: coverage
        )
    }

    /// 읽지 못한 상위 타입이 있어도 이 생성자 호출이 그 시그니처들 가운데 하나를 부른다고 증명되는지.
    ///
    /// 레이블이 맞는 것만으로는 모른다. `typealias Backend = Base` 의 `final class Endpoint: Backend` 에 적은
    /// `#if false` 안의 `init(_ input: Int)` 나 다른 타입 `Other.Endpoint` 의 `init(_ input: String)` 은
    /// `Endpoint("…")` 가 부르는 것이 아니다. 그 호출은 `Base` 에서 물려받은 것을 부른다. 호출이 만드는 타입의 것이고,
    /// 호출한 자리에서 부를 수 있고, 빌드나 가용성에 따라 빠지지 않고, 넘긴 인자를 받는다고 아는 것이 있어야 한다.
    ///
    /// - Parameters:
    ///   - callee: 호출이 적은 타입의 이름들. 무엇을 가리키는지 모르면 nil 이다.
    ///   - arguments: 호출 인자마다 리터럴의 종류. 리터럴이 아니면 nil 이다.
    ///   - chain: 호출을 감싸는 타입 사슬. `path` 파일에 적힌 것이다.
    func provesInitializer(
        among signatures: [HTTPViableSignature], constructing callee: [String]?, arguments: [HTTPLiteralArgument?],
        from chain: [String], path: String
    ) -> Bool {
        let lookup = HTTPSupertypeLookup()
        guard let callee, case let .declared(called) = qualifiedOwner(callee, from: chain, path: path, in: lookup)
        else { return false }
        let members = records(of: supertypes(of: called, in: lookup).memberChains)
        let viewer = chain.joined(separator: ".")
        return signatures.contains { viable in
            let traits = viable.signature.traits
            return !viable.isRestricted && viable.accepts(arguments)
                && members.contains { $0.chain == viable.candidate.owner && $0.holds(traits.path) }
                && isCallable(viable, from: viewer, path: path, in: lookup) == true
        }
    }

    /// 소유 타입이 직접 선언한 시그니처 가운데 호출과 맞는 것.
    func ownViableSignatures(of declaration: HTTPWrapperDeclaration, labels: [String?]) -> [HTTPViableSignature] {
        ownCandidates(of: declaration).compactMap { HTTPViableSignature($0, labels: labels, trailingClosures: 0) }
    }

    /// 소유 타입이 소스에 없는 함수는 모듈 함수다.
    private func ownCandidates(of declaration: HTTPWrapperDeclaration) -> [HTTPCallableCandidate] {
        let owners = chains(matching: declaration)
        return (owners.isEmpty && declaration.kind == .function ? [""] : owners)
            .flatMap { candidates(of: declaration, in: $0) }
    }

    private func candidates(of declaration: HTTPWrapperDeclaration, in chain: String) -> [HTTPCallableCandidate] {
        switch declaration.kind {
        case .constructor: initializerCandidates(in: chain)
        case .function: candidates(functionSignatures[chain + "\0" + declaration.name] ?? [], in: chain)
        }
    }

    /// 그 사슬에 기록된 것 가운데 물은 타입의 것.
    private func candidates(of declaration: HTTPWrapperDeclaration, in records: HTTPTypeRecords) -> [HTTPCallableCandidate] {
        switch declaration.kind {
        case .constructor: initializerCandidates(in: records)
        case .function: functionCandidates(named: declaration.name, in: records)
        }
    }

    /// 사슬에 기록된 이니셜라이저들.
    func initializerCandidates(in chain: String) -> [HTTPCallableCandidate] {
        candidates(initializerSignatures[chain] ?? [], in: chain)
    }

    /// 그 사슬에 기록된 이니셜라이저 가운데 물은 타입이 선언한 것들.
    func initializerCandidates(in records: HTTPTypeRecords) -> [HTTPCallableCandidate] {
        candidates((initializerSignatures[records.chain] ?? []).filter { records.holds($0.traits.path) }, in: records.chain)
    }

    /// 그 사슬에 기록된 그 이름의 함수 가운데 물은 타입이 선언한 것들. 최상위 함수는 빈 사슬이다.
    func functionCandidates(named name: String, in records: HTTPTypeRecords) -> [HTTPCallableCandidate] {
        candidates(
            (functionSignatures[records.chain + "\0" + name] ?? []).filter { records.holds($0.traits.path) },
            in: records.chain
        )
    }

    /// 시그니처마다 그것을 적은 파일에서 그 사슬이 가리키는 타입을 소유자로 둔다. 사슬만으로 소유자를 만들면 다른
    /// 파일이 같은 표기로 선언한 다른 타입까지 세어, 한 번 선언한 타입을 여러 번 선언했다고 본다.
    private func candidates(_ signatures: [HTTPCallableSignature], in chain: String) -> [HTTPCallableCandidate] {
        let lookup = HTTPSupertypeLookup()
        var owners: [String: (type: HTTPDeclaredType, specialization: [String], isRepeated: Bool)] = [:]
        return signatures.map { signature in
            let path = signature.traits.path
            let owner = owners[path] ?? {
                let type = enclosingType(writtenAs: chain, at: path, in: lookup)
                return (type, specialization(writtenAs: chain, at: path, in: lookup), isDeclaredRepeatedly(type))
            }()
            owners[path] = owner
            return HTTPCallableCandidate(
                owner: chain, declaredOwner: owner.type, specialization: owner.specialization,
                isOwnerDeclaredRepeatedly: owner.isRepeated, signature: signature,
                mayTakeClosure: signature.closureFits.map { mayTakeClosure($0, shadowedBy: signature.shadowedTypeNames) }
            )
        }
    }

    private func mayTakeClosure(_ fit: HTTPClosureFit, shadowedBy generics: Set<String>) -> Bool {
        switch fit {
        case .possible: true
        case .never: false
        case let .neverUnlessRedefined(name):
            generics.contains(name) || typeAliasNames.contains(name) || placeholderTypeNames.contains(name)
        }
    }

    /// 타입이 선언하거나 물려받는 시그니처를 소스에서 모두 볼 수 있는지.
    private func showsEveryCandidate(_ owner: String, kind: HTTPWrapperDeclaration.Kind) -> Bool {
        isKnownType(owner) && supertypes(of: owner).isComplete
            && (kind == .function || (isConcreteType(owner) && !hasMemberwiseInitializer(HTTPDeclaredType(owner))))
    }

    /// 타입 문맥이 상속한 같은 이름의 메서드가 있는지. 한정 없는 호출은 모듈 함수보다 그것을 먼저 찾는다.
    private func inheritsFunction(named name: String, in caller: [String]) -> Bool {
        let caller = caller.joined(separator: ".")
        return records(of: supertypes(of: caller).memberChains).contains {
            $0.chain != caller && !functionCandidates(named: name, in: $0).isEmpty
        }
    }

    /// 호출의 레이블이 선언이 가리키는 심볼의 시그니처와 순서대로 맞을 수 있는지. 시그니처를 모르면 검사하지 않는다.
    ///
    /// 보지 못한 시그니처가 있을 수 있으면 경로 인자를 넘긴 호출은 버리지 않는다. 버리면 한계에도 남지 않는다.
    ///
    /// - Parameter isReceiverKnown: 소유 타입의 호출이라고 증명했는지. 모르면 경로를 위치로만 넘긴 호출은 근거가 아니다.
    ///   `subject.send(value)` 같은 동명 호출이 모두 맞는다.
    func acceptsLabels(_ labels: [String?], of declaration: HTTPWrapperDeclaration, isReceiverKnown: Bool) -> Bool {
        let candidates = candidates(of: declaration)
        if candidates.all.isEmpty || candidates.all.contains(where: { $0.signature.accepts(labels) }) { return true }
        guard candidates.coverage == .partial,
              let path = HTTPWrapperBinding.argumentIndex(for: declaration.pathArg, labels: labels) else { return false }
        return isReceiverKnown || labels[path] != nil
    }

    /// 선언이 가리키는 심볼의 시그니처를 하나라도 아는지.
    func hasSignatures(of declaration: HTTPWrapperDeclaration) -> Bool { !candidates(of: declaration).all.isEmpty }

    /// 알려진 이니셜라이저만으로는 이 레이블의 생성자 호출이 성립하지 않는지. 그렇다면 이름만 같은 다른 타입이다.
    ///
    /// 멤버와이즈나 상속·표면 밖 이니셜라이저가 받을 수 있으면 아니라고 한다.
    func cannotConstruct(_ declaration: HTTPWrapperDeclaration, labels: [String?], trailingClosures: Int) -> Bool {
        let owners = chains(matching: declaration)
        let candidates = candidates(of: declaration)
        return !owners.isEmpty && owners.allSatisfy(alwaysDeclaresInitializer) && candidates.coverage == .complete
            && candidates.viable(labels, trailingClosures: trailingClosures).isEmpty
    }

    /// 호출이 생략한 suffix 인자를 시그니처로 판정한다.
    ///
    /// "없으면 붙지 않는다"로 두면 `suffix: String = "details"` 같은 기본값이 빠진 경로가 확정 경로로 나간다.
    /// 호출과 맞는 시그니처가 모두 같은 답일 때만 확정하고, 보지 못한 후보가 끼어들 수 있으면 모른다고 한다.
    func omittedArgument(
        _ binding: HTTPWrapperDeclaration.ArgumentBinding, of declaration: HTTPWrapperDeclaration,
        labels: [String?], trailingClosures: Int, caller: [String] = []
    ) -> HTTPOmittedArgument {
        let candidates = candidates(of: declaration, caller: caller)
        guard !candidates.all.isEmpty, candidates.coverage == .complete else { return .unresolved }
        guard candidates.all.contains(where: {
            HTTPWrapperBinding.argumentIndex(for: binding, labels: $0.signature.labels) != nil
        }) else { return .undeclared }
        let answers = candidates.viable(labels, trailingClosures: trailingClosures).map { viable -> HTTPParameterDefault in
            let value = viable.parameterIndex(for: binding).map(viable.omittedValue) ?? .nilLiteral
            return value == .strings([]) ? .nilLiteral : value
        }
        guard let first = answers.first, answers.allSatisfy({ $0 == first }) else { return .unresolved }
        return .value(first)
    }
}
