/// 호출이 인자 하나를 담는다고 볼 속성들.
struct HTTPStoredProperties {
    /// 이니셜라이저 본문의 대입이 증명한 속성들.
    var proven: Set<String> = []
    /// 본문이 담는 곳을 증명하지 못해 짐작한 속성들. 매개변수의 이름과 위임에 쓴 레이블, 그리고 그 값을 인자로
    /// 받은 호출의 결과를 담은 속성이다.
    var guessed: Set<String> = []
    /// 위임을 끝까지 따라갔는지. 서로를 부르는 이니셜라이저나 한도를 넘은 사슬이면 어느 속성인지 모른다.
    var isComplete = true

    /// 그 속성의 변경이 이 인자를 바꾸는 것일 수 있는지. 어느 속성에 담기는지 모르면 모든 속성이 그럴 수 있다.
    func mayHold(_ property: String) -> Bool { !isComplete || proven.contains(property) || guessed.contains(property) }

    mutating func formUnion(_ other: Self) {
        proven.formUnion(other.proven)
        guessed.formUnion(other.guessed)
        isComplete = isComplete && other.isComplete
    }
}

extension HTTPDeclarationSurface {
    /// 위임을 따라가는 이니셜라이저 수. 넘으면 어느 속성인지 모른다고 한다.
    private static let maximumDelegationDepth = 8

    /// 호출이 고른 시그니처의 그 매개변수가 끝내 담기는 속성들.
    ///
    /// 본문의 대입(`self.kind = kind`)이 말하는 속성에, 다른 이니셜라이저로 넘긴 값(`self.init(value: raw)`)이 그
    /// 대상의 본문에서 담기는 속성을 더한다. 대상이 여럿이면 모두 더한다 — 인자의 타입이 고르는 오버로드는 여기서
    /// 가리지 못한다.
    ///
    /// 증명한 속성과 이름으로 짐작한 속성을 따로 둔다. 대상이 소스에 없거나(멤버와이즈) 대상의
    /// 본문이 담는 곳을 증명하지 못하면(`let copy = value; self.kind = copy`) 넘긴 레이블과 이 매개변수의 이름이
    /// 같은 이름의 속성을 가리킨다고 짐작한다. 대상의 짐작(`value`)만 받고 제 이름(`kind`)을 버리면, 이름이 같은
    /// 속성을 바꿔도 이전 경로를 확정한다. 아무 데도 담지 않는 매개변수도 그 이름의 속성으로 짐작한다. 값을 인자로
    /// 받은 호출의 결과를 담은 속성(`self.kind = Kind(rawValue: value.rawValue)!`)도 짐작이다.
    func storedProperties(of viable: HTTPViableSignature, at parameter: Int) -> HTTPStoredProperties {
        storedProperties(of: viable.candidate, at: parameter, through: [])
    }

    private func storedProperties(
        of candidate: HTTPCallableCandidate, at parameter: Int, through visited: [HTTPCallableCandidate]
    ) -> HTTPStoredProperties {
        let signature = candidate.signature
        let storage = signature.storage[parameter]
        var result = HTTPStoredProperties(proven: storage.properties, guessed: storage.callResults)
        // 지역 변수에 옮겨 담았거나 호출에 인자로 넘긴 값은 끝까지 따라갔다고 말하지 못한다. `self.log =
        // String(describing: kind)` 는 경로가 `log` 에 담긴다는 증명이 아니다. 속성을 찾았어도 이름을 버리지 않는다.
        if storage.hasLocalCopy || !storage.callResults.isEmpty { result.guessed.insert(signature.names[parameter]) }
        let visited = visited + [candidate]
        for delegation in storage.delegations {
            let names = Set([delegation.label, signature.names[parameter]].compactMap(\.self))
            // 이 이니셜라이저가 어느 타입의 것인지 모르면 위임이 어디로 가는지도 모른다. 본 것만으로 담는 곳을
            // 정하면 바꾼 속성을 놓쳐 이전 경로를 확정한다.
            guard let targets = delegationTargets(of: delegation, from: candidate, passing: parameter) else {
                result.isComplete = false
                continue
            }
            // 이미 지나온 이니셜라이저는 다시 대상이 아니다. 레이블이 같은 오버로드가 자기 자신과 함께 잡힌 것이다.
            let next = targets.filter { target in
                !visited.contains { $0.owner == target.candidate.owner && $0.signature == target.signature }
            }
            if targets.isEmpty {
                result.guessed.formUnion(names)
            } else if next.isEmpty || visited.count >= Self.maximumDelegationDepth {
                result.isComplete = false
            } else {
                for target in next {
                    var stored = storedProperties(of: target.candidate, at: target.mapping[delegation.argument], through: visited)
                    // 호출이나 첨자를 거쳐 넘긴 값(`self.init(log: Self.labels[kind]!)`)을 대상이 담은 곳은 값이 담겼을
                    // 수 있는 곳일 뿐이다. 증명으로 올리면 `log` 를 찾았다고 넘긴 쪽의 이름 `kind` 를 버린다.
                    if delegation.isThroughCall {
                        stored.guessed.formUnion(stored.proven)
                        stored.proven = []
                    }
                    // 짐작이 섞였으면 그 대상의 본문이 담는 곳을 다 증명하지 못한 것이다.
                    if !stored.guessed.isEmpty { result.guessed.formUnion(names) }
                    result.formUnion(stored)
                }
            }
        }
        if result.proven.isEmpty, result.guessed.isEmpty, result.isComplete { result.guessed = [signature.names[parameter]] }
        return result
    }

    /// 위임 호출이 부를 수 있는 이니셜라이저들. `self.init` 은 물려받은 것도 부른다. 위임하는 이니셜라이저가 어느
    /// 타입의 것인지 풀지 못하면 nil 이다. 무엇을 확장하는지 풀지 못한 익스텐션의 이니셜라이저가 이 위임을 받을 수
    /// 있어도 nil 이다. `typealias Link = Outer.Endpoint`, `typealias Backend = Link` 의 `extension Backend` 가 적은
    /// `init(label:)` 은 `self.init(label:)` 이 닿는 곳일 수 있다. 처음 호출의 레이블만 견주면 그것을 놓친다.
    /// 읽지 못한 상위 타입이 있는데 이 위임을 받는다고 증명되는 이니셜라이저가 없을 때도 nil 이다. `typealias
    /// Backend = Base` 의 `final class Endpoint: Backend` 가 부른 `super.init(label:)` 은 `Base` 의 본문으로 간다.
    /// 레이블로 짐작하거나 레이블만 맞는 `#if false` 안의 `init(label: Int)` 를 따르면 그 본문이 담은 속성을 놓친다.
    /// 구조체의 `self.init` 이 닿는 멤버와이즈 이니셜라이저는 레이블이 곧 속성이다.
    ///
    /// - Parameter parameter: 위임하는 이니셜라이저가 넘긴 매개변수의 위치.
    ///
    /// 익스텐션에 적은 이니셜라이저(`extension Network.Provider`)는 그 익스텐션이 있는 파일에서 그 표기가 가리키는
    /// 주 선언의 것이다. 그 타입을 먼저 정하고 그 타입의 이니셜라이저만 본다. 다른 파일이 같은 표기로 다른 타입을
    /// 확장했어도 섞이지 않는다.
    private func delegationTargets(
        of delegation: HTTPInitializerDelegation, from candidate: HTTPCallableCandidate, passing parameter: Int
    ) -> [HTTPViableSignature]? {
        let path = candidate.signature.traits.path
        let lookup = HTTPSupertypeLookup()
        guard case let .declared(owner) = declaredType(writtenAs: candidate.owner, at: path, in: lookup) else { return nil }
        let supertypes = supertypes(of: owner, in: lookup)
        let chains = delegation.isSuper ? supertypes.chains : supertypes.memberChains
        let unresolved = Set(chains.map(\.chain)).sorted().flatMap { unresolvedExtensions(of: $0, in: lookup) }
        let mayBeUnresolved = records(of: unresolved).flatMap { initializerCandidates(in: $0) }.contains {
            HTTPViableSignature($0, labels: delegation.labels, trailingClosures: delegation.trailingClosures) != nil
        }
        if mayBeUnresolved { return nil }
        let owners = records(of: chains)
        let targets = owners.flatMap { initializerCandidates(in: $0) }
            .compactMap { HTTPViableSignature($0, labels: delegation.labels, trailingClosures: delegation.trailingClosures) }
        let isMemberwise = !delegation.isSuper && hasMemberwiseInitializer(owner)
        if !supertypes.isComplete, !isMemberwise {
            // 넘긴 매개변수와 타입 표기가 같고, 위임하는 이니셜라이저가 있는 빌드에 언제나 있으며 거기서 부를 수 있는
            // 것만 이 위임이 닿는다고 안다.
            let source = candidate.signature
            let isProven = !delegation.isThroughCall && targets.contains { target in
                let traits = target.signature.traits
                return traits.conditions.isSubset(of: source.traits.conditions) && traits.restrictions.isEmpty
                    && (!traits.isAsync || source.traits.isAsync) && !traits.isConstrained
                    && target.candidate.specialization.isEmpty
                    && target.signature.typeTexts[target.mapping[delegation.argument]] == source.typeTexts[parameter]
                    && isCallable(target, from: candidate.owner, path: path, in: lookup) == true
            }
            if !isProven { return nil }
        }
        return targets.withoutBeaten
    }
}
